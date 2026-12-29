// Runs the whole swipe on a Mac, with small stand-ins for UIKit that do what iOS 6.1.4 does in the same places: calls to
// controllers are counted, going back is one step, and everything that was moved has to be back in its place at the end.
// xcrun clang -fno-objc-arc -w tools/swipeback/test_pages.m -framework Foundation -o /tmp/test_pages && /tmp/test_pages
#define objc_getClass stand_in
#include "SkeuseSwipeBack.m"
#undef objc_getClass
#include <stdio.h>
extern char *strcat(char *, const char *);

extern Class objc_getClass(const char *);
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
@interface NSObject (Count)
- (unsigned long)retainCount;
@end
@interface NSMutableArray : NSObject
- (void)addObject:(id)object;
- (void)insertObject:(id)object atIndex:(unsigned long)index;
- (void)removeObjectIdenticalTo:(id)object;
- (unsigned long)indexOfObjectIdenticalTo:(id)object;
- (void)removeLastObject;
- (id)lastObject;
@end
@interface NSSet : NSObject
+ (id)setWithObject:(id)object;
@end

static int failed;
static const char *title;
// It must never come back: on an iPhone 7, iOS 6 apps wait for it forever
#define CHECK_NAME(name) if (!strcmp(name, "CADisplayLink")) { failed++; printf("%s: waits for a CADisplayLink\n", title); }
// A Mac has these classes itself
Class stand_in(const char *name) {
    static const char *const ours[] = {"NSTimer", "NSRunLoop", "NSValue", "CABasicAnimation", "CAMediaTimingFunction"};
    for (unsigned i = 0; i < sizeof ours / sizeof *ours; i++)
        if (!strcmp(name, ours[i]))
            return objc_getClass("StandInMotion");
    CHECK_NAME(name);
    return objc_getClass(name);
}

#define CHECK(what) do { if (!(what)) { failed++; printf("%s, line %d: %s\n", title, __LINE__, #what); } } while (0)
static char calls[1000];
static void say(const char *who, const char *what) {
    strcat(strcat(strcat(calls, who), what), " ");
}
static int rotation, ignored, pictures;
static double pretended;
double CACurrentMediaTime(void) { return pretended; }

// Drawing
@implementation NSObject (Stand)
- (void)setFill {}
@end
@interface UIImage : NSObject @end
@implementation UIImage
- (void *)CGImage { return self; }
@end
@interface UIColor : NSObject @end
@implementation UIColor
+ (id)colorWithWhite:(float)white alpha:(float)alpha { return [[self new] autorelease]; }
@end
@interface StandInLayer : NSObject { @public UIView *view; float moved; int ways; } @end
static int all_ways;
static int same_background = 1;
void UIGraphicsBeginImageContextWithOptions(CGSize s, BOOL o, float f) { CHECK(s.width >= 1 && s.height >= 1); }
void UIGraphicsEndImageContext(void) {}
void *UIGraphicsGetCurrentContext(void) { return &pictures; }
id UIGraphicsGetImageFromCurrentImageContext(void) { pictures++; return [[UIImage new] autorelease]; }
void CGContextTranslateCTM(void *c, float x, float y) {}
void CGContextFillRect(void *c, CGRect r) {}
void *CGImageGetDataProvider(void *i) { return i; }
CFDataRef CGDataProviderCopyData(void *p) {
    static unsigned char n;
    if (!same_background)
        n++;
    return CFDataCreate(0, &n, 1);
}

