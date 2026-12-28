// dk_music.m : Music and Videos. Their silver bars get the gloss of Apple's black ones; what lies on them follows.
#include "dk.h"

static void gloss(uint32_t *p, int w, int h) {
    for (int y = 0; y < h; y++) {
        float t = (y + .5f) / h; int v = y < 2 ? 104 : y > h - 3 ? 42 : t < .5f ? 80 - t * 72 : 13;
        for (int x = 0; x < w; x++) if (p[y * w + x] >> 24 == 255) p[y * w + x] = 255u << 24 | v << 16 | v << 8 | v;
    }
}
static UIImage *bar(UIImage *i) { return dk_redrawn(i, gloss); }
ART_OF_BY("iPodUI", "nav-bar-bg-silver", bar) ART_OF_BY("iPodUI", "nav-bar-bg-silver-prompt", bar) ART_OF_BY("iPodUI", "tab-bar-bg-silver", bar) ART_OF_BY("iPodUI", "search-bg", bar)
ART_OF("iPodUI", "table-section-header", .3f, 1.7f) ART_OF("iPodUI", "search-field-bg", .15f, 1.5f) ART_OF("iPodUI", "radio-bg-568h", .15f, 2)
ART_OF("iPodUI", "silver-button", .34f, 1.7f) ART_OF("iPodUI", "genius_refresh_button_normal", .34f, 1.7f) ART_OF("iPodUI", "genius_refresh_button_pressed", .26f, 1.7f) ART_OF("MediaPlayer", "silver-button", .34f, 1.7f)

// The symbols of the tab bar are black, with a white edge below.
TONES(symbol, {0, 150,153,160}, {120, 120,123,130}, {255, 0,0,0})
#define TAB(n) ART_OF_BY("iPodUI", "Bar" n, symbol)
TAB("Albums") TAB("Artists") TAB("AudioBooks") TAB("Compilations") TAB("Composers") TAB("Genius") TAB("Genres") TAB("ITunesU") TAB("More") TAB("Playlists") TAB("Podcasts") TAB("Shared") TAB("Songs") TAB("Videos")
