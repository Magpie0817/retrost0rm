// dk_prefs.m : things only Settings has. The names in its list of languages are pictures of black letters, some with white behind them: only the letters
// stay, in a light grey.
#include "dk.h"

static void letters(uint32_t *p, int w, int h) {
    for (int i = 0; i < w * h; i++) {
        uint32_t q = p[i], a = q >> 24, y = ((q >> 16 & 255) * 77 + (q >> 8 & 255) * 150 + (q & 255) * 29) >> 8, ink = a > y + 20 ? (a - y - 20) * 255 / 235 : 0, v = ink * 236 / 255; p[i] = ink << 24 | v << 16 | v << 8 | v;
    }
}
HOOK(void, language, "LanguageCell", "setLanguageNameImage:", "v@:@", UIImageView *v) { [v setImage:dk_redrawn([v image], letters)]; old_language(self, _cmd, v); }