// Views
@interface UIWindow : UIView @end
@interface UIImageView : UIView @end
@interface UISlider : UIView @end
@interface UIViewControllerWrapperView : UIView @end
@implementation UIView {
@public
    CGRect frame;
    float alpha;
    BOOL hidden, locked;
    UIView *super_;
    NSMutableArray *subs, *pans;
    StandInLayer *layer;
    id owner;
}
- (id)init { CGRect r = {{0, 0}, {0, 0}}; return [self initWithFrame:r]; }
- (id)initWithFrame:(CGRect)f {
    frame = f;
    alpha = 1;
    subs = [NSMutableArray new];
    pans = [NSMutableArray new];
    layer = [StandInLayer new];
    layer->view = self;
    return self;
}
- (id)initWithImage:(id)image { CGRect r = {{0, 0}, {50, 30}}; CHECK(image); return [self initWithFrame:r]; }
- (void)dealloc { [subs release]; [pans release]; [layer release]; [super dealloc]; }
- (CGRect)frame { return frame; }
- (CGRect)bounds { CGRect r = {{0, 0}, frame.size}; return r; }
- (float)alpha { return alpha; }
- (BOOL)isHidden { return hidden; }
- (BOOL)isUserInteractionEnabled { return !locked; }
- (UIView *)superview { return super_; }
- (UIView *)window { return is(self, "UIWindow") ? self : [super_ window]; }
- (id)subviews { return subs; }
- (id)layer { return layer; }
- (id)nextResponder { return owner ? owner : super_; }
- (id)gestureRecognizers { return pans; }
- (id)firstResponder { return nil; }
- (BOOL)isDescendantOfView:(UIView *)view { return self == view || [super_ isDescendantOfView:view]; }
- (void)setFrame:(CGRect)f { frame = f; }
- (void)setAlpha:(float)a { alpha = a; }
- (void)setBackgroundColor:(id)c {}
- (void)setClipsToBounds:(BOOL)c {}
- (void)setAutoresizesSubviews:(BOOL)r {}
- (void)setUserInteractionEnabled:(BOOL)e { locked = !e; }
- (void)insert:(UIView *)view at:(unsigned long)index {
    [view retain];
    [view removeFromSuperview];
    [subs insertObject:view atIndex:index > [subs count] ? [subs count] : index];
    view->super_ = self;
    [view release];
}
- (void)addSubview:(UIView *)view { [self insert:view at:1000]; }
- (void)insertSubview:(UIView *)v belowSubview:(UIView *)o { [self insert:v at:[subs indexOfObjectIdenticalTo:o]]; }
- (void)insertSubview:(UIView *)v aboveSubview:(UIView *)o { [self insert:v at:[subs indexOfObjectIdenticalTo:o] + 1]; }
- (void)removeFromSuperview {
    UIView *from = super_;
    super_ = nil;
    if (from)
        [from->subs removeObjectIdenticalTo:self];
}
- (void)layoutIfNeeded {}
- (void)addGestureRecognizer:(id)r { [pans addObject:r]; }
- (CGPoint)convertPoint:(CGPoint)p toView:(UIView *)v {
    for (UIView *u = self; u; u = u->super_)
        p.x += u->frame.origin.x, p.y += u->frame.origin.y;
    return p;
}
- (void)beginDisablingInterfaceAutorotation { rotation++; }
- (void)endDisablingInterfaceAutorotation { rotation--; }
+ (id)wrapperViewForView:(UIView *)view frame:(CGRect)f {
    UIView *wrapper = [view superview];
    if (!is(wrapper, "UIViewControllerWrapperView")) {
        wrapper = [[[UIViewControllerWrapperView alloc] initWithFrame:f] autorelease];
        [wrapper addSubview:view];
    }
    [wrapper setFrame:f];
    return wrapper;
}
@end
@implementation UIWindow @end
@implementation UIImageView @end
@implementation UISlider @end
@implementation UIViewControllerWrapperView @end
@implementation StandInLayer
- (void)setHidden:(BOOL)h { view->hidden = h; }
- (void)renderInContext:(void *)c {}
- (void)removeAllAnimations { all_ways -= ways; ways = 0; }
- (void)addAnimation:(id)a forKey:(id)k { CHECK(a && k); ways++; all_ways++; }
- (void)removeAnimationForKey:(id)k { [self removeAllAnimations]; }
- (CGPoint)position { CGRect f = [view frame]; CGPoint p = {f.origin.x + f.size.width / 2, f.origin.y + f.size.height / 2}; return p; }
- (CGRect)bounds { return [view bounds]; }
- (float)opacity { return [view alpha]; }
- (void)setSublayerTransform:(CATransform3D)t { moved = t.m41; }
@end

