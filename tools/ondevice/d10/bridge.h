// Carries sound from one audio device to another that runs at its own speed: a ring with a resampler that follows
// the other clock. One thread writes, one reads, without locks. Plain C, so test_bridge.c can check it on a Mac.
#include <stdint.h>
enum { RING = 16384, TAPS = 16, PHASES = 64 };
typedef struct {
    float table[PHASES + 1][TAPS];
    int16_t ring[RING];
    volatile uint32_t written; // by the writer
    volatile uint32_t block;   // the largest number of samples written at once
    // The rest belongs to the reader
    uint32_t from;
    double at, step, fill;
    float gain;
    int runs;
    uint32_t dry;
} Bridge;

// A sinc with a window, for sound that gets a higher rate. sine is sin() from the math library.
static void bridge_init(Bridge *b, double (*sine)(double)) {
    const double pi = 3.14159265358979;
    for (int p = 0; p <= PHASES; p++) {
        double sum = 0, tap[TAPS];
        for (int i = 0; i < TAPS; i++) {
            double x = i - (TAPS / 2 - 1) - (double)p / PHASES, w = sine(pi * (x + TAPS / 2) / TAPS), y = .92 * pi * x;
            tap[i] = (x > -1e-9 && x < 1e-9 ? 1 : sine(y) / y) * (x <= -TAPS / 2 || x >= TAPS / 2 ? 0 : w * w);
            sum += tap[i];
        }
        for (int i = 0; i < TAPS; i++)
            b->table[p][i] = tap[i] / sum;
    }
}
static void bridge_reset(Bridge *b, double from, double to) {
    b->from = b->written;
    b->at = 0;
    b->step = from / to;
    b->fill = 0;
    b->gain = 0;
    b->runs = 0;
    b->dry = 0;
}
static void bridge_write(Bridge *b, const int16_t *in, uint32_t n) {
    uint32_t w = b->written;
    if (n > RING / 4)
        return;
    for (uint32_t i = 0; i < n; i++)
        b->ring[(w + i) % RING] = in[i];
    __sync_synchronize();
    b->written = w + n;
    if (n > b->block)
        b->block = n;
}
// Fills one channel of `out`, or two of them if `both`; the others get silence. gain: from 0 to 1.
static void bridge_read(Bridge *b, int16_t *out, uint32_t frames, uint32_t channels, uint32_t channel, int both, float goal) {
    uint32_t written = b->written;
    __sync_synchronize();
    double need = frames * b->step, target = 1.5 * b->block + need + TAPS + 32;
    double have = (double)(uint32_t)(written - b->from) - b->at;
    for (uint32_t i = 0; i < frames * channels; i++)
        out[i] = 0;
    if (have > RING / 2 || (!b->runs && have >= target)) {
        // At the start, or after a long pause: begin with exactly as much as it takes
        b->from = written - (uint32_t)target;
        b->at = 0;
        b->fill = have = target;
        b->gain = 0;
        b->runs = 1;
    }
    if (!b->runs)
        return;
    if (have < need + TAPS) {
        b->runs = 0;
        b->dry++;
        return;
    }
    // The two clocks differ a little, so this plays up to 0.5 % faster or slower to keep the distance
    b->fill += .01 * (have - b->fill);
    double off = (b->fill - target) / target * .01, step = b->step * (1 + (off > .005 ? .005 : off < -.005 ? -.005 : off));
    float slope = (goal - b->gain) / frames;
    for (uint32_t i = 0; i < frames; i++) {
        uint32_t whole = (uint32_t)b->at;
        float place = (float)(b->at - whole) * PHASES, sum = 0;
        int phase = (int)place;
        float mix = place - phase;
        const float *one = b->table[phase], *two = b->table[phase + 1 > PHASES ? PHASES : phase + 1];
        for (int t = 0; t < TAPS; t++)
            sum += b->ring[(b->from + whole + t) % RING] * (one[t] + (two[t] - one[t]) * mix);
        b->gain += slope;
        sum *= b->gain;
        int16_t v = sum > 32767 ? 32767 : sum < -32768 ? -32768 : (int16_t)sum;
        for (uint32_t c = 0; c < channels; c++)
            if (both || c == channel)
                out[i * channels + c] = v;
        b->at += step;
    }
    uint32_t done = (uint32_t)b->at;
    b->from += done;
    b->at -= done;
}
