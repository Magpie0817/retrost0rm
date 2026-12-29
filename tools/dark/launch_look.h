// launch_look.h : makes an app's launch picture look like the first page of the dark app. Plain C on the pixels, so that it can be tried out on the Mac
// with every picture there is (test_launch.c). Pixels: premultiplied, alpha in the top byte. The numbers are those of the dark mode modules.
#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

enum { LAUNCH_ANY, LAUNCH_REMINDERS, LAUNCH_PHONE, LAUNCH_CLOCK, LAUNCH_MUSIC, LAUNCH_PHOTOS, LAUNCH_NOTES };
static int launch_kind(const char *id) {
    return !strcmp(id, "com.apple.reminders") ? LAUNCH_REMINDERS : !strcmp(id, "com.apple.mobilephone") ? LAUNCH_PHONE : !strcmp(id, "com.apple.mobiletimer") ? LAUNCH_CLOCK : !strcmp(id, "com.apple.mobileipod") ? LAUNCH_MUSIC : !strcmp(id, "com.apple.mobileslideshow") ? LAUNCH_PHOTOS : !strcmp(id, "com.apple.mobilenotes") ? LAUNCH_NOTES : LAUNCH_ANY;
}

static inline int launch_y(uint32_t x) { return (int)(((x >> 16 & 255) * 77 + (x >> 8 & 255) * 150 + (x & 255) * 29) >> 8); }
static inline uint32_t launch_px(float r, float g, float b) { return 255u << 24 | (uint32_t)(r > 255 ? 255 : r) << 16 | (uint32_t)(g > 255 ? 255 : g) << 8 | (uint32_t)(b > 255 ? 255 : b); }
static float launch_curve(const float (*t)[2], int n, float x) {
    int i = 0; while (i < n - 2 && x >= t[i + 1][0]) i++;
    float m = (x - t[i][0]) / (t[i + 1][0] - t[i][0]); return t[i][1] + (t[i + 1][1] - t[i][1]) * (m < 0 ? 0 : m > 1 ? 1 : m);
}

// The row of a bar: the pixel most of it has.
static uint32_t launch_row(const uint32_t *p, int w) {
    uint32_t v[32]; int y[32], n = 32; for (int i = 0; i < n; i++) { uint32_t q = p[(2 * i + 1) * w / 64]; int l = launch_y(q), k = i; while (k && y[k - 1] > l) { y[k] = y[k - 1]; v[k] = v[k - 1]; k--; } y[k] = l; v[k] = q; }
    return v[16];
}
static int launch_blue(uint32_t q) { int r = q >> 16 & 255, g = q >> 8 & 255, b = q & 255, y = launch_y(q); return b >= g && g >= r && b - r >= 20 && b - r < 100 && y > 60 && y < 225; }

// Apple's blue bar becomes Apple's black one, row by row, at any height; what lies on it keeps its distance to it. The colour of a row is that at its left
// edge. Long light stretches are text fields: they get dark. s = its first row, n = how many rows, z = pixels per point.
static void launch_bar(uint32_t *p, int w, int s, int n, int z, int low) {
    static const float top[][2] = {{0, 138}, {1, 116}, {2, 94}, {12, 79}, {24, 58}, {34, 42}, {43, 31}, {44, 15}, {50, 13}, {84, 13}, {85, 17}, {86, 29}, {87, 42}}, tool[][2] = {{0, 138}, {1, 116}, {2, 94}, {12, 79}, {24, 58}, {34, 42}, {43, 31}, {44, 15}, {86, 0}};
    for (int y = 0; y < n; y++) {
        uint32_t *l = p + (s + y) * w; float at = y < 3 * z / 2 ? y * 2.f / z : n - y <= 3 * z / 2 ? 88 - (n - y) * 2.f / z : y * 88.f / n, to = low ? at < 2 ? 0 : launch_curve(tool, 9, at - 2) : launch_curve(top, 13, at); int was = launch_y(l[1]);
        for (int x = 0; x < w;) {
            int e = x, d = launch_y(l[x]) - was; while (e < w && launch_y(l[e]) - was > 25) e++;
            if (e - x > 40 * z && y > 4 * z && n - y > 4 * z) { for (; x < e; x++) { float v = launch_y(l[x]); v = .2f * v * v / 255; l[x] = launch_px(v * .96f, v * .99f, v * 1.1f); } continue; }
            float v = d >= -2 && d <= 2 ? to : d > 0 ? to + (255 - to) * d / (255.f - was) : to * (was + d) / was; l[x++] = launch_px(v, v, v);
        }
    }
}
static void launch_gloss(uint32_t *p, int w, int s, int n) {      // the silver bars of Music: see dk_music.m
    for (int y = 0; y < n; y++) { float t = (y + .5f) / n, v = y < 2 ? 104 : y > n - 3 ? 42 : t < .5f ? 80 - t * 72 : 13; for (int x = 0; x < w; x++) p[(s + y) * w + x] = launch_px(v, v, v); }
}