// The bar
@implementation UINavigationItem {
@public
    BOOL hides, supplements;
    NSMutableArray *left;
    UIView *titleView, *back;
}
- (id)init { CGRect t = {{150, 0}, {80, 44}}, b = {{5, 7}, {60, 30}}; titleView = [[UIView alloc] initWithFrame:t]; back = [[UIView alloc] initWithFrame:b]; left = [NSMutableArray new]; return self; }
- (BOOL)hidesBackButton { return hides; }
- (BOOL)leftItemsSupplementBackButton { return supplements; }
- (id)leftBarButtonItems { return left; }
- (id)prompt { return nil; }
- (id)_customLeftViews { return nil; }
- (id)_customRightViews { return nil; }
- (UIView *)_titleView { return titleView; }
- (void)_updateViewsForBarSizeChangeAndApply:(BOOL)a {}
- (void)_setBackButtonPressed:(BOOL)p {}
@end
@implementation UINavigationBar { @public NSMutableArray *items; int still; }
- (id)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; items = [NSMutableArray new]; return self; }
- (UINavigationItem *)topItem { return [items lastObject]; }
- (id)items { return items; }
- (BOOL)isTranslucent { return NO; }
- (UIView *)_backgroundView { return nil; }
- (UIView *)currentBackButton { return [items count] < 2 ? nil : ((UINavigationItem *)[items objectAtIndex:[items count] - 2])->back; }
- (void)disableAnimation { still++; }
- (void)enableAnimation { still--; }
- (void)show {
    while ([[self subviews] count])
        [[[self subviews] objectAtIndex:0] removeFromSuperview];
    [self addSubview:[[self topItem] _titleView]];
    if ([self currentBackButton])
        [self addSubview:[self currentBackButton]];
}
- (void)popNavigationItem { CHECK(still); [items removeLastObject]; [self show]; }
- (void)_pushNavigationItem:(UINavigationItem *)i transition:(int)t { CHECK(!t); [items addObject:i]; [self show]; }
- (void)_setLeftViews:(id)l rightViews:(id)r {}
- (void)updatePrompt {}
@end

