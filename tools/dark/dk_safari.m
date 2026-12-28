// dk_safari.m : Safari. Its own black look for private browsing is the dark look for all pages. So that one can still tell which is which, the address
// field gets dark, too, but stays white while private browsing is on, as it always was. Pages stay as their makers want them.
#include "dk.h"

@interface NSObject (Safari) - (void)setUsesPrivateBrowsingStyle:(BOOL)p; @end
static BOOL g_private;
HOOK(void, private_look, "AddressView", "setUsesPrivateBrowsingStyle:", "v@:c", BOOL on) {
    BOOL changed = on != g_private; g_private = on; if (changed) old_private_look(self, _cmd, NO); old_private_look(self, _cmd, YES);      // it does nothing if it is the same as before
}
HOOK(void, field_look, "ProgressView", "setUsesPrivateBrowsingStyle:", "v@:c", BOOL on) { old_field_look(self, _cmd, on); [(UIView *)self setNeedsLayout]; }      // it asks for its picture then
HOOK(id, address_view, "AddressView", "initWithFrame:", "@@:{CGRect}", CGRect f) { id v = old_address_view(self, _cmd, f); if (v) [v setUsesPrivateBrowsingStyle:g_private]; return v; }

static UIImage *field(UIImage *i) { return g_private ? i : dk_image(i, .2f, 2); }
ART_OF_BY("MobileSafari", "URL", field) ART_OF_BY("MobileSafari", "URLInactive", field)
ART_OF("MobileSafari", "gray_gradient_portrait", .28f, 1.5f) ART_OF("MobileSafari", "gray_gradient_landscape", .28f, 1.5f)

TONES(sign, {0, 78,112,160}, {103, 120,154,202}, {255, 205,220,242})                 // the blue book and glasses in front of a row
ART_OF_BY("MobileSafari", "Bookmark", sign) ART_OF_BY("MobileSafari", "ReadingList", sign)
