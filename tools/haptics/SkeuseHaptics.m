// Taps from the Taptic Engine for controls and actions, in every app, at the places where newer versions of iOS have
// them, and at the end the classes and numbers that newer apps and tweaks use for taps of their own. This part only says
// what happens. The player in mediaserverd (ondevice/d10/Haptic.c) knows how each one feels and whether it's switched on
// in Settings > Sounds.
// It's built without an iOS SDK, so this declares what it uses.
#include "../ondevice/d10/imports.h"
#include "haptic_logic.h"
typedef signed char BOOL;
typedef struct { float x, y; } CGPoint;
typedef struct { CGPoint origin, size; } CGRect;
typedef struct objc_method *Method;
typedef void (*IMP)(void);

extern Class objc_getClass(const char *), object_getClass(id);
extern Method class_getInstanceMethod(Class, SEL);
extern BOOL class_addMethod(Class, SEL, IMP, const char *);
extern IMP method_getImplementation(Method), method_setImplementation(Method, IMP);
extern const char *method_getTypeEncoding(Method);
extern id objc_getAssociatedObject(id, const void *);
extern void objc_setAssociatedObject(id, const void *, id, unsigned long);
extern void *object_getInstanceVariable(id, const char *, void **);
extern unsigned notify_post(const char *), notify_register_check(const char *, int *), notify_set_state(int, unsigned long long);
extern double CFAbsoluteTimeGetCurrent(void);
extern char _dispatch_main_q;
extern unsigned long long dispatch_time(unsigned long long, long long);
extern void dispatch_after_f(unsigned long long, void *, void *, void (*)(void *));
extern void *dlsym(void *, const char *);
extern int dladdr(const void *, void *);
extern void _dyld_register_func_for_add_image(void (*)(const struct mach_header *, intptr_t));

__attribute__((objc_root_class)) @interface NSObject {
    Class isa;
}
- (id)init;
+ (id)sharedInstance;
+ (id)sharedApplication;
+ (id)numberWithInt:(int)value;
- (int)intValue;
- (BOOL)isKindOfClass:(Class)class;
- (id)view;
- (id)superview;
- (id)window;
- (id)allTouches;
- (id)anyObject;
- (int)phase;
- (CGPoint)locationInView:(id)view;
- (CGRect)bounds;
- (int)state;
- (int)selectedSection;
- (float)value;
- (float)minimumValue;
- (float)maximumValue;
- (float)rowHeight;
- (BOOL)isTracking;
- (BOOL)isDragging;
- (BOOL)isDecelerating;
- (BOOL)isZoomBouncing;
- (BOOL)isEditing;
- (BOOL)isOn;
- (id)activeKey;
- (int)stateForKey:(id)key;
- (int)highlightedVariantIndex;
- (id)indexPathForSelectedRow;
- (int)row;
- (float)listViewHeight;
- (BOOL)isRingerMuted;
- (id)draggingView;
- (int)applicationState;
@end

#define FEEL(name) notify_post("com.skeuse.haptic." name)
enum { CHANGED = 1 << 12, BEGAN = 1, ENDED = 3, RETAIN = 1, ACCENTS = 16, BACKGROUND = 2 };

// A weaker one: the player finds the percentage in the notification's state
typedef struct {
    const char *name;
    int token;
} Feel;
static Feel edge = {"com.skeuse.haptic.edge", -1};
static void feel(Feel *f, int percent) {
    if (percent < 100 && (f->token >= 0 || !notify_register_check(f->name, &f->token)))
        notify_set_state(f->token, percent);
    notify_post(f->name);
}

static BOOL is(id object, const char *class) {
    Class c = objc_getClass(class);
    return c && [object isKindOfClass:c];
}
// Remembers a number with an object. Says whether it's a new one.
static BOOL differs(id object, int value) {
    static char key;
    id old = objc_getAssociatedObject(object, &key);
    if (old && [old intValue] == value)
        return 0;
    objc_setAssociatedObject(object, &key, [objc_getClass("NSNumber") numberWithInt:value], RETAIN);
    return old != 0;
}

static void hook(const char *class, SEL name, const char *types, void *code, void *original) {
    Class c = objc_getClass(class);
    Method m = c ? class_getInstanceMethod(c, name) : 0;
    if (!m || strcmp(method_getTypeEncoding(m), types))
        return;
    *(IMP *)original = method_getImplementation(m);
    if (!class_addMethod(c, name, (IMP)code, types)) // it was inherited
        method_setImplementation(m, (IMP)code);
}

