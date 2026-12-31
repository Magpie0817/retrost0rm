// Swipe from the left edge to go back, like iOS 7 and later: the page follows the finger, the one before it waits
// underneath, and the bar's title and buttons change along with it, moving the way iOS 6 moves them. Toolbars at the bottom
// come and go with their page.
//
// While the finger is down, the navigation controller doesn't change: this only moves views and shows pictures of the
// bar. When it lets go, Core Animation carries everything the rest of the way, starting as fast as the finger was, so
// that part runs smoothly even if the app is busy. Going back is one ordinary popViewControllerAnimated:NO at the end,
// and letting go early leaves nothing behind.
// Nothing here waits for a CADisplayLink: it only fires in the common modes if it's given CoreFoundation's own
// kCFRunLoopCommonModes, not a string with the same letters, and it stops when the screen turns off. A swipe that
// waits for it can freeze the app. A plain timer looks after the swipe instead, and so does the end of every turn of the run loop.
// Where something looks different than expected, there's no swipe, and the back button works as always.
// It's built without an iOS SDK, so this declares what it uses.
#include "swipe_logic.h"

typedef signed char BOOL;
typedef struct { float x, y; } CGPoint;
typedef struct { float width, height; } CGSize;
typedef struct { CGPoint origin; CGSize size; } CGRect;
typedef struct { float top, left, bottom, right; } UIEdgeInsets;
typedef struct { unsigned long location, length; } NSRange;
typedef struct { float m11, m12, m13, m14, m21, m22, m23, m24, m31, m32, m33, m34, m41, m42, m43, m44; } CATransform3D;
typedef struct objc_method *Method;
typedef struct objc_ivar *Ivar;
typedef void (*IMP)(void);
typedef const struct __CFData *CFDataRef;
#define nil ((id)0)
#define YES ((BOOL)1)
#define NO ((BOOL)0)

extern Class objc_getClass(const char *), object_getClass(id);
extern SEL sel_registerName(const char *);
extern Method class_getInstanceMethod(Class, SEL), class_getClassMethod(Class, SEL);
extern IMP method_getImplementation(Method), method_setImplementation(Method, IMP), class_getMethodImplementation(Class, SEL);
extern const char *method_getTypeEncoding(Method);
extern Ivar class_getInstanceVariable(Class, const char *);
extern long ivar_getOffset(Ivar);
extern const char *ivar_getTypeEncoding(Ivar);
extern int strcmp(const char *, const char *), strncmp(const char *, const char *, unsigned long);
extern char *strstr(const char *, const char *);
extern unsigned long strlen(const char *);
extern void *memset(void *, int, unsigned long);
extern int open(const char *, int, ...), close(int);
extern long read(int, void *, unsigned long);
extern const char *_dyld_get_image_name(unsigned);
extern const void *_dyld_get_image_header(unsigned);
typedef struct { const char *file; const void *start; const char *name; const void *address; } Origin;
extern int dladdr(const void *, Origin *);
extern unsigned notify_register_check(const char *, int *), notify_check(int, int *);
extern double CACurrentMediaTime(void);

extern CFDataRef CFDataCreate(const void *, const unsigned char *, long);
extern const void *CFPropertyListCreateWithData(const void *, CFDataRef, unsigned long, long *, const void **);
extern const void *CFDictionaryGetValue(const void *, const void *);
extern unsigned long CFGetTypeID(const void *), CFDictionaryGetTypeID(void), CFNumberGetTypeID(void);
extern const void *const kCFBooleanFalse;
extern unsigned char CFNumberGetValue(const void *, long, void *), CFEqual(const void *, const void *);
extern void CFRelease(const void *);
extern void *CFBundleGetMainBundle(void);
extern const void *CFBundleGetIdentifier(void *);
extern unsigned char CFStringGetCString(const void *, char *, long, unsigned);
extern void *CFRunLoopGetMain(void);
extern void *CFRunLoopObserverCreate(const void *, unsigned long, unsigned char, long, void (*)(void *, unsigned long, void *), void *);
extern void CFRunLoopAddObserver(void *, void *, const void *), CFRunLoopObserverInvalidate(void *);
extern const void *const kCFRunLoopCommonModes;
extern void *CGImageGetDataProvider(void *);
extern CFDataRef CGDataProviderCopyData(void *);
extern void CGContextTranslateCTM(void *, float, float), CGContextFillRect(void *, CGRect);
extern void UIGraphicsBeginImageContextWithOptions(CGSize, BOOL, float), UIGraphicsEndImageContext(void);
extern void *UIGraphicsGetCurrentContext(void);
extern id UIGraphicsGetImageFromCurrentImageContext(void);

__attribute__((objc_root_class)) @interface NSObject {
    Class isa;
}
+ (id)alloc;
- (id)init;
- (id)retain;
- (id)autorelease;
- (void)release;
- (id)copy;
- (BOOL)isKindOfClass:(Class)class;
- (BOOL)isEqual:(id)object;
- (BOOL)respondsToSelector:(SEL)selector;
- (void)performSelector:(SEL)selector withObject:(id)object afterDelay:(double)delay;
@end
@interface NSObject (Lists)
- (unsigned)count;
- (id)objectAtIndex:(unsigned)index;
- (id)lastObject;
- (id)subarrayWithRange:(NSRange)range;
- (id)anyObject;
- (id)allObjects;
- (unsigned)length;
+ (id)defaultCenter;
- (void)addObserver:(id)observer selector:(SEL)selector name:(id)name object:(id)object;
@end
@interface NSString : NSObject
@end
@interface NSConstantString : NSString
@end
@interface NSObject (Drawing)
+ (id)colorWithWhite:(float)white alpha:(float)alpha;
- (void)setFill;
- (void *)CGImage;
- (void)renderInContext:(void *)context;
- (void)setHidden:(BOOL)hidden;
- (void)setContentsRect:(CGRect)rect;
- (void)setSublayerTransform:(CATransform3D)transform;
- (void)removeAllAnimations;
- (void)removeAnimationForKey:(id)key;
- (void)addAnimation:(id)animation forKey:(id)key;
- (CGPoint)position;
- (CGRect)bounds;
- (float)opacity;
+ (id)animationWithKeyPath:(id)path;
- (void)setFromValue:(id)value;
- (void)setDuration:(double)duration;
- (void)setTimingFunction:(id)function;
- (void)setDelegate:(id)delegate;
+ (id)functionWithControlPoints:(float)x1 :(float)y1 :(float)x2 :(float)y2;
+ (id)valueWithCGPoint:(CGPoint)point;
+ (id)valueWithCGRect:(CGRect)rect;
+ (id)numberWithFloat:(float)number;
+ (id)timerWithTimeInterval:(double)interval target:(id)target selector:(SEL)selector userInfo:(id)info repeats:(BOOL)repeats;
- (void)addTimer:(id)timer forMode:(id)mode;
- (void)invalidate;
+ (id)mainRunLoop;
@end
@interface UIView : NSObject
- (id)initWithFrame:(CGRect)frame;
- (id)initWithImage:(id)image;
- (CGRect)frame;
- (CGRect)bounds;
- (float)alpha;
- (BOOL)isHidden;
- (BOOL)isUserInteractionEnabled;
- (UIView *)superview;
- (UIView *)window;
- (id)subviews;
- (id)layer;
- (id)nextResponder;
- (id)gestureRecognizers;
- (id)firstResponder;
- (BOOL)becomeFirstResponder;
- (BOOL)isDescendantOfView:(UIView *)view;
- (void)setFrame:(CGRect)frame;
- (void)setAlpha:(float)alpha;
- (void)setBackgroundColor:(id)color;
- (void)setClipsToBounds:(BOOL)clips;
- (void)setAutoresizesSubviews:(BOOL)resizes;
- (void)setUserInteractionEnabled:(BOOL)enabled;
- (void)addSubview:(UIView *)view;
- (void)insertSubview:(UIView *)view belowSubview:(UIView *)other;
- (void)insertSubview:(UIView *)view aboveSubview:(UIView *)other;
- (void)removeFromSuperview;
- (void)setNeedsLayout;
- (void)layoutIfNeeded;
- (void)addGestureRecognizer:(id)recognizer;
- (CGPoint)convertPoint:(CGPoint)point toView:(UIView *)view;
- (void)beginDisablingInterfaceAutorotation;
- (void)endDisablingInterfaceAutorotation;
+ (id)wrapperViewForView:(UIView *)view frame:(CGRect)frame;
- (UIView *)_findFirstSubviewWantingToBecomeFirstResponder;
- (BOOL)_becomeFirstResponderWhenPossible;
+ (void)_beginDisablingPromoteDescendantToFirstResponder;
+ (void)_endDisablingPromoteDescendantToFirstResponder;
@end
@interface UIScrollView : UIView
- (CGPoint)contentOffset;
- (CGSize)contentSize;
- (UIEdgeInsets)contentInset;
- (void)setContentOffset:(CGPoint)offset;
@end
@interface UINavigationItem : NSObject
- (BOOL)hidesBackButton;
- (BOOL)leftItemsSupplementBackButton;
- (id)leftBarButtonItems;
- (id)prompt;
- (id)_customLeftViews;
- (id)_customRightViews;
- (UIView *)_titleView;
- (void)_updateViewsForBarSizeChangeAndApply:(BOOL)apply;
- (void)_setBackButtonPressed:(BOOL)pressed;
@end
@interface UINavigationBar : UIView
- (UINavigationItem *)topItem;
- (id)items;
- (int)barStyle;
- (BOOL)isTranslucent;
- (id)tintColor;
- (id)titleTextAttributes;
- (id)shadowImage;
- (id)backgroundImageForBarMetrics:(int)metrics;
- (void)setBarStyle:(int)style;
- (void)setTranslucent:(BOOL)translucent;
- (void)setTintColor:(id)color;
- (void)setTitleTextAttributes:(id)attributes;
- (void)setShadowImage:(id)image;
- (void)setBackgroundImage:(id)image forBarMetrics:(int)metrics;
- (UIView *)_backgroundView;
- (UIView *)currentBackButton;
- (void)disableAnimation;
- (void)enableAnimation;
- (void)popNavigationItem;
- (void)_pushNavigationItem:(UINavigationItem *)item transition:(int)transition;
- (void)_setLeftViews:(id)left rightViews:(id)right;
- (void)updatePrompt;
@end
@interface UIToolbar : UIView
- (id)items;
- (void)setItems:(id)items animated:(BOOL)animated;
- (int)barStyle;
- (BOOL)isTranslucent;
- (id)tintColor;
- (id)backgroundImageForToolbarPosition:(int)position barMetrics:(int)metrics;
- (void)setBarStyle:(int)style;
- (void)setTranslucent:(BOOL)translucent;
- (void)setTintColor:(id)color;
- (void)setBackgroundImage:(id)image forToolbarPosition:(int)position barMetrics:(int)metrics;
@end
@interface UIViewController : NSObject
- (UIView *)view;
- (BOOL)isViewLoaded;
- (int)_appearState;
- (UINavigationItem *)navigationItem;
- (id)presentedViewController;
- (id)tabBarController;
- (id)contentScrollView;
- (id)searchDisplayController;
- (BOOL)hidesBottomBarWhenPushed;
- (id)toolbarItems;
- (void)beginAppearanceTransition:(BOOL)appears animated:(BOOL)animated;
- (void)endAppearanceTransition;
- (BOOL)isTransitioning;   // this and the next one are only in Music's
- (void)endTransition;
@end
@interface UISearchDisplayController : NSObject
- (BOOL)hidNavigationBar;
@end
@interface UITabBarController : UIViewController
- (UIView *)tabBar;
- (BOOL)_isBarHidden;
- (id)_selectedViewControllerInTabBar;
@end
@interface UINavigationController : UIViewController
- (id)viewControllers;
- (UIViewController *)topViewController;
- (UIViewController *)disappearingViewController;
- (UINavigationBar *)navigationBar;
- (UIView *)navigationTransitionView;
- (BOOL)isNavigationBarHidden;
- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated;
- (UIToolbar *)_existingToolbar;
- (BOOL)isToolbarHidden;
- (void)setToolbarHidden:(BOOL)hidden animated:(BOOL)animated;
- (BOOL)needsDeferredTransition;
- (BOOL)_isTransitioning;
- (BOOL)_shouldPopFromLandscapeToPortraitOrientation;
- (CGRect)_frameForViewController:(UIViewController *)controller;
- (UIEdgeInsets)_expectedContentInsetDeltaForViewController:(UIViewController *)controller;
- (void)_applyScrollContentInsetDelta:(UIEdgeInsets)delta toScrollView:(id)view;
- (id)popViewControllerAnimated:(BOOL)animated;
@end
@interface UIApplication : NSObject
+ (UIApplication *)sharedApplication;
- (void)beginIgnoringInteractionEvents;
- (void)endIgnoringInteractionEvents;
- (BOOL)isStatusBarHidden;
- (void)setStatusBarHidden:(BOOL)hidden withAnimation:(int)animation;
- (int)statusBarStyle;
- (void)setStatusBarStyle:(int)style animated:(BOOL)animated;
@end
@interface NSObject (Mail)
- (id)selectedAccounts;
- (void)setSelectedAccounts:(id)accounts;
- (int)selectedSourceType;
- (void)setSelectedSourceType:(int)type;
@end
@interface UIPeripheralHost : NSObject
+ (UIPeripheralHost *)sharedInstance;
- (BOOL)isOnScreen;
- (UIView *)view;
@end
@interface UITouch : NSObject
- (UIView *)view;
- (CGPoint)locationInView:(UIView *)view;
- (double)timestamp;
@end
@interface UIGestureRecognizer : NSObject
- (id)initWithTarget:(id)target action:(SEL)action;
- (UIView *)view;
- (int)state;
- (void)setState:(int)state;
- (void)setEnabled:(BOOL)enabled;
- (BOOL)isEnabled;
- (void)setDelaysTouchesEnded:(BOOL)delays;
- (void)ignoreTouch:(id)touch forEvent:(id)event;
- (void)touchesBegan:(id)touches withEvent:(id)event;
- (void)touchesMoved:(id)touches withEvent:(id)event;
- (void)touchesEnded:(id)touches withEvent:(id)event;
- (void)touchesCancelled:(id)touches withEvent:(id)event;
- (BOOL)canBePreventedByGestureRecognizer:(id)other;
- (void)reset;
@end

