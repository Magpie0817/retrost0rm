/* Turns the pictures apps hand over into 420v, and stores a 420v picture as H.264 without compressing it. */
#include <string.h>
#include "protocol.h"

/* Shares of red, green and blue in 256ths: brightness, then the two colour differences. */
typedef struct { int16_t y[3], cb[3], cr[3]; } Matrix;
static const Matrix SD = {{66, 129, 25}, {-38, -74, 112}, {112, -94, -18}};
static const Matrix HD = {{47, 157, 16}, {-26, -86, 112}, {112, -102, -10}};

static void bgra_luma(uint8_t *restrict out, const uint8_t *restrict in, int width, const Matrix *m) {
    const uint16_t r = m->y[0], g = m->y[1], b = m->y[2];
    for (int x = 0; x < width; x++)
        out[x] = 16 + ((uint16_t)(r * in[4 * x + 2] + g * in[4 * x + 1] + b * in[4 * x] + 128) >> 8);
}

/* Two rows give one row of colour. sums: room for three rows of width + 1 numbers. */
static void bgra_chroma(uint8_t *restrict out, const uint8_t *restrict in, const uint8_t *restrict below, int width,
                        const Matrix *m, uint16_t *restrict sums) {
    uint16_t *restrict sr = sums, *restrict sg = sums + width + 1, *restrict sb = sg + width + 1;
    const int16_t br = m->cb[0], bg = m->cb[1], bb = m->cb[2], rr = m->cr[0], rg = m->cr[1], rb = m->cr[2];
    for (int x = 0; x < width; x++) {
        sr[x] = in[4 * x + 2] + below[4 * x + 2];
        sg[x] = in[4 * x + 1] + below[4 * x + 1];
        sb[x] = in[4 * x] + below[4 * x];
    }
    sr[width] = sr[width - 1], sg[width] = sg[width - 1], sb[width] = sb[width - 1];   /* odd width */
    for (int x = 0; x < (width + 1) / 2; x++) {
        int16_t r = (sr[2 * x] + sr[2 * x + 1] + 2) >> 2, g = (sg[2 * x] + sg[2 * x + 1] + 2) >> 2,
                b = (sb[2 * x] + sb[2 * x + 1] + 2) >> 2;
        out[2 * x] = 128 + ((int16_t)(br * r + bg * g + bb * b + 128) >> 8);
        out[2 * x + 1] = 128 + ((int16_t)(rr * r + rg * g + rb * b + 128) >> 8);
    }
}

/* 420f uses all 256 values, 420v only 16 to 235 and 240. */
static void full_luma(uint8_t *restrict out, const uint8_t *restrict in, int width) {
    for (int x = 0; x < width; x++)
        out[x] = 16 + ((uint16_t)(in[x] * 220 + 128) >> 8);
}
static void full_chroma(uint8_t *restrict out, const uint8_t *restrict in, int width) {
    for (int x = 0; x < width; x++)
        out[x] = 128 + ((int16_t)((in[x] - 128) * 225 + 128) >> 8);
}

typedef struct { uint8_t *at; uint32_t held; int bits; } Bits;
static void put(Bits *b, uint32_t value, int bits) {
    b->held = b->held << bits | value;
    for (b->bits += bits; b->bits >= 8; b->bits -= 8) *b->at++ = b->held >> (b->bits - 8);
}
static void put_number(Bits *b, uint32_t value) {               /* Exp-Golomb */
    int length = 32 - __builtin_clz(++value);
    put(b, 0, length - 1);
    put(b, value, length);
}
static void put_end(Bits *b) { put(b, 1, 1); if (b->bits) put(b, 0, 8 - b->bits); }

/* avcC of the uncompressed pictures: constrained baseline, only key pictures. */
static uint32_t plain_description(uint8_t *out, int width, int height) {
    int across = (width + 15) / 16, down = (height + 15) / 16, right = across * 16 - width, bottom = down * 16 - height;
    uint8_t *p = out;
    Bits b = {out + 8, 0, 0};
    memcpy(p, (uint8_t[]){1, 66, 0xc0, 51, 0xff, 0xe1, 0, 0}, 8);
    put(&b, 0x67, 8), put(&b, 66, 8), put(&b, 0xc0, 8), put(&b, 51, 8);
    put_number(&b, 0), put_number(&b, 0), put_number(&b, 2), put_number(&b, 0), put(&b, 0, 1);
    put_number(&b, across - 1), put_number(&b, down - 1), put(&b, 2, 2);
    if (right / 2 || bottom / 2)
        put(&b, 1, 1), put_number(&b, 0), put_number(&b, right / 2), put_number(&b, 0), put_number(&b, bottom / 2);
    else
        put(&b, 0, 1);
    put(&b, 0, 1), put_end(&b);
    p[7] = b.at - (p + 8);
    p = b.at;
    memcpy(p, (uint8_t[]){1, 0, 4, 0x68, 0xce, 0x38, 0x80}, 7);   /* PPS: everything at its simplest */
    return p + 7 - out;
}

static uint32_t plain_bytes(int width, int height) { return 32 + (width + 15) / 16 * ((height + 15) / 16) * 390; }

/* One picture with its length in front. Zeros would look like a start code, so they become ones. */
static uint32_t plain_picture(uint8_t *out, const uint8_t *slot, int width, int height, uint32_t number) {
    uint32_t row = row_bytes(width);
    const uint8_t *colour = slot + row * height;
    Bits b = {out + 4, 0, 0};
    put(&b, 0x65, 8), put_number(&b, 0), put_number(&b, 7), put_number(&b, 0), put(&b, 0, 4), put_number(&b, number & 1);
    put(&b, 0, 2), put_number(&b, 0);
    for (int top = 0; top < height; top += 16)
        for (int left = 0; left < width; left += 16) {
            put_number(&b, 25);
            if (b.bits) put(&b, 0, 8 - b.bits);
            for (int y = top; y < top + 16; y++)
                for (int x = left; x < left + 16; x++) {
                    uint8_t v = slot[(y < height ? y : height - 1) * row + (x < width ? x : width - 1)];
                    *b.at++ = v ? v : 1;
                }
            for (int part = 0; part < 2; part++)
                for (int y = top / 2; y < top / 2 + 8; y++)
                    for (int x = left / 2; x < left / 2 + 8; x++) {
                        int high = (height + 1) / 2, wide = (width + 1) / 2;
                        uint8_t v = colour[(y < high ? y : high - 1) * row + 2 * (x < wide ? x : wide - 1) + part];
                        *b.at++ = v ? v : 1;
                    }
        }
    put_end(&b);
    uint32_t size = b.at - out - 4;
    out[0] = size >> 24, out[1] = size >> 16, out[2] = size >> 8, out[3] = size;
    return size + 4;
}