// The engine needs 70 ms to start, and then stays awake for two seconds
static void ready(void) {
    static double last;
    double now = CFAbsoluteTimeGetCurrent();
    if (now - last > 1 || now < last) {
        last = now;
        FEEL("ready");
    }
}
// So it starts when a finger touches something that will need it, and when a finger rests: soon that opens a menu or the
// loupe, or makes the icons wiggle
static unsigned long touches;
static BOOL resting;
static void rests(void *touch) {
    if (resting && (unsigned long)touch == touches) {
        resting = 0;
        ready();
    }
}
static void (*original_event)(id, SEL, id);
static void event(id window, SEL cmd, id event) {
    static CGPoint down;
    id touch = [[event allTouches] anyObject];
    if (touch && ![touch phase]) {
        static const char *const names[] = {"UISwitch", "UISlider", "UIPickerTableView", "UITableViewIndex",
                                            "UITableViewCellReorderControl", "PLCameraVideoSwitch", "TPBottomLockBar"};
        id view = [touch view];
        for (int depth = 0; view && depth < 8; depth++, view = [view superview])
            for (unsigned i = 0; i < sizeof names / sizeof *names; i++)
                if (is(view, names[i])) {
                    ready();
                    depth = 8;
                    break;
                }
        down = [touch locationInView:0];
        resting = 1;
        dispatch_after_f(dispatch_time(0, 300000000), &_dispatch_main_q, (void *)++touches, rests);
    } else if (touch && resting) {
        CGPoint at = [touch locationInView:0];
        float x = at.x - down.x, y = at.y - down.y;
        resting = [touch phase] < 3 && x * x + y * y < 100; // still down, within the 10 points of a long press
    }
    original_event(window, cmd, event);
}

static void (*original_actions)(id, SEL, unsigned, id);
static void actions(id control, SEL cmd, unsigned events, id event) {
    if (events & CHANGED) {
        if (is(control, "UIRefreshControl")) {
            FEEL("light");
        } else if (is(control, "UISlider") && [control isTracking]) {
            static Slide slide;
            float value = [control value], low = [control minimumValue], high = [control maximumValue];
            float at = high > low ? (value - low) / (high - low) * [control bounds].size.x : 0;
            int hard = slide_moves(&slide, control, at, value <= low ? 1 : value >= high ? 2 : 0, CFAbsoluteTimeGetCurrent());
            if (hard)
                feel(&edge, hard);
            else
                ready();
        }
    }
    original_actions(control, cmd, events, event);
}

// A switch only sends its action after its animation. By then it's too late for a tap.
static void (*original_animate)(id, SEL, BOOL, float, BOOL);
static void animate(id control, SEL cmd, BOOL on, float duration, BOOL byHand) {
    if (byHand && [control isOn] != on)
        FEEL("light");
    original_animate(control, cmd, on, duration, byHand);
}

static void (*original_offset)(id, SEL, CGPoint);
static void offset(id wheel, SEL cmd, CGPoint point) {
    original_offset(wheel, cmd, point);
    float height = [wheel rowHeight];
    if (height < 1)
        return;
    if (differs(wheel, (int)(point.y / height + 1000.5f)) && [wheel window] &&
        ([wheel isTracking] || [wheel isDragging] || [wheel isDecelerating]))
        FEEL("selection");
}

static void (*original_section)(id, SEL, id, id);
static void section(id index, SEL cmd, id touch, id event) {
    int before = [index selectedSection];
    original_section(index, cmd, touch, event);
    if ([index selectedSection] != before)
        FEEL("selection");
}

static BOOL lifting;
static void (*original_begin)(id, SEL, id);
static void begin(id table, SEL cmd, id cell) {
    lifting = 1;
    original_begin(table, cmd, cell);
    lifting = 0;
    FEEL("grab");
}
static void (*original_gap)(id, SEL, id);
static void gap(id rows, SEL cmd, id path) {
    original_gap(rows, cmd, path);
    if (!lifting)
        FEEL("slot");
}
static void (*original_end)(id, SEL, id, BOOL, BOOL);
static void end(id table, SEL cmd, id cell, BOOL cancelled, BOOL animated) {
    original_end(table, cmd, cell, cancelled, animated);
    FEEL("drop");
}