// What a light colour becomes: pages as in dk_core.m (back) and dk_tables.m (page), paper as in dk_notes.m, the card of dk_reminders.m, the keys of dk_phone.m.
struct launch_tone { short y, r, g, b; };
static uint32_t launch_tones(const struct launch_tone *t, int n, int y) {
    int i = 0; while (i < n - 2 && y >= t[i + 1].y) i++;
    float m = (y - t[i].y) / (float)(t[i + 1].y - t[i].y); m = m < 0 ? 0 : m > 1 ? 1 : m; return launch_px(t[i].r + (t[i + 1].r - t[i].r) * m, t[i].g + (t[i + 1].g - t[i].g) * m, t[i].b + (t[i + 1].b - t[i].b) * m);
}
static const struct launch_tone launch_paper[] = {{0, 0,0,0}, {90, 18,16,10}, {150, 35,29,19}, {205, 41,34,22}, {235, 49,41,27}, {255, 57,48,33}}, launch_card[] = {{0, 0,0,0}, {200, 30,31,34}, {238, 43,44,48}, {255, 60,62,67}},
    launch_ground[] = {{0, 0,0,0}, {60, 15,16,19}, {88, 27,28,32}, {112, 38,40,45}, {255, 90,94,102}}, launch_keys[] = {{0, 0,0,0}, {107, 7,7,8}, {177, 14,15,17}, {224, 43,45,50}, {243, 55,56,63}, {255, 77,79,88}};

