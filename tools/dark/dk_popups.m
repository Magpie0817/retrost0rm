// dk_popups.m : what slides in or pops up: action sheets, the fields in alerts, pickers. iOS 6 has black artwork for all of them (black
// action sheets, the timer of the Clock app); what is missing is made from the usual pictures.
#include "dk.h"
#include <math.h>

// Action sheets and the share sheet. Red buttons stay, plain ones become grey ones with light text.
ART_AS("UIAlertSheetDefaultBackground.png", "UIAlertSheetBlackBackground.png") ART_AS("UIAlertSheetDefaultCancelButton.png", "UIAlertSheetBlackCancelButton.png")
ART("UIAlertSheetDefaultButton.png", .36f, 1.9f) ART("UIAlertSheetBlackButton.png", .36f, 1.9f)
SURFACE("UIActionSheet", DK_AUTO)
// With too many buttons they are a list, on a gradient that the sheet puts into the layer.
@interface CAGradientLayer : CALayer @end
@interface NSMutableArray : NSArray + (id)array; - (void)addObject:(id)o; @end
static void (*old_colours)(id, SEL, NSArray *);
static void new_colours(id self, SEL _cmd, NSArray *a) {
    NSMutableArray *n = [objc_getClass("NSMutableArray") array]; for (NSUInteger i = 0; i < [a count]; i++) {
        CGColorRef c = (CGColorRef)[a objectAtIndex:i]; float v[4]; if (dk_parts(c, v)) { float y = .299f * v[0] + .587f * v[1] + .114f * v[2]; y = 90 * y * sqrtf(y); c = dk_rgb(y * .97f, y, y * 1.09f, v[3]); } [n addObject:(id)c];
    }
    old_colours(self, _cmd, n);
}
HOOK(Class, list, "_UIAlertBackgroundView", "+layerClass", "#@:") {
    static Class c; if (c) return c; Class g = old_list(self, _cmd); Method m = class_getInstanceMethod(g, @selector(setColors:)); if (!m) return g;
    old_colours = (void *)method_getImplementation(m); Class n = objc_allocateClassPair(g, "SkeuseDarkGradient", 0); if (!n) return g;
    class_addMethod(n, @selector(setColors:), (IMP)new_colours, method_getTypeEncoding(m)); objc_registerClassPair(n); return c = n;
}
SURFACE("_UIAlertBackgroundView", DK_DARK)
ART("UIActionSheetTableDecoration.png", .35f, 1)
@interface UIView (DKTag) - (UIView *)viewWithTag:(int)t; @end
HOOK(void, sheet, "UIActionSheet", "layout", "v@:") { old_sheet(self, _cmd); UIView *v = [(UIView *)self viewWithTag:3334]; if ([[v subviews] count] == 8) dk_mark(v, DK_LEAVE, 0, 0); }     // the frame of the list, cut into eight pieces: no icons

// Alerts are dark blue anyway, only their fields are white.
ART("UIAlertSheetTextFieldBackground.png", .11f, 1.5f) ART("UIAlertSheetTextFieldGroupedBackground.png", .11f, 1.5f)
SURFACE("UIAlertView", DK_AUTO)

// Pickers: the frame of the timer, wheels with the lights down.
ART_AS("UIPickerViewFrameLeft.png", "UITimerPickerFrameLeft-Bar.png") ART_AS("UIPickerViewFrameLeft-Bar.png", "UITimerPickerFrameLeft-Bar.png") ART_AS("UIPickerViewFrameMiddle.png", "UITimerPickerFrameMiddle.png")
ART_AS("UIPickerViewFrameRight.png", "UITimerPickerFrameRight-Bar.png") ART_AS("UIPickerViewFrameRight-Bar.png", "UITimerPickerFrameRight-Bar.png")
static void grey(uint32_t *px, int w, int h) {           // the frames for a phone on its side: the same glass over black, only blue
    for (int i = 0; i < w * h; i++) { uint32_t y = ((px[i] >> 16 & 255) * 77 + (px[i] >> 8 & 255) * 150 + (px[i] & 255) * 29) >> 8; px[i] = (px[i] & 0xff000000) | y << 16 | y << 8 | y; }
}
static UIImage *chrome(UIImage *i) { return dk_redrawn(i, grey); }
#define SIDEWAYS(name) ART_BY(name "-162.png", chrome) ART_BY(name "-180.png", chrome)
SIDEWAYS("UIPickerViewFrameMiddle") SIDEWAYS("UIPickerViewFrameLeft") SIDEWAYS("UIPickerViewFrameRight")
ART_BY("UIPickerViewFrameLeft-162-Bar.png", chrome) ART_BY("UIPickerViewFrameLeft-180-Bar.png", chrome) ART_BY("UIPickerViewFrameRight-162-Bar.png", chrome) ART_BY("UIPickerViewFrameRight-180-Bar.png", chrome)
#define WHEEL(name) ART(name, .2f, 1.7f)
WHEEL("UIPickerViewWheelBackground.png") WHEEL("UIPickerViewWheelBackground-162.png") WHEEL("UIPickerViewWheelBackground-180.png") WHEEL("UITimerPickerWheelBackground.png")
#define BLACK(name) ART(name, 0, 1)
BLACK("UIPickerViewShadowsAboveWheel.png") BLACK("UIPickerViewShadowsAboveWheel-162.png") BLACK("UIPickerViewShadowsAboveWheel-180.png") BLACK("UITimerPickerViewShadowsAboveWheel.png")
ART("UIPickerViewSelectionBar.png", .32f, 1.2f) ART("UITimerPickerSelectionBar.png", .32f, 1.2f)
// The glass over the chosen row is made for black text. With the lights down it would dim the white text of just this row, so it gets thinner instead and stays bright.
static void glass(uint32_t *px, int w, int h) {
    for (int i = 0; i < w * h; i++) {
        uint32_t q = px[i]; float a = (q >> 24) / 255.f, c[3], y, k; if (a <= 0) continue;
        for (int j = 0; j < 3; j++) c[j] = (q >> (16 - 8 * j) & 255) / a;       // the colour itself
        y = c[0] * .3f + c[1] * .59f + c[2] * .11f; float n = a;
        if (y < 140) { k = .5f; if (a < .25f) n = a * .5f; }                       // its edges and its shade
        else { k = 190 / y; n = .18f + (a - .33f) * .4f; if (n < .08f) n = .08f; }
        q = (uint32_t)(n * 255 + .5f); uint32_t out = q << 24; for (int j = 0; j < 3; j++) { float v = c[j] * k * n; out |= (v > q ? q : (uint32_t)v) << (16 - 8 * j); }
        px[i] = out;
    }
}
static UIImage *thin(UIImage *i) { return dk_redrawn(i, glass); }
ART_BY("UIPickerViewSelectionBarAboveWheel.png", thin) ART_BY("UITimerPickerSelectionBarAboveWheel.png", thin) ART_BY("UIPickerViewSelectionBarAboveDivider.png", thin) ART_BY("UITimerPickerSelectionBarAboveDivider.png", thin)
SURFACE("UIPickerView", DK_AUTO) SURFACE("_UIPickerWheelView", DK_DARK) SURFACE("_UIPickerViewSelectionBar", DK_NONE)
