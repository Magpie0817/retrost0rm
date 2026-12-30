/* Turns the camera's pictures (brightness, and colour at half the size) into BGRA, in the size iOS 6 wants. */
#pragma once
#include <arm_neon.h>
#include <math.h>
#include <stdbool.h>
#include <stdint.h>
#include <string.h>

enum { DRAW_MAX = 4096, DRAW_PARTS = 34 };

/* What each part counts, in 8192ths. */
typedef struct { int16_t y, r_cr, g_cb, g_cr, b_cb; uint8_t black; } Colours;
static const Colours FULL_601 = {8192, 11485, -2819, -5850, 14516, 0};
static const Colours VIDEO_601 = {9539, 13075, -3209, -6660, 16525, 16};
static const Colours VIDEO_709 = {9539, 14686, -1747, -4366, 17305, 16};

typedef struct {
    const uint8_t *y, *colour;
    size_t y_row, colour_row;
    unsigned width, height;            /* even */
} Frame;

/* 16 pixels; two of them share a colour. The sums have four bits behind the point. */
static inline void draw_16(const uint8_t *y, const uint8_t *colour, uint8_t *out, const Colours *c) {
    uint8x16_t luma = vqsubq_u8(vld1q_u8(y), vdupq_n_u8(c->black));
    uint8x8x2_t pair = vld2_u8(colour);
    int16x8_t cb = vshlq_n_s16(vreinterpretq_s16_u16(vsubl_u8(pair.val[0], vdup_n_u8(128))), 6),
              cr = vshlq_n_s16(vreinterpretq_s16_u16(vsubl_u8(pair.val[1], vdup_n_u8(128))), 6);
    int16x8_t left = vqrdmulhq_n_s16(vreinterpretq_s16_u16(vshll_n_u8(vget_low_u8(luma), 6)), c->y),
              right = vqrdmulhq_n_s16(vreinterpretq_s16_u16(vshll_n_u8(vget_high_u8(luma), 6)), c->y);
    int16x8_t part[3] = {vqrdmulhq_n_s16(cb, c->b_cb), vaddq_s16(vqrdmulhq_n_s16(cb, c->g_cb), vqrdmulhq_n_s16(cr, c->g_cr)),
                         vqrdmulhq_n_s16(cr, c->r_cr)};
    uint8x16x4_t pixels;
    for (int i = 0; i < 3; i++)
        pixels.val[i] = vcombine_u8(vqrshrun_n_s16(vaddq_s16(left, vzip1q_s16(part[i], part[i])), 4),
                                    vqrshrun_n_s16(vaddq_s16(right, vzip2q_s16(part[i], part[i])), 4));
    pixels.val[3] = vdupq_n_u8(255);
    vst4q_u8(out, pixels);
}
static void draw_row(const uint8_t *y, const uint8_t *colour, uint8_t *out, unsigned width, const Colours *c) {
    unsigned x = 0;
    for (; x + 16 <= width; x += 16) draw_16(y + x, colour + x, out + 4 * x, c);
    if (x < width) {
        uint8_t some_y[16] = {0}, some_colour[16] = {0}, some[64];
        memcpy(some_y, y + x, width - x), memcpy(some_colour, colour + x, (width - x + 1) & ~1u);
        draw_16(some_y, some_colour, some, c);
        memcpy(out + 4 * x, some, 4 * (width - x));
    }
}