static void (*original_pinch)(id, SEL, id);
static void pinch(id view, SEL cmd, id recognizer) {
    original_pinch(view, cmd, recognizer);
    if ([recognizer state] == ENDED && [view isZoomBouncing])
        FEEL("zoom");
}

// A long press is only felt when it opens a menu
static double pressed;
static void (*original_elapsed)(id, SEL, id);
static void elapsed(id recognizer, SEL cmd, id timer) {
    int before = [recognizer state];
    if (!before)
        pressed = CFAbsoluteTimeGetCurrent();
    original_elapsed(recognizer, cmd, timer);
}
static void opened(void) {
    if (CFAbsoluteTimeGetCurrent() - pressed < .4) {
        pressed = 0;
        FEEL("menu");
    }
}
static void (*original_appear)(id, SEL);
static void appear(id bar, SEL cmd) {
    original_appear(bar, cmd);
    opened();
}
static void (*original_window)(id, SEL);
static void sheet(id view, SEL cmd) {
    original_window(view, cmd);
    if ([view window])
        opened();
}

// Text: the loupe is felt when it comes, and not again when it leaves its menu behind
static void looks(id recognizer) {
    if ([recognizer state] == BEGAN) {
        pressed = 0;
        FEEL("loupe");
    }
}
static void (*original_loupe)(id, SEL, id), (*original_web_loupe)(id, SEL, id);
static void loupe(id text, SEL cmd, id recognizer) {
    looks(recognizer);
    original_loupe(text, cmd, recognizer);
}
static void web_loupe(id text, SEL cmd, id recognizer) {
    looks(recognizer);
    original_web_loupe(text, cmd, recognizer);
}
static void (*original_undo)(id, SEL, id, id);
static void undo(id app, SEL cmd, id manager, id window) {
    FEEL("warning"); // shaken
    original_undo(app, cmd, manager, window);
}

// The keyboard. Letting go of a key is only felt after a longer press.
static double typed;
static void (*original_key)(id, SEL, id), (*original_key_up)(id, SEL, id);
static void key(id keyboard, SEL cmd, id touch) {
    typed = CFAbsoluteTimeGetCurrent();
    FEEL("key");
    original_key(keyboard, cmd, touch);
}
static void key_up(id keyboard, SEL cmd, id touch) {
    if (CFAbsoluteTimeGetCurrent() - typed >= .2)
        FEEL("keyup");
    original_key_up(keyboard, cmd, touch);
}
static void (*original_repeat)(id, SEL);
static void repeat(id keyboard, SEL cmd) {
    static Feel key = {"com.skeuse.haptic.key", -1};
    typed = CFAbsoluteTimeGetCurrent();
    feel(&key, 69);
    original_repeat(keyboard, cmd);
}
// Holding a key offers its accents, holding the globe offers the keyboards. That and every step through them is felt.
static void (*original_accents)(id, SEL, id), (*original_dragged)(id, SEL, id);
static void accents(id keyboard, SEL cmd, id key) {
    BOOL before = key && [keyboard stateForKey:key] == ACCENTS;
    original_accents(keyboard, cmd, key);
    if (key && !before && [keyboard stateForKey:key] == ACCENTS)
        FEEL("selection");
}
static void dragged(id keyboard, SEL cmd, id touch) {
    id key = [keyboard activeKey];
    BOOL open = key && [keyboard stateForKey:key] == ACCENTS;
    int before = open ? [key highlightedVariantIndex] : 0;
    original_dragged(keyboard, cmd, touch);
    if (open && [keyboard activeKey] == key && [key highlightedVariantIndex] != before)
        FEEL("selection");
}
static void (*original_show)(id, SEL), (*original_point)(id, SEL, CGPoint);
static void show(id menu, SEL cmd) {
    original_show(menu, cmd);
    FEEL("selection");
}
static int row(id menu) {
    id table = 0;
    object_getInstanceVariable(menu, "m_table", (void **)&table);
    id path = [table indexPathForSelectedRow];
    return path ? [path row] : -1;
}
static void point(id menu, SEL cmd, CGPoint finger) {
    int before = row(menu);
    original_point(menu, cmd, finger);
    if (row(menu) != before)
        FEEL("selection");
}

