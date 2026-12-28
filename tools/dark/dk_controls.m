// dk_controls.m : buttons, switches, sliders, segments, steppers, progress bars and text fields. Their pictures get the lights down, so gloss, edges and
// shadows stay where they were; knobs stay the lightest part. Text on them follows by itself.
#include "dk.h"

ART("UISegmentButton.png", .34f, 1.7f) ART("UISegmentDivider.png", .3f, 1.7f) ART("UISegmentBorderedButton.png", .34f, 1.7f) ART("UISegmentBorderedDivider.png", .3f, 1.7f)
ART("UIStepper.png", .34f, 1.7f) ART("UIStepperPressed.png", .26f, 1.7f) ART("UIStepperMiddle.png", .34f, 1.7f) ART("UIStepperMiddleLeftPressed.png", .3f, 1.7f) ART("UIStepperMiddleRightPressed.png", .3f, 1.7f)
ART("UISliderWhite.png", .2f, 2.5f) ART("UISliderHandle.png", .7f, 1.3f) ART("UISliderHandleDown.png", .7f, 1.3f)
ART("UIProgressBarOuter_Default.png", .2f, 2.5f)
ART("UISwitchShapeMask.png", .2f, 2.5f) ART("UISwitchThumb.png", .7f, 1.3f) ART("UISwitchThumbPressed.png", .7f, 1.3f)
HOOK(UIImage *, onoff, "_UISwitchInternalView", "_labelImage", "@@:") {      // UIKit writes a white OFF by itself if the app has given that side a dark colour
    static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("_UISwitchInternalView"), "_tintColor"); if (!i) return old_onoff(self, _cmd); at = ivar_getOffset(i); }
    UIColor **t = (UIColor **)((char *)self + at), *was = *t; if (!was) *t = dk_ui(dk_rgb(60, 62, 68, 1)); UIImage *i = old_onoff(self, _cmd); *t = was; return i;
}
ART_ON_DARK("UIButtonBarInfoDark.png", "UIButtonBarInfo.png")
static void sign(uint32_t *px, int w, int h) {           // dark with a light edge below: light with a dark edge above
    for (int y = 0; y < h / 2; y++) for (int x = 0; x < w; x++) { uint32_t t = px[y * w + x]; px[y * w + x] = px[(h - 1 - y) * w + x]; px[(h - 1 - y) * w + x] = t; }
    for (int i = 0; i < w * h; i++) { uint32_t a = px[i] >> 24, g = a ? (px[i] >> 8 & 255) * 255 / a : 0, l = (170 + g / 3) * a / 255; px[i] = g > 160 ? (a * 3 / 4) << 24 : a << 24 | l << 16 | l << 8 | (l + a * 6 / 255); }
}
static UIImage *signs(UIImage *i) { return dk_redrawn(i, sign); }
ART_BY("UIStepperPlus.png", signs) ART_BY("UIStepperMinus.png", signs)

// Text fields with round corners: a well, darker than what it lies in. UIKit makes the pictures from the background colour of the field.
static CGColorRef well(CGColorRef c) { CGColorRef d = dk_back(c); const float *p = d == c ? 0 : CGColorGetComponents(d); return p ? dk_rgb(p[0] * 150, p[1] * 150, p[2] * 150, p[3]) : c; }
static UIColor **tint_of(id v) { static ptrdiff_t at; if (!at) { Ivar i = class_getInstanceVariable(objc_getClass("UITextFieldBackgroundView"), "_tintColor"); if (!i) return 0; at = ivar_getOffset(i); } return (UIColor **)((char *)v + at); }
static int well_surface(UIView *v, CGColorRef *was, CGColorRef *now) {
    UIColor **t = tint_of(v); CGColorRef c = t && *t ? [*t CGColor] : dk_rgb(255, 255, 255, 1), d = well(c); if (d == c) return DK_KEEP;
    *was = c; *now = d; return DK_DARK;
}
SURFACE_BY("UITextFieldRoundedRectBackgroundView", well_surface)
HOOK(void, field, "UITextFieldRoundedRectBackgroundView", "_updateImages", "v@:") {
    UIColor **t = tint_of(self), *was = t ? *t : 0; if (t) *t = dk_ui(well(was ? [was CGColor] : dk_rgb(255, 255, 255, 1)));
    old_field(self, _cmd); if (t) *t = was;
}

// Text fields with a line around them: the line is black.
extern void UIRectFrame(CGRect);
@interface UITextField : UIView - (CGRect)borderRectForBounds:(CGRect)b; - (int)borderStyle; @end
HOOK(void, frame, "UITextField", "drawBorder:", "v@:{CGRect}", CGRect r) {
    if ([(UITextField *)self borderStyle] != 1 || !dk_on_dark(self)) { old_frame(self, _cmd, r); return; }
    [dk_ui(dk_rgb(112, 114, 122, 1)) set]; UIRectFrame([(UITextField *)self borderRectForBounds:[(UIView *)self bounds]]);
}

// Segments and single buttons in the style of bars, but somewhere else (in a bar they get the black style from it).
#define BAR(name) ART_AS("UISegmentBar" name ".png", "UISegmentBarBlack" name ".png")
BAR("Button") BAR("ButtonHighlighted") BAR("Divider") BAR("DividerHighlighted") BAR("MiniButton") BAR("MiniButtonHighlighted") BAR("MiniDivider") BAR("MiniDividerHighlighted")

// The big white buttons of Contacts, Messages and Phone.
ART("UIPlacardButtonBkgnd.png", .26f, 2) ART("UIPlacardButtonBkgnd-short.png", .26f, 2) ART("UIPlacardButtonPressedBkgnd.png", .2f, 2) ART("UIPlacardButtonPressedBkgnd-short.png", .3f, 2)
