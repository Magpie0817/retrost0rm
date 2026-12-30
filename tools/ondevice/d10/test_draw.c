/* Compares draw.h with exact arithmetic: colours, every way of making pictures smaller or larger, and the crop. */
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include "draw.h"

static uint32_t state = 1;
static uint32_t chance(void) { return state = state * 1664525 + 1013904223, state >> 8; }
static double limit(double v) { return v < 0 ? 0 : v > 255 ? 255 : v; }
static void exact(double y, double cb, double cr, int kind, double out[3]) {
    static const double part[3][5] = {{1, 1.402, -.344136, -.714136, 1.772}, {1, 1.402, -.344136, -.714136, 1.772}, {1, 1.5748, -.187324, -.468124, 1.8556}};
    double l = kind ? (fmax(y, 16) - 16) * 255 / 219 : y, c = kind ? 255. / 224 : 1;
    cb = (cb - 128) * c, cr = (cr - 128) * c;
    out[0] = limit(l + part[kind][4] * cb), out[1] = limit(l + part[kind][2] * cb + part[kind][3] * cr), out[2] = limit(l + part[kind][1] * cr);
}
static double overlap(double a, double b, double k) { return fmax(0, fmin(b, k + 1) - fmax(a, k)); }
/* The value a new sample should have. */
static double sample(const uint8_t *in, size_t row, unsigned step, unsigned w, unsigned h, double x, double y, double sx, double sy) {
    double sum = 0, all = 0;
    if (sx < 1) x += sx / 2 - .5, sx = 1;
    if (sy < 1) y += sy / 2 - .5, sy = 1;
    for (int j = floor(y); j < y + sy; j++)
        for (int i = floor(x); i < x + sx; i++) {
            double part = overlap(x, x + sx, i) * overlap(y, y + sy, j);
            sum += part * in[row * (j < 0 ? 0 : j >= (int)h ? h - 1 : (unsigned)j) + step * (i < 0 ? 0 : i >= (int)w ? w - 1 : (unsigned)i)], all += part;
        }
    return sum / all;
}
static const Colours *const KINDS[] = {&FULL_601, &VIDEO_601, &VIDEO_709};

static void compare(unsigned fw, unsigned fh, unsigned w, unsigned h, int kind, bool smooth) {
    size_t row = (fw + 63) & ~63u;
    uint8_t *y = malloc(row * fh), *c = malloc(row * fh / 2), *out = malloc(4 * w * h + 16);
    for (unsigned j = 0; j < fh; j++)
        for (unsigned i = 0; i < row; i++) {
            y[row * j + i] = smooth ? (i * 200 / fw + j * 50 / fh) : chance();
            if (j < fh / 2) c[row * j + i] = smooth ? 60 + i * 60 / fw + (i & 1) * j * 100 / fh : chance();
        }
    memset(out + 4 * w * h, 77, 16);
    Frame f = {y, c, row, row, fw, fh};
    draw(&f, KINDS[kind], out, w, h);
    double shape = (double)w / h, wide = fmin(fw, fh * shape), high = fmin(fh, fw / shape), sx = wide / w, sy = high / h, x0 = (fw - wide) / 2,
           y0 = (fh - high) / 2, most = 0, sum = 0;
    unsigned looked = 0;
    for (unsigned j = 0; j < h; j++)
        for (unsigned i = 0; i < w; i += w > 900 && i > 8 && i < w - 20 ? 7 : 1) {
            double want[3], v[3];
            v[0] = sample(y, row, 1, fw, fh, x0 + i * sx, y0 + j * sy, sx, sy);
            for (int k = 0; k < 2; k++)
                v[k + 1] = sample(c + k, row, 2, fw / 2, fh / 2, x0 / 2 + i / 2 * sx, y0 / 2 + j / 2 * sy, sx, sy);
            exact(v[0], v[1], v[2], kind, want);
            for (int k = 0; k < 3; k++) {
                double off = fabs(out[4 * (w * j + i) + k] - want[k]);
                most = fmax(most, off), sum += off, looked++;
            }
            assert(out[4 * (w * j + i) + 3] == 255);
        }
    for (int i = 0; i < 16; i++) assert(out[4 * w * h + i] == 77);
    printf("%4ux%-4u to %4ux%-4u colours %d %s: off by %.2f at most, %.3f on average\n", fw, fh, w, h, kind, smooth ? "smooth" : "random", most, sum / looked);
    /* The same size: only rounding. Otherwise the shares are 256ths, which shows most in random pictures. */
    assert(most <= (fw == w && fh == h ? 1.01 : smooth ? 2.6 : 5) && sum / looked < (fw == w && fh == h ? .3 : .8));
    free(y), free(c), free(out);
}

int main(void) {
    for (int kind = 0; kind < 3; kind++) {                          /* every brightness with a good part of all colours */
        uint8_t y[256], c[256], out[1024];
        for (int cb = 0; cb < 256; cb += 5)
            for (int cr = 0; cr < 256; cr += 3) {
                for (int i = 0; i < 256; i++) y[i] = i, c[i] = i & 1 ? cr : cb;
                draw_row(y, c, out, 256, KINDS[kind]);
                for (int i = 0; i < 256; i++) {
                    double want[3];
                    exact(i, cb, cr, kind, want);
                    for (int k = 0; k < 3; k++) assert(fabs(out[4 * i + k] - want[k]) <= 1.01);
                }
            }
    }
    static const unsigned sizes[][4] = {
        {3264, 2448, 864, 640}, {3264, 2448, 640, 480}, {3264, 2448, 852, 640}, {4032, 3024, 864, 640}, {4032, 3024, 3264, 2448},
        {3264, 2448, 3264, 2448}, {1440, 1080, 1280, 960}, {1920, 1080, 1920, 1080}, {1280, 720, 960, 540}, {1280, 720, 1136, 640},
        {1024, 768, 640, 480}, {1024, 768, 352, 288}, {1024, 768, 480, 360}, {1024, 768, 192, 144}, {1024, 768, 320, 240}, {1024, 768, 1920, 1080},
        {1024, 768, 3264, 2448}, {1920, 1080, 640, 480}, {640, 480, 642, 482}, {1024, 768, 34, 32}, {1026, 770, 38, 1440}};
    for (unsigned i = 0; i < sizeof sizes / sizeof *sizes; i++)
        for (int smooth = 0; smooth < 2; smooth++) compare(sizes[i][0], sizes[i][1], sizes[i][2], sizes[i][3], i % 3, smooth);
    /* A frame that is dark with one bright corner, and how much of it other shapes show. */
    static uint8_t dark[1024 * 768];
    memset(dark, 30, sizeof dark), memset(dark, 255, 1024 * 10);
    Frame f = {dark, dark, 1024, 1024, 1024, 768};
    assert(brightness(&f) >= 30 && brightness(&f) < 40);
    double kept[2];
    draw_kept(&f, 1920, 1080, kept), assert(kept[0] == 1 && fabs(kept[1] - .75) < 1e-9);
    draw_kept(&f, 352, 288, kept), assert(kept[1] == 1 && fabs(kept[0] - 352. / 288 * 768 / 1024) < 1e-9);
    puts("drawing: right");
}
