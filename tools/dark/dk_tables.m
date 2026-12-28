// dk_tables.m : tables. Grouped: the box is drawn by UIKit itself (UIGroupTableViewCellBackground), only from darker colours, so its rounding, inner
// shadow and edges stay; the pinstripes behind it are the same picture with the lights down.
#include "dk.h"

@interface UIGroupTableViewCellBackground : UIView - (UIColor *)_fillColor; @end

static CGColorRef box(CGColorRef c) {                  // a cell lies higher than a page: half as light again. White = 46,48,53
    CGColorRef d = dk_back(c); const float *p = d == c ? 0 : CGColorGetComponents(d); return p ? dk_rgb(p[0] * 390, p[1] * 390, p[2] * 390, p[3]) : c;
}
HOOK(UIColor *, fill, "UIGroupTableViewCellBackground", "_fillColor", "@@:") { return dk_map(box, old_fill(self, _cmd)); }
static BOOL dark(id v) { CGColorRef c = [old_fill(v, @selector(_fillColor)) CGColor]; return c && box(c) != c; }
static int box_surface(UIView *v, CGColorRef *was, CGColorRef *now) {
    CGColorRef c = [old_fill(v, @selector(_fillColor)) CGColor], d = c ? box(c) : 0; if (d == c) return DK_KEEP;
    *was = c; *now = d; return DK_DARK;
}
SURFACE_BY("UIGroupTableViewCellBackground", box_surface)
HOOK(UIColor *, border, "UIGroupTableViewCellBackground", "_sectionBorderColor", "@@:") { return dark(self) ? dk_ui(dk_rgb(12, 13, 15, 1)) : old_border(self, _cmd); }
HOOK(UIColor *, separator, "UIGroupTableViewCellBackground", "_separatorColor", "@@:") { return dark(self) ? dk_ui(dk_rgb(24, 25, 28, 1)) : old_separator(self, _cmd); }
HOOK(UIColor *, below, "UIGroupTableViewCellBackground", "_bottomShadowColor", "@@:") { return dark(self) ? dk_ui(dk_rgb(255, 255, 255, .09f)) : old_below(self, _cmd); }

// The page behind the boxes: a gradient, and the pinstripes as a pattern with very little alpha, which needs more of it to be seen on dark.
extern void UIGraphicsBeginImageContextWithOptions(CGSize, BOOL, float), UIGraphicsEndImageContext(void); extern UIImage *UIGraphicsGetImageFromCurrentImageContext(void);
static UIColor *stripes(void) {
    static UIColor *c; if (c) return c;
    UIImage *i = [objc_getClass("UIImage") kitImageNamed:@"UITableViewTexture.png"]; CGSize z = [i size]; if (!i) return 0;
    i = dk_image(i, 0, 1); UIGraphicsBeginImageContextWithOptions(z, NO, [i scale]); for (int n = 0; n < 6; n++) [i drawInRect:dk_rect(0, 0, z.width, z.height)];
    c = [[objc_getClass("UIColor") colorWithPatternImage:UIGraphicsGetImageFromCurrentImageContext()] retain]; UIGraphicsEndImageContext(); return c;
}
HOOK(id, page, "UITableViewBackgroundView", "initWithFrame:", "@@:{CGRect}", CGRect r) {
    id v = old_page(self, _cmd, r); Ivar light = class_getInstanceVariable(objc_getClass("UITableViewBackgroundView"), "_gradientImageView"), lines = class_getInstanceVariable(objc_getClass("UITableViewBackgroundView"), "_textureImageView"); if (!v || !light || !lines) return v;
    UIImageView *i = object_getIvar(v, light); [i setImage:dk_image([i image], .28f, 4)]; [(UIView *)object_getIvar(v, lines) setBackgroundColor:stripes()]; return v;
}
SURFACE("UITableViewBackgroundView", DK_DARK)

// Plain tables: lines below rows are often views of their own (the core maps those with a flat colour); the others are drawn in the colour of the table,
// here or by cells that draw themselves.
@interface UITableViewCell : UIView - (id)_tableView; @end
static Ivar line_colour(void) { static Ivar i; if (!i) i = class_getInstanceVariable(objc_getClass("UITableView"), "_separatorColor"); return i; }
static UIColor *put_line(id table, UIView *on) { UIColor *was = table && line_colour() ? object_getIvar(table, line_colour()) : 0; if (!was || !dk_on_dark(on)) return 0; object_setIvar(table, line_colour(), dk_map(dk_line, was)); return was; }      // returns what to put back
HOOK(void, lines, "_UITableViewSeparatorView", "drawRect:", "v@:{CGRect}", CGRect r) {
    static Ivar cell, table; if (!table) { cell = class_getInstanceVariable(objc_getClass("_UITableViewSeparatorView"), "_tableCell"); table = class_getInstanceVariable(objc_getClass("_UITableViewSeparatorView"), "_table"); }
    id c = cell ? object_getIvar(self, cell) : 0, t = c ? [c _tableView] : table ? object_getIvar(self, table) : 0; UIColor *was = put_line(t, self); old_lines(self, _cmd, r); if (was) object_setIvar(t, line_colour(), was); dk_drawn(self, was != 0);
}
HOOK(void, cell_line, "UITableViewCell", "_drawSeparatorInRect:", "v@:{CGRect}", CGRect r) { id t = [(UITableViewCell *)self _tableView]; UIColor *was = put_line(t, self); old_cell_line(self, _cmd, r); if (was) object_setIvar(t, line_colour(), was); }

// Chosen rows of a table being edited: what lies on them gets this colour as its background, which the core maps; below, it is drawn.
HOOK(void, chosen, "UITableViewCellSelectedBackground", "drawRect:", "v@:{CGRect}", CGRect r) {
    static Ivar i; if (!i) i = class_getInstanceVariable(objc_getClass("UITableViewCellSelectedBackground"), "_multiselectBackgroundColor"); UIColor *was = i ? object_getIvar(self, i) : 0; BOOL dark = was && dk_on_dark(self);
    if (dark) object_setIvar(self, i, dk_map(dk_back, was)); old_chosen(self, _cmd, r); if (dark) object_setIvar(self, i, was);
}

// The strip of a section header, the grey selection, the letters at the edge, the scroll indicators.
ART("UISectionListHeaderBackground.png", .38f, 1.5f) ART("UISectionListHeaderBackgroundOpaque.png", .38f, 1.5f) ART("UITableSelectionGray.png", .45f, 1.5f)
ART_ON_DARK("UIScrollerIndicatorDefault.png", "UIScrollerIndicatorWhite.png")
HOOK(void, letters, "UITableViewIndex", "drawRect:", "v@:{CGRect}", CGRect r) {      // some of them are pictures in the colour of the letters
    Ivar i = class_getInstanceVariable(objc_getClass("UITableViewIndex"), "_indexColor"); UIColor *was = i ? object_getIvar(self, i) : 0;
    if (i && dk_on_dark(self)) object_setIvar(self, i, dk_ui(dk_ink(was ? [was CGColor] : dk_rgb(107, 115, 125, 1)))); old_letters(self, _cmd, r); if (i) object_setIvar(self, i, was);
}