// The Home Screen and the Lock Screen
static void (*original_editing)(id, SEL, BOOL);
static void editing(id icons, SEL cmd, BOOL edit) {
    BOOL before = [icons isEditing];
    original_editing(icons, cmd, edit);
    if (edit && !before)
        FEEL("medium");
}
static void (*original_digit)(id, SEL, id, BOOL);
static void digit(id view, SEL cmd, id pad, BOOL key) {
    ready(); // it may be the last one, and wrong
    FEEL("key");
    original_digit(view, cmd, pad, key);
}
static void (*original_failed)(id, SEL);
static void failed(id view, SEL cmd) {
    FEEL("passcode");
    original_failed(view, cmd);
}
// Everything that slides to unlock, to answer or to switch off
static void (*original_knob)(id, SEL, float);
static void knob(id bar, SEL cmd, float part) {
    static Slide slide;
    original_knob(bar, cmd, part);
    int hard = slide_moves(&slide, bar, part * [bar bounds].size.x, part >= .999f ? 2 : 0, CFAbsoluteTimeGetCurrent());
    if (hard)
        feel(&edge, hard);
}
static void (*original_list)(id, SEL, float);
static void list(id notifications, SEL cmd, float y) {
    static int sheet;
    original_list(notifications, cmd, y);
    float height = [notifications listViewHeight];
    int moves = sheet_moves(&sheet, height > 0 ? y / height : 0);
    if (moves == SHEET_READY)
        ready();
    else if (moves == SHEET_LANDS)
        FEEL("sheet");
}
// Siri taps when it starts to listen and when it has heard enough. With the sound off, iOS 6 vibrates by itself.
static double opened_siri;
static void listens(void) {
    if (![[objc_getClass("SBMediaController") sharedInstance] isRingerMuted])
        FEEL("siri");
}
static void (*original_hears)(id, SEL, id), (*original_heard)(id, SEL, id);
static void hears(id siri, SEL cmd, id connection) {
    if (CFAbsoluteTimeGetCurrent() - opened_siri > 3)
        listens();
    original_hears(siri, cmd, connection);
}
static void heard(id siri, SEL cmd, id connection) {
    listens();
    original_heard(siri, cmd, connection);
}
static BOOL (*original_siri)(id, SEL, id, int, int, id);
static BOOL siri(id controller, SEL cmd, id plugin, int event, int mode, id completion) {
    BOOL opens = original_siri(controller, cmd, plugin, event, mode, completion);
    if (!opens)
        return 0;
    opened_siri = CFAbsoluteTimeGetCurrent();
    listens();
    // This part of Siri is only loaded now
    if (!original_hears)
        hook("ACAssistantController", @selector(assistantConnectionSpeechRecordingDidBegin:), "v12@0:4@8", hears, &original_hears);
    if (!original_heard)
        hook("ACAssistantController", @selector(assistantConnectionSpeechRecordingDidEnd:), "v12@0:4@8", heard, &original_heard);
    return opens;
}

// Single apps: an event in Calendar that is moved, a pin in Maps, the compass, the scrubbing speed, photo or video
static void (*original_move)(id, SEL, id);
static void move(id calendar, SEL cmd, id recognizer) {
    static BOOL lifted;
    original_move(calendar, cmd, recognizer);
    int state = [recognizer state];
    if (state == BEGAN && [calendar draggingView]) {
        lifted = 1;
        FEEL("grab");
    } else if (state >= ENDED && lifted) {
        lifted = 0;
        FEEL("drop");
    }
}
static void (*original_pin)(id, SEL, id);
static void pin(id map, SEL cmd, id recognizer) {
    if ([recognizer state] == BEGAN)
        FEEL("medium");
    original_pin(map, cmd, recognizer);
}
static void (*original_heading)(id, SEL, double, BOOL);
static void heading(id compass, SEL cmd, double degrees, BOOL animated) {
    static Needle needle;
    original_heading(compass, cmd, degrees, animated);
    if (needle_moves(&needle, degrees))
        FEEL("medium");
}
static int speed(id slider) {
    void *value = 0;
    object_getInstanceVariable(slider, "_scrubValue", &value);
    return (int)(intptr_t)value;
}
static BOOL (*original_scrub)(id, SEL, id, id);
static BOOL scrub(id slider, SEL cmd, id touch, id event) {
    int before = speed(slider);
    BOOL goes_on = original_scrub(slider, cmd, touch, event);
    if (speed(slider) != before)
        FEEL("selection");
    return goes_on;
}
static void (*original_camera)(id, SEL, id, id);
static void camera(id control, SEL cmd, id touch, id event) {
    BOOL before = [control isOn];
    original_camera(control, cmd, touch, event);
    if ([control isOn] != before)
        FEEL("selection");
}