// Everything of UIKit that isn't documented, and what gets replaced. If one of these is missing or takes something else
// than on iOS 6.1.4, nothing gets replaced at all.
static const struct { const char *class, *method, *types; } needed[] = {
    {"UINavigationController", "loadView", "v8@0:4"},
    {"UIViewController", "beginAppearanceTransition:animated:", "v16@0:4c8c12"},
    {"UIViewController", "endAppearanceTransition", "v8@0:4"},
    {"UIViewController", "_appearState", "i8@0:4"},
    {"UIViewController", "contentScrollView", "@8@0:4"},
    {"UIViewController", "isMovingFromParentViewController", "c8@0:4"},
    {"UIViewController", "isMovingToParentViewController", "c8@0:4"},
    {"UINavigationController", "viewControllers", "@8@0:4"},
    {"UINavigationController", "topViewController", "@8@0:4"},
    {"UINavigationController", "visibleViewController", "@8@0:4"},
    {"UINavigationController", "lastOperation", "i8@0:4"},
    {"UINavigationController", "wasLastOperationAnimated", "c8@0:4"},
    {"UINavigationController", "popViewControllerAnimated:", "@12@0:4c8"},
    {"UINavigationController", "navigationBar:shouldPopItem:", "c16@0:4@8@12"},
    {"UINavigationController", "disappearingViewController", "@8@0:4"},
    {"UINavigationController", "navigationTransitionView", "@8@0:4"},
    {"UINavigationController", "needsDeferredTransition", "c8@0:4"},
    {"UINavigationController", "_isTransitioning", "c8@0:4"},
    {"UINavigationController", "_shouldPopFromLandscapeToPortraitOrientation", "c8@0:4"},
    {"UINavigationController", "_frameForViewController:", "{CGRect={CGPoint=ff}{CGSize=ff}}12@0:4@8"},
    {"UINavigationController", "_expectedContentInsetDeltaForViewController:", "{UIEdgeInsets=ffff}12@0:4@8"},
    {"UINavigationController", "_applyScrollContentInsetDelta:toScrollView:", "v28@0:4{UIEdgeInsets=ffff}8@24"},
    {"UINavigationController", "_existingToolbar", "@8@0:4"},
    {"UINavigationController", "isToolbarHidden", "c8@0:4"},
    {"UIViewController", "toolbarItems", "@8@0:4"},
    {"UIToolbar", "items", "@8@0:4"},
    {"UIToolbar", "setItems:animated:", "v16@0:4@8c12"},
    {"UIToolbar", "isTranslucent", "c8@0:4"},
    {"UISearchDisplayController", "hidNavigationBar", "c8@0:4"},
    {"UITabBarController", "_isBarHidden", "c8@0:4"},
    {"UITabBarController", "_selectedViewControllerInTabBar", "@8@0:4"},
    {"UINavigationBar", "_backgroundView", "@8@0:4"},
    {"UINavigationBar", "currentBackButton", "@8@0:4"},
    {"UINavigationBar", "disableAnimation", "v8@0:4"},
    {"UINavigationBar", "enableAnimation", "v8@0:4"},
    {"UINavigationBar", "popNavigationItem", "v8@0:4"},
    {"UINavigationBar", "_pushNavigationItem:transition:", "v16@0:4@8i12"},
    {"UINavigationBar", "_setLeftViews:rightViews:", "v16@0:4@8@12"},
    {"UINavigationBar", "updatePrompt", "v8@0:4"},
    {"UINavigationItem", "_customLeftViews", "@8@0:4"},
    {"UINavigationItem", "_customRightViews", "@8@0:4"},
    {"UINavigationItem", "_titleView", "@8@0:4"},
    {"UINavigationItem", "_updateViewsForBarSizeChangeAndApply:", "v12@0:4c8"},
    {"UINavigationItem", "_setBackButtonPressed:", "v12@0:4c8"},
    {"UIView", "_findFirstSubviewWantingToBecomeFirstResponder", "@8@0:4"},
    {"UIView", "_becomeFirstResponderWhenPossible", "c8@0:4"},
    {"UIPeripheralHost", "isOnScreen", "c8@0:4"},
    {"UIPeripheralHost", "view", "@8@0:4"},
    {"UIWindow", "beginDisablingInterfaceAutorotation", "v8@0:4"},
    {"UIWindow", "endDisablingInterfaceAutorotation", "v8@0:4"},
    {"UIWindow", "firstResponder", "@8@0:4"},
    {"UIGestureRecognizer", "setState:", "v12@0:4i8"},
    {"UIGestureRecognizer", "ignoreTouch:forEvent:", "v16@0:4@8@12"},
    {"UIGestureRecognizer", "touchesBegan:withEvent:", "v16@0:4@8@12"},
    {"UIGestureRecognizer", "canBePreventedByGestureRecognizer:", "c12@0:4@8"},
    {"UIGestureRecognizer", "reset", "v8@0:4"},
};

enum { POSSIBLE, BEGAN, CHANGED, ENDED, CANCELLED, FAILED };
enum { NONE, FINGER, REST, CLOSING };
enum { NOTHING, GOES_BACK, STAYS_AWAY, COMES_AGAIN };

@interface SkeuseEdgePan : UIGestureRecognizer {
@public
    Swipe swipe;
    BOOL tracking;
    double now;
}
@end
@interface SkeuseSwipeBack : NSObject
- (void)pan:(SkeuseEdgePan *)pan;
- (void)tick:(id)timer;
- (void)animationDidStop:(id)animation finished:(BOOL)finished;
- (void)stop:(id)notification;
- (void)status:(id)notification;
- (void)keyboard:(id)notification;
@end
static SkeuseSwipeBack *target;

// The swipe that's going on. There's only one at a time.
typedef struct { UIView *view; float y, from, to, first, last; } Part;
// How the bars look, and whether they're there. They shine through if somebody has told them to, or because of their style, and this only
// notes the first one. The second picture is the one for an iPhone that's turned.
enum { TITLE_COLOR, TITLE_LETTERS, TITLE_SHADOW, TITLE_PICTURE, LOW_TITLE_PICTURE, TOOLS_COLOR, TOOLS_PICTURE, LOW_TOOLS_PICTURE, THINGS };
typedef struct { BOOL shines, tools, toolsShine; int style, toolsStyle; id things[THINGS]; } Dress;
typedef struct { BOOL hidden, off, noTools, noStatus; int status; float alpha, toolsAlpha; Dress dress; } Bars;
static struct {
    int phase, told;
    UINavigationController *nav;
    UIViewController *current, *previous;
    UIView *window, *stage, *page, *under, *box, *dim, *shadow, *tabs, *shield;
    UINavigationBar *bar;
    UIView *front;
    UIToolbar *tools;
    UIView *toolsNow, *toolsThen;
    BOOL barLeaves, toolsStay, toolsSolid;
    Bars before, left, then, held;
    id buttons;
    CGRect pageFrame, viewFrame, underFrame, tabsFrame, barFrame, toolsNowFrame, toolsThenFrame;
    float width, height, x;
    UIEdgeInsets insets;
    id scroll, keys, timer, focus;
    id accounts;    // what's open in Mail
    int notes[8];   // and what other pages have noted
    float to;
    double ends;
    void *turns;
    BOOL handing, handedCurrent, handedPrevious, ignoring;
    BOOL loads, comes, gone;   // the page before wasn't loaded yet; it knows that it comes; UIKit takes this page away now
    BOOL waits;   // this page doesn't want the toolbar, so UIKit brings it back together with the page before
    BOOL final;   // to this page, it's the end when it hears that it goes, so that's only said when it's sure
    BOOL keysCome;   // the keyboard isn't the one of this page. The page before has just brought it.
    Part parts[34];
    int count;
} S;