static void launch_look(uint32_t *p, int w, int h, int kind) {
    int n = w * h, z = (w < h ? w : h) >= 640 ? 2 : 1, from = 0, to = h; if (w < 64 || h < 64) return;
    // Status bar, bars above and below.
    if (h == 568 * z || (h == 480 * z && w == 320 * z)) {                       // the picture has the strip of the status bar, too: black above a black bar
        uint32_t q = launch_row(p + 10 * z * w, w); if (launch_blue(q) || launch_y(q) > 128) { for (int i = 0; i < 20 * z * w; i++) p[i] = 255u << 24; } from = 20 * z;
    }
    int first = from, run = 0; while (first + run < h && run < 80 * z && (launch_blue(p[(first + run) * w + 1]) || run < 2)) run++;
    if (run >= 42 * z && run < 80 * z && launch_y(p[(first + 4 * z) * w + 1]) - launch_y(p[(first + run - 4 * z) * w + 1]) > 40) { launch_bar(p, w, first, run, z, 0); from = first + run; }
    else if (kind == LAUNCH_MUSIC && launch_y(launch_row(p + (first + 10) * w, w)) > 150) { launch_gloss(p, w, first, 44 * z); from = first + 44 * z; }
    else if (kind == LAUNCH_PHOTOS && first) { for (int i = first * w; i < (first + 44 * z) * w; i++) { int l = launch_y(p[i]) - 102; p[i] = launch_px(l < 0 ? 0 : l, l < 0 ? 0 : l, l < 0 ? 0 : l); } from = first + 44 * z; }      // black glass over white
    int last = h - 44 * z; for (run = 0; run < 44 * z && (launch_blue(p[(last + run) * w + 1]) || run < 3 * z); run++) {}
    if (run == 44 * z && launch_y(p[(last + 4 * z) * w + 1]) - launch_y(p[(h - 2) * w + 1]) > 40) { launch_bar(p, w, last, 44 * z, z, 1); to = last; } else if (kind == LAUNCH_MUSIC && launch_y(launch_row(p + (h - 20 * z) * w, w)) > 150) { launch_gloss(p, w, h - 49 * z, 49 * z); to = h - 49 * z; }

    // How light is it around a pixel? The lightest of each field of 4 x 4 points; then small dark things in light surroundings (letters) are filled up, a dark area isn't.
    int f = 2 * z, a = (w + f - 1) / f, b = (h + f - 1) / f, m = a * b; uint8_t *mem = calloc(m, 3), *s = mem, *t = mem + m, *u = mem + 2 * m; if (!mem) return;
    int green = 0; for (int y = from; y < to; y++) for (int x = 0; x < w; x++) { uint32_t q = p[y * w + x]; uint8_t l = launch_y(q), *c = s + y / f * a + x / f; if (l > *c) *c = l; green += (int)(q >> 8 & 255) - (int)(q & 255) > 60 && (int)(q >> 8 & 255) - (int)(q >> 16 & 255) > 60; }
    #define LAUNCH_PASS(in, out, r, op, off) for (int y = 0; y < b; y++) for (int x = 0; x < a; x++) { uint8_t v = in[y * a + x]; for (int j = -r; j <= r; j++) { int e = x + j; uint8_t q = e < 0 || e >= a ? off : in[y * a + e]; if (q op v) v = q; } u[y * a + x] = v; } \
        for (int y = 0; y < b; y++) for (int x = 0; x < a; x++) { uint8_t v = u[y * a + x]; for (int j = -r; j <= r; j++) { int e = y + j; uint8_t q = e < 0 || e >= b ? off : u[e * a + x]; if (q op v) v = q; } out[y * a + x] = v; }
    LAUNCH_PASS(s, t, 3, >, 0) LAUNCH_PASS(t, s, 3, <, 0) LAUNCH_PASS(s, t, 1, <, 255)
    #undef LAUNCH_PASS
    int dial = kind == LAUNCH_PHONE && green > n / 60; uint32_t mid = launch_row(p + (from + (to - from) / 3) * w, w); int mr = mid >> 16 & 255, mb = mid & 255, my = launch_y(mid), striped = mb - mr >= 8 && mb - mr <= 26 && my > 185 && my < 236;      // the striped page behind boxes
    float page[256][3]; for (int y = 0; y < 256; y++) { float v = y / 255.f, o = striped ? .28f * v * v * v * v : .123f * v * sqrtf(v), k = y ? o / v : 0; page[y][0] = k * .96f; page[y][1] = k * .99f; page[y][2] = k * 1.1f; }
    uint32_t same = 0, so = 0; int around = -1;                                    // most pixels are like the one before
    for (int y = from; y < to; y++) for (int x = 0; x < w; x++) {
        uint32_t *o = p + y * w + x, q = *o; if (q == same && around == t[y / f * a + x / f]) { *o = so; continue; } same = so = q; around = t[y / f * a + x / f];
        int r = q >> 16 & 255, g = q >> 8 & 255, c = q & 255, l = launch_y(q), top = r > g ? r > c ? r : c : g > c ? g : c, least = r < g ? r < c ? r : c : g < c ? g : c, sp = top - least, round = around;
        if (kind == LAUNCH_NOTES) { if (y >= from + 44 * z) *o = so = launch_tones(launch_paper, 6, l); continue; }                                  // below its brown bar everything is paper
        if (kind == LAUNCH_CLOCK && c >= g && g >= r && sp > 12 && l < 170) { *o = so = launch_tones(launch_ground, 5, l); continue; }
        if (dial && c > g && c - r > 30) { float k = .34f * powf(l / 255.f, .4f); *o = so = launch_px(r * k, g * k, c * k); continue; }                 // the display above the keys
        int pale = sp * 4 <= top, yellow = !pale && r >= g && g > c && (r - g) * 8 <= r && l > 128; if (!pale && !yellow) continue;                 // colours stay
        uint32_t light; int in = round >= 150, ground = in && l < round - round / 12 ? round : l; if (!in && l < 128) continue;                                 // dark by design
        if (yellow) light = launch_tones(launch_paper, 6, l);
        else if (kind == LAUNCH_REMINDERS) light = launch_tones(launch_card, 4, ground);
        else if (dial) light = launch_tones(launch_keys, 6, ground);
        else { float k = l ? ground / (float)l : 1, *v = page[ground]; light = launch_px(r * k * v[0], g * k * v[1], c * k * v[2]); }
        float ink = in && !yellow ? ((ground - l) / (float)ground - .1f) / .8f : 0;
        if (ink > 0) { if (ink > 1) ink = 1; float i = 225 * ink; ink = 1 - ink; light = launch_px((light >> 16 & 255) * ink + i, (light >> 8 & 255) * ink + i, (light & 255) * ink + i * 1.02f); }
        *o = so = light;
    }
    free(mem);
}
