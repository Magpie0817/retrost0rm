// Runs the library on a Mac, with small stand-ins for the parts of iOS 6.1.4 it sits on. Everything that is felt is
// written down and compared, and every call has to arrive where it belongs.
// xcrun clang -fno-objc-arc -w tools/haptics/test_taps.m -framework Foundation -o /tmp/test_taps
// /tmp/test_taps SkeuseHaptics.dylib
#define strcmp types_differ
#define notify_post felt
#define notify_register_check registered
#define notify_set_state stated
#define CFAbsoluteTimeGetCurrent clock_now
#define dispatch_after_f after
#define _dyld_register_func_for_add_image images
#include "SkeuseHaptics.m"
#undef strcmp
#include <stdio.h>
extern int strcmp(const char *, const char *);

@interface NSObject (More)
+ (id)new;
@end
@interface NSSet : NSObject
+ (id)setWithObject:(id)object;
@end

static int faults, arrived;
static char log_of[2000];
static double pretended = 1000;
static int percent, tokens;
static void (*waiting)(void *);
static void *context;
// The same types have other places on a Mac, and a CGPoint without its name
int types_differ(const char *a, const char *b) {
    for (;; a++, b++) {
        for (; *a >= '0' && *a <= '9'; a++)
            ;
        for (; *b >= '0' && *b <= '9'; b++)
            ;
        if (*a == '?' && !strncmp(b, "CGPoint", 7))
            b += 6;
        else if (*a != *b)
            return 1;
        if (!*a)
            return 0;
    }
}
unsigned felt(const char *name) {
    char text[80];
    snprintf(text, sizeof text, percent ? "%s:%d " : "%s ", name + strlen("com.skeuse.haptic."), percent);
    percent = 0;
    strcat(log_of, text);
    return 0;
}
unsigned registered(const char *name, int *token) { *token = tokens++; return 0; }
unsigned stated(int token, unsigned long long state) { percent = state; return token < 0; }
double clock_now(void) { return pretended; }
void after(unsigned long long when, void *queue, void *with, void (*work)(void *)) { waiting = work; context = with; }
void images(void (*callback)(const struct mach_header *, intptr_t)) {}

