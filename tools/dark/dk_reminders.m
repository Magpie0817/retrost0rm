// dk_reminders.m : Reminders. Its cover is dark leather already; the card on it becomes dark paper. What is pressed into the paper has a dark
// shape and a light lower edge: both change places, so it still looks pressed in.
#include "dk.h"

TONES(card, {0, 0,0,0}, {200, 30,31,34}, {238, 43,44,48}, {255, 60,62,67})
ART_OF_BY("Reminders", "card", card) ART_OF_BY("Reminders", "cardStripInterior", card)
TONES(pressed, {0, 178,182,190}, {110, 150,154,162}, {200, 24,25,28}, {255, 12,13,15})
#define PRESSED(n) ART_OF_BY("Reminders", n, pressed)
PRESSED("cardButton") PRESSED("cardButtonDisabled") PRESSED("cardButtonDown") PRESSED("cardGrabber") PRESSED("checkboxChecked") PRESSED("checkboxUnchecked") PRESSED("chevron") PRESSED("clearCheck") PRESSED("location") PRESSED("locationArrowDetails")

@interface UIViewController : NSObject - (UIView *)view; @end
static void lines(UIView *v) {       // the two pink lines of the paper
    NSArray *a = [v subviews];
    for (NSUInteger i = 0; i < [a count]; i++) {
        UIView *l = [a objectAtIndex:i]; float c[4]; CGColorRef b = [l _backgroundCGColor];
        if ([l bounds].size.width <= 1 && b && dk_parts(b, c) && c[0] > .9f && c[1] < .85f) [l setBackgroundColor:dk_ui(dk_rgb(104, 46, 56, 1))];
    }
}
HOOK(void, list, "RemindersListController", "viewDidLoad", "v@:") { old_list(self, _cmd); lines([(UIViewController *)self view]); }

// The frame and the dotted lines of the list, and its name.
HOOK(id, outline, "RemindersColor", "+tableOutlineColor", "@@:") { return dk_ui(dk_rgb(84, 87, 94, 1)); }
HOOK(id, title, "RemindersColor", "+titleRedColor", "@@:") { return dk_ui(dk_rgb(236, 84, 100, 1)); }
HOOK(id, deep, "RemindersColor", "+deepRedColor", "@@:") { return dk_ui(dk_rgb(236, 84, 100, 1)); }
extern CGContextRef UIGraphicsGetCurrentContext(void); extern void CGContextSetAlpha(CGContextRef, float);
HOOK(void, box, "RemindersDetailCellBackgroundView", "drawRect:", "v@:{CGRect}", CGRect r) { CGContextSetAlpha(UIGraphicsGetCurrentContext(), .5f); old_box(self, _cmd, r); }      // its lines get as light as symbols
HOOK(void, day, "RemindersSectionHeaderBackgroundView", "drawRect:", "v@:{CGRect}", CGRect r) { CGContextSetAlpha(UIGraphicsGetCurrentContext(), .4f); old_day(self, _cmd, r); }      // the light pink lines around a day

// The details lie on lighter boxes: their letters, dark grey on paper, get nearly as white as those of the list. (Pure white in a text view counts as an engraved edge, dk_text.m.)
HOOK(id, letters, "RemindersAppStyleProvider", "defaultTextColor", "@@:") { return dk_ui(dk_rgb(228, 229, 232, 1)); }
HOOK(id, name, "RemindersAppStyleProvider", "editorTitleColor", "@@:") { return dk_ui(dk_rgb(228, 229, 232, 1)); }

// "Delete" below the details: a light grey frame that the app fills in itself, and light pink inside while it is pressed.
static void trash_px(uint32_t *p, int w, int h) { for (int i = 0; i < w * h; i++) if (p[i] >> 24 > 250) p[i] = (p[i] >> 16 & 255) > (p[i] >> 8 & 255) + 10 ? 0xff5e2630 : 0xff737377; }
@interface NSObject (DKTrash) - (id)tableView; - (UIView *)tableFooterView; - (UIImage *)backgroundImageForState:(unsigned)s; - (void)setBackgroundImage:(UIImage *)i forState:(unsigned)s; @end
HOOK(void, trash, "EKReminderEditor", "setupDeleteButton", "v@:") {
    old_trash(self, _cmd); NSArray *a = [[[self tableView] tableFooterView] subviews];
    for (NSUInteger i = 0; i < [a count]; i++) for (unsigned s = 0; s < 2; s++) { id b = [a objectAtIndex:i]; UIImage *g = [b isKindOfClass:objc_getClass("UIButton")] ? [b backgroundImageForState:s] : 0; if (g) [b setBackgroundImage:dk_redrawn(g, trash_px) forState:s]; }
}

// The strip above the lists of an account has black letters on a grey one can hardly tell from them.
ART_OF("Reminders", "listHeader", .8f, 1)