// Controllers. The calls work like in 6.1.4: they count, the same direction again is quiet, the other one turns it around.
// In the list of calls, C- means C will disappear, C-- it did, P+ and P++ the same for appear, N! that the delegate heard of it.
@implementation UIViewController {
@public
    const char *name;
    UIView *view;
    UINavigationItem *item;
    int level, state;
    BOOL appears, hidesTabs;
    UIViewController *presented;
    UITabBarController *tabs;
    void (*will)(BOOL);
}
- (id)init { CGRect r = {{0, 0}, {375, 603}}; view = [[UIView alloc] initWithFrame:r]; item = [UINavigationItem new]; return self; }
- (UIView *)view { return view; }
- (BOOL)isViewLoaded { return view != nil; }
- (int)_appearState { return state; }
- (UINavigationItem *)navigationItem { return item; }
- (id)presentedViewController { return presented; }
- (id)tabBarController { return tabs; }
- (id)contentScrollView { return view; }
- (BOOL)hidesBottomBarWhenPushed { return hidesTabs; }
- (void)beginAppearanceTransition:(BOOL)a animated:(BOOL)n {
    level++;
    if (level >= 2) {
        if (appears == a)
            return;
        level = 1;
    }
    appears = a;
    state = a ? 1 : 3;
    say(name, a ? "+" : "-");
    if (will)
        will(a);
}
- (void)endAppearanceTransition {
    CHECK(level > 0);
    if (--level)
        return;
    state = appears ? 2 : 0;
    say(name, appears ? "++" : "--");
}
@end
@implementation UITabBarController { @public UIView *bar; BOOL away; id selected; }
- (UIView *)tabBar { return bar; }
- (BOOL)_isBarHidden { return away; }
- (id)_selectedViewControllerInTabBar { return selected; }
@end
@implementation UINavigationController {
@public
    NSMutableArray *pages;
    UINavigationBar *bar;
    UIView *stage;
    UIViewController *leaving;
    BOOL barHidden, refuses;
    float inset;
}
- (id)viewControllers { return [[pages copy] autorelease]; }
- (UIViewController *)topViewController { return [pages lastObject]; }
- (UIViewController *)disappearingViewController { return leaving; }
- (UINavigationBar *)navigationBar { return bar; }
- (UIView *)navigationTransitionView { return stage; }
- (BOOL)isNavigationBarHidden { return barHidden; }
- (BOOL)needsDeferredTransition { return NO; }
- (BOOL)_isTransitioning { return NO; }
- (BOOL)_shouldPopFromLandscapeToPortraitOrientation { return NO; }
- (BOOL)navigationBar:(id)b shouldPopItem:(id)i { return YES; }
- (CGRect)_frameForViewController:(UIViewController *)c { CGRect r = {{0, barHidden ? 0 : 44}, {375, barHidden ? 647 : 603}}; return r; }
- (UIEdgeInsets)_expectedContentInsetDeltaForViewController:(UIViewController *)c { UIEdgeInsets i = {44, 0, 0, 0}; return i; }
- (void)_applyScrollContentInsetDelta:(UIEdgeInsets)d toScrollView:(id)v { inset += d.top; }
- (void)show:(UIViewController *)to from:(UIViewController *)from {
    [from beginAppearanceTransition:NO animated:NO];
    [to beginAppearanceTransition:YES animated:NO];
    UIView *old = [[from view] superview];
    CHECK(!from || [[stage subviews] lastObject] == old);
    [stage addSubview:[UIView wrapperViewForView:[to view] frame:[self _frameForViewController:to]]];
    [[from view] removeFromSuperview];
    [old removeFromSuperview];
    [from endAppearanceTransition];
    [to endAppearanceTransition];
}
- (void)push:(UIViewController *)c {
    UIViewController *from = [self topViewController];
    [pages addObject:c];
    [bar _pushNavigationItem:[c navigationItem] transition:0];
    [self show:c from:from];
}
- (id)popViewControllerAnimated:(BOOL)animated {
    if (refuses)
        return nil;
    UIViewController *from = [[[self topViewController] retain] autorelease];
    [pages removeLastObject];
    [bar disableAnimation];
    [bar popNavigationItem];
    [bar enableAnimation];
    [self show:[self topViewController] from:from];
    say(name, "!");
    return from;
}
@end