// ---- iOS 6
#define ARRIVES { arrived++; }
@interface UIView : NSObject { @public UIView *over; int tracking; CGRect frame; id window; }
@end
@implementation UIView
- (id)superview { return over; }
- (id)window { return window; }
- (CGRect)bounds { return frame; }
- (BOOL)isTracking { return tracking; }
@end
@interface UITouch : NSObject { @public int phase; CGPoint at; UIView *view; }
@end
@implementation UITouch
- (int)phase { return phase; }
- (id)view { return view; }
- (CGPoint)locationInView:(id)v { return at; }
@end
@interface UIEvent : NSObject { @public UITouch *touch; }
@end
@implementation UIEvent
- (id)allTouches { return touch ? [objc_getClass("NSSet") setWithObject:touch] : 0; }
@end
@interface UIWindow : UIView @end
@implementation UIWindow
- (void)sendEvent:(id)event ARRIVES
@end
@interface UIControl : UIView @end
@implementation UIControl
- (void)_sendActionsForEvents:(int)events withEvent:(id)event ARRIVES
@end
@interface UIRefreshControl : UIControl @end
@implementation UIRefreshControl @end
@interface UISegmentedControl : UIControl @end
@implementation UISegmentedControl @end
@interface UIPageControl : UIControl @end
@implementation UIPageControl @end
@interface UISwitch : UIControl { @public BOOL on; } @end
@implementation UISwitch
- (BOOL)isOn { return on; }
- (void)_animateToOn:(BOOL)to withDuration:(float)duration sendAction:(BOOL)send { arrived++; on = to; }
@end
@interface UISlider : UIControl { @public float value; } @end
@implementation UISlider
- (float)value { return value; }
- (float)minimumValue { return 0; }
- (float)maximumValue { return 10; }
@end
@interface MPDetailSlider : UISlider { @public int _scrubValue, wanted; } @end
@implementation MPDetailSlider
- (BOOL)continueTrackingWithTouch:(id)touch withEvent:(id)event { arrived++; _scrubValue = wanted; return 1; }
@end
@interface PLCameraVideoSwitch : UIControl { @public BOOL on, wanted; } @end
@implementation PLCameraVideoSwitch
- (BOOL)isOn { return on; }
- (void)endTrackingWithTouch:(id)touch withEvent:(id)event { arrived++; on = wanted; }
@end
@interface UIScrollView : UIView { @public int moving; BOOL bouncing; } @end
@implementation UIScrollView
- (void)setContentOffset:(CGPoint)offset ARRIVES
- (float)rowHeight { return 44; }
- (BOOL)isDragging { return moving == 1; }
- (BOOL)isDecelerating { return moving == 2; }
- (BOOL)isZoomBouncing { return bouncing; }
- (void)handlePinch:(id)recognizer ARRIVES
@end
@interface UITableView : UIScrollView { @public int chosen; } @end
@interface NSIndexPath : NSObject @end
@interface Path : NSObject { @public int row; } @end
@implementation Path
- (int)row { return row; }
@end
@implementation UITableView
- (id)indexPathForSelectedRow { Path *p = chosen < 0 ? 0 : [Path new]; if (p) p->row = chosen; return p; }
- (void)addGap { [[objc_getClass("UITableViewRowData") new] addReorderGapFromIndexPath:0]; }
- (void)_beginReorderingForCell:(id)cell { arrived++; [self addGap]; arrived--; }
- (void)_endReorderingForCell:(id)cell wasCancelled:(BOOL)cancelled animated:(BOOL)animated ARRIVES
@end
@interface UITableViewRowData : NSObject @end
@implementation UITableViewRowData
- (void)addReorderGapFromIndexPath:(id)path ARRIVES
@end
@interface UIPickerTableView : UITableView @end
@implementation UIPickerTableView @end
@interface UITableViewIndex : UIControl { @public int section, wanted; } @end
@implementation UITableViewIndex
- (int)selectedSection { return section; }
- (void)_selectSectionForTouch:(id)touch withEvent:(id)event { arrived++; section = wanted; }
@end
@interface UIGestureRecognizer : NSObject { @public int state; } @end
@implementation UIGestureRecognizer
- (int)state { return state; }
@end
@interface UILongPressGestureRecognizer : UIGestureRecognizer @end
@implementation UILongPressGestureRecognizer
- (void)enoughTimeElapsed:(id)timer { arrived++; if (!state) state = 1; }
@end
@interface UICalloutBar : UIView @end
@implementation UICalloutBar
- (void)appear ARRIVES
@end
@interface UIActionSheet : UIView @end
@implementation UIActionSheet
- (void)didMoveToWindow ARRIVES
@end
@interface UITextInteractionAssistant : NSObject @end
@implementation UITextInteractionAssistant
- (void)loupeGesture:(id)recognizer ARRIVES
@end
@interface UIWebSelectionAssistant : NSObject @end
@implementation UIWebSelectionAssistant
- (void)makeWebSelection:(id)recognizer ARRIVES
@end
static int app_state;
@interface UIApplication : NSObject @end
@implementation UIApplication
+ (id)sharedApplication { static id app; return app ?: (app = [self new]); }
- (int)applicationState { return app_state; }
- (void)_showEditAlertViewWithUndoManager:(id)manager window:(id)window ARRIVES
@end
@interface UIKBTree : NSObject { @public int state, variant; } @end
@implementation UIKBTree
- (int)highlightedVariantIndex { return variant; }
@end
@interface UIKeyboardLayoutStar : UIView { @public UIKBTree *active; int finger; BOOL lets_go; } @end
@implementation UIKeyboardLayoutStar
- (void)touchDown:(id)touch { arrived++; active = [UIKBTree new]; active->state = 4; }
- (void)touchUp:(id)touch { arrived++; active = 0; }
- (void)showPopupVariantsForKey:(UIKBTree *)key { arrived++; if (key) key->state = 16; }
- (void)touchDragged:(id)touch {
    arrived++;
    if (active)
        active->variant = finger;
    if (lets_go)
        active = 0;
}
- (id)activeKey { return active; }
- (int)stateForKey:(UIKBTree *)key { return key->state; }
@end
@interface UIKeyboardImpl : UIView @end
@implementation UIKeyboardImpl
- (void)handleAutoDelete ARRIVES
@end
@interface UIKeyboardMenuView : UIView { @public UITableView *m_table; int wanted; } @end
@implementation UIKeyboardMenuView
- (void)show ARRIVES
- (void)updateSelectionWithPoint:(CGPoint)p { arrived++; m_table->chosen = wanted; }
@end
@interface SBIconController : NSObject { @public BOOL on; } @end
@implementation SBIconController
- (BOOL)isEditing { return on; }
- (void)setIsEditing:(BOOL)edit { arrived++; on = edit; }
@end
@interface SBIconView : UIView @end
@implementation SBIconView
- (void)setIsGrabbed:(BOOL)grab ARRIVES
@end
@interface SBDeviceLockViewWithKeypad : UIView @end
@implementation SBDeviceLockViewWithKeypad
- (void)phonePad:(id)pad keyDown:(BOOL)key ARRIVES
@end
@interface SBAwayView : UIView @end
@implementation SBAwayView
- (void)deviceUnlockFailed ARRIVES
@end
@interface TPBottomLockBar : UIView @end
@implementation TPBottomLockBar
- (void)knobDragged:(float)part ARRIVES
@end
@interface SBAwayLockBar : TPBottomLockBar @end
@implementation SBAwayLockBar @end
@interface SBBulletinListController : NSObject @end
@implementation SBBulletinListController
- (float)listViewHeight { return 480; }
- (void)positionListViewAtY:(float)y ARRIVES
@end
static BOOL muted, opens = 1;
@interface SBMediaController : NSObject @end
@implementation SBMediaController
+ (id)sharedInstance { static id one; return one ?: (one = [self new]); }
- (BOOL)isRingerMuted { return muted; }
@end
@interface SBAssistantController : NSObject @end
@implementation SBAssistantController
- (BOOL)uiPluginWantsActivation:(id)plugin forEvent:(int)event revealMode:(int)mode completion:(void (^)(void))done {
    arrived++;
    return opens;
}
@end
@interface ACAssistantController : NSObject @end
@implementation ACAssistantController
- (void)assistantConnectionSpeechRecordingDidBegin:(id)connection ARRIVES
- (void)assistantConnectionSpeechRecordingDidEnd:(id)connection ARRIVES
@end
@interface EKEventGestureController : NSObject { @public id dragged; } @end
@implementation EKEventGestureController
- (void)_longPress:(id)recognizer ARRIVES
- (id)draggingView { return dragged; }
@end
@interface SearchPinsManager : NSObject @end
@implementation SearchPinsManager @end
@interface MapViewController : NSObject @end
@implementation MapViewController
- (void)_handleLongPress:(id)recognizer ARRIVES
@end
@interface CompassController : NSObject @end
@implementation CompassController
- (void)setCompassHeading:(double)degrees animated:(BOOL)animated ARRIVES
@end
@interface UIDevice : NSObject @end
@implementation UIDevice @end
@interface Odd : NSObject @end
@implementation Odd
- (void)number:(int)n ARRIVES
@end

