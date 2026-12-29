// key_look.h : dark keys with light letters. iOS 6 has only half a dark keyboard, that of alerts: white and grey keys on black. This recolours the pictures
// of it, key by key. Plain C on the pixels, tried out on the Mac with pictures from the phone (test_keys.c). Pixels: premultiplied, alpha in the top byte.
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

static inline int key_y(uint32_t x) { return (int)(((x >> 16 & 255) * 77 + (x >> 8 & 255) * 150 + (x & 255) * 29) >> 8); }
static inline int key_clip(float v, int top) { return v < 0 ? 0 : v > top ? top : (int)(v + .5f); }
static inline uint32_t key_mix(uint32_t q, float k, float ink) {          // the pixel k times as light, and that much of a light grey over it
    int a = q >> 24; float in = 238 * a / 255.f * ink; k *= 1 - ink; return (uint32_t)a << 24 | key_clip((q >> 16 & 255) * k + in, a) << 16 | key_clip((q >> 8 & 255) * k + in, a) << 8 | key_clip((q & 255) * k + in * 1.01f, a);
}
// How dark a key of this lightness gets: letters and space are white in the original, the others grey.
static inline float key_ground(int l) { return l >= 170 ? 58 + (l - 190) * .45f : l * .37f; }

// One key. X, Y, W, H = its place with the shadow around it, z = pixels per point. The key itself is 2 points smaller at the sides, 3 above and 4 below.
static void key_one(uint32_t *p, int w, int h, int X, int Y, int W, int H, int z) {
    int l = X + 2 * z, r = X + W - 2 * z, t = Y + 3 * z, b = Y + H - 4 * z; if (l < 0 || t < 0 || r > w || b > h || r - l < 12 * z || b - t < 16 * z) return;
    int kind = key_y(p[(t + b) / 2 * w + l + z]); if (kind < 90 || p[(t + b) / 2 * w + l + z] >> 24 < 200) return;                                   // black already, or no key here
    float most = 0; if (kind >= 170) for (int y = t + 4 * z; y < b - 4 * z; y++) for (int x = l + 2 * z; x < r - 2 * z; x++) { float d = 1 - key_y(p[y * w + x]) / (float)key_y(p[y * w + l + z]); if (d > most) most = d; }
    float more = most > .15f && most < .7f ? .72f / (most * 1.12f - .12f + .001f) : 1; if (more < 1 || most < .22f) more = 1;                 // grey words, as on the space bar, get a lighter grey than halfway
    for (int y = Y < 0 ? 0 : Y; y < Y + H && y < h; y++) {
        int at = y < t + 4 * z ? t + 4 * z : y > b - 5 * z ? b - 5 * z : y, was = key_y(p[at * w + l + z]); if (was < 90) was = kind;      // the ground of this row, at the edge of the key, but not where its corners are round
        float to = key_ground(was), k = to / was;
        for (int x = X < 0 ? 0 : X; x < X + W && x < w; x++) {
            uint32_t *q = p + y * w + x; int v = key_y(*q), in = x >= l + 3 * z / 2 && x < r - 3 * z / 2 && y >= t + 2 * z && y < b - 2 * z; if (!(*q >> 24)) continue;
            int key = x >= l && x < r && y >= t && y < b; float ink = was >= 170 ? !in ? 0 : ((was - v) / (float)was * 1.12f - .12f) * more : !key ? 0 : (v - was - 12) / (242.f - was); if (ink < 0) ink = 0; if (ink > 1) ink = 1;
            *q = key_mix(*q, v > was && was >= 170 ? to / v : k, ink);
        }
    }
}