static BOOL is(id object, const char *class) {
    Class c = objc_getClass(class);
    return c && [object isKindOfClass:c];
}
static float middle(CGRect r) {
    return r.origin.x + r.size.width / 2;
}

// ---- The switch in Settings > Skeuse, on unless switched off. It's read again after a change.
static BOOL switched_on(void) {
    static int token = -1;
    static BOOL on = YES;
    int changed = 1;
    if (token < 0 && notify_register_check("com.skeuse.swipeback", &token))
        token = -1;
    if (token >= 0)
        notify_check(token, &changed);
    if (!changed)
        return on;
    on = YES;
    // Read directly: CFPreferences would look inside the container of an app from the App Store
    int file = open("/var/mobile/Library/Preferences/com.skeuse.enhancements.plist", 0);
    if (file < 0)
        return on;
    static unsigned char bytes[32768];
    long size = read(file, bytes, sizeof bytes);
    close(file);
    CFDataRef data = size > 0 ? CFDataCreate(0, bytes, size) : 0;
    const void *settings = data ? CFPropertyListCreateWithData(0, data, 0, 0, 0) : 0;
    if (settings && CFGetTypeID(settings) == CFDictionaryGetTypeID()) {
        const void *value = CFDictionaryGetValue(settings, @"swipeBack");
        int number = 1;
        if (value && CFGetTypeID(value) == CFNumberGetTypeID())
            CFNumberGetValue(value, 9, &number);
        on = value != kCFBooleanFalse && number;
    }
    if (settings)
        CFRelease(settings);
    if (data)
        CFRelease(data);
    return on;
}

// ---- When there's a page to go back to
static IMP ordinary_should_pop;
static UIViewController *page_before(UINavigationController *nav) {
    id pages = [nav viewControllers];
    unsigned count = [pages count];
    return count < 2 || [pages objectAtIndex:count - 1] != [nav topViewController] ? nil : [pages objectAtIndex:count - 2];
}
static BOOL can_go_back(UINavigationController *nav) {
    UIViewController *current = [nav topViewController], *previous = page_before(nav);
    if (S.phase || !previous || previous == current || ![nav isViewLoaded] || ![current isViewLoaded] || ![[nav view] window])
        return NO;
    if ([nav disappearingViewController] || [nav needsDeferredTransition] || [nav _isTransitioning] ||
        [nav _appearState] != 2 || [current _appearState] != 2 || [nav presentedViewController] ||
        [nav _shouldPopFromLandscapeToPortraitOrientation])
        return NO;
    // The same rule as in iOS 7: only where there's a back button that iOS made
    UINavigationBar *bar = [nav navigationBar];
    UINavigationItem *item = [current navigationItem];
    if (!bar || [nav isNavigationBarHidden] || [bar isHidden] || [bar alpha] < .01f || ![bar isUserInteractionEnabled] ||
        [bar topItem] != item || [item hidesBackButton])
        return NO;
    if (([[item leftBarButtonItems] count] || [[item _customLeftViews] count]) && ![item leftItemsSupplementBackButton])
        return NO;
    // Some apps ask before they go back ("Discard your changes?"). The one in Contacts only notes that the bar moves.
    if (class_getMethodImplementation(object_getClass(nav), @selector(navigationBar:shouldPopItem:)) != ordinary_should_pop &&
        !is(nav, "ABPeoplePickerNavigationController"))
        return NO;
    UIView *page = [[current view] superview], *stage = [nav navigationTransitionView];
    return is(page, "UIViewControllerWrapperView") && [page superview] == stage && [[stage subviews] count] == 1 &&
           [page frame].size.width > 100;
}
// In a menu that slides the whole app aside, the page's edge isn't the screen's edge
static BOOL at_screen_edge(UIView *view) {
    UIView *window = [view window];
    if (!window)
        return NO;
    CGPoint p = {0, [view bounds].size.height / 2};
    p = [view convertPoint:p toView:nil];
    CGSize size = [window bounds].size;
#define NEAR(a, b) ((a) - (b) < 1 && (b) - (a) < 1)
    return NEAR(p.x, 0) || NEAR(p.x, size.width) || NEAR(p.y, 0) || NEAR(p.y, size.height);
}

// ---- The finger
// When the finger was there. If an event comes without a sensible time, the clock has to do, or a quick flick would
// look like a finger that rests.
static double time_of(UITouch *touch) {
    double clock = CACurrentMediaTime(), time = [touch timestamp];
    return time > clock - 1 && time <= clock ? time : clock;
}
@implementation SkeuseEdgePan
- (void)touchesBegan:(id)touches withEvent:(id)event {
    if (tracking && [self state] != POSSIBLE) {
        // A second finger doesn't matter anymore
        id all = [touches allObjects];
        for (unsigned i = 0; i < [all count]; i++)
            [self ignoreTouch:[all objectAtIndex:i] forEvent:event];
        return;
    }
    UITouch *touch = [touches anyObject];
    UIView *view = [self view];
    id nav = [view nextResponder];
    CGPoint p = [touch locationInView:view];
    BOOL fits = !tracking && [touches count] == 1 && p.x >= 0 && p.x <= SWIPE_EDGE && is(nav, "UINavigationController") &&
                switched_on() && can_go_back(nav) && at_screen_edge(view);
    for (UIView *under = [touch view]; fits && under && under != view; under = [under superview])
        if (is(under, "UISlider"))
            fits = NO;
    if (!fits) {
        [self setState:FAILED];
        return;
    }
    tracking = YES;
    swipe_down(&swipe, p.x, p.y, time_of(touch));
}
- (void)touchesMoved:(id)touches withEvent:(id)event {
    if (!tracking)
        return;
    UITouch *touch = [touches anyObject];
    UIView *view = [self view];
    CGPoint p = [touch locationInView:view];
    now = time_of(touch);
    if ([self state] != POSSIBLE) {
        swipe_note(&swipe, p.x, now);
        [self setState:CHANGED];
        return;
    }
    int answer = swipe_move(&swipe, p.x, p.y, now);
    if (answer == SWIPE_NO || (answer == SWIPE_GO && !can_go_back([view nextResponder])))
        [self setState:FAILED];
    else if (answer == SWIPE_GO)
        [self setState:BEGAN];
    if ([self state] != BEGAN)
        return;
    // With a quick finger, a list may have started to scroll in the same moment
    for (UIView *under = [touch view]; under; under = under == view ? nil : [under superview]) {
        id all = [[[under gestureRecognizers] copy] autorelease];
        for (unsigned i = 0; i < [all count]; i++) {
            UIGestureRecognizer *other = [all objectAtIndex:i];
            if (other != self && ([other state] == BEGAN || [other state] == CHANGED) && [other isEnabled]) {
                [other setEnabled:NO];
                [other setEnabled:YES];
            }
        }
    }
}
- (void)touchesEnded:(id)touches withEvent:(id)event {
    now = time_of([touches anyObject]);
    [self setState:tracking && [self state] != POSSIBLE ? ENDED : FAILED];
}
- (void)touchesCancelled:(id)touches withEvent:(id)event {
    [self setState:tracking && [self state] != POSSIBLE ? CANCELLED : FAILED];
}
- (BOOL)canBePreventedByGestureRecognizer:(id)other {
    return !is(other, "UIPanGestureRecognizer") && !is(other, "UISwipeGestureRecognizer");
}
- (void)reset {
    [super reset];
    tracking = NO;
}
@end

// ---- Pictures of the bar
#define BAR_SHADOW 6.f
typedef struct { UIView *view; id picture; CGRect frame; float alpha; int kind; } Thing;
typedef struct { Thing things[16]; int count; BOOL complete; id background; CGRect title, button; BOOL hasTitle, hasButton; } Look;
enum { OTHER, TITLE, BUTTON };

