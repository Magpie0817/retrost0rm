// dk_notes.m : Notes. The yellow pad becomes one of dark paper, still a little yellow, with its two red lines; the red symbols get lighter.
#include "dk.h"

TONES(paper, {0, 0,0,0}, {90, 18,16,10}, {150, 92,44,34}, {205, 41,34,22}, {235, 49,41,27}, {255, 57,48,33})
#define PAD(n) ART_OF_BY("MobileNotes", n, paper)
PAD("body-568h") PAD("bodyMarginThin-568h") PAD("edgeBottom") PAD("edgeBottomMarginThin") PAD("edgeTop") PAD("edgeTopMarginThin") PAD("gradBottom") PAD("gradBottomMarginThin")
PAD("LSbody-568h") PAD("LSbodyMarginThin-568h") PAD("LSedgeBottom-568h") PAD("LSedgeBottomMarginThin-568h") PAD("LSedgeTop-568h") PAD("LSedgeTopMarginThick-568h") PAD("LSedgeTopMarginThin-568h")
PAD("LSgradBottom-568h") PAD("LSgradBottomMarginThick-568h") PAD("LSgradBottomMarginThin-568h") PAD("LSgradTop-568h") PAD("LSgradTopMarginThick-568h") PAD("LSgradTopMarginThin-568h")
TONES(symbol, {0, 200,92,72}, {80, 214,108,86}, {255, 240,170,150})
#define SIGN(n) ART_OF_BY("MobileNotes", n, symbol)
SIGN("action") SIGN("arrow left") SIGN("arrow right") SIGN("trash") SIGN("trash can") SIGN("trash lid") SIGN("attachClip")

// The lines are blue, with little strength, made for yellow.
static UIColor *rule(void) { return dk_ui(dk_rgb(82, 72, 52, 1)); }
HOOK(UIColor *, lines, "NotesListTableView", "separatorColor", "@@:") { return rule(); }
@interface UITableView : UIView - (void)setSeparatorColor:(UIColor *)c; @end
HOOK(void, set_lines, "NotesListTableView", "setSeparatorColor:", "v@:@", UIColor *c) { old_set_lines(self, _cmd, rule()); }
// The page of a note: its paper is no image view, the lines are a view over it.
SURFACE("NotesBackgroundView", DK_DARK) SURFACE("NotesRuleView", DK_NONE)
extern CGContextRef UIGraphicsGetCurrentContext(void); extern void CGContextSetAlpha(CGContextRef, float);
HOOK(void, rules, "NotesRuleView", "drawRect:", "v@:{CGRect}", CGRect r) { CGContextSetAlpha(UIGraphicsGetCurrentContext(), .4f); old_rules(self, _cmd, r); }
HOOK(UIColor *, caret, "UITextInputTraits", "insertionPointColor", "@@:") { UIColor *c = old_caret(self, _cmd); return objc_getClass("NoteTextView") ? dk_map(dk_ink, c) : c; }      // brown