// The rest
@implementation UIApplication
+ (UIApplication *)sharedApplication { static id a; return a ? a : (a = [self new]); }
- (void)beginIgnoringInteractionEvents { ignored++; }
- (void)endIgnoringInteractionEvents { ignored--; }
@end
static BOOL typing;
@implementation UIPeripheralHost
+ (UIPeripheralHost *)sharedInstance { static id a; return a ? a : (a = [self new]); }
- (BOOL)isOnScreen { return typing; }
- (UIView *)view { static id v; return v ? v : (v = [UIView new]); }
@end
static int timers;
@interface StandInMotion : NSObject { BOOL timer; } @end
@implementation StandInMotion
+ (id)timerWithTimeInterval:(double)t target:(id)o selector:(SEL)s userInfo:(id)i repeats:(BOOL)r { CHECK(t > 0 && t < .11 && r); StandInMotion *m = [[self new] autorelease]; m->timer = YES; return m; }
+ (id)mainRunLoop { return [[self new] autorelease]; }
- (void)addTimer:(id)t forMode:(id)m { CHECK(t && m); timers++; }
- (void)invalidate { CHECK(timer); timers--; }
+ (id)valueWithCGPoint:(CGPoint)p { return [[self new] autorelease]; }
+ (id)valueWithCGRect:(CGRect)r { return [[self new] autorelease]; }
+ (id)functionWithControlPoints:(float)a :(float)b :(float)c :(float)d { return [[self new] autorelease]; }
+ (id)animationWithKeyPath:(id)p { CHECK(p); return [[self new] autorelease]; }
- (void)setFromValue:(id)v { CHECK(v); }
- (void)setDuration:(double)d { CHECK(d >= .1 && d < .36); }
- (void)setTimingFunction:(id)f { CHECK(f); }
- (void)setDelegate:(id)d {}
@end
static BOOL timeless;
@implementation UITouch { @public CGPoint p; double t; UIView *view; }
- (UIView *)view { return view; }
- (CGPoint)locationInView:(UIView *)v { return p; }
- (double)timestamp { return timeless ? 0 : t; }
@end
@implementation UIGestureRecognizer { @public UIView *view; int state; BOOL off; id action; int toggles; }
- (id)initWithTarget:(id)t action:(SEL)a { action = t; return self; }
- (UIView *)view { return view; }
- (int)state { return state; }
- (void)setState:(int)s { state = s; }
- (void)setEnabled:(BOOL)e { off = !e; toggles++; }
- (BOOL)isEnabled { return !off; }
- (void)setDelaysTouchesEnded:(BOOL)d {}
- (void)ignoreTouch:(id)t forEvent:(id)e {}
- (void)touchesBegan:(id)t withEvent:(id)e {}
- (void)touchesMoved:(id)t withEvent:(id)e {}
- (void)touchesEnded:(id)t withEvent:(id)e {}
- (void)touchesCancelled:(id)t withEvent:(id)e {}
- (BOOL)canBePreventedByGestureRecognizer:(id)o { return YES; }
- (void)reset { state = POSSIBLE; }
@end
@interface UIPanGestureRecognizer : UIGestureRecognizer @end
@implementation UIPanGestureRecognizer @end
@interface Asks : UINavigationController @end
@implementation Asks
- (BOOL)navigationBar:(id)b shouldPopItem:(id)i { return NO; }
@end

