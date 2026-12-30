// Checks on a Mac what the speakers get: the lows only go to the lower one, both stay in step, headphones stay as they are.
// Calls too, with the same code that plays them on the phone.
#include "Earpiece.c"
#include <math.h>
enum { SECOND = RATE };
static int16_t sound[SECOND * 2];
static float loose[SECOND * 2];
static int bad;
static void check(const char *what, double got, double low, double high) {
    int ok = got >= low && got <= high;
    printf("%s %-58s %8.2f\n", ok ? "ok  " : "FAIL", what, got);
    bad |= !ok;
}
// Runs the second in blocks like the phone does. kind 0: both sides in one buffer, 1: one buffer each, 2: float
static void run(double left, double right, double tone, int kind, U volume, Split *split) {
    static int16_t side[2][SECOND];
    for (int i = 0; i < SECOND; i++)
        for (int c = 0; c < 2; c++) {
            double v = (c ? right : left) * sin(2 * M_PI * tone * i / RATE);
            sound[2 * i + c] = side[c][i] = lrint(v);
            loose[2 * i + c] = v / 32768;
        }
    for (int at = 0, n; at < SECOND; at += n) {
        n = SECOND - at < 1024 ? SECOND - at : 1024;
        _Alignas(List) char room[sizeof(List) + sizeof(Buffer)] = {0};
        List *l = (List *)room;
        U active = 0, done;
        if (kind == 1) {
            l->count = 2;
            l->b[0] = (Buffer){1, n * 2, side[0] + at}, (&l->b[0])[1] = (Buffer){1, n * 2, side[1] + at};
        } else {
            l->count = 1;
            l->b[0] = kind ? (Buffer){2, n * 8, loose + 2 * at} : (Buffer){2, n * 4, sound + 2 * at};
        }
        done = render(l, kind == 2 ? 32 : 16, volume, volume, split, &active);
        if (done != (U)n || active != (left != 0 || right != 0))
            check("block played", done, n, n);
    }
    for (int i = 0; i < SECOND; i++)
        for (int c = 0; c < 2; c++)
            sound[2 * i + c] = kind == 1 ? side[c][i] : kind == 2 ? lrint(loose[2 * i + c] * 32768) : sound[2 * i + c];
}
// Loudness of one side (or of both added up, 2) against `size`, in dB, once the filters have settled
static double level(int c, double tone, double size) {
    double s = 0, k = 0;
    for (int i = SECOND / 2; i < SECOND; i++) {
        double v = c == 2 ? sound[2 * i] + sound[2 * i + 1] : sound[2 * i + c], w = 2 * M_PI * tone * i / RATE;
        s += v * sin(w), k += v * cos(w);
    }
    return 20 * log10(hypot(s, k) / (SECOND / 4) / size + 1e-9);
}
// A call: a tone from the modem at 16000 Hz, on the loudspeaker or at the ear. Returns how loud each speaker is, in dB
static void phone_call(double tone, int open, double *lower, double *upper) {
    static char page[16384];
    int16_t in[256], out[512];
    List l = {1, {{2, sizeof out, out}}};
    double sum[2] = {0};
    int counted = 0;
    state = (State *)page;
    call.rate = 16000;
    fresh_start = 1;
    loud = open;
    goal = 1;
    for (int round = 0, at = 0; round < 180; round++) { // three seconds
        for (int i = 0; i < 256; i++, at++)
            in[i] = lrint(12000 * sin(2 * M_PI * tone * at / 16000));
        bridge_write(&bridge, in, 256);
        for (int part = 0; part < 3; part++) {
            if (play(0, 0, 0, 0, &l, 0, 0))
                check("the call plays", 0, 1, 1);
            for (int i = 0; round > 90 && i < 256; i++, counted++)
                for (int c = 0; c < 2; c++)
                    sum[c] += (double)out[2 * i + c] * out[2 * i + c];
        }
    }
    *lower = 10 * log10(sum[0] / counted / 72e6 + 1e-12);
    *upper = 10 * log10(sum[1] / counted / 72e6 + 1e-12);
}
int main(void) {
    static const int tones[] = {100, 200, 260, 350, 500, 700, 1000, 3000, 10000};
    char name[80];
    for (int kind = 0; kind < 3; kind++)
        for (int i = 0; i < 9; i++) {
            Split split = {{0}};
            double f = tones[i], x = pow(tan(M_PI * f / RATE) / tan(M_PI * 500 / RATE), 4), part = x / (1 + x);
            run(12000, 12000, f, kind, GAIN_ONE, &split);
            snprintf(name, sizeof name, "%d: %5.0f Hz, lower speaker as loud as before", kind, f);
            check(name, level(0, f, 12000), -.05, .05);
            snprintf(name, sizeof name, "%d: %5.0f Hz, upper speaker %.1f dB", kind, f, 20 * log10(part));
            if (part > .001)
                check(name, level(1, f, 12000) - 20 * log10(part), -.3, .3);
            else
                check(name, level(1, f, 12000), -200, -55);
            snprintf(name, sizeof name, "%d: %5.0f Hz, both in step", kind, f);
            check(name, level(2, f, 12000) - 20 * log10(1 + part), -.05, .05);
        }
    Split split = {{0}};
    run(0, 12000, 200, 0, GAIN_ONE, &split);
    check("lows from the right side come out of the lower one", level(0, 200, 12000), -6.3, -5.8);
    memset(&split, 0, sizeof split);
    run(0, 12000, 5000, 0, GAIN_ONE, &split);
    check("highs from the right side stay there", level(0, 5000, 12000), -200, -70);
    check("highs from the right side are as loud as before", level(1, 5000, 12000), -.05, .05);
    memset(&split, 0, sizeof split);
    run(12000, 12000, 3000, 0, GAIN_ONE / 4, &split);
    check("a quarter of the volume, lower", level(0, 3000, 12000), -12.09, -11.99);
    check("a quarter of the volume, upper", level(1, 3000, 12000), -12.09, -11.99);
    // As loud as it gets: nothing may wrap around, so neighbours never jump across the whole range
    memset(&split, 0, sizeof split);
    run(32767, 32767, 300, 0, GAIN_ONE, &split);
    int jump = 0;
    for (int i = 1; i < SECOND; i++)
        jump = abs(sound[2 * i] - sound[2 * i - 2]) > jump ? abs(sound[2 * i] - sound[2 * i - 2]) : jump;
    check("the loudest tone doesn't wrap around", jump, 1000, 1400);
    for (int i = 0; i < SECOND * 2; i++)
        sound[i] = i / 160 % 2 ? 32767 : -32768;
    Buffer whole = {2, SECOND * 4, sound};
    List list = {1, {whole}};
    U active = 0;
    memset(&split, 0, sizeof split);
    int turns = 0;
    for (int at = 0; at < SECOND; at += 1000) {
        list.b[0] = (Buffer){2, 4000, sound + 2 * at};
        render(&list, 16, GAIN_ONE, GAIN_ONE, &split, &active);
    }
    for (int i = 1; i < SECOND; i++)
        turns += (sound[2 * i] > 20000 && sound[2 * i - 2] < -20000) || (sound[2 * i] < -20000 && sound[2 * i - 2] > 20000);
    check("a full square wave turns no more often than before", turns, 0, SECOND / 80 + 1);
    // Silence, also after a sound, and what must stay exactly as it is
    run(0, 0, 100, 0, GAIN_ONE, &split);
    int left_over = 0;
    for (int i = SECOND; i < SECOND * 2; i++)
        left_over |= sound[i];
    check("silent again after a sound", left_over, 0, 0);
    static int16_t before[SECOND * 2];
    for (int i = 0; i < SECOND * 2; i++)
        before[i] = sound[i] = (int16_t)(i * 7919);
    list.b[0] = (Buffer){2, 65536, sound};
    render(&list, 16, GAIN_ONE, GAIN_ONE, 0, &active);
    check("headphones: not one bit changes", memcmp(before, sound, sizeof sound), 0, 0);
    list.b[0] = (Buffer){1, 65536, sound};
    memset(&split, 0, sizeof split);
    render(&list, 16, GAIN_ONE, GAIN_ONE, &split, &active);
    check("a single channel: not one bit changes", memcmp(before, sound, sizeof sound), 0, 0);
    for (int i = 0; i < 2048; i++)
        sound[i] = 10000;
    list.b[0] = (Buffer){2, 4096, sound};
    render(&list, 16, 0, GAIN_ONE, 0, &active);
    check("the volume rises evenly", sound[2 * 119], 4990, 5010);
    check("and is there after 5 ms", sound[2 * 240], 10000, 10000);
    bridge_init(&bridge, sin);
    static const struct {
        int tone, open;
        double lower, upper;
    } calls[] = {{200, 1, 0, -32.1}, {260, 1, 0, -23.3}, {1000, 1, 0, -.5}, {3000, 1, 0, 0}, {200, 0, -120, 0}, {1000, 0, -120, 0}};
    for (int i = 0; i < 6; i++) {
        double lower, upper;
        phone_call(calls[i].tone, calls[i].open, &lower, &upper);
        snprintf(name, sizeof name, "call %s, %4d Hz, lower speaker", calls[i].open ? "on the loudspeaker" : "at the ear", calls[i].tone);
        check(name, lower - calls[i].lower, -.3, .3);
        snprintf(name, sizeof name, "call %s, %4d Hz, upper speaker", calls[i].open ? "on the loudspeaker" : "at the ear", calls[i].tone);
        check(name, upper - calls[i].upper, -.3, .3);
    }
    return bad;
}