static id picture_of(UIView *view, float above, float below) {
    CGRect b = [view bounds];
    CGSize size = {b.size.width, above + b.size.height + below};
    if (size.width < 1 || size.height < 1 || size.width > 1400 || size.height > 1400)
        return nil;
    UIGraphicsBeginImageContextWithOptions(size, NO, 0);
    void *context = UIGraphicsGetCurrentContext();
    id picture = nil;
    if (context) {
        CGContextTranslateCTM(context, -b.origin.x, above - b.origin.y);
        [[view layer] renderInContext:context];
        picture = UIGraphicsGetImageFromCurrentImageContext();
    }
    UIGraphicsEndImageContext();
    return picture;
}
static void look_at(UINavigationBar *bar, Look *look) {
    UIView *background = [bar _backgroundView], *title = [[bar topItem] _titleView], *button = [bar currentBackButton];
    id views = [[[bar subviews] copy] autorelease];
    memset(look, 0, sizeof *look);
    look->complete = YES;
    for (unsigned i = 0; i < [views count]; i++) {
        UIView *view = [views objectAtIndex:i];
        if (view == background || [view isHidden] || [view alpha] < .01f)
            continue;
        id picture = picture_of(view, 0, 0);
        if (!picture)
            continue;
        if (look->count == 16) {
            look->complete = NO;
            break;
        }
        Thing *thing = &look->things[look->count++];
        thing->view = view;
        thing->picture = picture;
        thing->frame = [view frame];
        thing->alpha = [view alpha];
        thing->kind = view == title ? TITLE : view == button ? BUTTON : OTHER;
        if (view == title) {
            look->title = thing->frame;
            look->hasTitle = YES;
        } else if (view == button) {
            look->button = thing->frame;
            look->hasButton = YES;
        }
    }
    // The bar without its things. This stays between two pictures of the screen, so nobody sees them go.
    for (int i = 0; i < look->count; i++)
        [[look->things[i].view layer] setHidden:YES];
    look->background = picture_of(bar, 0, BAR_SHADOW);
    for (int i = 0; i < look->count; i++)
        [[look->things[i].view layer] setHidden:NO];
    if (!look->background)
        look->complete = NO;
}
static BOOL same_picture(id a, id b) {
    CFDataRef one = CGDataProviderCopyData(CGImageGetDataProvider([a CGImage]));
    CFDataRef two = CGDataProviderCopyData(CGImageGetDataProvider([b CGImage]));
    BOOL same = one && two && CFEqual(one, two);
    if (one)
        CFRelease(one);
    if (two)
        CFRelease(two);
    return same;
}
static BOOL empty(id text) {
    return ![text length];
}
// Somebody is typing in this bar, so nothing in it may be taken out, not even for a moment
static BOOL typing_in(UIView *bar) {
    id focus = [S.window firstResponder];
    return is(focus, "UIView") && [focus isDescendantOfView:bar];
}
// The bar can show its earlier state for a moment, if that doesn't disturb anybody
static BOOL can_look_back(void) {
    UINavigationItem *top = [S.current navigationItem], *before = [S.previous navigationItem];
    id items = [S.bar items];
    unsigned count = [items count];
    if (count < 2 || [items objectAtIndex:count - 1] != top || [items objectAtIndex:count - 2] != before)
        return NO;
    if (!empty([top prompt]) || !empty([before prompt]))
        return NO;
    if (typing_in(S.bar))
        return NO;
    if (is(S.nav, "ABPeoplePickerNavigationController"))
        return YES;
    return ![S.nav respondsToSelector:sel_registerName("navigationBar:poppedItem:")] &&
           ![S.nav respondsToSelector:sel_registerName("navigationBar:didPopItem:")] &&
           ![S.nav respondsToSelector:sel_registerName("navigationBar:shouldPushItem:")] &&
           ![S.nav respondsToSelector:sel_registerName("navigationBar:pushedItem:")] &&
           ![S.nav respondsToSelector:sel_registerName("navigationBar:didPushItem:")];
}
// The same steps as in UIKit's own pop and push without animation, there and back in one go
static BOOL look_back(Look *look) {
    UINavigationBar *bar = S.bar;
    UINavigationItem *top = [[[bar topItem] retain] autorelease];
    [bar disableAnimation];
    [bar popNavigationItem];
    UINavigationItem *before = [bar topItem];
    [before _updateViewsForBarSizeChangeAndApply:NO];
    [bar _setLeftViews:[before _customLeftViews] rightViews:[before _customRightViews]];
    [bar updatePrompt];
    [bar enableAnimation];
    [bar layoutIfNeeded];
    look_at(bar, look);
    [bar _pushNavigationItem:top transition:0];
    [bar layoutIfNeeded];
    return [bar topItem] == top && look->complete;
}
static void add_part(id picture, CGRect frame, float to, float first, float last) {
    if (S.count == sizeof S.parts / sizeof *S.parts)
        return;
    UIView *view = [[objc_getClass("UIImageView") alloc] initWithImage:picture];
    [S.front addSubview:view];
    [view release];
    Part *part = &S.parts[S.count++];
    part->view = view;
    part->y = frame.origin.y;
    part->from = frame.origin.x;
    part->to = to;
    part->first = first;
    part->last = last;
}
static void build_bar(const Look *now, const Look *then) {
    float width = S.barFrame.size.width;
    CGRect whole = {{0, 0}, S.barFrame.size};
    S.front = [[UIView alloc] initWithFrame:whole];
    [S.front setClipsToBounds:YES];
    [S.front setUserInteractionEnabled:NO];
    if (!then) {
        // The page before has no bar, so this one leaves with its page
        S.barLeaves = YES;
        add_part(now->background, whole, 0, 1, 1);
        for (int i = 0; i < now->count; i++)
            add_part(now->things[i].picture, now->things[i].frame, now->things[i].frame.origin.x, now->things[i].alpha,
                     now->things[i].alpha);
        return;
    }
    if (same_picture(now->background, then->background)) {
        add_part(now->background, whole, 0, 1, 1);
    } else {
        add_part(now->background, whole, 0, 1, [S.bar isTranslucent] ? 0 : 1);
        add_part(then->background, whole, 0, 0, 1);
    }
    // iOS 6's own movements: the old title leaves to the right, the back button becomes the title, a new one comes in
    for (int i = 0; i < now->count; i++) {
        const Thing *thing = &now->things[i];
        float to = thing->frame.origin.x;
        if (thing->kind == TITLE)
            to = width;
        else if (thing->kind == BUTTON)
            to = (then->hasTitle ? middle(then->title) : width / 2) - middle(thing->frame) - 12;
        add_part(thing->picture, thing->frame, to, thing->alpha, 0);
    }
    for (int i = 0; i < then->count; i++) {
        const Thing *thing = &then->things[i];
        CGRect start = thing->frame;
        if (thing->kind == TITLE && now->hasButton)
            start.origin.x = now->button.origin.x + 12;
        else if (thing->kind != OTHER)
            start.origin.x = -start.size.width;
        add_part(thing->picture, start, thing->frame.origin.x, 0, thing->alpha);
    }
}

// ---- The pages
static float whole_pixels(float x) {
    return (float)((int)(x * 2 + 20000.5f) - 20000) / 2;
}
static void set_x(UIView *view, CGRect frame, float x) {
    frame.origin.x = x;
    [view setFrame:frame];
}
static void move_keyboard(id view, float x) {
    CATransform3D t = {1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, x, 0, 0, 1};
    [[view layer] setSublayerTransform:t];
}
// The keyboard leaves together with its page, or it comes from the left, right behind this page
static float keys_at(float x) {
    return S.keysCome ? x - S.width : x;
}
static void place(float x) {
    x = whole_pixels(x);
    float part = x / S.width, behind = whole_pixels(.3f * (S.width - x));
    S.x = x;
    set_x(S.page, S.pageFrame, S.pageFrame.origin.x + x);
    CGRect box = {{S.pageFrame.origin.x, 0}, {x, S.height}}, all = {{0, 0}, box.size};
    [S.box setFrame:box];
    set_x(S.under, S.underFrame, S.underFrame.origin.x - S.pageFrame.origin.x - behind);
    set_x(S.tabs, S.tabsFrame, -behind);
    set_x(S.toolsNow, S.toolsNowFrame, S.toolsStay ? 0 : x);
    set_x(S.toolsThen, S.toolsThenFrame, S.toolsStay ? 0 : -behind);
    if (S.toolsStay) {
        [S.toolsNow setAlpha:1 - part];
        [S.toolsThen setAlpha:S.toolsSolid ? 1 : part];
    }
    [S.dim setFrame:all];
    [S.dim setAlpha:.1f * (1 - part)];
    CGRect shadow = {{x - 10, 0}, {10, box.size.height}};
    [S.shadow setFrame:shadow];
    [S.shadow setAlpha:1 - part * part];
    CGRect bar = S.barFrame;
    if (S.barLeaves)
        bar.origin.x += x;
    [S.front setFrame:bar];
    for (int i = 0; i < S.count; i++) {
        Part *p = &S.parts[i];
        CGRect frame = [p->view bounds];
        frame.origin.x = whole_pixels(p->from + (p->to - p->from) * part);
        frame.origin.y = p->y;
        [p->view setFrame:frame];
        [p->view setAlpha:p->first + (p->last - p->first) * part];
    }
    if (S.keys)
        move_keyboard(S.keys, keys_at(x));
}
// Everything is where it belongs at once, and Core Animation shows the way there. It does that outside of the app.
#define GLIDE_POSITION @"skeuseGlidePosition"
#define GLIDE_BOUNDS @"skeuseGlideBounds"
#define GLIDE_OPACITY @"skeuseGlideOpacity"
typedef struct { id layer; CGPoint position; CGRect bounds; float opacity; } Spot;
static void show_way(id layer, id path, id key, id from, double time, id timing, id delegate) {
    id way = [objc_getClass("CABasicAnimation") animationWithKeyPath:path];
    [way setFromValue:from];
    [way setDuration:time];
    [way setTimingFunction:timing];
    [way setDelegate:delegate];
    [layer addAnimation:way forKey:key];
}
static void glide(float x, double time) {
    UIView *views[] = {S.page, S.box, S.under, S.tabs, S.dim, S.shadow, S.front, S.toolsNow, S.toolsThen};
    enum { VIEWS = sizeof views / sizeof *views };
    static Spot spots[VIEWS + sizeof S.parts / sizeof *S.parts];
    int count = 0;
    for (int i = 0; i < VIEWS + S.count; i++) {
        id layer = [i < VIEWS ? views[i] : S.parts[i - VIEWS].view layer];
        if (!layer)
            continue;
        Spot spot = {layer, [layer position], [layer bounds], [layer opacity]};
        spots[count++] = spot;
    }
    float before = S.x;
    place(x);
    id timing = [objc_getClass("CAMediaTimingFunction") functionWithControlPoints:SWIPE_CURVE_X1 :SWIPE_CURVE_Y1
                                                                                 :SWIPE_CURVE_X2 :SWIPE_CURVE_Y2];
    Class value = objc_getClass("NSValue"), number = objc_getClass("NSNumber");
    for (int i = 0; i < count; i++) {
        const Spot *old = &spots[i];
        CGPoint p = [old->layer position];
        CGRect b = [old->layer bounds];
        if (p.x != old->position.x || p.y != old->position.y)
            show_way(old->layer, @"position", GLIDE_POSITION, [value valueWithCGPoint:old->position], time, timing, i ? nil : target);
        if (b.size.width != old->bounds.size.width || b.size.height != old->bounds.size.height)
            show_way(old->layer, @"bounds", GLIDE_BOUNDS, [value valueWithCGRect:old->bounds], time, timing, nil);
        if ([old->layer opacity] != old->opacity)
            show_way(old->layer, @"opacity", GLIDE_OPACITY, [number numberWithFloat:old->opacity], time, timing, nil);
    }
    if (S.keys)
        show_way([S.keys layer], @"sublayerTransform.translation.x", GLIDE_POSITION, [number numberWithFloat:keys_at(before)], time, timing,
                 nil);
}
static void stay(UIView *view) {
    [[view layer] removeAnimationForKey:GLIDE_POSITION];
    [[view layer] removeAnimationForKey:GLIDE_BOUNDS];
    [[view layer] removeAnimationForKey:GLIDE_OPACITY];
}
// Soft and only at the page's edge
static id shadow_picture(void) {
    static id picture;
    if (picture)
        return picture;
    CGSize size = {10, 1};
    UIGraphicsBeginImageContextWithOptions(size, NO, 1);
    void *context = UIGraphicsGetCurrentContext();
    for (int i = 0; context && i < 10; i++) {
        CGRect r = {{i, 0}, {1, 1}};
        [[objc_getClass("UIColor") colorWithWhite:0 alpha:.0025f * (i + 1) * (i + 1)] setFill];
        CGContextFillRect(context, r);
    }
    picture = [UIGraphicsGetImageFromCurrentImageContext() retain];
    UIGraphicsEndImageContext();
    return picture;
}
// Where the picture of a bar goes that ends at this line. The bar's shadow lies above it.
static CGRect above_line(float line, CGSize bar) {
    CGRect r = {{0, line - bar.height - BAR_SHADOW}, {bar.width, bar.height + BAR_SHADOW}};
    return r;
}
// Pages can hide the bar at the bottom while they're open. It comes back together with the page before.
static BOOL comes_back(void) {
    id pages = [S.nav viewControllers];
    for (unsigned i = 0; i + 1 < [pages count]; i++)
        if ([[pages objectAtIndex:i] hidesBottomBarWhenPushed])
            return NO;
    return YES;
}
static void add_tabs(void) {
    UITabBarController *tabs = [S.nav tabBarController];
    if (!tabs || ![tabs _isBarHidden] || [tabs _selectedViewControllerInTabBar] != S.nav || !comes_back())
        return;
    UIView *bar = [tabs tabBar];
    BOOL hidden = [bar isHidden];
    [[bar layer] setHidden:NO];
    id picture = picture_of(bar, BAR_SHADOW, 0);
    [[bar layer] setHidden:hidden];
    if (!picture)
        return;
    S.tabsFrame = above_line(S.height, [bar bounds].size);
    S.underFrame.size.height -= [bar bounds].size.height;
    S.tabs = [[objc_getClass("UIImageView") alloc] initWithImage:picture];
}
// UIKit only notes in its own bits that a page doesn't want the toolbar (20)
static BOOL toolbar_waits(void) {
    Ivar flags = class_getInstanceVariable(objc_getClass("UINavigationController"), "_navigationControllerFlags");
    unsigned bits = flags ? *(const unsigned *)((const char *)S.nav + ivar_getOffset(flags)) : 0;
    return bits >> 20 & 1 && [[S.nav tabBarController] _selectedViewControllerInTabBar] != S.nav && comes_back();
}
static BOOL tools_shine(const Dress *d) {
    return d->toolsShine || d->toolsStyle == 2;
}
// Toolbars belong to their pages and move with them. If both pages have one in the same place, only its buttons change.
// As soon as the page before hears that it comes, UIKit has already moved the real one, so this shows pictures of it.
static void add_tools(id now, CGRect real) {
    UIToolbar *tools = [S.nav _existingToolbar];
    CGSize size = [tools bounds].size;
    id then = nil;
    if (tools && !S.then.noTools && S.then.toolsAlpha >= .01f && !typing_in(tools)) {
        // With the buttons that it's going to have
        id items = [[[tools items] retain] autorelease];
        BOOL hidden = [tools isHidden];
        [tools setItems:[S.previous toolbarItems] animated:NO];
        [tools layoutIfNeeded];
        [[tools layer] setHidden:NO];
        then = picture_of(tools, BAR_SHADOW, 0);
        [[tools layer] setHidden:hidden];
        [tools setItems:items animated:NO];
    }
    [[tools layer] removeAllAnimations];
    if ((!now && !then) || (now && then && same_picture(now, then)))
        return;
    S.tools = [tools retain];
    S.toolsSolid = !tools_shine(&S.before.dress) && !tools_shine(&S.then.dress);
    S.toolsNowFrame = above_line(real.origin.y + real.size.height, real.size);
    S.toolsThenFrame = above_line(S.tabs ? S.tabsFrame.origin.y + BAR_SHADOW : S.height, size);
    S.toolsStay = now && then && S.toolsNowFrame.origin.y == S.toolsThenFrame.origin.y;
    if (then) {
        S.toolsThen = [[objc_getClass("UIImageView") alloc] initWithImage:then];
        if (S.toolsStay)
            [[S.nav view] insertSubview:S.toolsThen belowSubview:S.shield];
    }
    if (now) {
        S.toolsNow = [[objc_getClass("UIImageView") alloc] initWithImage:now];
        [[S.nav view] insertSubview:S.toolsNow belowSubview:S.shield];
        if (S.toolsStay && S.toolsSolid) {
            // One shadow is enough, and the other one is always there
            float whole = S.toolsNowFrame.size.height;
            CGRect bar = {{0, BAR_SHADOW / whole}, {1, 1 - BAR_SHADOW / whole}};
            [[S.toolsNow layer] setContentsRect:bar];
            S.toolsNowFrame = real;
        }
    }
}
static BOOL has_insets(void) {
    return S.insets.top != 0 || S.insets.bottom != 0;
}
static void add_insets(float sign) {
    UIEdgeInsets i = {S.insets.top * sign, S.insets.left * sign, S.insets.bottom * sign, S.insets.right * sign};
    if (S.scroll && has_insets())
        [S.nav _applyScrollContentInsetDelta:i toScrollView:S.scroll];
}

