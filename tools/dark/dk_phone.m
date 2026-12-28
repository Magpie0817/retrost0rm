// dk_phone.m : Phone and Contacts. The keypad is one picture with dark digits on light keys: the keys get dark with their edges, the digits light,
// and the light edge below them a shadow.
#include "dk.h"

static int lum(uint32_t x) { return (int)(((x >> 16 & 255) * 77 + (x >> 8 & 255) * 150 + (x & 255) * 29) >> 8); }
static uint32_t grey(float v) { uint32_t b = v * 1.1f + .5f; return 255u << 24 | (uint32_t)(v * .96f + .5f) << 16 | (uint32_t)(v * .99f + .5f) << 8 | (b > 255 ? 255 : b); }
static float key(int y) {                              // gaps 107-177, the key itself 200-243, its light edge 255
    static const float t[][2] = {{0, 0}, {107, 7}, {177, 15}, {224, 45}, {243, 57}, {255, 80}}; int i = 0; while (i < 4 && y >= t[i + 1][0]) i++;
    return t[i][1] + (t[i + 1][1] - t[i][1]) * (y - t[i][0]) / (t[i + 1][0] - t[i][0]);
}
static void keys(uint32_t *p, int w, int h) {
    int across = (w + 107) / 213, down = (h + 77) / 154; if (across < 1) across = 1; if (down < 1) down = 1; int first[w], here = 0;   // first: a row above the digit, for keys that get lighter to one side
    uint32_t mid = p[h / 2 * w + w / 2]; BOOL green = (int)(mid >> 8 & 255) - (int)(mid & 255) > 60;      // the call button: no digits, only what is around the green
    for (int y = 0; y < h; y++) {
        int row = y * down / h, top = row * h / down, low = (row + 1) * h / down; BOOL edge = y - top < 8 || low - y <= 8;
        if (y == top) for (int x = 0; x < w; x++) first[x] = lum(p[(top + 12 < h ? top + 12 : top) * w + x]) ?: 1;
        for (int x = 0; x < w; x++) {
            uint32_t q = p[y * w + x]; int k = x * across / w, left = k * w / across, right = (k + 1) * w / across, l = lum(q), r = q >> 16 & 255, g = q >> 8 & 255, b = q & 255; BOOL rim = green || edge || x - left < 10 || right - x <= 10;
            if (q >> 24 < 255) continue;
            if (abs(g - r) > 24 || abs(g - b) > 24) { if (green && g < 128 && g - r < 60) p[y * w + x] = 255u << 24 | (r / 3) << 16 | (g / 3) << 8 | b / 3; continue; }        // the green stays, its rim gets dark
            if (rim) { p[y * w + x] = l > 253 && edge && y > top + 2 ? grey(70) : grey(key(l)); continue; }
            if (x - left == 10) here = l; int ground = here * first[x] / first[left + 10]; float base = key(ground);
            if (l < ground - 2) { float t = (ground - l) / (ground - 50.f); p[y * w + x] = grey(base + (t > 1 ? 1 : t) * (236 - base)); }
            else p[y * w + x] = grey(l > ground + 2 ? base * (1 - .7f * (l - ground) / (255.f - ground)) : key(l));
        }
    }
}
static UIImage *keypad(UIImage *i) { return dk_redrawn(i, keys); }
ART_OF_BY("MobilePhone", "dialerView-normal", keypad) ART_OF_BY("MobilePhone", "dialerView-pressed", keypad) ART_OF_BY("MobilePhone", "addContactButton-normal", keypad) ART_OF_BY("MobilePhone", "addContactButton-pressed", keypad)
ART_OF_BY("MobilePhone", "deleteButton-normal", keypad) ART_OF_BY("MobilePhone", "deleteButton-pressed", keypad) ART_OF_BY("MobilePhone", "callButton-normal", keypad) ART_OF_BY("MobilePhone", "callButton-pressed", keypad)
ART_OF("MobilePhone", "lcdView-normal", .34f, 1.4f) ART_OF("MobilePhone", "lcdView-pressed", .5f, 1.2f) ART_OF("MobilePhone", "lcdView-incall-normal", .34f, 1.4f) ART_OF("MobilePhone", "lcdView-incall-pressed", .5f, 1.2f)

TONES(star, {0, 104,146,232}, {255, 190,212,250})
ART_OF_BY("AddressBookUI", "ABFavoriteBadge", star)
