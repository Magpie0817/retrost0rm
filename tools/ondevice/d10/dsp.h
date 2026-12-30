// For the phone's own speakers: volume, and which tones each of them gets. test_speaker.c checks it on a Mac.
__attribute__((unused)) static U taper(U x) { return x >= GAIN_ONE ? GAIN_ONE : (U)(((uint64_t)x * x + GAIN_ONE / 2) >> 16); }
// The upper speaker distorts low tones: measured with the microphone, it adds 5 % of overtones to a voice, even at a
// low volume. The lower speaker plays them cleanly. So it gets the lows of both sides, and the upper one only what is
// above them, which leaves less than 1 %. This is a crossover at 500 Hz with 24 dB per octave (Linkwitz-Riley), which
// keeps both speakers in step.
typedef struct {
    float s[10];
} Split;
#define K 0.03273661041297258 // tan(pi * 500 / 48000), the speakers only run at 48000 Hz
#define N (1 / (1 + 1.4142135623730951 * K + K * K))
#define A1 (2 * (K * K - 1) * N)
#define A2 ((1 - 1.4142135623730951 * K + K * K) * N)
static inline float section(float *s, float b0, float b1, float b2, float x) {
    float y = b0 * x + s[0];
    s[0] = b1 * x - (float)A1 * y + s[1];
    s[1] = b2 * x - (float)A2 * y;
    return y;
}
static inline void split_sides(Split *f, float *lower, float *upper) {
    const float low = K * K * N, high = N;
    // What is the same on both sides stays as loud as it was. All the rest gets half of each side's lows.
    float other = (*upper - *lower) * .5f;
    other = section(f->s, low, 2 * low, low, other);
    other = section(f->s + 2, low, 2 * low, low, other);
    *lower = section(f->s + 4, A2, A1, 1, *lower) + other; // delayed like the upper one
    *upper = section(f->s + 6, high, -2 * high, high, *upper);
    *upper = section(f->s + 8, high, -2 * high, high, *upper);
}
#undef K
#undef N
#undef A1
#undef A2
static inline float take(const Buffer *b, U bits, U k) {
    return bits == 16 ? ((const int16_t *)b->data)[k] : ((const float *)b->data)[k];
}
static inline void put(Buffer *b, U bits, U k, float v) {
    if (bits == 32)
        ((float *)b->data)[k] = v;
    else
        ((int16_t *)b->data)[k] = v >= 32767 ? 32767 : v <= -32768 ? -32768 : (int16_t)(v < 0 ? v - .5f : v + .5f);
}
static inline int slope(U initial, U goal, U i, U frames) {
    return i < frames ? (int)initial + ((int)goal - (int)initial) * (int)(i + 1) / (int)frames : (int)goal;
}
// The volume, from initial to goal. split: for the phone's own speakers, else 0
static U render(List *l, U bits, U initial, U goal, Split *split, U *active) {
    if ((bits != 16 && bits != 32) || !l || l->count < 1 || l->count > 2 || initial > GAIN_ONE ||
        goal > GAIN_ONE)
        return 0;
    U frames = 0;
    for (U i = 0; i < l->count; i++) {
        Buffer *b = &l->b[i];
        if (!b->data || !b->channels || b->channels > 2 || b->bytes > MAX_AUDIO_BYTES ||
            b->bytes % (bits / 8 * b->channels))
            return 0;
        U n = b->bytes / (bits / 8 * b->channels);
        if (!n || (i && frames != n))
            return 0;
        frames = n;
    }
    U ramp_frames = frames < GAIN_RAMP_FRAMES ? frames : GAIN_RAMP_FRAMES;
    Buffer *lower = l->b, *upper = l->b + l->count - 1;
    U step = lower->channels, beside = l->count == 1; // both sides in one buffer, or one each
    if (split && upper->channels == step && step == 1 + beside) {
        for (U i = 0; i < frames; i++) {
            float a = take(lower, bits, i * step), b = take(upper, bits, i * step + beside);
            float g = slope(initial, goal, i, ramp_frames) * (1.0f / GAIN_ONE);
            if (a != 0 || b != 0)
                *active = 1;
            split_sides(split, &a, &b);
            put(lower, bits, i * step, a * g);
            put(upper, bits, i * step + beside, b * g);
        }
        return frames;
    }
    for (U j = 0; j < l->count; j++) {
        Buffer *b = &l->b[j];
        for (U i = 0; i < frames; i++) {
            int g = slope(initial, goal, i, ramp_frames);
            for (U c = 0; c < b->channels; c++) {
                U k = i * b->channels + c;
                if (bits == 16) {
                    int16_t *p = b->data;
                    if (p[k])
                        *active = 1;
                    p[k] = (int16_t)(((int64_t)p[k] * g) / GAIN_ONE);
                } else {
                    float *p = b->data;
                    if (p[k] != 0)
                        *active = 1;
                    p[k] *= (float)g * (1.0f / GAIN_ONE);
                }
            }
        }
    }
    return frames;
}