// What pops up above a finger: one light shape of any form with dark letters in it, and maybe a blue field with a light one.
static void key_popup(uint32_t *p, int w, int h, int z) {
    int f = 2 * z, a = (w + f - 1) / f, b = (h + f - 1) / f, m = a * b; uint8_t *s = calloc(m, 4), *blue = s + m, *u = s + 2 * m, *n = s + 3 * m; if (!s) return;
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        uint32_t q = p[y * w + x]; int c = y / f * a + x / f, v = key_y(q), e = (int)(q & 255) - (int)(q >> 16 & 255); if (q >> 24 > 250 && v > s[c] && e < 40) s[c] = v; if (e >= 60 && n[c] < 255) n[c]++;
    }
    for (int i = 0; i < m; i++) blue[i] = n[i] * 4 >= f * f;
    #define KEY_PASS(in, r, op) for (int y = 0; y < b; y++) for (int x = 0; x < a; x++) { uint8_t v = in[y * a + x]; for (int j = -r; j <= r; j++) { int e = x + j; uint8_t q = e < 0 || e >= a ? 0 : in[y * a + e]; if (q op v) v = q; } u[y * a + x] = v; } \
        for (int y = 0; y < b; y++) for (int x = 0; x < a; x++) { uint8_t v = u[y * a + x]; for (int j = -r; j <= r; j++) { int e = y + j; uint8_t q = e < 0 || e >= b ? 0 : u[e * a + x]; if (q op v) v = q; } n[y * a + x] = v; }
    KEY_PASS(s, 4, >) for (int i = 0; i < m; i++) s[i] = n[i]; KEY_PASS(s, 4, <) for (int i = 0; i < m; i++) s[i] = n[i];          // dark letters in it are filled up
    KEY_PASS(blue, 3, >) for (int i = 0; i < m; i++) blue[i] = n[i]; KEY_PASS(blue, 3, <) for (int i = 0; i < m; i++) blue[i] = n[i];
    #undef KEY_PASS
    #define Y(x, y) l[(y) * w + (x)]
    #define DARK(x, y) (Y(x, y) > 1 && Y(x, y) < 150 && p[(y) * w + (x)] >> 24 >= 250)
    uint8_t *l = malloc(w * h); if (!l) { free(s); return; } for (int i = 0; i < w * h; i++) { int e = (int)(p[i] & 255) - (int)(p[i] >> 16 & 255); l[i] = e >= 60 ? 1 : key_y(p[i]) < 2 ? 2 : key_y(p[i]); }      // 1 = blue
    uint8_t *thin = calloc(w * h, 1); if (!thin) { free(l); free(s); return; }                                                              // wide thin dark lines are no letters: the shadows below small keys
    for (int y = 1; y < h - 1; y++) for (int x = 0, e; x < w; x = e + 1) {
        for (e = x; e < w && DARK(e, y); e++) {} if (e - x < 17 * z) continue; int c = (x + e) / 2, d = 0; while (y + d + 1 < h && d < 4 * z && DARK(c, y + d + 1)) d++; for (int u = 0; y - u > 0 && u < 4 * z && DARK(c, y - u - 1); u++) d++;
        if (d < 5 * z / 2) memset(thin + y * w + x, 1, e - x);
    }
    for (int y = 0; y < h; y++) for (int x = 0; x < w; x++) {
        uint32_t *q = p + y * w + x; int c = y / f * a + x / f, al = *q >> 24, v = Y(x, y), was = s[c]; if (!al || v == 1) continue;
        if (blue[c]) { int o = x, e = x; while (o > 0 && Y(o, y) != 1) o--; while (e < w - 1 && Y(e, y) != 1) e++; if (Y(o, y) == 1 && Y(e, y) == 1 && e - o < 22 * z) continue; }      // the letter on the blue field
        if (al < 250) { if (v * 255 > al * 90) *q = key_mix(*q, key_ground(v * 255 / al) * al / 255 / v, 0); continue; }
        if (was < 140 || v >= was) { if (v >= 90) *q = key_mix(*q, key_ground(was >= 170 ? was : v < 170 ? 170 : v) / v, 0); continue; }
        int rim = 0; for (int j = -3 * z; j <= 3 * z && !rim; j++) if (y + j >= 0 && y + j < h) for (int i = -4 * z; i <= 4 * z; i += z) if (x + i >= 0 && x + i < w && thin[(y + j) * w + x + i]) rim = 1; if (rim) { if (v < was * 9 / 10) *q = key_mix(*q, .3f, 0); else *q = key_mix(*q, key_ground(was) / v, 0); continue; }
        float ink = (was - v) / (float)was * 1.12f - .12f; *q = key_mix(*q, key_ground(was < 170 ? 170 : was) / was, ink < 0 ? 0 : ink > 1 ? 1 : ink);
    }
    #undef Y
    #undef DARK
    free(thin); free(l);
    free(s);
}