// ---- Taps that apps ask for. These classes came with iOS 10, "soft" and "rigid" with iOS 13. Only an app that can be
// seen is felt.
static BOOL hidden(void) {
    return [[objc_getClass("UIApplication") sharedApplication] applicationState] == BACKGROUND;
}
@interface UIFeedbackGenerator : NSObject
@end
@interface UIImpactFeedbackGenerator : UIFeedbackGenerator {
    int style;
}
@end
@interface UISelectionFeedbackGenerator : UIFeedbackGenerator
@end
@interface UINotificationFeedbackGenerator : UIFeedbackGenerator
@end

@implementation UIFeedbackGenerator
- (void)prepare {
    if (!hidden())
        ready();
}
@end
@implementation UIImpactFeedbackGenerator
- (id)initWithStyle:(int)wanted {
    if ((self = [super init]))
        style = wanted;
    return self;
}
- (id)init {
    return [self initWithStyle:1];
}
- (void)impactOccurredWithIntensity:(float)intensity {
    static Feel styles[] = {{"com.skeuse.haptic.light", -1}, {"com.skeuse.haptic.medium", -1}, {"com.skeuse.haptic.heavy", -1},
                            {"com.skeuse.haptic.soft", -1}, {"com.skeuse.haptic.rigid", -1}};
    int percent = intensity >= 1 ? 100 : intensity > 0 ? intensity * 100 + .5f : 0;
    if (percent && style >= 0 && style < 5 && !hidden())
        feel(&styles[style], percent);
}
- (void)impactOccurred {
    [self impactOccurredWithIntensity:1];
}
@end
@implementation UISelectionFeedbackGenerator
- (void)selectionChanged {
    if (!hidden())
        FEEL("selection");
}
@end
@implementation UINotificationFeedbackGenerator
- (void)notificationOccurred:(int)type {
    static const char *const names[] = {"com.skeuse.haptic.success", "com.skeuse.haptic.warning", "com.skeuse.haptic.error"};
    if (type >= 0 && type < 3 && !hidden())
        notify_post(names[type]);
}
@end
// What apps ask first: an iPhone 7 has a Taptic Engine of the second kind
static int support(id device, SEL cmd) {
    return 2;
}

// AudioServicesPlaySystemSound knows three taps since the iPhone 6s. iOS 6 ignores their numbers.
static void (*play_sound)(unsigned), (*play_alert)(unsigned);
static BOOL is_tap(unsigned number) {
    static const char *const names[] = {"com.skeuse.haptic.peek", "com.skeuse.haptic.pop", "com.skeuse.haptic.nope"};
    if (number < 1519 || number > 1521)
        return 0;
    if (!hidden())
        notify_post(names[number - 1519]);
    return 1;
}
static void sound(unsigned number) {
    if (!is_tap(number))
        play_sound(number);
}
static void alert(unsigned number) {
    if (!is_tap(number))
        play_alert(number);
}
// Only programs that don't belong to iOS 6 can know them: apps from the store and tweaks
static void loaded(const struct mach_header *header, intptr_t slide) {
    if ((uintptr_t)header - 0x30000000 < 0x10000000) // iOS 6's libraries
        return;
    struct {
        const char *path;
        void *base;
        const char *name;
        void *symbol;
    } info;
    if (!dladdr(header, &info) || !strncmp(info.path, "/System/", 8) || !strncmp(info.path, "/usr/", 5) ||
        !strncmp(info.path, "/Applications/", 14))
        return;
    if (!play_sound || !play_alert) {
        play_sound = dlsym((void *)-2, "AudioServicesPlaySystemSound");
        play_alert = dlsym((void *)-2, "AudioServicesPlayAlertSound");
    }
    if (!play_sound || !play_alert)
        return;
    replace(header, slide, "_AudioServicesPlaySystemSound", sound);
    replace(header, slide, "_AudioServicesPlayAlertSound", alert);
}