// ---- What has to be felt
static void check(int line, const char *wanted, int calls) {
    if (strcmp(log_of, wanted) || arrived != calls) {
        faults++;
        printf("line %d: felt \"%s\" instead of \"%s\", %d calls of %d\n", line, log_of, wanted, arrived, calls);
    }
    log_of[0] = 0;
    arrived = 0;
}
// `calls` is how often iOS 6 itself was called
#define FELT(wanted, calls) check(__LINE__, wanted, calls)
static void later(double seconds) { pretended += seconds; }

static UIWindow *window;
static void finger(id view, int phase, float x, float y) {
    static UIEvent *event;
    if (!event)
        event = [UIEvent new], event->touch = [UITouch new];
    event->touch->view = view;
    event->touch->phase = phase;
    event->touch->at = (CGPoint){x, y};
    [window sendEvent:event];
}
static void wait_over(void) { if (waiting) waiting(context); }
static void starting(void) {
    window = [UIWindow new];
    UISwitch *on = [UISwitch new];
    UIView *inside = [UIView new], *plain = [UIView new];
    inside->over = on;
    finger(inside, 0, 0, 0);
    FELT("ready ", 1);
    finger(inside, 0, 0, 0); // it's still awake
    FELT("", 1);
    later(1.5);
    finger(inside, 0, 0, 0);
    FELT("ready ", 1);
    // Segments, page dots and icons don't need it, but a finger that rests does. Not one that scrolls or is gone.
    later(5);
    finger([SBIconView new], 0, 100, 100);
    FELT("", 1);
    finger(plain, 1, 103, 104);
    wait_over();
    FELT("ready ", 1);
    wait_over();
    finger(plain, 1, 103, 104);
    FELT("", 1);
    later(5);
    finger(plain, 0, 100, 100);
    finger(plain, 1, 100, 111);
    finger(plain, 1, 100, 100);
    wait_over();
    FELT("", 3);
    finger(plain, 0, 100, 100);
    finger(plain, 3, 100, 100);
    wait_over();
    FELT("", 2);
    finger(plain, 0, 100, 100);
    void *first = context;
    finger(plain, 3, 100, 100);
    finger(plain, 0, 100, 100);
    waiting(first); // from the touch before
    FELT("", 3);
    waiting(context);
    FELT("ready ", 0);
    // Shaking and remote controls have no touches
    [window sendEvent:[UIEvent new]];
    FELT("", 1);
    later(5);
}
static void changed(id control) { [control _sendActionsForEvents:1 << 12 withEvent:0]; }
static void slide(UISlider *s, float to) {
    later(1 / 60.);
    s->value = to;
    changed(s);
}
static void controls(void) {
    changed([UIRefreshControl new]);
    FELT("light ", 1);
    [[UIRefreshControl new] _sendActionsForEvents:1 << 6 withEvent:0];
    changed([UISegmentedControl new]);
    changed([UIPageControl new]);
    FELT("", 3);
    UISwitch *w = [UISwitch new];
    [w _animateToOn:1 withDuration:.2 sendAction:1];
    FELT("light ", 1);
    [w _animateToOn:1 withDuration:.2 sendAction:1]; // moved a little and let go
    [w _animateToOn:0 withDuration:.2 sendAction:0]; // by the app
    FELT("", 2);

    UISlider *s = [UISlider new];
    s->frame.size = (CGPoint){280, 23};
    s->tracking = 1;
    later(5);
    slide(s, 5);
    FELT("ready ", 1);
    for (float v = 5.1; v < 10; v += .1)
        slide(s, v);
    slide(s, 10);
    slide(s, 10);
    FELT("edge:30 ", 51);
    slide(s, 5);
    slide(s, 0);
    FELT("edge:60 ", 2);
    s->tracking = 0; // the volume buttons move it, too
    slide(s, 5);
    slide(s, 10);
    FELT("", 2);

    UIPickerTableView *wheel = [UIPickerTableView new];
    wheel->window = window;
    [wheel setContentOffset:(CGPoint){0, 0}];
    [wheel setContentOffset:(CGPoint){0, 440}]; // set by the app
    FELT("", 2);
    for (wheel->moving = 1; wheel->moving < 3; wheel->moving++)
        for (int y = 0; y <= 88; y++)
            [wheel setContentOffset:(CGPoint){0, y}];
    FELT("selection selection selection selection selection selection ", 178);
    wheel->window = 0;
    [wheel setContentOffset:(CGPoint){0, 440}];
    FELT("", 1);
    UITableViewIndex *index = [UITableViewIndex new];
    for (index->wanted = 0; index->wanted < 3; index->wanted++)
        for (int i = 0; i < 3; i++)
            [index _selectSectionForTouch:0 withEvent:0];
    FELT("selection selection ", 9);
    UITableView *table = [UITableView new];
    table->window = window;
    table->moving = 1;
    [table setContentOffset:(CGPoint){0, 0}];
    [table setContentOffset:(CGPoint){0, 440}]; // only the wheels are felt
    FELT("", 2);
    [table _beginReorderingForCell:0];
    FELT("grab ", 1);
    [table addGap];
    [table _endReorderingForCell:0 wasCancelled:0 animated:1];
    FELT("slot drop ", 2);

    UIGestureRecognizer *pinch = [UIGestureRecognizer new];
    table->bouncing = 1;
    pinch->state = 2;
    [table handlePinch:pinch];
    FELT("", 1);
    pinch->state = 3;
    [table handlePinch:pinch];
    FELT("zoom ", 1);
    table->bouncing = 0;
    [table handlePinch:pinch];
    FELT("", 1);
}
static UILongPressGestureRecognizer *pressed_long(void) {
    UILongPressGestureRecognizer *press = [UILongPressGestureRecognizer new];
    later(5);
    [press enoughTimeElapsed:0];
    later(.05);
    return press;
}
static void menus(void) {
    UICalloutBar *bar = [UICalloutBar new];
    UIActionSheet *sheet = [UIActionSheet new];
    [bar appear];
    sheet->window = window;
    [sheet didMoveToWindow];
    FELT("", 2);
    pressed_long();
    FELT("", 1);
    [bar appear];
    [sheet didMoveToWindow];
    FELT("menu ", 2);
    pressed_long();
    [sheet didMoveToWindow];
    FELT("menu ", 2);
    pressed_long();
    later(1);
    [bar appear];
    FELT("", 2);
    pressed_long();
    sheet->window = 0; // it goes
    [sheet didMoveToWindow];
    FELT("", 2);
    // The loupe, and then its menu at once
    for (int web = 0; web < 2; web++) {
        id text = web ? [UIWebSelectionAssistant new] : [UITextInteractionAssistant new];
        UILongPressGestureRecognizer *press = pressed_long();
        for (press->state = 1; press->state < 4; press->state++)
            web ? [text makeWebSelection:press] : [text loupeGesture:press];
        [bar appear];
        FELT("loupe ", 5);
    }
    [[UIApplication sharedApplication] _showEditAlertViewWithUndoManager:0 window:0];
    FELT("warning ", 1);
}
static void typing(void) {
    UIKeyboardLayoutStar *keys = [UIKeyboardLayoutStar new];
    [keys touchDown:0];
    later(.1);
    [keys touchUp:0];
    FELT("key ", 2);
    [keys touchDown:0];
    later(.5);
    [keys showPopupVariantsForKey:[keys activeKey]];
    [keys showPopupVariantsForKey:[keys activeKey]];
    [keys showPopupVariantsForKey:0];
    FELT("key selection ", 4);
    for (keys->finger = 0; keys->finger < 3; keys->finger++)
        for (int i = 0; i < 4; i++)
            [keys touchDragged:0];
    FELT("selection selection ", 12);
    [keys touchUp:0];
    [keys touchDragged:0];
    FELT("keyup ", 2);
    [keys touchDown:0];
    keys->finger = 7;
    [keys touchDragged:0]; // without accents
    [keys showPopupVariantsForKey:[keys activeKey]];
    keys->lets_go = 1; // and the key is gone afterwards
    keys->finger = 8;
    [keys touchDragged:0];
    FELT("key selection ", 4);
    // Holding delete
    [keys touchDown:0];
    for (int i = 0; i < 3; i++) {
        later(.1);
        [[UIKeyboardImpl new] handleAutoDelete];
    }
    later(.1);
    [keys touchUp:0];
    FELT("key key:69 key:69 key:69 ", 5);
    UIKeyboardMenuView *globe = [UIKeyboardMenuView new];
    globe->m_table = [UITableView new];
    globe->m_table->chosen = -1;
    [globe show];
    FELT("selection ", 1);
    for (globe->wanted = 0; globe->wanted < 2; globe->wanted++)
        for (int i = 0; i < 3; i++)
            [globe updateSelectionWithPoint:(CGPoint){1, 1}];
    FELT("selection selection ", 6);
}
static void springboard(void) {
    SBIconController *icons = [SBIconController new];
    [icons setIsEditing:1];
    [icons setIsEditing:1];
    FELT("medium ", 2);
    [icons setIsEditing:0];
    [[SBIconView new] setIsGrabbed:1];
    [[SBIconView new] setIsGrabbed:0];
    FELT("", 3);
    later(5);
    [[SBDeviceLockViewWithKeypad new] phonePad:0 keyDown:'1'];
    [[SBDeviceLockViewWithKeypad new] phonePad:0 keyDown:'2'];
    [[SBAwayView new] deviceUnlockFailed];
    FELT("ready key key passcode ", 3);

    SBAwayLockBar *bar = [SBAwayLockBar new];
    bar->frame.size = (CGPoint){280, 50};
    for (int i = 0; i < 13; i++) {
        later(1 / 60.);
        [bar knobDragged:i < 10 ? i / 10.f : 1];
    }
    FELT("edge:60 ", 13);
    [bar knobDragged:.99];
    later(1);
    [bar knobDragged:1];
    [bar knobDragged:.5];
    [bar knobDragged:0]; // it goes back
    FELT("edge:30 ", 4);

    SBBulletinListController *list = [SBBulletinListController new];
    later(5);
    static const int way[] = {0, 100, 200, 400, 480, 460, 480, 480, 300, 0};
    for (int i = 0; i < 10; i++)
        [list positionListViewAtY:way[i]];
    FELT("ready sheet ", 10);
    later(5);
    static const int almost[] = {200, 450, 300, 0};
    for (int i = 0; i < 4; i++)
        [list positionListViewAtY:almost[i]];
    FELT("ready ", 4);

    SBAssistantController *siri = [SBAssistantController new];
    ACAssistantController *talk = [ACAssistantController new];
#define ASK [siri uiPluginWantsActivation:0 forEvent:1 revealMode:1 completion:0]
    opens = 0;
    if (ASK)
        faults++;
    [talk assistantConnectionSpeechRecordingDidEnd:0];
    FELT("", 2);
    opens = 1;
    if (!ASK)
        faults++;
    later(.5);
    [talk assistantConnectionSpeechRecordingDidBegin:0];
    FELT("siri ", 2);
    later(4);
    [talk assistantConnectionSpeechRecordingDidEnd:0];
    [talk assistantConnectionSpeechRecordingDidBegin:0]; // the next question
    FELT("siri siri ", 2);
    ASK;
    FELT("siri ", 1);
    muted = 1;
    later(4);
    ASK;
    [talk assistantConnectionSpeechRecordingDidEnd:0];
    FELT("", 2);
    muted = 0;
}
static void apps(void) {
    EKEventGestureController *calendar = [EKEventGestureController new];
    UIGestureRecognizer *press = [UIGestureRecognizer new];
    calendar->dragged = window;
    for (press->state = 1; press->state < 4; press->state++)
        [calendar _longPress:press];
    FELT("grab drop ", 3);
    calendar->dragged = 0; // nothing there that can be moved
    for (press->state = 1; press->state < 5; press->state++)
        [calendar _longPress:press];
    FELT("", 4);
    for (press->state = 1; press->state < 4; press->state++)
        [[MapViewController new] _handleLongPress:press];
    FELT("medium ", 3);
    CompassController *compass = [CompassController new];
    for (int i = 20; i < 65; i++)
        [compass setCompassHeading:i animated:1];
    FELT("medium medium ", 45);
    MPDetailSlider *song = [MPDetailSlider new];
    for (song->wanted = 0; song->wanted < 3; song->wanted++)
        for (int i = 0; i < 3; i++)
            [song continueTrackingWithTouch:0 withEvent:0];
    FELT("selection selection ", 9);
    PLCameraVideoSwitch *film = [PLCameraVideoSwitch new];
    [film endTrackingWithTouch:0 withEvent:0];
    film->wanted = 1;
    [film endTrackingWithTouch:0 withEvent:0];
    FELT("selection ", 2);
}
static void asked_for(void) {
    Class impact = objc_getClass("UIImpactFeedbackGenerator"), choice = objc_getClass("UISelectionFeedbackGenerator"),
          note = objc_getClass("UINotificationFeedbackGenerator");
    later(5);
    [[choice new] prepare];
    [[choice new] selectionChanged];
    FELT("ready selection ", 0);
    for (int i = -1; i < 6; i++)
        [[[impact alloc] initWithStyle:i] impactOccurred];
    [[impact new] impactOccurred];
    FELT("light medium heavy soft rigid medium ", 0);
    id soft = [[impact alloc] initWithStyle:3];
    static const float hard[] = {.5, 0, -1, 1.5, 0.0 / 0.0, .004, .255, 1};
    for (int i = 0; i < 8; i++)
        [soft impactOccurredWithIntensity:hard[i]];
    FELT("soft:50 soft soft:26 soft ", 0);
    for (int i = -1; i < 4; i++)
        [[note new] notificationOccurred:i];
    FELT("success warning error ", 0);
    for (unsigned i = 1500; i < 1530; i++)
        is_tap(i);
    FELT("peek pop nope ", 0);
    app_state = 1; // a call comes in, but the app can still be seen
    [soft impactOccurred];
    FELT("soft ", 0);
    app_state = 2;
    later(5);
    [soft prepare];
    [soft impactOccurred];
    [[choice new] selectionChanged];
    [[note new] notificationOccurred:0];
    if (!is_tap(1519))
        faults++;
    FELT("", 0);
    app_state = 0;
    if ([[UIDevice new] _feedbackSupportLevel] != 2)
        faults++, printf("no support level\n");
    // A method with other types than expected is left alone, and a class that isn't there is no problem
    void *before = 0;
    hook("Odd", @selector(number:), "v12@0:4@8", undo, &before);
    hook("Odd", @selector(nothing:), "v12@0:4@8", undo, &before);
    hook("Nobody", @selector(number:), "v12@0:4i8", undo, &before);
    [[Odd new] number:1];
    FELT("", 1);
    if (before)
        faults++, printf("hooked something else\n");
}

