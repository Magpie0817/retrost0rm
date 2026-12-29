// Runs the bridge on a Mac with two clocks that drift, and late blocks, and compares the sound with the original.
#include "bridge.h"
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static Bridge b;
static int bad;
static void check(const char *what, int ok, double value) {
    printf("%s %s (%.2f)\n", ok ? "ok  " : "FAIL", what, value);
    bad |= !ok;
}
// Seconds of a tone; ppm: how much faster the writer's clock runs; late: how late a block can be, in ms
static void run(double rate, int in, int out, double ppm, double late, double tone, double seconds) {
    static int16_t block[4096], sound[8192], keep[48000 * 2];
    double real = rate * (1 + ppm / 1e6), next_in = 0, next_out = 0, phase = 0;
    long kept = 0;
    char name[120];
    memset(&b, 0, sizeof b);
    bridge_init(&b, sin);
    bridge_reset(&b, rate, 48000);
    srand(1);
    double due = 0, delay = 0, other = 0, quiet = 0;
    long silent = 0;
    while (next_out < seconds) {
        if (next_in + delay <= next_out) {
            for (int i = 0; i < in; i++, phase += 2 * M_PI * tone / rate)
                block[i] = lrint(16000 * sin(phase));
            bridge_write(&b, block, in);
            due += in / real;
            next_in = due;
            delay = late / 1000 * rand() / RAND_MAX;
            continue;
        }
        bridge_read(&b, sound, out, 2, 1, 0, 1);
        for (int i = 0; i < out; i++) {
            other = fmax(other, abs(sound[2 * i]));
            if (next_out > 1) {
                silent += quiet > 40;
                quiet = abs(sound[2 * i + 1]) < 200 ? quiet + 1 : 0;
            }
            if (next_out > seconds - 1.5 && kept < 48000)
                keep[kept++] = sound[2 * i + 1];
        }
        next_out += out / 48000.;
    }
    // Fits a tone near the expected pitch; what's left over is distortion
    double best = 1e30, size = 0;
    for (double f = tone * (1 - .0006); f <= tone * (1 + .0006); f += tone * .00001) {
        double s = 0, c = 0, e = 0;
        for (long i = 0; i < 9600; i++)
            s += keep[i] * sin(2 * M_PI * f * i / 48000), c += keep[i] * cos(2 * M_PI * f * i / 48000);
        s /= 4800, c /= 4800;
        for (long i = 0; i < 9600; i++)
            e += pow(keep[i] - s * sin(2 * M_PI * f * i / 48000) - c * cos(2 * M_PI * f * i / 48000), 2);
        if (e < best)
            best = e, size = hypot(s, c);
    }
    double clean = 10 * log10(size * size / 2 / (best / 9600 + 1e-9));
    snprintf(name, sizeof name, "%5.0f Hz, blocks %d/%d, %+.0f ppm, late %.0f ms, tone %.0f:", rate, in, out, ppm, late, tone);
    printf("%s\n", name);
    check("  never empty", b.dry == 0, b.dry);
    check("  no gaps", silent == 0, silent);
    check("  other channel silent", other == 0, other);
    check("  clean, dB", clean > (tone > .3 * rate ? 25 : 40), clean);
    check("  right loudness", size > (tone > .3 * rate ? 11000 : 15500) && size < 16500, size);
    check("  delay, ms", b.fill / rate * 1000 < 75, b.fill / rate * 1000);
}
int main(void) {
    static const double drift[] = {0, 300, -300};
    for (int i = 0; i < 3; i++)
        run(16000, 256, 256, drift[i], 4, 1000, 30), run(16000, 256, 512, drift[i], 8, 300, 30);
    run(16000, 320, 256, 100, 5, 3000, 20);
    run(16000, 256, 256, 50, 3, 6000, 20);
    run(8000, 128, 256, -100, 5, 1000, 20);
    run(44100, 1024, 256, 80, 3, 1000, 20);
    run(48000, 1024, 256, -80, 3, 1000, 20);
    // The writer stops for a while, then goes on
    static int16_t block[256], sound[512];
    bridge_reset(&b, 16000, 48000);
    for (int i = 0; i < 256; i++)
        block[i] = 1000;
    int woke = 0;
    for (int round = 0; round < 3000; round++) {
        if (round % 3 == 0 && !(round > 1000 && round < 2000))
            bridge_write(&b, block, 256);
        bridge_read(&b, sound, 256, 2, 1, 1, .5f);
        if (round > 1100 && round < 2000 && sound[511])
            check("  silent in a pause", 0, round);
        if (round > 2100)
            woke += sound[511] > 450 && sound[511] < 550 && sound[510] == sound[511];
    }
    check("goes on after a pause, both channels, half as loud", woke > 880, woke);
    return bad;
}