__attribute__((constructor)) static void start(void) {
    hook("UIWindow", @selector(sendEvent:), "v12@0:4@8", event, &original_event);
    hook("UIControl", @selector(_sendActionsForEvents:withEvent:), "v16@0:4i8@12", actions, &original_actions);
    hook("UISwitch", @selector(_animateToOn:withDuration:sendAction:), "v20@0:4c8f12c16", animate, &original_animate);
    hook("UIPickerTableView", @selector(setContentOffset:), "v16@0:4{CGPoint=ff}8", offset, &original_offset);
    hook("UITableViewIndex", @selector(_selectSectionForTouch:withEvent:), "v16@0:4@8@12", section, &original_section);
    hook("UITableView", @selector(_beginReorderingForCell:), "v12@0:4@8", begin, &original_begin);
    hook("UITableViewRowData", @selector(addReorderGapFromIndexPath:), "v12@0:4@8", gap, &original_gap);
    hook("UITableView", @selector(_endReorderingForCell:wasCancelled:animated:), "v20@0:4@8c12c16", end, &original_end);
    hook("UIScrollView", @selector(handlePinch:), "v12@0:4@8", pinch, &original_pinch);
    hook("UILongPressGestureRecognizer", @selector(enoughTimeElapsed:), "v12@0:4@8", elapsed, &original_elapsed);
    hook("UICalloutBar", @selector(appear), "v8@0:4", appear, &original_appear);
    hook("UIActionSheet", @selector(didMoveToWindow), "v8@0:4", sheet, &original_window);
    hook("UITextInteractionAssistant", @selector(loupeGesture:), "v12@0:4@8", loupe, &original_loupe);
    hook("UIWebSelectionAssistant", @selector(makeWebSelection:), "v12@0:4@8", web_loupe, &original_web_loupe);
    hook("UIApplication", @selector(_showEditAlertViewWithUndoManager:window:), "v16@0:4@8@12", undo, &original_undo);
    hook("UIKeyboardLayoutStar", @selector(touchDown:), "v12@0:4@8", key, &original_key);
    hook("UIKeyboardLayoutStar", @selector(touchUp:), "v12@0:4@8", key_up, &original_key_up);
    hook("UIKeyboardLayoutStar", @selector(showPopupVariantsForKey:), "v12@0:4@8", accents, &original_accents);
    hook("UIKeyboardLayoutStar", @selector(touchDragged:), "v12@0:4@8", dragged, &original_dragged);
    hook("UIKeyboardImpl", @selector(handleAutoDelete), "v8@0:4", repeat, &original_repeat);
    hook("UIKeyboardMenuView", @selector(show), "v8@0:4", show, &original_show);
    hook("UIKeyboardMenuView", @selector(updateSelectionWithPoint:), "v16@0:4{CGPoint=ff}8", point, &original_point);
    hook("SBIconController", @selector(setIsEditing:), "v12@0:4c8", editing, &original_editing);
    hook("SBDeviceLockViewWithKeypad", @selector(phonePad:keyDown:), "v16@0:4@8c12", digit, &original_digit);
    hook("SBAwayView", @selector(deviceUnlockFailed), "v8@0:4", failed, &original_failed);
    hook("TPBottomLockBar", @selector(knobDragged:), "v12@0:4f8", knob, &original_knob);
    hook("SBBulletinListController", @selector(positionListViewAtY:), "v12@0:4f8", list, &original_list);
    hook("SBAssistantController", @selector(uiPluginWantsActivation:forEvent:revealMode:completion:), "c24@0:4@8i12i16@?20", siri,
         &original_siri);
    hook("EKEventGestureController", @selector(_longPress:), "v12@0:4@8", move, &original_move);
    if (objc_getClass("SearchPinsManager")) // other apps have a MapViewController, too
        hook("MapViewController", @selector(_handleLongPress:), "v12@0:4@8", pin, &original_pin);
    hook("CompassController", @selector(setCompassHeading:animated:), "v20@0:4d8c16", heading, &original_heading);
    hook("MPDetailSlider", @selector(continueTrackingWithTouch:withEvent:), "c16@0:4@8@12", scrub, &original_scrub);
    hook("PLCameraVideoSwitch", @selector(endTrackingWithTouch:withEvent:), "v16@0:4@8@12", camera, &original_camera);

    Class device = objc_getClass("UIDevice");
    if (device)
        class_addMethod(device, @selector(_feedbackSupportLevel), (IMP)support, "i8@0:4");
    _dyld_register_func_for_add_image(loaded);
}