// ---- Lists keep their place
// When the pages hear that they come and go, apps show and hide their bars, often one after the other. UIKit makes this page
// taller in between, and a list at its end moves. The page gets its size back before anyone can see it, but the list
// would stay there.
typedef struct { UIScrollView *list; CGPoint place; CGSize size, content; float top; } List;
static struct { List lists[8]; int count; } L;
static List list_now(UIScrollView *list) {
    List now = {list, [list contentOffset], [list bounds].size, [list contentSize], [list contentInset].top};
    return now;
}
static void look_for_lists(UIView *view, int depth) {
    if (is(view, "UIScrollView")) {
        L.lists[L.count++] = list_now((UIScrollView *)[view retain]);
        // Pages that somebody leafs through have more lists inside. The ones in rows don't change with the page.
        if (is(view, "UITableView"))
            return;
    }
    id all = [view subviews];
    for (unsigned i = 0; depth && i < [all count] && L.count < 8; i++)
        look_for_lists([all objectAtIndex:i], depth - 1);
}
static void forget_lists(void) {
    while (L.count)
        [L.lists[--L.count].list release];
}
static void note_lists(void) {
    forget_lists();
    look_for_lists(S.page, 6);
}
static void lists_moved(void) {
    for (int i = 0; i < L.count; i++)
        L.lists[i] = list_now(L.lists[i].list);
}
static BOOL same_size(CGSize a, CGSize b) {
    return a.width == b.width && a.height == b.height;
}
static void put_lists_back(void) {
    for (int i = L.count; i--;) {
        List *old = &L.lists[i];
        CGPoint place = [old->list contentOffset];
        // Below a bar that shines through, UIKit gives a list more room at its top and moves it along, until it isn't in front anymore
        CGPoint to = {old->place.x, old->place.y + old->top - [old->list contentInset].top};
        // With another size or other content, the app has changed something, and it knows best
        if (place.y != to.y && same_size([old->list bounds].size, old->size) && same_size([old->list contentSize], old->content))
            [old->list setContentOffset:to];
    }
}

// ---- What an app may ask when a page comes or goes
// The navigation controller doesn't know about the swipe, so it would answer that nothing happens. But Mail scrolls a list to
// the top if it doesn't come back from another page, and many apps save something only if their page is left for good. So
// while the pages hear about it, the answers are the ones after the back button. If the finger lets go early, they're the
// ones of iOS 7 and later: this page comes in again. Only UIKit still gets to hear how it really is.
static const void *uikit;
static BOOL answers(id nav, const void *asked_from) {
    Origin from;
    return S.told && nav == S.nav && dladdr(asked_from, &from) && from.start != uikit;
}
#define ASKED answers(nav, __builtin_return_address(0))
static id (*original_pages)(id, SEL), (*original_top)(id, SEL), (*original_visible)(id, SEL), (*original_leaving)(id, SEL);
static int (*original_operation)(id, SEL);
static BOOL (*original_animated)(id, SEL), (*original_leaves)(id, SEL), (*original_comes)(id, SEL);
static id pages(id nav, SEL cmd) {
    id all = original_pages(nav, cmd);
    NSRange others = {0, [all count] - 1};
    return S.told == GOES_BACK && [all lastObject] == S.current && ASKED ? [all subarrayWithRange:others] : all;
}
static id top(id nav, SEL cmd) {
    id page = original_top(nav, cmd);
    return S.told == GOES_BACK && page == S.current && ASKED ? S.previous : page;
}
static id visible(id nav, SEL cmd) {
    id page = original_visible(nav, cmd);
    return S.told == GOES_BACK && page == S.current && ASKED ? S.previous : page;
}
static id leaving(id nav, SEL cmd) {
    return !ASKED ? original_leaving(nav, cmd) : S.told == GOES_BACK ? S.current : S.told == STAYS_AWAY ? S.previous : nil;
}
// 1 is a push and 2 is a pop. A page that comes again counts as one that comes back, or its list would lose its place.
static int operation(id nav, SEL cmd) {
    return !ASKED ? original_operation(nav, cmd) : S.told == STAYS_AWAY ? 1 : 2;
}
static BOOL animated(id nav, SEL cmd) {
    return ASKED || original_animated(nav, cmd);
}
static BOOL leaves(id page, SEL cmd) {
    return (S.told == GOES_BACK && page == S.current) || original_leaves(page, cmd);
}
static BOOL comes(id page, SEL cmd) {
    return (S.told == COMES_AGAIN && page == S.current) || original_comes(page, cmd);
}

// The pages in Music count when they begin and end to come or go, and what waits until that's even, like Cover Flow, waits forever if one has
// heard of two beginnings and one end. So when it isn't on its way anymore, it gets the rest.
static void even_out(UIViewController *page) {
    if (is(page, "IUiPodViewController") && [page _appearState] % 2 == 0)
        while ([page isTransitioning])
            [page endTransition];
}
// Takes away everything that was added. The pages and the controllers are already as they should be.
static void clear(void) {
    [S.timer invalidate];
    if (S.turns) {
        CFRunLoopObserverInvalidate(S.turns);
        CFRelease(S.turns);
    }
    forget_lists();
    stay(S.page);
    stay(S.under);
    stay(S.keys);
    [S.front removeFromSuperview];
    [S.toolsNow removeFromSuperview];
    [S.toolsThen removeFromSuperview];
    [S.shield removeFromSuperview];
    [S.box removeFromSuperview];
    if (S.keys && (S.x > 0) != S.keysCome && ![[S.window firstResponder] respondsToSelector:sel_registerName("insertText:")])
        // It stays outside until it's gone, unless the page before wants it now or a bit later
        [target performSelector:@selector(keyboard:) withObject:S.keys afterDelay:.4];
    else if (S.keys)
        move_keyboard(S.keys, 0);
    [S.window endDisablingInterfaceAutorotation];
    if (S.ignoring)
        [[objc_getClass("UIApplication") sharedApplication] endIgnoringInteractionEvents];
    id all[] = {S.front, S.shield, S.box, S.dim, S.shadow, S.tabs, S.toolsNow, S.toolsThen, S.tools, S.under, S.page, S.stage,
                S.bar, S.scroll, S.keys, S.timer, S.focus, S.accounts, S.buttons, S.window, S.previous, S.current, S.nav};
    const Bars noted[] = {S.before, S.left, S.then, S.held};
    UIViewController *current = S.current, *previous = S.previous;
    memset(&S, 0, sizeof S);
    for (unsigned i = 0; i < sizeof all / sizeof *all; i++)
        [all[i] autorelease];
    for (unsigned i = 0; i < sizeof noted / sizeof *noted; i++)
        for (int k = 0; k < THINGS; k++)
            [noted[i].dress.things[k] autorelease];
    even_out(current);
    even_out(previous);
}