// One app with three pages: A, then P, then C on top
static UIWindow *window;
static UINavigationController *nav;
static UIViewController *A, *P, *C;
static SkeuseEdgePan *pan;
static UITouch *touch;
static void *pool;
static unsigned long countP, countC;
static void app(const char *name, const char *class) {
    title = name;
    pool = objc_autoreleasePoolPush();
    CGRect screen = {{0, 0}, {375, 667}}, inside = {{0, 20}, {375, 647}}, bar = {{0, 0}, {375, 44}};
    window = [[UIWindow alloc] initWithFrame:screen];
    nav = [objc_getClass(class) new];
    nav->pages = [NSMutableArray new];
    [nav->view setFrame:inside];
    nav->view->owner = nav;
    nav->bar = [[UINavigationBar alloc] initWithFrame:bar];
    CGRect all = {{0, 0}, inside.size};
    nav->stage = [[UIView alloc] initWithFrame:all];
    [nav->view addSubview:nav->stage];
    [nav->view addSubview:nav->bar];
    [window addSubview:nav->view];
    nav->state = 2;
    A = [UIViewController new], P = [UIViewController new], C = [UIViewController new];
    A->name = "A", P->name = "P", C->name = "C", nav->name = "N";
    [nav push:A];
    [nav push:P];
    [nav push:C];
    pan = [[SkeuseEdgePan alloc] initWithTarget:target action:@selector(pan:)];
    pan->view = nav->view;
    touch = [UITouch new];
    touch->view = C->view;
    typing = NO;
    same_background = 1;
    calls[0] = 0;
    void *inner = objc_autoreleasePoolPush();
    objc_autoreleasePoolPop(inner);
    countP = [P retainCount], countC = [C retainCount];
}
static void act(void) {
    static int last;
    if ([pan state] >= BEGAN && [pan state] <= CANCELLED)
        [target pan:pan];
    last = [pan state];
    if (last >= ENDED)
        [pan reset];
}
static void down(float x, float y) {
    touch->p.x = x, touch->p.y = y;
    [pan touchesBegan:[NSSet setWithObject:touch] withEvent:nil];
    act();
}
static void move(float x, float y) {
    pretended += 1 / 60.;
    touch->t = pretended;
    touch->p.x = x, touch->p.y = y;
    [pan touchesMoved:[NSSet setWithObject:touch] withEvent:nil];
    act();
    [target tick:nil];
}
static void drag(float to) {
    down(10, 300);
    for (float x = 10; x <= to; x += 10)
        move(x, 300);
}
static void up(BOOL rested) {
    pretended += rested ? 1 : .001;
    touch->t = pretended;
    [pan touchesEnded:[NSSet setWithObject:touch] withEvent:nil];
    act();
}
static void rest(void) {
    for (int i = 0; i < 60 && S.phase; i++) {
        pretended += 1 / 60.;
        [target tick:nil];
    }
}
// Whatever happened: nothing is left over, and nothing of the app is still changed
static void clean(void) {
    CHECK(S.phase == NONE && !S.nav && !S.box && !S.front);
    CHECK(!rotation && !ignored && !timers);
    CHECK([[nav->stage subviews] count] == 1 && [[nav->view subviews] count] == 2);
    CHECK([nav->bar alpha] == 1 && ![nav->bar isHidden] && [nav->bar isUserInteractionEnabled]);
    UIView *page = [[[nav topViewController] view] superview];
    CHECK([page superview] == nav->stage && [page frame].origin.x == 0 && [page isUserInteractionEnabled]);
    CHECK(!((StandInLayer *)[page layer])->ways);
    CHECK([page frame].origin.y == (nav->barHidden ? 0 : 44));
    CHECK([nav->bar topItem] == [[nav topViewController] navigationItem] && !nav->bar->still);
    CHECK([[nav->bar subviews] count] == ([nav->pages count] > 1 ? 2 : 1));
    for (unsigned i = 0; i < [[nav->bar subviews] count]; i++)
        CHECK(![[[nav->bar subviews] objectAtIndex:i] isHidden]);
    CHECK(nav->inset == 0);
    for (unsigned i = 0; i < [nav->pages count]; i++) {
        UIViewController *c = [nav->pages objectAtIndex:i];
        CHECK(c->level == 0 && c->state == (c == [nav topViewController] ? 2 : 0));
    }
    CHECK(C->level == 0 && P->level == 0);
    objc_autoreleasePoolPop(pool);
}
#define CALLS(what) CHECK(!strcmp(calls, what)); if (strcmp(calls, what)) printf("   %s\n", calls)

static void pop_now(BOOL a) { if (!a) { C->will = 0; [nav popViewControllerAnimated:YES]; } }
static void hide_bar(BOOL a) { nav->barHidden = a; }