// The finished library, laid out in memory as on the phone. A replaced function changes one word and nothing else.
static void imports(const char *path) {
    static _Alignas(16384) uint8_t file[1 << 20], room[1 << 20], before[1 << 20];
    FILE *f = fopen(path, "rb");
    const struct mach_header *h = (const void *)file;
    if (!f || !fread(file, 1, sizeof file, f) || h->magic != MH_MAGIC) {
        faults++, printf("can't read %s\n", path);
        return;
    }
    fclose(f);
    const struct load_command *c = (const void *)(h + 1);
    for (unsigned i = 0; i < h->ncmds; i++, c = (const void *)((const char *)c + c->cmdsize)) {
        const struct segment_command *s = (const void *)c;
        if (c->cmd == LC_SEGMENT)
            memcpy(room + s->vmaddr, file + s->fileoff, s->filesize);
    }
    static const struct {
        const char *name;
        int words;
    } tries[] = {{"_notify_post", 1}, {"_notify_set_state", 1}, {"_notify", 0}, {"_AudioServicesPlaySystemSound", 0}};
    for (int t = 0; t < 4; t++) {
        memcpy(before, room, sizeof room);
        replace((const void *)room, (intptr_t)room, tries[t].name, sound);
        int words = 0, right = 0;
        for (unsigned i = 0; i < sizeof room; i += 4)
            if (memcmp(room + i, before + i, 4)) {
                words++;
                right += *(uint32_t *)(room + i) == (uint32_t)(uintptr_t)sound;
            }
        if (words != tries[t].words || right != words)
            faults++, printf("%s: %d words changed, %d of them right\n", tries[t].name, words, right);
    }
}

int main(int count, char **names) {
    starting();
    controls();
    menus();
    typing();
    springboard();
    apps();
    asked_for();
    for (int i = 1; i < count; i++)
        imports(names[i]);
    printf("%d faults\n", faults);
    return faults != 0;
}
