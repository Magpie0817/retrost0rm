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
HOOK(void, back_button, "UINavigationBar", "drawBackButtonBackgroundInRect:withStyle:pressed:", "v@:{CGRect}ic", CGRect r, int s, BOOL down) { old_back_button(self, _cmd, r, !s && plain(self) ? 1 : s, down); }      // the button of a bar that starts with several items has never heard of the current style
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
    UINavigationBar *b = (UINavigationBar *)[v superview]; if (![b isKindOfClass:objc_getClass("UINavigationBar")]) return DK_KEEP; if (!plain(b)) return dk_is_dark([b backgroundImageForBarMetrics:0]) ? DK_DARK : DK_KEEP;
    UIColor *t = old_tint(b, @selector(_effectiveTintColor)); return (t ? dk_map(low, t) != t : ![b barStyle]) ? DK_DARK : DK_KEEP;
}
SURFACE_BY("_UINavigationBarBackground", bar)
SURFACE("UINavBarPrompt", DK_LEAVE)                        // draws in the right colours for a black or tinted bar by itself

// Search bars: Apple's black artwork (that of navigation bars for most of them), and a dark field.
ART_AS("UINavigationBarDefaultBackground.png", "UINavigationBarBlackOpaqueBackground.png") ART_AS("UINavigationBarDefaultTallBackground.png", "UINavigationBarBlackOpaqueTallBackground.png")
ART_AS("UINavigationBarMiniDefaultBackground.png", "UINavigationBarMiniBlackOpaqueBackground.png") ART_AS("UINavigationBarMiniDefaultTallBackground.png", "UINavigationBarMiniBlackOpaqueTallBackground.png")
ART_AS("UISearchBarDefaultBackground.png", "UISearchBarBlackBackground.png") ART_AS("UISearchBarBlueBackground.png", "UISearchBarBlackBackground.png") ART_AS("UISearchBarDefaultSeparator.png", "UISearchBarBlackSeparator.png")
ART_AS("UISearchBarCancelButton.png", "UISearchBarBlackButton.png") ART_AS("UISearchBarCancelButtonPressed.png", "UISearchBarBlackButtonPressed.png")
ART("UISearchBarBorder.png", .15f, 1.5f) ART("UISearchBarBorderInactive.png", .15f, 1.5f) ART("UISearchBarBlackBorder.png", .15f, 1.5f) ART("UISearchBarBlackBorderInactive.png", .15f, 1.5f) ART("UISearchBarBorderInline.png", .15f, 1.5f) ART("UISearchBarBorderInactiveInline.png", .15f, 1.5f)
ART("UISearchFieldLeft.png", .15f, 1.5f) ART("UISearchFieldMiddle.png", .15f, 1.5f) ART("UISearchFieldRight.png", .15f, 1.5f) ART("UISearchFieldLeftInactive.png", .15f, 1.5f) ART("UISearchFieldMiddleInactive.png", .15f, 1.5f) ART("UISearchFieldRightInactive.png", .15f, 1.5f)
ART_AS("UISegmentOptionsBackground.png", "UISearchBarBlackBackground.png") ART_AS("UISegmentOptionsButton.png", "UISegmentOptionsButtonBlackTranslucent.png") ART_AS("UISegmentOptionsButtonBlue.png", "UISegmentOptionsButtonBlackTranslucent.png")
ART_AS("UISegmentOptionsButtonSelected.png", "UISegmentOptionsButtonSelectedBlackTranslucent.png") ART_AS("UISegmentOptionsButtonSelectedBlue.png", "UISegmentOptionsButtonSelectedBlackTranslucent.png")
ART_AS("UISegmentOptionsDivider.png", "UISegmentOptionsDividerBlackTranslucent.png") ART_AS("UISegmentOptionsDividerBlue.png", "UISegmentOptionsDividerBlackTranslucent.png")
ART_AS("UISegmentOptionsDividerSelected.png", "UISegmentOptionsDividerSelectedBlackTranslucent.png") ART_AS("UISegmentOptionsDividerSelectedBlue.png", "UISegmentOptionsDividerSelectedBlackTranslucent.png")
static int bordered(UIView *v, CGColorRef *was, CGColorRef *now) { Ivar i = class_getInstanceVariable(objc_getClass("UITextFieldBorderView"), "_image"); UIImage *p = i ? object_getIvar(v, i) : 0; return !p ? DK_NONE : dk_is_dark(p) ? DK_DARK : DK_KEEP; }
SURFACE_BY("UITextFieldBorderView", bordered)
static UIColor **bar_tint(id v) { static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("UISearchBarBackground"), "_tintColor"); if (!i) return 0; at = ivar_getOffset(i); } return (UIColor **)((char *)v + at); }
HOOK(void, find_back, "UISearchBarBackground", "_updateBackgroundImage", "v@:") { UIColor **t = bar_tint(self), *was = t ? *t : 0; if (was) *t = dk_map(low, was); old_find_back(self, _cmd); if (was) *t = was; }
static int find_surface(UIView *v, CGColorRef *was, CGColorRef *now) { UIColor **t = bar_tint(v); return t && *t ? dk_map(low, *t) != *t ? DK_DARK : DK_KEEP : DK_AUTO; }
SURFACE_BY("UISearchBarBackground", find_surface)

