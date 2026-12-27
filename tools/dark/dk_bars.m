// dk_bars.m : navigation bars. iOS 6 has its own dark ones (UIBarStyleBlack): a plain bar simply gets that artwork, for the bar, its buttons and the
// status bar. A bar the app tinted keeps its hue with the lights down. A bar with a picture of the app stays as it is, with everything on it.
#include "dk.h"

@interface UINavigationBar : UIView - (UIImage *)backgroundImageForBarMetrics:(int)m; - (BOOL)_canDrawContent; - (int)barStyle; @end

static CGColorRef low(CGColorRef c) {                  // a tint colour with the lights down
    float v[4]; if (!c || !dk_parts(c, v)) return c;
    float top = v[0] > v[1] ? v[0] : v[1], least = v[0] < v[1] ? v[0] : v[1]; if (v[2] > top) top = v[2]; if (v[2] < least) least = v[2];
    float y = .299f * v[0] + .587f * v[1] + .114f * v[2], most = top > 0 ? .16f + .1f * (top - least) / top : 1, k = 255 * most / y; return y <= most + .004f ? c : dk_rgb(v[0] * k, v[1] * k, v[2] * k, v[3]);
}
static BOOL plain(UINavigationBar *b) { return ![b backgroundImageForBarMetrics:0] && ![b _canDrawContent]; }

HOOK(int, style, "UINavigationBar", "_currentBarStyle", "i@:") { int s = old_style(self, _cmd); return !s && plain(self) ? 1 : s; }
static BOOL g_app;                                       // pushing and popping writes the current style back into the bar: ours must not stay there
HOOK(void, app_style, "UINavigationBar", "setBarStyle:", "v@:i", int s) { g_app = YES; old_app_style(self, _cmd, s); g_app = NO; }
HOOK(void, put_style, "UINavigationBar", "_setBarStyle:", "v@:i", int s) { old_put_style(self, _cmd, s == 1 && !g_app && ![self barStyle] ? 0 : s); }
HOOK(UIColor *, tint, "UINavigationBar", "_effectiveTintColor", "@@:") { return dk_map(low, old_tint(self, _cmd)); }
HOOK(UIColor *, its_tint, "UINavigationBar", "tintColor", "@@:") { return old_tint(self, @selector(_effectiveTintColor)); }
HOOK(id, make, "_UINavigationBarBackground", "initWithFrame:barStyle:tintColor:appearance:isTranslucent:", "@@:{CGRect}i@@c", CGRect r, int s, UIColor *t, id a, BOOL clear) { return old_make(self, _cmd, r, s ? s : 1, dk_map(low, t), a, clear); }
HOOK(void, set_style, "_UINavigationBarBackground", "setBarStyle:", "v@:i", int s) { old_set_style(self, _cmd, s ? s : 1); dk_refresh(self); }
HOOK(void, set_tint, "_UINavigationBarBackground", "setTintColor:", "v@:@", UIColor *t) { old_set_tint(self, _cmd, dk_map(low, t)); dk_refresh(self); }
HOOK(UIColor *, status, "UINavigationBar", "+_statusBarBaseTintColorForStyle:translucent:tintColor:backgroundImage:viewSize:", "@@:ic@@{CGSize}", int s, BOOL clear, UIColor *t, UIImage *i, CGSize z) {
    return old_status(self, _cmd, s || i ? s : 1, clear, dk_map(low, t), i, z);
}

// Titles and back buttons draw their engraved edge as a second string.
HOOK(UIColor *, title_edge, "UINavigationItemView", "_currentTextShadowColorForBarStyle:", "@@:i", int s) { return dk_edge(self, old_title_edge(self, _cmd, s)); }
HOOK(UIColor *, back_edge, "UINavigationItemButtonView", "_currentTextShadowColorForBarStyle:", "@@:i", int s) { return dk_edge(self, old_back_edge(self, _cmd, s)); }
HOOK(CGSize, title_offset, "UINavigationItemView", "_currentTextShadowOffsetForBarStyle:", "{CGSize}@:i", int s) {
    CGSize z = old_title_offset(self, _cmd, s); UIColor *c = old_title_edge(self, @selector(_currentTextShadowColorForBarStyle:), s); return dk_edge(self, c) != c ? (CGSize){-z.width, -z.height} : z;
}

static int bar(UIView *v, CGColorRef *was, CGColorRef *now) {
    UINavigationBar *b = (UINavigationBar *)[v superview]; if (![b isKindOfClass:objc_getClass("UINavigationBar")] || !plain(b)) return DK_KEEP;
    UIColor *t = old_tint(b, @selector(_effectiveTintColor)); return (t ? dk_map(low, t) != t : ![b barStyle]) ? DK_DARK : DK_KEEP;
}
SURFACE_BY("_UINavigationBarBackground", bar)
SURFACE("UINavBarPrompt", DK_LEAVE)                        // draws in the right colours for a black or tinted bar by itself