// ---- The bars belong to the page in front
// Many pages change the bars when they come. Some change them back when they go, some only when they open another page, and some
// note how they were before that. So whatever the page before does to them is taken back at once, and done again when it's really
// there. Until then, everybody finds the bars of this page. And if the finger lets go early, each page finds them as it left them.
#define FAINT .001f
static id thing(int which) {
    UIToolbar *tools = [S.nav _existingToolbar];
    switch (which) {
        case TITLE_COLOR: return [S.bar tintColor];
        case TITLE_LETTERS: return [S.bar titleTextAttributes];
        case TITLE_SHADOW: return [S.bar shadowImage];
        case TITLE_PICTURE: case LOW_TITLE_PICTURE: return [S.bar backgroundImageForBarMetrics:which - TITLE_PICTURE];
        case TOOLS_COLOR: return [tools tintColor];
        default: return [tools backgroundImageForToolbarPosition:0 barMetrics:which - TOOLS_PICTURE];
    }
}
static void set_thing(int which, id to) {
    UIToolbar *tools = [S.nav _existingToolbar];
    switch (which) {
        case TITLE_COLOR: [S.bar setTintColor:to]; break;
        case TITLE_LETTERS: [S.bar setTitleTextAttributes:to]; break;
        case TITLE_SHADOW: [S.bar setShadowImage:to]; break;
        case TITLE_PICTURE: case LOW_TITLE_PICTURE: [S.bar setBackgroundImage:to forBarMetrics:which - TITLE_PICTURE]; break;
        case TOOLS_COLOR: [tools setTintColor:to]; break;
        default: [tools setBackgroundImage:to forToolbarPosition:0 barMetrics:which - TOOLS_PICTURE];
    }
}
static BOOL told_to_shine(UIView *bar, const char *class, const char *flags, int bit) {
    Ivar where = bar ? class_getInstanceVariable(objc_getClass(class), flags) : 0;
    return where && ((const unsigned char *)bar)[ivar_getOffset(where) + bit / 8] >> bit % 8 & 1;
}
static Bars bars(void) {
    UIToolbar *tools = [S.nav _existingToolbar];
    UIApplication *app = [objc_getClass("UIApplication") sharedApplication];
    Bars b = {[S.nav isNavigationBarHidden], [S.bar isHidden], [S.nav isToolbarHidden], [app isStatusBarHidden], [app statusBarStyle],
              [S.bar alpha], tools ? [tools alpha] : 1,
              {told_to_shine(S.bar, "UINavigationBar", "_navbarFlags", 19), tools != nil, told_to_shine(tools, "UIToolbar", "_toolbarFlags", 6),
               [S.bar barStyle], [tools barStyle], {nil}}};
    for (int i = 0; i < THINGS; i++)
        b.dress.things[i] = [[thing(i) retain] autorelease];
    return b;
}
static void keep(Bars *old, Bars new) {
    for (int i = 0; i < THINGS; i++) {
        [new.dress.things[i] retain];
        [old->dress.things[i] autorelease];
    }
    *old = new;
}
// There are three ways to do without a title bar
static BOOL has_bar(const Bars *b) {
    return !b->hidden && !b->off && b->alpha > 0;
}
static BOOL shines(const Dress *d) {
    return d->shines || (d->style == 2 && !d->things[TITLE_COLOR]);
}
static BOOL same(id a, id b) {
    return a == b || [a isEqual:b];
}
// When a title bar isn't to shine through anymore, its style changes, too. So that comes first.
static void change_dress(const Dress *from, const Dress *to) {
    UIToolbar *tools = to->tools ? [S.nav _existingToolbar] : nil;   // A new one had no other look before
    if (from->shines && !to->shines)
        [S.bar setTranslucent:NO];
    if (from->toolsShine && !to->toolsShine)
        [tools setTranslucent:NO];
    if ([S.bar barStyle] != to->style)
        [S.bar setBarStyle:to->style];
    if ([tools barStyle] != to->toolsStyle)
        [tools setBarStyle:to->toolsStyle];
    for (int i = 0; i < (tools ? THINGS : TOOLS_COLOR); i++)
        if (!same(thing(i), to->things[i]))
            set_thing(i, to->things[i]);
    if (!from->shines && to->shines)
        [S.bar setTranslucent:YES];
    if (!from->toolsShine && to->toolsShine)
        [tools setTranslucent:YES];
}
// Only changes what's different, and then this page may have to arrange its things in another way, unless it goes
static void change_bars(const Bars *to) {
    const Bars from = bars();
    UIApplication *app = [objc_getClass("UIApplication") sharedApplication];
    // What comes comes first and what goes goes last, so the page isn't taller in between
    if (from.noStatus && !to->noStatus)
        [app setStatusBarHidden:NO withAnimation:0];
    if (from.noTools && !to->noTools)
        [S.nav setToolbarHidden:NO animated:NO];
    if (from.hidden && !to->hidden)
        [S.nav setNavigationBarHidden:NO animated:NO];
    change_dress(&from.dress, &to->dress);
    if (from.toolsAlpha != to->toolsAlpha)
        [[S.nav _existingToolbar] setAlpha:to->toolsAlpha];
    if (from.alpha != to->alpha)
        [S.bar setAlpha:to->alpha];
    if (!from.hidden && to->hidden)
        [S.nav setNavigationBarHidden:YES animated:NO];
    // UIKit has just done this, too, if it brought the bar or took it away
    if ([S.bar isHidden] != (to->hidden || to->off))
        [S.bar setHidden:to->hidden || to->off];
    if (!from.noTools && to->noTools)
        [S.nav setToolbarHidden:YES animated:NO];
    if (from.status != to->status)
        [app setStatusBarStyle:to->status animated:NO];
    if (!from.noStatus && to->noStatus)
        [app setStatusBarHidden:YES withAnimation:0];
    if ((has_bar(&from) != has_bar(to) || shines(&from.dress) != shines(&to->dress) || from.noTools != to->noTools ||
         tools_shine(&from.dress) != tools_shine(&to->dress) || from.noStatus != to->noStatus) && !S.gone && [S.current isViewLoaded])
        [[S.current view] setNeedsLayout];
}
// How the bars were at another time, but with everything that somebody has changed since they're held back
static BOOL changed;
static Bars since(const Bars *then) {
    Bars now = bars(), to = *then;
    changed = NO;
    // If a title bar shines through, style 1 looks like 2, and UIKit makes 2 out of it when it takes away several pages in one step.
    if (S.gone && S.held.dress.shines && now.dress.shines && S.held.dress.style == 1 && now.dress.style == 2)
        now.dress.style = 1;
    // And when it isn't to shine through anymore, UIKit makes style 1 out of 2. Here, that was the style of this page.
    if (S.held.dress.shines && !now.dress.shines && S.held.dress.style == 2 && now.dress.style == 1) {
        now.dress.style = 2;
        if (to.dress.style == 2)
            to.dress.style = 1;
    }
#define SINCE(what) if (now.what != S.held.what) to.what = now.what, changed = YES
    SINCE(hidden);
    SINCE(off);
    SINCE(alpha);
    SINCE(noTools);
    SINCE(toolsAlpha);
    SINCE(noStatus);
    SINCE(status);
    SINCE(dress.shines);
    SINCE(dress.style);
    SINCE(dress.toolsShine);
    SINCE(dress.toolsStyle);
    for (int i = 0; i < THINGS; i++)
        if (!same(now.dress.things[i], S.held.dress.things[i]))
            to.dress.things[i] = now.dress.things[i], changed = YES;
    // At the end of a fade, apps hide the bar and make it clear again for the next time. If it's hidden anyway, only the second one shows.
    if (now.noTools && S.left.toolsAlpha > 0 && then->toolsAlpha == 0 && to.toolsAlpha > 0)
        to.noTools = YES;
    return to;
}
// An app can also put buttons right into the toolbar. UIKit doesn't know about them and takes the page's own ones whenever it shows it.
static void note_buttons(void) {
    id items = [[S.nav _existingToolbar] items];
    if ([S.nav isToolbarHidden] || ![items count] || [items isEqual:[S.current toolbarItems]])
        return;
    [S.buttons autorelease];
    S.buttons = [items retain];
}
// UIKit's own animations. The page may be gliding along at the same time.
static void stop_bars(void) {
    [[S.bar layer] removeAllAnimations];
    [[[S.nav _existingToolbar] layer] removeAllAnimations];
    [[S.page layer] removeAnimationForKey:@"position"];
    [[S.page layer] removeAnimationForKey:@"bounds"];
}
// With other bars, the page and its list get another place, and UIKit only looks after that in the next layout
static void bars_as_before(void) {
    UIToolbar *tools = [S.nav _existingToolbar];
    change_bars(&S.before);
    if (S.buttons && !S.before.noTools && ![S.buttons isEqual:[tools items]])
        [tools setItems:S.buttons animated:NO];
    stop_bars();
    [[S.nav view] setNeedsLayout];
    [[S.nav view] layoutIfNeeded];
}
// Nobody can see a bar that has its picture above it. With 0, UIKit would count it as hidden and make the page taller. Without a picture,
// it looks as before. In both cases it shows if somebody changes that later.
#define ALMOST .999f
static void hold_bars_back(void) {
    change_bars(&S.before);
    // Bars that have just come are above the clear sheet
    [[S.nav view] addSubview:S.shield];
    if (S.front && ![S.front superview])
        [[S.nav view] insertSubview:S.front belowSubview:S.shield];
    [S.bar setAlpha:S.front ? FAINT : S.before.alpha * ALMOST];
    [[S.nav _existingToolbar] setAlpha:S.tools ? FAINT : S.before.toolsAlpha * ALMOST];
    // This page moves when its bars go, and they shouldn't be seen going, either
    stop_bars();
    // UIKit looks after the page once more, before it moves
    [[S.nav view] layoutIfNeeded];
    [S.page setFrame:S.pageFrame];
    put_lists_back();
    keep(&S.held, bars());
}
// The page before may change a bar later, at the end of a fade for example. That's held back, too, before anybody can see it.
static void hold_late(void) {
    int phase = S.phase;
    Bars then = since(&S.then);
    if (!changed)
        return;
    keep(&S.then, then);
    S.phase = CLOSING;
    hold_bars_back();
    place(S.x);
    S.phase = phase;
}
static void put_previous_away(void) {
    // First the page goes and then its insets, like in UIKit, or a list at its end would get another place
    if (S.box && [S.under superview] == S.box) {
        // A field that waits for the keyboard forgets that when its page leaves the screen. UIKit reminds it in the same way.
        UIView *field = [S.under _findFirstSubviewWantingToBecomeFirstResponder];
        [S.under removeFromSuperview];
        [[S.previous view] removeFromSuperview];
        [field _becomeFirstResponderWhenPossible];
        // It has arranged its things for this swipe, and it does that again when it really comes
        [[S.previous view] setNeedsLayout];
    }
    add_insets(-1);
    S.insets.top = S.insets.bottom = 0;
}
// Some of Apple's pages keep in mind what's open, and forget it as soon as a swipe begins. If this page stays, they get it back.
// In Mail, the list of mailboxes tells the app that no account is open anymore. New mails would get another sender then.
static id mail(void) {
    id app = [objc_getClass("UIApplication") sharedApplication];
    return is(S.previous, "MailboxPickerController") && [app respondsToSelector:@selector(setSelectedAccounts:)] ? app : nil;
}
// Others note which page they've opened, or what somebody changes there. They take over what's chosen when this page goes or when they come
// again, and that's the end for the note. Whatever is chosen after that would be lost.
static const struct { const char *page, *note; char type; int none; } notes[] = {
    {"BookmarkInfoViewController", "_editingField", 'i', -1},   // Safari: the title or the address of a bookmark
    {"RCRecordingDetailViewController", "_outToLabels", 'I', 0},   // Voice Memos: the label
    {"PLSlideshowSettingsViewController", "_transitionsController", '@', 0},   // Photos: how one picture turns into the next
    {"PLSlideshowSettingsViewController", "_airPlayRoutesController", '@', 0},   // and where a slideshow plays
};
enum { NOTED = sizeof notes / sizeof *notes };
static void *note(int i) {
    Ivar where = is(S.previous, notes[i].page) ? class_getInstanceVariable(object_getClass(S.previous), notes[i].note) : 0;
    return where && *ivar_getTypeEncoding(where) == notes[i].type ? (char *)S.previous + ivar_getOffset(where) : 0;
}
static void keep_in_mind(void) {
    S.accounts = [[mail() selectedAccounts] retain];
    for (int i = 0; i < NOTED; i++) {
        const void *now = note(i);
        if (now)
            S.notes[i] = notes[i].type == '@' ? *(const id *)now == S.current : *(const int *)now;
    }
}
static void remind(void) {
    id app = mail();
    if (app && ![app selectedAccounts]) {
        [app setSelectedAccounts:S.accounts];
        [app setSelectedSourceType:[(id)S.previous selectedSourceType]];
    }
    for (int i = 0; i < NOTED; i++) {
        void *now = note(i);
        if (now && notes[i].type == '@') {
            if (!*(id *)now && S.notes[i])
                *(id *)now = [S.current retain];   // It releases the page when it takes over what's chosen
        } else if (now && *(const int *)now == notes[i].none) {
            *(int *)now = S.notes[i];
        }
    }
}
// These do something for good when they hear that they go: the page of a Wi-Fi network throws away an address that isn't complete yet, the one
// for updates stops looking, the one for call forwarding sends the number to the network, and the ones of an event in Calendar save it.
static BOOL leaves_for_good(id page) {
    return is(page, "APSettingsController") || is(page, "SoftwareUpdatePrefController") || is(page, "PHSettingsNumberEditingController") ||
           is(page, "EKEditItemViewController");
}
// The page before hears that it goes again, while the bars are as it left them. After that, they're as this page left them.
static void previous_goes(const Bars *then, const Bars *left, int told) {
    if (S.comes) {
        change_bars(then);
        S.told = told;
        [S.previous beginAppearanceTransition:NO animated:told != NOTHING];
        [S.previous endAppearanceTransition];
        S.told = NOTHING;
        S.comes = NO;
    }
    remind();
    change_bars(left);
    stop_bars();
}
// If UIKit doesn't make the last call to the page before
static void end_previous(void) {
    if ([S.nav topViewController] != S.previous)
        [S.previous beginAppearanceTransition:NO animated:NO];
    [S.previous endAppearanceTransition];
}
// Lets go of the page: everything as before. The same calls in the same order as in iOS 7.
static void cancel(void) {
    BOOL here = [S.stage window] == S.window;
    S.phase = CLOSING;
    if (!here)
        S.left.noTools |= S.waits && S.before.noTools;   // UIKit only brings it back if it's this page's turn to go
    place(0);
    put_previous_away();
    // If something was late, it's undone before the lists are noted, because they move along with the bars
    bars_as_before();
    if (!here)
        change_bars(&S.left);
    note_lists();
    previous_goes(&S.then, &S.left, STAYS_AWAY);
    if (here) {
        S.told = COMES_AGAIN;
        if (!S.final) {
            [S.current beginAppearanceTransition:YES animated:YES];
            [S.current endAppearanceTransition];
        }
        S.told = NOTHING;
        note_buttons();
        if (S.loads) {
            // The page before may have chosen a look for the whole app, and it won't do that again. So that stays, except for what this page
            // has just put back by itself.
            Bars before = S.before;
            before.dress = bars().dress;
            keep(&S.before, before);
        }
        bars_as_before();
    } else if (!S.final && [S.current _appearState] == 3) {
        // Another tab was opened, for example. This page hears that it comes when it really does, and then the bars are as it left them.
        [S.current endAppearanceTransition];
    }
    put_lists_back();
    // An app may put the keyboard away as soon as a page is about to leave, but this one stays
    if (S.focus && [S.window firstResponder] != S.focus)
        [S.focus becomeFirstResponder];
    clear();
}
static void finish(void) {
    S.phase = CLOSING;
    place(S.width);
    note_lists();
    keep(&S.then, since(&S.then));
    add_insets(-1);
    // If UIKit brings back the toolbar, it does that now, and the page before only takes it away after that. If it was there already, UIKit
    // would never take back its note that it isn't wanted.
    Bars then = S.then;
    if (S.waits)
        then.noTools = [S.nav isToolbarHidden];
    S.gone = YES;
    change_bars(&then);
    // Both already know that they come and go, so the calls to say so are left out in begin() below. UIKit's calls at
    // the end then come from UIKit itself, in its order.
    S.handing = YES;
    [S.nav popViewControllerAnimated:NO];
    [[S.previous view] setNeedsLayout];
    [[S.nav view] layoutIfNeeded];
    S.handing = NO;
    id pages = [S.nav viewControllers];
    for (unsigned i = 0; i < [pages count]; i++)
        if ([pages objectAtIndex:i] == S.current) {
            S.gone = NO;
            bars_as_before();
            add_insets(1);
            put_lists_back();
            cancel();
            return;
        }
    // Many apps keep a page and open it again later, so it's left as it was, too
    if ([S.current isViewLoaded] && ![[S.current view] superview])
        [[S.current view] setFrame:S.viewFrame];
    put_lists_back();
    if (!S.handedCurrent && !S.final)
        [S.current endAppearanceTransition];
    if (!S.handedPrevious)
        end_previous();
    clear();
}
// UIKit takes this page away because the app opens or closes a page by itself, or it's gone from the screen together with everything around it.
// It already knows that it goes, so the bars change now as they did when it heard that, before any other page finds them.
static void moves_on(BOOL back) {
    int phase = S.phase;
    S.phase = CLOSING;   // The bars tell everybody that they change, but here that doesn't end the swipe
    S.gone = YES;
    note_lists();
    Bars then = since(&S.then), left = since(&S.left);
    if (S.waits) {
        // If the toolbar is there now, that was UIKit, and both pages have already found it like that
        then.noTools = S.then.noTools;
        left.noTools = S.left.noTools || [S.nav isToolbarHidden];
    }
    if (back) {
        change_bars(&then);
        [[S.previous view] setNeedsLayout];
    } else {
        put_previous_away();
        previous_goes(&then, &left, NOTHING);
    }
    put_lists_back();
    S.phase = phase;
}
// The app changed its pages by itself in the meantime, or they're gone from the screen
static BOOL still_there(void) {
    return !S.gone && [S.nav topViewController] == S.current && page_before(S.nav) == S.previous && ![S.nav disappearingViewController] &&
           [S.stage window] == S.window && [S.page superview] == S.stage;
}
static void give_up(void) {
    UIViewController *top = [S.nav topViewController];
    S.phase = CLOSING;
    if (top == S.current && !S.gone) {
        cancel();
        return;
    }
    if (!S.gone && S.box)
        moves_on(top == S.previous);
    // UIKit may be moving this page right now, so it stays as it is, unless it's already here again. Both get the rest of their calls.
    if (top == S.current)
        place(0);
    put_previous_away();
    if (!S.final && [S.current _appearState] == 3)
        [S.current endAppearanceTransition];
    if (S.comes)
        end_previous();
    S.x = 0;
    clear();
}