// Toolbars know no "current style": UIKit reads what the app has set, from the fields of the bar. While it paints a plain one or makes its buttons, they say "black".
static unsigned short *tool_flags(id b) { static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("UIToolbar"), "_toolbarFlags"); if (!i) return 0; at = ivar_getOffset(i); } return (unsigned short *)((char *)b + at); }
static UIColor **tool_tint(id b) { static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("UIToolbar"), "_tintColor"); if (!i) return 0; at = ivar_getOffset(i); } return (UIColor **)((char *)b + at); }
@interface UIToolbar : UIView - (id)_currentCustomBackgroundRespectOversize:(BOOL *)o; - (BOOL)_canDrawContent; - (void)setBarStyle:(int)s force:(BOOL)f; @end
static BOOL plain_tool(UIToolbar *b) { BOOL o = NO; return ![b _currentCustomBackgroundRespectOversize:&o] && ![b _canDrawContent]; }
struct dress { int on; UIColor *tint; };
static struct dress dress(UIToolbar *b) {
    unsigned short *f = tool_flags(b); UIColor **t = tool_tint(b); struct dress d = {0, 0}; if (!b || !f || !t || !plain_tool(b)) return d;      // Safari makes buttons without a bar
    d.on = 1 + !(*f & 3); d.tint = *t; *f |= !(*f & 3); *t = dk_map(low, *t); return d;
}
static void undress(UIToolbar *b, struct dress d) { if (d.on) *tool_tint(b) = d.tint; if (d.on == 2) *tool_flags(b) &= ~3; }
HOOK(void, tool_back, "UIToolbar", "_updateBackgroundImage", "v@:") { struct dress d = dress((UIToolbar *)self); old_tool_back(self, _cmd); undress((UIToolbar *)self, d); dk_refresh(self); }
HOOK(id, tool_item, "UIBarButtonItem", "createViewForToolbar:", "@@:@", UIToolbar *b) { struct dress d = dress(b); id v = old_tool_item(self, _cmd, b); undress(b, d); return v; }
HOOK(void, tool_style, "UIToolbar", "setBarStyle:force:", "v@:ic", int s, BOOL force) {
    unsigned short *f = tool_flags(self); BOOL ours = f && !s && plain_tool((UIToolbar *)self); if (!ours) { old_tool_style(self, _cmd, s, force); return; }
    if (!(*f & 3) && !force) return; old_tool_style(self, _cmd, 1, YES); *f &= ~3;
}
HOOK(void, tool_clear, "UIToolbar", "setTranslucent:", "v@:c", BOOL t) {      // tells the buttons the style the app has set
    old_tool_clear(self, _cmd, t); unsigned short *f = tool_flags(self); if (f && !(*f & 3) && plain_tool((UIToolbar *)self)) [(UIToolbar *)self setBarStyle:0 force:YES];
}
HOOK(void, tool_tinted, "UIToolbar", "_setTintColor:force:", "v@:@c", UIColor *c, BOOL force) {
    UIColor **t = tool_tint(self), *n = dk_map(low, c); if (!t || n == c || !plain_tool((UIToolbar *)self)) { old_tool_tinted(self, _cmd, c, force); return; }
    if (*t == c && !force) return; old_tool_tinted(self, _cmd, n, YES); [c retain]; [*t release]; *t = c;
}
static int tool_surface(UIView *v, CGColorRef *was, CGColorRef *now) {
    UIToolbar *b = (UIToolbar *)[v superview]; unsigned short *f = tool_flags(b); UIColor **t = tool_tint(b); if (![b isKindOfClass:objc_getClass("UIToolbar")] || !f || !t || !plain_tool(b)) return DK_KEEP;
    return (*t ? dk_map(low, *t) != *t : !(*f & 3)) ? DK_DARK : DK_KEEP;
}
SURFACE_BY("_UIToolbarBackground", tool_surface)