/* Which samples make one of the new ones, and how much of it (256 = all). */
typedef struct { uint16_t first, count, part[DRAW_PARTS]; } Mix;
static void mix(Mix *list, unsigned count, double from, double span, unsigned limit) {
    double step = span / count;
    for (unsigned i = 0; i < count; i++) {
        double a = from + step * i, b = a + step, share[DRAW_PARTS] = {0}, all = 0, seen = 0;
        Mix *m = &list[i];
        if (step < 1) a = (a + b) / 2 - .5, b = a + 1;             /* larger than the camera's: between two samples */
        int first = floor(a), last = ceil(b) - 1, given = 0;
        if (last - first >= DRAW_PARTS) last = first + DRAW_PARTS - 1;
        int low = first < 0 ? 0 : first, high = last >= (int)limit ? (int)limit - 1 : last;
        if (low > high) low = high;
        for (int k = first; k <= last; k++) {
            double part = fmin(b, k + 1) - fmax(a, k);
            share[(k < low ? low : k > high ? high : k) - low] += part, all += part;
        }
        m->first = low, m->count = high - low + 1;
        for (int k = 0; k < m->count; k++) {
            int now = lround((seen += share[k]) / all * 256);
            m->part[k] = now - given, given = now;
        }
    }
}
static void add_rows(uint16_t *sums, const uint8_t *in, size_t row, const Mix *m, unsigned from, unsigned to) {
    from &= ~15u;
    for (unsigned k = 0; k < m->count; k++) {
        const uint8_t *line = in + row * (m->first + k);
        uint16_t part = m->part[k];
        unsigned x = from;
        for (; x + 16 <= to; x += 16) {
            uint8x16_t v = vld1q_u8(line + x);
            uint16x8_t a = vmulq_n_u16(vmovl_u8(vget_low_u8(v)), part), b = vmulq_n_u16(vmovl_high_u8(v), part);
            if (k) a = vaddq_u16(a, vld1q_u16(sums + x)), b = vaddq_u16(b, vld1q_u16(sums + x + 8));
            vst1q_u16(sums + x, a), vst1q_u16(sums + x + 8, b);
        }
        for (; x < to; x++) sums[x] = (k ? sums[x] : 0) + line[x] * part;
    }
}
static void squeeze(uint8_t *out, const uint16_t *sums, const Mix *m, unsigned count, unsigned channels) {
    for (unsigned i = 0; i < count; i++)
        for (unsigned c = 0; c < channels; c++) {
            const uint16_t *in = sums + channels * m[i].first + c;
            uint32_t sum = 32768;
            for (unsigned k = 0; k < m[i].count; k++) sum += in[channels * k] * m[i].part[k];
            *out++ = sum >> 16;
        }
}

/* The middle of the frame in the wanted shape, width and height even. The parts of the frame that stay, in thousandths, go to kept. */
static void draw_kept(const Frame *f, unsigned width, unsigned height, double kept[2]) {
    double shape = (double)width / height, own = (double)f->width / f->height;
    kept[0] = own > shape ? shape / own : 1;
    kept[1] = own > shape ? 1 : own / shape;
}
static void draw(const Frame *f, const Colours *c, uint8_t *out, unsigned width, unsigned height) {
    static Mix across[DRAW_MAX], down[DRAW_MAX], colour_across[DRAW_MAX / 2], colour_down[DRAW_MAX / 2];
    static uint16_t sums[DRAW_MAX + 16];
    static uint8_t luma[DRAW_MAX + 16], colour[DRAW_MAX + 16];
    double kept[2];
    if (f->width == width && f->height == height) {
        for (unsigned y = 0; y < height; y++)
            draw_row(f->y + f->y_row * y, f->colour + f->colour_row * (y / 2), out + 4 * width * y, width, c);
        return;
    }
    draw_kept(f, width, height, kept);
    double wide = f->width * kept[0], high = f->height * kept[1], x = (f->width - wide) / 2, y = (f->height - high) / 2;
    mix(across, width, x, wide, f->width), mix(down, height, y, high, f->height);
    mix(colour_across, width / 2, x / 2, wide / 2, f->width / 2), mix(colour_down, height / 2, y / 2, high / 2, f->height / 2);
    unsigned from = across[0].first, to = across[width - 1].first + across[width - 1].count;
    unsigned colour_from = 2 * colour_across[0].first, colour_to = 2 * (colour_across[width / 2 - 1].first + colour_across[width / 2 - 1].count);
    for (unsigned row = 0; row < height; row++) {
        if (!(row & 1)) {
            add_rows(sums, f->colour, f->colour_row, &colour_down[row / 2], colour_from, colour_to);
            squeeze(colour, sums, colour_across, width / 2, 2);
        }
        add_rows(sums, f->y, f->y_row, &down[row], from, to);
        squeeze(luma, sums, across, width, 1);
        draw_row(luma, colour, out + 4 * width * row, width, c);
    }
}
/* How bright the frame is on average. */
static unsigned brightness(const Frame *f) {
    unsigned sum = 0;
    for (unsigned i = 0; i < 24 * 32; i++) sum += f->y[f->y_row * ((2 * (i / 32) + 1) * f->height / 48) + (2 * (i % 32) + 1) * f->width / 64];
    return sum / (24 * 32);
}