int main(void) {
    void *whole = objc_autoreleasePoolPush();
    target = [[SkeuseSwipeBack alloc] init];
    ordinary_should_pop = class_getMethodImplementation(objc_getClass("UINavigationController"), @selector(navigationBar:shouldPopItem:));
    original_begin = (void *)replace("UIViewController", "beginAppearanceTransition:animated:", (IMP)begin);

    app("Past the middle", "UINavigationController");
    drag(60);
    CHECK(S.phase == FINGER && [S.bar alpha] == 0 && timers == 1);
    CHECK([S.page frame].origin.x == 42);
    CHECK([S.box frame].size.width == 42 && [S.under frame].origin.x == whole_pixels(-.3f * (375 - 42)));
    CHECK([[nav->stage subviews] lastObject] == S.page && [P->view window] == window);
    CHECK([nav topViewController] == C && [nav->bar topItem] == [C navigationItem]);
    CHECK(nav->inset == 44);
    for (float x = 60; x <= 250; x += 5)
        move(x, 330);
    up(YES);
    CHECK(S.phase == REST && ignored == 1);
    rest();
    CALLS("C- P+ C-- P++ N! ");
    CHECK([nav topViewController] == P && ![C->view window]);
    clean();
    CHECK([P retainCount] == countP && [C retainCount] == countC - 1);

    app("The page is at its end at once, and Core Animation shows the way", "UINavigationController");
    drag(200);
    int before = all_ways;
    up(NO);
    CHECK(S.phase == REST && [S.page frame].origin.x == 375 && all_ways > before + 4 && ((StandInLayer *)[S.page layer])->ways);
    [target animationDidStop:nil finished:NO];
    CHECK(S.phase == REST);
    [target animationDidStop:nil finished:YES];
    CALLS("C- P+ C-- P++ N! ");
    clean();

    app("Nobody reports that the animation is over", "UINavigationController");
    drag(200);
    up(NO);
    pretended += .36;
    [target tick:nil];
    CHECK(!S.phase && !ignored);
    clean();

    app("The finger rests for a minute, then lets go where it started", "UINavigationController");
    drag(200);
    for (int i = 0; i < 1200; i++) {
        pretended += .05;
        [target tick:nil];
    }
    CHECK(S.phase == FINGER && !ignored);
    for (float x = 200; x >= 0; x -= 10)
        move(x, 300);
    up(YES);
    CHECK(!S.phase);
    clean();

    app("Let go early", "UINavigationController");
    drag(100);
    up(YES);
    rest();
    CALLS("C- P+ P- P-- C+ C++ ");
    CHECK([nav topViewController] == C && ![P->view superview]);
    clean();
    CHECK([P retainCount] == countP && [C retainCount] == countC);

    app("A quick flick", "UINavigationController");
    drag(100);
    up(NO);
    rest();
    CALLS("C- P+ C-- P++ N! ");
    clean();

    app("A quick flick, with events that don't know the time", "UINavigationController");
    timeless = YES;
    drag(100);
    up(NO);
    rest();
    timeless = NO;
    CALLS("C- P+ C-- P++ N! ");
    clean();

    app("Twenty times back and forth, then two pages back", "UINavigationController");
    for (int i = 0; i < 20; i++) {
        drag(100);
        up(YES);
        rest();
    }
    CHECK([nav->pages count] == 3);
    drag(200);
    up(NO);
    rest();
    touch->view = P->view;
    drag(200);
    up(NO);
    rest();
    CHECK([nav->pages count] == 1);
    touch->view = A->view;
    calls[0] = 0;
    drag(200);
    up(NO);
    CHECK(!calls[0] && !S.phase);
    clean();

    app("The system takes the finger away", "UINavigationController");
    drag(300);
    [pan touchesCancelled:[NSSet setWithObject:touch] withEvent:nil];
    act();
    rest();
    CALLS("C- P+ P- P-- C+ C++ ");
    clean();

    app("To the background while dragging", "UINavigationController");
    drag(300);
    [target stop:nil];
    CALLS("C- P+ P- P-- C+ C++ ");
    move(310, 300);
    up(NO);
    CHECK([nav topViewController] == C);
    clean();

    app("To the background while the page glides away", "UINavigationController");
    drag(300);
    up(NO);
    [target stop:nil];
    CALLS("C- P+ C-- P++ N! ");
    clean();

    app("The app goes back by itself while dragging", "UINavigationController");
    drag(100);
    [nav popViewControllerAnimated:YES];
    move(110, 300);
    up(NO);
    CHECK([nav topViewController] == P && !strcmp(calls, "C- P+ N! C-- P++ "));
    clean();

    app("The app opens a page while dragging", "UINavigationController");
    drag(100);
    UIViewController *D = [UIViewController new];
    D->name = "D";
    [nav push:D];
    move(110, 300);
    up(NO);
    CHECK([nav topViewController] == D && P->state == 0 && C->state == 0);
    clean();

    app("The app goes back when it hears about it", "UINavigationController");
    C->will = pop_now;
    drag(100);
    up(NO);
    CHECK([nav topViewController] == P);
    clean();

    app("The app refuses", "UINavigationController");
    nav->refuses = YES;
    drag(300);
    up(NO);
    rest();
    CALLS("C- P+ P- P-- C+ C++ ");
    CHECK([nav topViewController] == C);
    clean();

    for (int back = 0; back < 2; back++) {
        app(back ? "To a page without a bar" : "Almost to a page without a bar", "UINavigationController");
        P->will = hide_bar;
        drag(back ? 300 : 100);
        CHECK(S.front && S.barLeaves && [S.front frame].origin.x == S.x);
        up(YES);
        rest();
        CHECK(nav->barHidden == back);
        clean();
    }

    app("With another color of the bar, a keyboard and a tab bar", "UINavigationController");
    same_background = 0;
    typing = YES;
    UITabBarController *tabs = [UITabBarController new];
    CGRect low = {{0, 0}, {375, 49}};
    tabs->bar = [[UIView alloc] initWithFrame:low];
    tabs->bar->hidden = tabs->away = YES;
    tabs->selected = nav;
    nav->tabs = tabs;
    C->hidesTabs = YES;
    drag(100);
    CHECK(S.tabs && [S.tabs frame].origin.y == 647 - 49 && [S.under frame].size.height == 603 - 49 && tabs->bar->hidden);
    StandInLayer *keys = [[[UIPeripheralHost sharedInstance] view] layer];
    CHECK(keys->moved == S.x && S.x > 0);
    CHECK(S.count == 2 + 2 + 2);
    up(YES);
    rest();
    CHECK(keys->moved == 0);
    P->hidesTabs = YES;
    drag(100);
    CHECK(S.phase && !S.tabs);
    up(NO);
    rest();
    CHECK(keys->moved == 375);
    [target keyboard:nil];
    CHECK(keys->moved == 0);
    clean();

    // Where nothing may happen
    calls[0] = 0;
#define NOTHING(name, ...) \
    app(name, "UINavigationController"); { __VA_ARGS__; } drag(300); up(NO); CHECK(!S.phase && !calls[0] && [nav topViewController] == C); objc_autoreleasePoolPop(pool)
    NOTHING("No back button", C->item->hides = YES);
    NOTHING("An own button", [C->item->left addObject:C]);
    NOTHING("Hidden bar", nav->barHidden = YES);
    NOTHING("Another page is leaving", nav->leaving = A);
    NOTHING("Something is open above", nav->presented = A);
    NOTHING("The page isn't there yet", C->state = 1);
    NOTHING("The bar is off", [nav->bar setUserInteractionEnabled:NO]);
    NOTHING("A menu slid the app aside", CGRect r = {{260, 20}, {375, 647}}; [nav->view setFrame:r]);
    NOTHING("On a slider", UISlider *s = [UISlider new]; [C->view addSubview:s]; touch->view = s);
    app("Asks first", "Asks");
    drag(300);
    CHECK(!S.phase && !calls[0]);
    objc_autoreleasePoolPop(pool);
    app("An own button next to the back button", "UINavigationController");
    [C->item->left addObject:C];
    C->item->supplements = YES;
    drag(300);
    up(NO);
    rest();
    CHECK([nav topViewController] == P);
    clean();

    // Fingers that mean something else
    app("Scrolling, in the middle, two fingers", "UINavigationController");
    down(10, 300);
    for (int i = 0; i < 20; i++)
        move(10 + i, 300 + 5 * i);
    up(NO);
    down(60, 300);
    for (int i = 0; i < 20; i++)
        move(60 + 5 * i, 300);
    up(NO);
    down(10, 300);
    down(12, 400);
    for (int i = 0; i < 20; i++)
        move(10 + 5 * i, 300);
    up(NO);
    CHECK(!S.phase && !calls[0]);
    clean();

    app("A list that started to scroll in the same moment", "UINavigationController");
    UIPanGestureRecognizer *list = [UIPanGestureRecognizer new], *idle = [UIPanGestureRecognizer new];
    list->state = BEGAN;
    [C->view addGestureRecognizer:list];
    [C->view addGestureRecognizer:idle];
    CHECK(![pan canBePreventedByGestureRecognizer:list]);
    drag(100);
    CHECK(S.phase == FINGER && list->toggles == 2 && !idle->toggles && [list isEnabled]);
    up(YES);
    rest();
    clean();

    objc_autoreleasePoolPop(whole);
    puts(failed ? "FAILED" : "all right");
    return failed != 0;
}
