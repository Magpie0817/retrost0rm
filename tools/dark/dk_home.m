// dk_home.m : the search page of the Home Screen. SpringBoard isn't an app to the rest of the library: only the hooks marked "!" (all in this file) and "&"
// (the keyboard) go in there, only while dark mode is on, and they come out again when it's switched off (dk_home in dk_core.m, called by dk_switch.m).
#include "dk.h"
#include <pthread.h>

@interface NSObject (DKSearch)
+ (id)sharedInstance; - (id)searchController; - (id)searchView; - (id)searchBar; - (id)searchField; - (id)tableView; - (void)layoutFooterView; - (void)reloadData; - (UIView *)tableFooterView;
- (void)setSearchFieldBackgroundImage:(UIImage *)i forState:(unsigned)s; - (void)setImage:(UIImage *)i forSearchBarIcon:(int)n state:(unsigned)s; - (void)setTextColor:(UIColor *)c; - (void)setShadowColor:(UIColor *)c; - (void)setShadowOffset:(CGSize)s; - (void)setIndicatorStyle:(int)s;
@end
static UIColor *light(void) { return dk_ui(dk_rgb(238, 239, 243, 1)); }
static UIColor *dimmed(void) { return dk_ui(dk_rgb(186, 189, 196, 1)); }

// A row paints everything itself: the ground, two lines above and two below, and the column at the left, which has a ground and lines of its own.
#define ROW(name, sel, r, g, b) HOOK(UIColor *, name, "SBSearchTableViewCell", "+" sel, "!@@:") { return dk_ui(dk_rgb(r, g, b, 1)); }
ROW(ground, "backgroundColor", 43, 44, 48) ROW(column, "alternateBackgroundColor", 33, 34, 37)
ROW(top, "topLineShadowColor", 18, 19, 21) ROW(edge, "lineColor", 58, 60, 65) ROW(edge2, "alternateLineColor", 46, 47, 51)
ROW(line1, "outer2xShadowColor", 26, 27, 29) ROW(line2, "inner2xShadowColor", 16, 17, 19) ROW(line3, "inner2xLineColor", 52, 54, 58) ROW(line4, "outer2xLineColor", 58, 60, 65)
ROW(col1, "outer2xAlternateShadowColor", 22, 23, 25) ROW(col2, "inner2xAlternateShadowColor", 14, 15, 16) ROW(col3, "inner2xAlternateLineColor", 41, 42, 46) ROW(col4, "outer2xAlternateLineColor", 46, 47, 51)

// Its letters are black and grey, white while it is chosen. The first time it asks for black, that's for the lines at its sides.
static int g_row;
static BOOL letters(void) { return g_row && pthread_main_np(); }
HOOK(void, row, "SBSearchTableViewCell", "drawRect:", "!v@:{CGRect}", CGRect r) { g_row = 1; old_row(self, _cmd, r); g_row = 0; }
HOOK(UIColor *, black, "UIColor", "+blackColor", "!@@:") { return letters() && g_row++ > 1 ? light() : old_black(self, _cmd); }
HOOK(UIColor *, dark_grey, "UIColor", "+darkGrayColor", "!@@:") { return letters() ? dimmed() : old_dark_grey(self, _cmd); }
HOOK(UIColor *, grey, "UIColor", "+grayColor", "!@@:") { return letters() ? dk_ui(dk_rgb(158, 161, 168, 1)) : old_grey(self, _cmd); }

// "No Results Found": grey letters with a white edge below them.
HOOK(id, nothing, "SBNoResultsView", "initWithFrame:", "!@@:{CGRect}", CGRect r) {
    id v = old_nothing(self, _cmd, r); NSArray *a = [v subviews];
    for (NSUInteger i = 0; i < [a count]; i++) { id l = [a objectAtIndex:i]; if ([l isKindOfClass:objc_getClass("UILabel")]) { [l setTextColor:dimmed()]; [l setShadowColor:dk_ui(dk_rgb(0, 0, 0, .8f))]; [l setShadowOffset:(CGSize){0, -1}]; } }
    return v;
}

static UIImage *art(NSString *n, BOOL dark) { return dark ? [objc_getClass("UIImage") kitImageNamed:n] : 0; }
static void dress(id page, BOOL dark) {
    id bar = [page searchBar], table = [page tableView]; UIImage *field = art(@"UISearchBarBlackBorder.png", dark), *lens = art(@"UISearchFieldIcon.png", dark), *cross = art(@"UITextFieldClearButton.png", dark);
    [bar setSearchFieldBackgroundImage:field ? dk_image(field, .15f, 1.5f) : 0 forState:0]; [bar setImage:lens ? dk_glyph(lens) : 0 forSearchBarIcon:0 state:0]; [bar setImage:cross ? dk_glyph(cross) : 0 forSearchBarIcon:1 state:0];
    [[bar searchField] setTextColor:dark ? light() : [objc_getClass("UIColor") blackColor]];
    [table setIndicatorStyle:dark ? 2 : 1]; [table reloadData]; [page layoutFooterView]; [[table tableFooterView] setNeedsDisplay];      // the footer is the empty area below the results
}
HOOK(void, page, "SBSearchController", "setSearchView:", "!v@:@", id v) { old_page(self, _cmd, v); if (v) dress(v, YES); }
void dk_home_page(BOOL dark) { id v = [[[objc_getClass("SBIconController") sharedInstance] searchController] searchView]; if (v) dress(v, dark); }      // the switch was used
