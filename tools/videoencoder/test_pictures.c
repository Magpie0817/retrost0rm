/* Colours after the conversion against the exact ones, and an uncompressed picture taken apart again. */
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include "pictures.h"

static int worst_y, worst_c;
static void compare(int got, double exact, int *worst) { int off = abs(got - (int)lround(exact)); if (off > *worst) *worst = off; }

/* Two rows of random pixels, or of one colour each. */
static void colours(const Matrix *m, double kr, double kb, int width, int plain) {
    uint8_t in[2][4 * 40], luma[2][40], chroma[42];
    uint16_t sums[3 * 41];
    for (int x = 0; x < width; x++)
        for (int c = 0; c < 4; c++) in[0][4 * x + c] = rand(), in[1][4 * x + c] = plain ? in[0][4 * x + c] = in[0][c] : rand();
    bgra_luma(luma[0], in[0], width, m), bgra_luma(luma[1], in[1], width, m);
    bgra_chroma(chroma, in[0], in[1], width, m, sums);
    double r = 0, g = 0, b = 0;
    for (int x = 0; x < width; x++) {
        for (int y = 0; y < 2; y++) {
            const uint8_t *p = in[y] + 4 * x;
            compare(luma[y][x], 16 + (kr * p[2] + (1 - kr - kb) * p[1] + kb * p[0]) * 219 / 255, &worst_y);
            b += p[0], g += p[1], r += p[2];
        }
        if (!(x & 1) && x < width - 1) continue;
        double n = x & 1 ? 4 : 2, y = (kr * r + (1 - kr - kb) * g + kb * b) / n;
        compare(chroma[x & ~1], 128 + (b / n - y) / (1 - kb) / 2 * 224 / 255, &worst_c);
        compare(chroma[(x & ~1) + 1], 128 + (r / n - y) / (1 - kr) / 2 * 224 / 255, &worst_c);
        r = g = b = 0;
    }
}

static uint32_t number_at(const uint8_t *bits, int *at) {
    int zeros = 0; uint32_t v = 1;
#define BIT (bits[*at >> 3] >> (7 - (*at & 7)) & 1)
    for (; !BIT; ++*at) zeros++;
    for (++*at; zeros--; ++*at) v = v << 1 | BIT;
    return v - 1;
}

/* Every block has to be where a decoder looks for it. */
static int uncompressed(int width, int height) {
    uint32_t row = row_bytes(width);
    uint8_t *slot = malloc(slot_bytes(width, height)), *out = malloc(plain_bytes(width, height)), about[64];
    for (uint32_t i = 0; i < slot_bytes(width, height); i++) slot[i] = 1 + rand() % 255;
    uint32_t bytes = plain_picture(out, slot, width, height, 7), length = plain_description(about, width, height);
    uint32_t inside = (uint32_t)out[0] << 24 | out[1] << 16 | out[2] << 8 | out[3];
    int at = 0, bad = bytes > plain_bytes(width, height) || inside != bytes - 4 || out[4] != 0x65;
    bad |= length > sizeof about || about[8] != 0x67 || about[9] != 66;
    const uint8_t *p = out + 5;
    bad |= number_at(p, &at) != 0 || number_at(p, &at) != 7 || number_at(p, &at) != 0;
    at += 4, bad |= number_at(p, &at) != 1, at += 2, bad |= number_at(p, &at) != 0;
    for (int top = 0; top < height && !bad; top += 16)
        for (int left = 0; left < width && !bad; left += 16) {
            bad |= number_at(p, &at) != 25;
            at = (at + 7) & ~7;
            const uint8_t *block = p + at / 8;
            for (int y = 0; y < 16 && top + y < height; y++)
                for (int x = 0; x < 16 && left + x < width; x++) bad |= block[y * 16 + x] != slot[(top + y) * row + left + x];
            for (int y = 0; y < 8 && top / 2 + y < (height + 1) / 2; y++)
                for (int x = 0; x < 8 && left / 2 + x < (width + 1) / 2; x++)
                    for (int part = 0; part < 2; part++)
                        bad |= block[256 + part * 64 + y * 8 + x] != slot[row * height + (top / 2 + y) * row + left + 2 * x + part];
            at += 384 * 8;
        }
    bad |= p[at / 8] != 0x80 || p + at / 8 + 1 != out + bytes;
    free(slot), free(out);
    if (bad) printf("wrong: %dx%d uncompressed\n", width, height);
    return bad;
}

int main(void) {
    int bad = 0, off = 0;
    for (int i = 0; i < 20000; i++) {
        int width = 2 + i % 38;
        colours(&SD, 0.299, 0.114, width, i & 1), colours(&HD, 0.2126, 0.0722, width, i & 1);
    }
    for (int v = 0; v < 256; v++) {
        uint8_t in[2] = {v, 255 - v}, luma[2], chroma[2];
        full_luma(luma, in, 2), full_chroma(chroma, in, 2);
        for (int k = 0; k < 2; k++) compare(luma[k], 16 + in[k] * 219 / 255.0, &off), compare(chroma[k], 128 + (in[k] - 128) * 224 / 255.0, &off);
    }
    if (worst_y > 1 || worst_c > 2 || off > 1) bad = 1, printf("wrong: colours are off by %d %d %d\n", worst_y, worst_c, off);
    const int sizes[][2] = {{2, 2}, {16, 16}, {17, 33}, {192, 144}, {322, 242}, {321, 243}, {1920, 1080}};
    for (int i = 0; i < 7; i++) bad |= uncompressed(sizes[i][0], sizes[i][1]);
    printf("colours off by at most %d and %d of 255\n", worst_y > off ? worst_y : off, worst_c);
    return bad;
}