static void turn_ends(void *observer, unsigned long activity, void *info) {
    [target tick:nil];
}
static void start(UINavigationController *nav) {
    if (!can_go_back(nav))
        return;
    UIPeripheralHost *host = [objc_getClass("UIPeripheralHost") sharedInstance];
    BOOL typing = [host isOnScreen];
    memset(&S, 0, sizeof S);
    S.phase = CLOSING;
    S.nav = [nav retain];
    S.current = [[nav topViewController] retain];
    S.previous = [page_before(nav) retain];
    S.window = [[[nav view] window] retain];
    S.focus = [[S.window firstResponder] retain];
    S.stage = [[nav navigationTransitionView] retain];
    S.page = [[[S.current view] superview] retain];
    S.pageFrame = [S.page frame];
    S.viewFrame = [[S.current view] frame];
    S.width = S.pageFrame.size.width;
    S.height = [S.stage bounds].size.height;
    S.bar = [[nav navigationBar] retain];
    S.barFrame = [S.bar frame];
    S.barFrame.size.height += BAR_SHADOW;
    keep(&S.before, bars());
    note_buttons();
    [S.window beginDisablingInterfaceAutorotation];
    // No other finger may press anything now, so there's a clear sheet above the page and the bar. Switching them off would do
    // that, too, but iOS 6 then takes the keyboard away from the page, and with it a text field like the one in Messages.
    S.shield = [[UIView alloc] initWithFrame:[[nav view] bounds]];
    [[nav view] addSubview:S.shield];

    static Look now, then;
    [[S.previous navigationItem] _setBackButtonPressed:NO];
    look_at(S.bar, &now);
    UIToolbar *tools = S.before.noTools || S.before.toolsAlpha < .01f ? nil : [nav _existingToolbar];
    id toolsNow = tools ? picture_of(tools, BAR_SHADOW, 0) : nil;
    CGRect toolsPlace = [tools frame];

    // Brings back the toolbar if this page doesn't want it, loads the page before if it isn't there anymore, then says what happens. The app
    // may do anything in there.
    note_lists();
    S.waits = toolbar_waits();
    if (S.waits)
        [nav setToolbarHidden:NO animated:NO];
    keep_in_mind();
    S.told = GOES_BACK;
    if (![S.previous isViewLoaded]) {
        S.loads = YES;
        [S.previous view];
    }
    S.final = leaves_for_good(S.current);
    if (!S.final)
        [S.current beginAppearanceTransition:NO animated:YES];
    S.told = NOTHING;
    keep(&S.left, bars());
    if (still_there()) {
        S.comes = YES;
        S.told = GOES_BACK;
        [S.previous beginAppearanceTransition:YES animated:YES];
        S.told = NOTHING;
    }
    keep(&S.then, bars());
    if (!still_there()) {
        put_lists_back();
        give_up();
        return;
    }

    // A search that goes on in the page before takes the title bar away, too, but only when the page is really back
    BOOL noBar = !has_bar(&S.then);
    S.underFrame = [nav _frameForViewController:S.previous];
    if ([[S.previous searchDisplayController] hidNavigationBar]) {
        float height = [S.bar frame].size.height;
        if (S.underFrame.origin.y >= height) {
            S.underFrame.origin.y -= height;
            S.underFrame.size.height += height;
        }
        noBar = YES;
    }
    add_tabs();
    add_tools(toolsNow, toolsPlace);
    // In the same order as UIKit, or a list at its end would get another place
    S.scroll = [[S.previous contentScrollView] retain];
    S.insets = [nav _expectedContentInsetDeltaForViewController:S.previous];
    add_insets(1);
    S.under = [[objc_getClass("UIViewControllerWrapperView") wrapperViewForView:[S.previous view] frame:S.underFrame] retain];

    // The page before lies in a box that's as wide as the gap, so it can't shine through a page without background
    CGRect zero = {{0, 0}, {0, 0}};
    S.box = [[UIView alloc] initWithFrame:zero];
    [S.box setClipsToBounds:YES];
    [S.box setAutoresizesSubviews:NO];
    [S.box setUserInteractionEnabled:NO];
    S.dim = [[UIView alloc] initWithFrame:zero];
    [S.dim setBackgroundColor:[objc_getClass("UIColor") colorWithWhite:0 alpha:1]];
    S.shadow = [[objc_getClass("UIImageView") alloc] initWithImage:shadow_picture()];
    [S.box addSubview:S.under];
    if (S.tabs)
        [S.box addSubview:S.tabs];
    if (S.toolsThen && !S.toolsStay)
        [S.box addSubview:S.toolsThen];
    [S.box addSubview:S.dim];
    [S.box addSubview:S.shadow];
    // If somebody was typing on the page before, like in a search in Contacts, UIKit gives it the keyboard as soon as it's on the screen.
    // That has to wait until it's really back.
    Class views = objc_getClass("UIView");
    [views _beginDisablingPromoteDescendantToFirstResponder];
    [S.stage insertSubview:S.box belowSubview:S.page];
    [views _endDisablingPromoteDescendantToFirstResponder];

    if (now.complete) {
        if (noBar)
            build_bar(&now, 0);
        else if (can_look_back() && look_back(&then))
            build_bar(&now, &then);
    }
    // It arranges its things while its own bars are there
    [S.under layoutIfNeeded];
    hold_bars_back();
    if ([host isOnScreen] && [[[host view] layer] respondsToSelector:@selector(setSublayerTransform:)]) {
        S.keys = [[host view] retain];
        S.keysCome = !typing;   // The list in Contacts does that, if somebody was searching
    }
    S.timer = [[objc_getClass("NSTimer") timerWithTimeInterval:.05 target:target selector:@selector(tick:) userInfo:nil repeats:YES] retain];
    [[objc_getClass("NSRunLoop") mainRunLoop] addTimer:S.timer forMode:@"kCFRunLoopCommonModes"];
    // Core Animation shows everything when the run loop has nothing left to do, as number 2000000. This comes right before it.
    S.turns = CFRunLoopObserverCreate(0, 0xa0, YES, 1999999, turn_ends, 0);
    if (S.turns)
        CFRunLoopAddObserver(CFRunLoopGetMain(), S.turns, kCFRunLoopCommonModes);
    S.phase = FINGER;
}

