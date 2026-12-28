// Taps from the Taptic Engine for controls and actions, in every app, at the places where newer versions of iOS have
// them. This part only says what happens. The player in mediaserverd (ondevice/d10/Haptic.c) knows how each one feels
// and whether it's switched on in Settings > Sounds.
// It's built without an iOS SDK, so this declares what it uses.
typedef signed char BOOL;
typedef struct { float x, y; } CGPoint;
typedef struct objc_method *Method;
typedef void (*IMP)(void);

extern Class objc_getClass(const char *), object_getClass(id);
extern Method class_getInstanceMethod(Class, SEL);
extern BOOL class_addMethod(Class, SEL, IMP, const char *);
extern IMP method_getImplementation(Method), method_setImplementation(Method, IMP);
extern const char *method_getTypeEncoding(Method);
extern id objc_getAssociatedObject(id, const void *);
extern void objc_setAssociatedObject(id, const void *, id, unsigned long);
extern int strcmp(const char *, const char *);
extern unsigned notify_post(const char *);
extern double CFAbsoluteTimeGetCurrent(void);

@interface NSObject
+ (id)sharedInstance;
+ (id)numberWithInt:(int)value;
- (int)intValue;
- (BOOL)isKindOfClass:(Class)class;
- (id)view;
- (id)superview;
- (id)window;
- (id)allTouches;
- (id)anyObject;
- (int)phase;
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
- (BOOL)isGrabbed;
- (BOOL)isOn;
- (BOOL)isRingerMuted;
@end

#define FEEL(name) notify_post("com.skeuse.haptic." name)
enum { CHANGED = 1 << 12, BEGAN = 1, ENDED = 3, RETAIN = 1 };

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

// The engine needs 70 ms to start, so it does when a finger touches something that will need it
static void (*original_event)(id, SEL, id);
static void event(id window, SEL cmd, id event) {
    id touch = [[event allTouches] anyObject];
    if (touch && ![touch phase]) {
        static const char *const names[] = {"UISwitch", "UISlider", "UISegmentedControl", "UIPickerTableView", "UITableViewIndex",
                                            "UITableViewCellReorderControl", "UIPageControl", "SBIconView", "SBAwayLockBar"};
        id view = [touch view];
        for (int depth = 0; view && depth < 8; depth++, view = [view superview])
            for (unsigned i = 0; i < sizeof names / sizeof *names; i++)
                if (is(view, names[i])) {
                    FEEL("ready");
                    depth = 8;
                    break;
                }
    }
    original_event(window, cmd, event);
}

static void (*original_actions)(id, SEL, unsigned, id);
static void actions(id control, SEL cmd, unsigned events, id event) {
    if (events & CHANGED) {
        if (is(control, "UIRefreshControl")) {
            FEEL("light");
        } else if (is(control, "UISegmentedControl") || is(control, "UIPageControl")) {
            FEEL("selection");
        } else if (is(control, "UISlider") && [control isTracking]) {
            float value = [control value], low = [control minimumValue], high = [control maximumValue];
            int end = value <= low ? 1 : value >= high ? 2 : 0;
            if (differs(control, end) && end)
                FEEL("edge");
            else if (value < low + (high - low) / 8 || value > high - (high - low) / 8)
                FEEL("ready");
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

// A long press is only felt when it opens something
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
        FEEL("medium");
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

static void (*original_key)(id, SEL, id);
static void key(id keyboard, SEL cmd, id touch) {
    FEEL("key");
    original_key(keyboard, cmd, touch);
}

// The Home Screen and the Lock Screen
static double shaking;
static void (*original_editing)(id, SEL, BOOL);
static void editing(id icons, SEL cmd, BOOL edit) {
    BOOL before = [icons isEditing];
    original_editing(icons, cmd, edit);
    if (edit && !before) {
        shaking = CFAbsoluteTimeGetCurrent();
        FEEL("medium");
    }
}
static void (*original_grabbed)(id, SEL, BOOL);
static void grabbed(id icon, SEL cmd, BOOL grab) {
    BOOL before = [icon isGrabbed];
    original_grabbed(icon, cmd, grab);
    if (before == grab || CFAbsoluteTimeGetCurrent() - shaking < .5)
        return;
    if (grab)
        FEEL("grab");
    else
        FEEL("drop");
}
static void (*original_failed)(id, SEL);
static void failed(id view, SEL cmd) {
    FEEL("passcode");
    original_failed(view, cmd);
}
static void (*original_unlocked)(id, SEL, id, BOOL);
static void unlocked(id view, SEL cmd, id bar, BOOL freeze) {
    FEEL("edge");
    original_unlocked(view, cmd, bar, freeze);
}
static BOOL (*original_siri)(id, SEL, id, int, int, id);
static BOOL siri(id controller, SEL cmd, id plugin, int event, int mode, id completion) {
    BOOL opens = original_siri(controller, cmd, plugin, event, mode, completion);
    // With the sound off, iOS 6 vibrates by itself
    if (opens && ![[objc_getClass("SBMediaController") sharedInstance] isRingerMuted])
        FEEL("siri");
    return opens;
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
    hook("UIKeyboardLayoutStar", @selector(touchDown:), "v12@0:4@8", key, &original_key);
    hook("SBIconController", @selector(setIsEditing:), "v12@0:4c8", editing, &original_editing);
    hook("SBIconView", @selector(setIsGrabbed:), "v12@0:4c8", grabbed, &original_grabbed);
    hook("SBAwayView", @selector(deviceUnlockFailed), "v8@0:4", failed, &original_failed);
    hook("SBAwayView", @selector(lockBarUnlocked:freezeKnobInLockedPosition:), "v16@0:4@8c12", unlocked, &original_unlocked);
    hook("SBAssistantController", @selector(uiPluginWantsActivation:forEvent:revealMode:completion:), "c24@0:4@8i12i16@?20", siri,
         &original_siri);
}