static void arrive(void) {
    if (S.to > 0)
        finish();
    else
        cancel();
}
static void let_go(BOOL goes, float speed) {
    double lasts = swipe_time(goes ? S.width - S.x : S.x, S.width, speed);
    S.phase = REST;
    S.to = goes ? S.width : 0;
    S.ends = CACurrentMediaTime() + lasts;
    S.ignoring = YES;
    [[objc_getClass("UIApplication") sharedApplication] beginIgnoringInteractionEvents];
    if (lasts > 0)
        glide(S.to, lasts);
    else
        arrive();
}

@implementation SkeuseSwipeBack
- (void)pan:(SkeuseEdgePan *)pan {
    int state = [pan state];
    if (state == BEGAN) {
        start([[pan view] nextResponder]);
        // The app can let time pass while its pages hear about it, and then the finger may be gone by now
        if (S.phase == FINGER && [pan state] != BEGAN && [pan state] != CHANGED) {
            give_up();
            return;
        }
    }
    if (S.phase != FINGER || [S.nav view] != [pan view])
        return;
    if (!still_there()) {
        give_up();
        return;
    }
    if (state == BEGAN || state == CHANGED) {
        place(swipe_shift(&pan->swipe, S.width));
        return;
    }
    // If the app has changed something just now, everything goes back to where the finger left it first
    [self tick:nil];
    float speed = state == ENDED ? swipe_speed(&pan->swipe, pan->now) : 0;
    BOOL goes = state == ENDED && swipe_finishes(S.x, S.width, speed);
    if (S.phase == FINGER)
        let_go(goes, goes ? speed : -speed);
}
// At the end of every turn, and at least twenty times a second as long as there's a swipe. So whatever happens to the app or the
// animation, it comes to an end.
- (void)tick:(id)timer {
    if (S.phase != FINGER && S.phase != REST)
        return;
    if (!still_there()) {
        give_up();
        return;
    }
    hold_late();
    lists_moved();   // One may still be rolling
    // If UIKit wants to arrange something, it does that now, and it would put this page back to the edge
    [[S.nav view] layoutIfNeeded];
    CGRect page = [S.page frame], start = S.pageFrame;
    if (page.origin.x != start.origin.x + S.x || page.origin.y != start.origin.y || !same_size(page.size, start.size)) {
        place(S.x);
        put_lists_back();
    }
    if (S.phase == REST && CACurrentMediaTime() >= S.ends)
        arrive();
}
- (void)animationDidStop:(id)animation finished:(BOOL)finished {
    if (S.phase == REST && finished && still_there())
        arrive();
}
// The app goes to the background
- (void)stop:(id)notification {
    if (S.phase == REST && S.to > 0 && still_there())
        finish();
    else if (S.phase == FINGER || S.phase == REST)
        give_up();
}
// A call makes the status bar taller. If it comes or goes, that's the app, and it's held back like the other bars
- (void)status:(id)notification {
    if ([[objc_getClass("UIApplication") sharedApplication] isStatusBarHidden] == S.held.noStatus)
        [self stop:notification];
}
- (void)keyboard:(id)notification {
    UIPeripheralHost *host = [objc_getClass("UIPeripheralHost") sharedInstance];
    if (!S.keys)
        move_keyboard([host view], 0);
}
@end

// ---- What gets replaced
static void (*original_load)(id, SEL);
static void load(UINavigationController *nav, SEL cmd) {
    original_load(nav, cmd);
    if (![nav isViewLoaded])
        return;
    SkeuseEdgePan *pan = [[SkeuseEdgePan alloc] initWithTarget:target action:@selector(pan:)];
    [pan setDelaysTouchesEnded:NO];
    [[nav view] addGestureRecognizer:pan];
    [pan release];
}
static void (*original_begin)(id, SEL, BOOL, BOOL);
static void begin(id controller, SEL cmd, BOOL appears, BOOL animated) {
    if (S.handing && controller == S.current && !appears && !S.final)
        S.handedCurrent = YES;
    else if (S.handing && controller == S.previous && appears) {
        S.handedPrevious = YES;
        // The page before had already taken it away again when it heard that it comes
        if (S.waits && S.then.noTools)
            [S.nav setToolbarHidden:YES animated:NO];
    } else {
        if (controller == S.current && !appears && !S.gone && (S.phase == FINGER || S.phase == REST))
            moves_on([S.nav topViewController] == S.previous);
        original_begin(controller, cmd, appears, animated);
    }
}

static BOOL wanted(void) {
    // Only apps. The Home Screen and services have no pages, or not for this. Setup and services with a screen don't either.
    static const char *const never[] = {"com.apple.purplebuddy", "com.apple.quicklook", "com.apple.TextInput", "com.apple.AdSheet"};
    const char *path = _dyld_get_image_name(0);
    if (!path || strstr(path, "/SpringBoard.app/") || !strstr(path, "/Applications/") || !strstr(path, ".app/"))
        return NO;
    const void *name = CFBundleGetIdentifier(CFBundleGetMainBundle());
    char id[200];
    if (name && CFStringGetCString(name, id, sizeof id, 0x08000100))
        for (unsigned i = 0; i < sizeof never / sizeof *never; i++)
            if (!strncmp(id, never[i], strlen(never[i])))
                return NO;
    return YES;
}
static IMP replace(const char *class, const char *method, IMP new) {
    return method_setImplementation(class_getInstanceMethod(objc_getClass(class), sel_registerName(method)), new);
}
static void replace_all(void) {
    Origin top_page;
    original_begin = (void *)replace("UIViewController", "beginAppearanceTransition:animated:", (IMP)begin);
    original_leaves = (void *)replace("UIViewController", "isMovingFromParentViewController", (IMP)leaves);
    original_comes = (void *)replace("UIViewController", "isMovingToParentViewController", (IMP)comes);
    original_pages = (void *)replace("UINavigationController", "viewControllers", (IMP)pages);
    original_top = (void *)replace("UINavigationController", "topViewController", (IMP)top);
    original_visible = (void *)replace("UINavigationController", "visibleViewController", (IMP)visible);
    original_leaving = (void *)replace("UINavigationController", "disappearingViewController", (IMP)leaving);
    original_operation = (void *)replace("UINavigationController", "lastOperation", (IMP)operation);
    original_animated = (void *)replace("UINavigationController", "wasLastOperationAnimated", (IMP)animated);
    if (dladdr((const void *)original_top, &top_page))
        uikit = top_page.start;
}
// UIKit's answer to whether a page may go. If an app has its own in a category, it asks something there, and only the button does that.
static IMP ordinary_answer(void) {
    IMP answer = class_getMethodImplementation(objc_getClass("UINavigationController"), @selector(navigationBar:shouldPopItem:));
    Origin from;
    return dladdr((const void *)answer, &from) && from.start == _dyld_get_image_header(0) ? 0 : answer;
}
__attribute__((constructor)) static void setup(void) {
    if (!wanted())
        return;
    for (unsigned i = 0; i < sizeof needed / sizeof *needed; i++) {
        Class class = objc_getClass(needed[i].class);
        Method method = class ? class_getInstanceMethod(class, sel_registerName(needed[i].method)) : 0;
        const char *types = method ? method_getTypeEncoding(method) : 0;
        if (!types || strcmp(types, needed[i].types))
            return;
    }
    Class wrapper = objc_getClass("UIViewControllerWrapperView");
    if (!wrapper || !class_getClassMethod(wrapper, @selector(wrapperViewForView:frame:)) ||
        !class_getClassMethod(wrapper, @selector(_beginDisablingPromoteDescendantToFirstResponder)) ||
        !class_getClassMethod(wrapper, @selector(_endDisablingPromoteDescendantToFirstResponder)))
        return;
    ordinary_should_pop = ordinary_answer();
    target = [[SkeuseSwipeBack alloc] init];
    id center = [objc_getClass("NSNotificationCenter") defaultCenter];
    [center addObserver:target selector:@selector(stop:) name:@"UIApplicationWillResignActiveNotification" object:nil];
    [center addObserver:target selector:@selector(status:) name:@"UIApplicationWillChangeStatusBarFrameNotification" object:nil];
    [center addObserver:target selector:@selector(keyboard:) name:@"UIKeyboardWillShowNotification" object:nil];
    replace_all();
    original_load = (void *)replace("UINavigationController", "loadView", (IMP)load);
}
