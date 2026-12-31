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
@class UIViewController;
static UIViewController *A, *P, *C;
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
static char calls[1000], answered[4000];
static void say(const char *who, const char *what) {
    strcat(strcat(strcat(calls, who), what), " ");
}
static int rotation, ignored, pictures;
static id focus;   // who has the keyboard
static int alive;  // views
static double pretended;
double CACurrentMediaTime(void) { return pretended; }
// Everything here is one program, so the test says who asks
static BOOL uikit_asks;
int dladdr(const void *address, Origin *o) {
    o->start = uikit_asks || address == (const void *)original_top ? &uikit_asks : 0;
    return 1;
}

// Drawing
@implementation NSObject (Stand)
- (void)setFill {}
@end
@interface UIImage : NSObject { @public id shows; } @end
@implementation UIImage
- (void *)CGImage { return self; }
@end
@interface UIColor : NSObject @end
@implementation UIColor
+ (id)colorWithWhite:(float)white alpha:(float)alpha { return [[self new] autorelease]; }
@end
@interface StandInLayer : NSObject { @public UIView *view; float moved; int ways; CGRect part; } @end
static int all_ways;
static id drawn;   // the buttons of the toolbar that was drawn last
static int same_background = 1;
void UIGraphicsBeginImageContextWithOptions(CGSize s, BOOL o, float f) { CHECK(s.width >= 1 && s.height >= 1); }
void UIGraphicsEndImageContext(void) {}
void *UIGraphicsGetCurrentContext(void) { return &pictures; }
id UIGraphicsGetImageFromCurrentImageContext(void) { pictures++; UIImage *i = [[UIImage new] autorelease]; i->shows = drawn; drawn = nil; return i; }
void CGContextTranslateCTM(void *c, float x, float y) {}
void CGContextFillRect(void *c, CGRect r) {}
void *CGImageGetDataProvider(void *i) { return i; }
CFDataRef CGDataProviderCopyData(void *p) {
    static unsigned char n;
    if (((UIImage *)p)->shows)
        return CFDataCreate(0, (const void *)&((UIImage *)p)->shows, sizeof(id));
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
    BOOL hidden, locked, dirty;
    UIView *super_;
    NSMutableArray *subs, *pans;
    StandInLayer *layer;
    id owner;
    UIImage *image;
}
- (id)init { CGRect r = {{0, 0}, {0, 0}}; return [self initWithFrame:r]; }
- (id)initWithFrame:(CGRect)f {
    frame = f;
    alpha = 1;
    subs = [NSMutableArray new];
    pans = [NSMutableArray new];
    layer = [StandInLayer new];
    layer->view = self;
    alive++;
    return self;
}
- (id)initWithImage:(id)i { CGRect r = {{0, 0}, {50, 30}}; CHECK(i); image = i; return [self initWithFrame:r]; }
- (void)dealloc { alive--; [subs release]; [pans release]; [layer release]; [super dealloc]; }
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
- (id)firstResponder { return focus; }
- (BOOL)becomeFirstResponder { CHECK(!S.told); focus = self; return YES; }
- (BOOL)isDescendantOfView:(UIView *)view { return self == view || [super_ isDescendantOfView:view]; }
- (void)setFrame:(CGRect)f { frame = f; }
- (void)setAlpha:(float)a { alpha = a; }
- (void)setBackgroundColor:(id)c {}
- (void)setClipsToBounds:(BOOL)c {}
- (void)setAutoresizesSubviews:(BOOL)r {}
// iOS 6 takes the keyboard away from a view that's switched off, and from everything inside
- (void)setUserInteractionEnabled:(BOOL)e { locked = !e; if (locked && [focus isDescendantOfView:self]) focus = nil; }
- (void)insert:(UIView *)view at:(unsigned long)index {
    [view retain];
    [view removeFromSuperview];
    [subs insertObject:view atIndex:index > [subs count] ? [subs count] : index];
    view->super_ = self;
    dirty = YES;
    [view release];
}
- (void)addSubview:(UIView *)view { [self insert:view at:1000]; }
- (void)insertSubview:(UIView *)v belowSubview:(UIView *)o { CHECK(o->super_ == self); [self insert:v at:[subs indexOfObjectIdenticalTo:o]]; }
- (void)insertSubview:(UIView *)v aboveSubview:(UIView *)o { CHECK(o->super_ == self); [self insert:v at:[subs indexOfObjectIdenticalTo:o] + 1]; }
- (void)removeFromSuperview {
    UIView *from = super_;
    super_ = nil;
    if (from) {
        [from->subs removeObjectIdenticalTo:self];
        from->dirty = YES;
    }
}
- (void)layoutIfNeeded {
    if (dirty && [owner respondsToSelector:@selector(layOut)])
        [owner layOut];
    dirty = NO;
}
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
// A list that's 1000 points long and was scrolled to its end. If it gets taller, it moves, but not back again
@implementation UIScrollView { @public CGPoint offset; CGSize content; }
- (id)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; content.width = f.size.width; content.height = 1000; offset.y = 1000 - f.size.height; return self; }
- (CGPoint)contentOffset { return offset; }
- (CGSize)contentSize { return content; }
- (void)setContentOffset:(CGPoint)o { offset = o; }
- (void)setFrame:(CGRect)f { [super setFrame:f]; if (offset.y > content.height - f.size.height) offset.y = content.height - f.size.height; }
@end
@implementation UIWindow @end
@implementation UIImageView @end
@implementation UISlider @end
@implementation UIViewControllerWrapperView
// A list at its end slips when its page gets taller, and stays there
- (void)setFrame:(CGRect)f {
    CHECK(self != S.page || S.phase == CLOSING || f.size.height == [self frame].size.height);
    [super setFrame:f];
    [[[self subviews] lastObject] setFrame:[self bounds]];
}
@end
@implementation StandInLayer
- (void)setHidden:(BOOL)h { view->hidden = h; }
- (void)renderInContext:(void *)c { CHECK(!view->hidden); drawn = is(view, "UIToolbar") ? [view items] : nil; }
- (void)setContentsRect:(CGRect)r { part = r; }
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

// The toolbar. A real one is taken out of the view when it's hidden, and stays where it moved to
@implementation UIToolbar { @public id items; BOOL translucent; }
- (id)items { return items; }
- (void)setItems:(id)i animated:(BOOL)a { CHECK(!a); if ([focus isDescendantOfView:self]) focus = nil; items = i; }
- (BOOL)isTranslucent { return translucent; }
@end

static void ask(UIViewController *page, const char *what);

// Controllers. The calls work like in 6.1.4: they count, the same direction again is quiet, the other one turns it around.
// In the list of calls, C- means C will disappear, C-- it did, P+ and P++ the same for appear, N! that the delegate heard of it.
@implementation UIViewController {
@public
    const char *name;
    UIView *view;
    UINavigationItem *item;
    int level, state;
    BOOL appears, hidesTabs, moves;
    UIViewController *presented;
    UITabBarController *tabs;
    void (*will)(BOOL);
    id tools;
}
- (id)toolbarItems { return tools; }
- (id)init { CGRect r = {{0, 0}, {375, 603}}; view = [[UIScrollView alloc] initWithFrame:r]; item = [UINavigationItem new]; return self; }
- (UIView *)view { return view; }
- (BOOL)isViewLoaded { return view != nil; }
- (int)_appearState { return state; }
- (UINavigationItem *)navigationItem { return item; }
- (id)presentedViewController { return presented; }
- (id)tabBarController { return tabs; }
- (id)contentScrollView { return view; }
- (BOOL)hidesBottomBarWhenPushed { return hidesTabs; }
- (BOOL)isMovingFromParentViewController { return moves && !appears; }
- (BOOL)isMovingToParentViewController { return moves && appears; }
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
    ask(self, a ? "+" : "-");
    if (will)
        will(a);
}
- (void)endAppearanceTransition {
    CHECK(level > 0);
    if (--level)
        return;
    state = appears ? 2 : 0;
    say(name, appears ? "++" : "--");
    ask(self, appears ? "++" : "--");
}
@end
@implementation UITabBarController { @public UIView *bar; BOOL away; id selected; }
- (UIView *)tabBar { return bar; }
- (BOOL)_isBarHidden { return away; }
- (id)_selectedViewControllerInTabBar { return selected; }
- (id)selected { return selected; }
@end
@implementation UINavigationController {
@public
    NSMutableArray *pages;
    UINavigationBar *bar;
    UIView *stage;
    UIViewController *leaving;
    BOOL barHidden, refuses, operationAnimated;
    int operation;
    float inset;
    UIToolbar *tools;
    unsigned _navigationControllerFlags;
}
- (UIToolbar *)_existingToolbar { return tools; }
- (BOOL)isToolbarHidden { return !(_navigationControllerFlags & 8); }
- (void)moveToolbar:(BOOL)shown animated:(BOOL)a {
    if (shown == ![self isToolbarHidden])
        return;
    BOOL before = uikit_asks;
    uikit_asks = YES;
    CGRect r = {{0, shown ? 647 - 44 : 647}, {375, 44}};
    [tools setFrame:r];
    tools->hidden = !shown;
    if (a)
        [tools->layer addAnimation:tools forKey:tools];
    if (shown)
        [view addSubview:tools], tools->items = [[self topViewController] toolbarItems];
    else
        [tools removeFromSuperview];
    _navigationControllerFlags ^= 8;
    [self layOut];
    uikit_asks = before;
}
// A page can do without the bar at the bottom. That's the tab bar if there is one, and else the toolbar
- (void)hideOrShowBottom {
    BOOL away = NO, was = (_navigationControllerFlags & 0x100000) != 0;
    for (unsigned i = 0; i < [pages count]; i++)
        away |= [[pages objectAtIndex:i] hidesBottomBarWhenPushed];
    if (away == was || (!was && ![tabs selected] && [self isToolbarHidden]))
        return;
    if (![tabs selected])
        [self moveToolbar:!away animated:NO];
    _navigationControllerFlags ^= 0x100000;
}
- (UIViewController *)visibleViewController { return [pages lastObject]; }
- (int)lastOperation { return operation; }
- (BOOL)wasLastOperationAnimated { return operationAnimated; }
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
// A bar that nobody can see doesn't take any room
- (BOOL)seesBar { return !barHidden && [bar alpha] > 0; }
- (CGRect)_frameForViewController:(UIViewController *)c {
    BOOL b = [self seesBar];
    CGRect r = {{0, b ? 44 : 0}, {375, b ? 603 : 647}};
    if (![self isToolbarHidden] && !tools->translucent)
        r.size.height -= 44;
    return r;
}
- (void)layOut { UIViewController *page = [pages lastObject]; [[[page view] superview] setFrame:[self _frameForViewController:page]]; }
- (UIEdgeInsets)_expectedContentInsetDeltaForViewController:(UIViewController *)c { UIEdgeInsets i = {44, 0, 0, 0}; return i; }
- (void)_applyScrollContentInsetDelta:(UIEdgeInsets)d toScrollView:(id)v { inset += d.top; }
- (void)show:(UIViewController *)to from:(UIViewController *)from {
    [self hideOrShowBottom];
    if (![self isToolbarHidden])
        [tools setItems:[to toolbarItems] animated:NO];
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
    BOOL before = uikit_asks;
    uikit_asks = YES;
    UIViewController *from = [self topViewController];
    [pages addObject:c];
    [bar _pushNavigationItem:[c navigationItem] transition:0];
    operation = 1, leaving = from, c->moves = YES;
    [self show:c from:from];
    operation = 0, leaving = nil, c->moves = NO;
    uikit_asks = before;
}
- (id)popViewControllerAnimated:(BOOL)animated {
    if (refuses)
        return nil;
    BOOL before = uikit_asks;
    uikit_asks = YES;
    UIViewController *from = [[[self topViewController] retain] autorelease];
    [pages removeLastObject];
    [bar disableAnimation];
    [bar popNavigationItem];
    [bar enableAnimation];
    operation = 2, operationAnimated = animated, leaving = from, from->moves = YES;
    [self show:[self topViewController] from:from];
    operation = 0, operationAnimated = NO, leaving = nil, from->moves = NO;
    say(name, "!");
    uikit_asks = before;
    return from;
}
@end

// Every page asks everything whenever it hears something: is it left for good, is it new, how many pages are there, is it one
// of them, which one is on top and to be seen, what was the last step (1 push, 2 pop, * animated), and which page leaves.
static UINavigationController *nav, *other;
static const char *name_of(UIViewController *page) { return page ? page->name : "-"; }
static void ask(UIViewController *page, const char *what) {
    BOOL before = uikit_asks;
    for (int by_uikit = 0; nav && by_uikit < 2; by_uikit++) {
        char line[200];
        uikit_asks = by_uikit;
        id all = [nav viewControllers];
        snprintf(line, sizeof line, "%s%s %d%d %u%s %s%s %d%s%s", page->name, what, [page isMovingFromParentViewController],
                 [page isMovingToParentViewController], [all count], [all indexOfObjectIdenticalTo:page] == 0x7fffffffffffffff ? "" : "+",
                 name_of([nav topViewController]), name_of([nav visibleViewController]), [nav lastOperation],
                 [nav wasLastOperationAnimated] ? "*" : "", name_of([nav disappearingViewController]));
        if (!by_uikit)
            strcat(strcat(answered, line), "\n");
        else
            // UIKit itself always gets to hear how it is
            CHECK([all count] == [nav->pages count] && [all lastObject] == [nav->pages lastObject] &&
                  [nav topViewController] == [all lastObject] && [nav visibleViewController] == [all lastObject] &&
                  [nav lastOperation] == nav->operation && [nav wasLastOperationAnimated] == nav->operationAnimated &&
                  [nav disappearingViewController] == nav->leaving);
    }
    uikit_asks = before;
    // One in another tab, for example, has nothing to do with it
    CHECK([[other viewControllers] count] == 1 && [other topViewController] && ![other lastOperation] && ![other wasLastOperationAnimated] &&
          ![other disappearingViewController]);
}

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
static SkeuseEdgePan *pan;
static UITouch *touch;
static void *pool;
static unsigned long countP, countC, countList;
static int countViews;
static float placeC, placeP;
static void remember(void) { placeC = [[C view] contentOffset].y, placeP = [[P view] contentOffset].y; }
static void app(const char *name, const char *class) {
    title = name;
    pool = objc_autoreleasePoolPush();
    CGRect screen = {{0, 0}, {375, 667}}, inside = {{0, 20}, {375, 647}}, bar = {{0, 0}, {375, 44}};
    window = [[UIWindow alloc] initWithFrame:screen];
    nav = nil;
    nav = [objc_getClass(class) new];
    nav->pages = [NSMutableArray new];
    [nav->view setFrame:inside];
    nav->view->owner = nav;
    nav->bar = [[UINavigationBar alloc] initWithFrame:bar];
    CGRect all = {{0, 0}, inside.size};
    nav->stage = [[UIView alloc] initWithFrame:all];
    [nav->view addSubview:nav->stage];
    [nav->view addSubview:nav->bar];
    CGRect low = {{0, 647}, {375, 44}};
    nav->tools = [[UIToolbar alloc] initWithFrame:low];
    nav->tools->hidden = YES;
    [window addSubview:nav->view];
    nav->state = 2;
    A = [UIViewController new], P = [UIViewController new], C = [UIViewController new];
    A->name = "A", P->name = "P", C->name = "C", nav->name = "N";
    void *inner = objc_autoreleasePoolPush();
    [nav push:A];
    [nav push:P];
    [nav push:C];
    pan = [[SkeuseEdgePan alloc] initWithTarget:target action:@selector(pan:)];
    pan->view = nav->view;
    touch = [UITouch new];
    touch->view = C->view;
    typing = NO;
    focus = nil;
    same_background = 1;
    calls[0] = answered[0] = 0;
    objc_autoreleasePoolPop(inner);
    remember();
    countP = [P retainCount], countC = [C retainCount], countList = [[C view] retainCount], countViews = alive;
}
static void act(void) {
    static int last;
    [nav->view layoutIfNeeded];
    if ([pan state] >= BEGAN && [pan state] <= CANCELLED)
        [target pan:pan];
    last = [pan state];
    if (last >= ENDED)
        [pan reset];
    // UIKit does this after every event
    [nav->view layoutIfNeeded];
    if (S.phase == FINGER) {
        CHECK([S.page frame].origin.x == S.x && [S.page frame].origin.y == S.pageFrame.origin.y);
        // Another finger can't reach anything
        CGRect all = [[[nav->view subviews] lastObject] frame];
        CHECK([[nav->view subviews] lastObject] == S.shield && all.origin.x == 0 && all.origin.y == 0);
        CHECK(all.size.width == 375 && all.size.height == 647 && [S.shield isUserInteractionEnabled]);
        CHECK([[C view] contentOffset].y == placeC);
    }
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
static void hide_bar(BOOL a) {
    nav->barHidden = a;
    if (a)
        [nav->bar removeFromSuperview];
    else if (![nav->bar superview])
        [nav->view insertSubview:nav->bar aboveSubview:nav->stage];
    [nav layOut];
}
static void show_tools(BOOL a) { [nav moveToolbar:a animated:YES]; }
static void hide_tools(BOOL a) { [nav moveToolbar:!a animated:YES]; }
static void hide_both(BOOL a) { hide_tools(a); hide_bar(a); }
static void hide_both_later(BOOL a) { hide_bar(a); hide_tools(a); }
// Whatever happened: nothing is left over, and nothing of the app is still changed
static void clean(void) {
    CHECK(S.phase == NONE && !S.nav && !S.box && !S.front && !S.tools && !S.toolsNow && !S.toolsThen);
    CHECK(!rotation && !ignored && !timers);
    BOOL tools = ![nav isToolbarHidden];
    CHECK([[nav->stage subviews] count] == 1 && [[nav->view subviews] count] == 1 + !nav->barHidden + tools);
    CHECK([nav->tools alpha] == 1 && !((StandInLayer *)[nav->tools layer])->ways && [nav->tools isHidden] == !tools);
    CHECK(!tools || [nav->tools items] == [[nav topViewController] toolbarItems]);
    CHECK([nav->bar alpha] == 1 && ![nav->bar isHidden] && [nav->bar isUserInteractionEnabled]);
    UIView *page = [[[nav topViewController] view] superview];
    CHECK([page superview] == nav->stage && [page frame].origin.x == 0 && [page isUserInteractionEnabled]);
    CHECK(!((StandInLayer *)[page layer])->ways);
    CHECK([page frame].origin.y == (nav->barHidden ? 0 : 44));
    CHECK([page frame].size.height == 647 - [page frame].origin.y - (tools && !nav->tools->translucent ? 44 : 0));
    CHECK([nav->bar topItem] == [[nav topViewController] navigationItem] && !nav->bar->still);
    CHECK([[nav->bar subviews] count] == ([nav->pages count] > 1 ? 2 : 1));
    for (unsigned i = 0; i < [[nav->bar subviews] count]; i++)
        CHECK(![[[nav->bar subviews] objectAtIndex:i] isHidden]);
    CHECK(nav->inset == 0);
    for (unsigned i = 0; i < [nav->pages count]; i++) {
        UIViewController *c = [nav->pages objectAtIndex:i];
        CHECK(c->level == 0 && c->state == (c == [nav topViewController] ? 2 : 0));
    }
    CHECK(C->level == 0 && P->level == 0 && !S.told && !L.count);
    // The page in front, and its list, are where they were
    if ([nav topViewController] == C || !P->will)
        CHECK([[[nav topViewController] view] contentOffset].y == ([nav topViewController] == C ? placeC : placeP));
    objc_autoreleasePoolPop(pool);
}
#define CALLS(what) CHECK(!strcmp(calls, what)); if (strcmp(calls, what)) printf("   %s\n", calls)
#define ANSWERS(what) CHECK(!strcmp(answered, what)); if (strcmp(answered, what)) printf("%s", answered)

static void pop_now(BOOL a) { if (!a) { C->will = 0; [nav popViewControllerAnimated:YES]; } }
static void put_away(BOOL a) { if (!a) focus = nil; }
static void type_elsewhere(BOOL a) { if (a) focus = P->view; }

// Both lists at their ends, on pages that are this high
static void heights(float c, float p) {
    CGRect one = {{0, 0}, {375, c}}, two = {{0, 0}, {375, p}};
    CGPoint end = {0, 1000 - c}, other_end = {0, 1000 - p};
    [C->view setFrame:one], [C->view setContentOffset:end];
    [P->view setFrame:two], [P->view setContentOffset:other_end];
    remember();
}
static void go_back_now(void) {
    [nav popViewControllerAnimated:YES];
    move(110, 300);
    up(NO);
}
static void let_go_now(BOOL rested) {
    up(rested);
    // Everything that moves glides along
    CHECK(S.phase == REST && (!S.toolsNow || ((StandInLayer *)[S.toolsNow layer])->ways));
    CHECK(!S.toolsThen || ((StandInLayer *)[S.toolsThen layer])->ways || (S.toolsStay && ![nav->tools isTranslucent]));
    rest();
}
static void part_way(float to, int views) {
    drag(to);
    CHECK(S.phase == FINGER && [nav->tools items] == [C toolbarItems]);
    CHECK(!S.tools == !(S.toolsNow || S.toolsThen) && !S.toolsNow + !S.toolsThen == 2 - views);
    CHECK(S.tools ? [nav->tools alpha] > 0 && [nav->tools alpha] < .01f && !((StandInLayer *)[nav->tools layer])->ways : [nav->tools alpha] == 1);
    // The picture of this page's toolbar is above everything but the clear sheet
    id all = [nav->view subviews];
    CHECK(!S.toolsNow || [all objectAtIndex:[all count] - 2 - (S.front && [[S.front superview] subviews] == all)] == S.toolsNow);
    CHECK(!S.toolsNow || S.toolsNow->image->shows == [C toolbarItems]);
    CHECK(!S.toolsThen || S.toolsThen->image->shows == [P toolbarItems]);
}
#define PLACE(view, a, b, c, d) do { CGRect r = [view frame]; CHECK(r.origin.x == (a) && r.origin.y == (b) && r.size.width == (c) && r.size.height == (d)); } while (0)
#define BEHIND whole_pixels(-.3f * (375 - S.x))

int main(void) {
    void *whole = objc_autoreleasePoolPush();
    target = [[SkeuseSwipeBack alloc] init];
    ordinary_should_pop = class_getMethodImplementation(objc_getClass("UINavigationController"), @selector(navigationBar:shouldPopItem:));
    replace_all();
    other = [UINavigationController new];
    other->pages = [NSMutableArray new];
    [other->pages addObject:[UIViewController new]];

    app("Past the middle", "UINavigationController");
    drag(60);
    CHECK(S.phase == FINGER && [S.bar alpha] < .01f && timers == 1);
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
    CHECK([P retainCount] == countP && [C retainCount] == countC - 1 && alive == countViews);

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

    app("The back button", "UINavigationController");
    [nav popViewControllerAnimated:YES];
    ANSWERS("C- 10 2 PP 2*C\nP+ 00 2+ PP 2*C\nC-- 10 2 PP 2*C\nP++ 00 2+ PP 2*C\n");
    clean();

    app("The same answers with the finger", "UINavigationController");
    drag(200);
    ANSWERS("C- 10 2 PP 2*C\nP+ 00 2+ PP 2*C\n");
    answered[0] = 0;
    up(NO);
    rest();
    ANSWERS("C-- 10 2 PP 2C\nP++ 00 2+ PP 2C\n");
    clean();

    app("Let go early", "UINavigationController");
    drag(100);
    CHECK([[nav viewControllers] count] == 3 && [nav topViewController] == C && ![nav lastOperation] && ![nav disappearingViewController]);
    CHECK(![C isMovingFromParentViewController]);
    answered[0] = 0;
    up(YES);
    rest();
    ANSWERS("P- 00 3+ CC 1*P\nP-- 00 3+ CC 1*P\nC+ 01 3+ CC 2*-\nC++ 01 3+ CC 2*-\n");
    CALLS("C- P+ P- P-- C+ C++ ");
    CHECK([nav topViewController] == C && ![P->view superview]);
    clean();
    CHECK([P retainCount] == countP && [C retainCount] == countC && [[C view] retainCount] == countList && alive == countViews);

    for (int kind = 0; kind < 3; kind++) {
        app(kind ? kind == 1 ? "Let go early, and the app has put the keyboard away" : "Let go early, and another page wanted the keyboard" :
            "Let go early while typing", "UINavigationController");
        UIView *field = [UIView new];
        [C->view addSubview:field];
        focus = field;
        typing = YES;
        if (kind == 1)
            C->will = put_away;
        else if (kind)
            P->will = type_elsewhere;
        for (int i = 0; i < 2; i++) {
            drag(100);
            CHECK(kind || focus == field);
            up(YES);
            rest();
            CHECK(focus == field);
        }
        CHECK(((StandInLayer *)[[[UIPeripheralHost sharedInstance] view] layer])->moved == 0);
        clean();
        CHECK([field retainCount] == 2);
    }

    app("All the way back while typing", "UINavigationController");
    UIView *field = [UIView new];
    [C->view addSubview:field];
    focus = field;
    typing = YES;
    C->will = put_away;
    drag(300);
    up(YES);
    rest();
    CHECK(!focus && [nav topViewController] == P);
    clean();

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
    CHECK(S.tabs && [S.under frame].size.height == 603 - 49 && tabs->bar->hidden);
    PLACE(S.tabs, BEHIND, 647 - 49 - 6, 375, 49 + 6);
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

    // Toolbars. They have a shadow of six points above them.
    // Each one: let go early, all the way, and the app goes back by itself in the meantime
    for (int back = 0; back < 3; back++) {
#define TOOLBARS(name, pictures, ...) \
        { \
            app(name, "UINavigationController"); \
            C->tools = @"c", P->tools = @"p"; \
            __VA_ARGS__; \
            unsigned long count = [nav->tools retainCount]; \
            countViews = alive; \
            part_way(100, pictures);
#define TOOLBARS_END \
            back == 2 ? go_back_now() : let_go_now(!back); \
            CHECK([nav topViewController] == (back ? P : C)); \
            clean(); \
            CHECK(alive == countViews && (back || [nav->tools retainCount] == count)); \
        }

        TOOLBARS("A toolbar only on this page", 1, [nav moveToolbar:YES animated:NO]; P->will = hide_tools; heights(559, 603))
        PLACE(S.toolsNow, S.x, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsNow alpha] == 1 && [S.page frame].size.height == 559 && [S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("A toolbar only on the page before", 1, P->will = show_tools; heights(603, 559))
        PLACE(S.toolsThen, BEHIND, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsThen superview] == S.box && [S.page frame].size.height == 603 && [S.under frame].size.height == 559);
        CHECK([[S.box subviews] indexOfObjectIdenticalTo:S.toolsThen] < [[S.box subviews] indexOfObjectIdenticalTo:S.dim]);
        TOOLBARS_END

        TOOLBARS("This page doesn't want the toolbar", 1, nav->tools->items = @"c"; nav->_navigationControllerFlags = 0x100000; C->hidesTabs = YES; heights(603, 559))
        PLACE(S.toolsThen, BEHIND, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsThen superview] == S.box && [S.under frame].size.height == 559 && [nav isToolbarHidden] && [nav->tools isHidden]);
        TOOLBARS_END

        TOOLBARS("Neither page wants the toolbar", 0, nav->tools->items = @"c"; nav->_navigationControllerFlags = 0x100000; C->hidesTabs = P->hidesTabs = YES)
        CHECK([S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("The app has hidden its toolbar", 0, nav->tools->items = @"c"; C->hidesTabs = YES)
        CHECK([S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("Two toolbars", 2, [nav moveToolbar:YES animated:NO]; heights(559, 559))
        PLACE(S.toolsNow, 0, 647 - 44, 375, 44);
        PLACE(S.toolsThen, 0, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsNow alpha] == 1 - S.x / 375 && [S.toolsThen alpha] == 1 && [S.toolsThen superview] == nav->view);
        CHECK(((StandInLayer *)[S.toolsNow layer])->part.origin.y == .12f && ((StandInLayer *)[S.toolsNow layer])->part.size.height == 1 - .12f);
        CHECK([S.under frame].size.height == 559 && [S.page frame].size.height == 559);
        TOOLBARS_END

        TOOLBARS("Two toolbars that shine through", 2, nav->tools->translucent = YES; [nav moveToolbar:YES animated:NO])
        PLACE(S.toolsNow, 0, 647 - 44 - 6, 375, 50);
        PLACE(S.toolsThen, 0, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsNow alpha] == 1 - S.x / 375 && [S.toolsThen alpha] == S.x / 375);
        CHECK(!((StandInLayer *)[S.toolsNow layer])->part.size.height && [S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("This page doesn't want the toolbar, which shines through", 1, nav->tools->translucent = YES; nav->tools->items = @"c"; nav->_navigationControllerFlags = 0x100000; C->hidesTabs = YES)
        CHECK(S.toolsThen && [S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("The same toolbar on both pages", 0, C->tools = P->tools; [nav moveToolbar:YES animated:NO]; heights(559, 559))
        CHECK([nav->tools alpha] == 1);
        TOOLBARS_END

        TOOLBARS("First the toolbar goes, then the bar", 1, [nav moveToolbar:YES animated:NO]; P->will = hide_both; heights(559, 647))
        PLACE(S.toolsNow, S.x, 647 - 44 - 6, 375, 50);
        CHECK(S.barLeaves && [S.front frame].origin.x == S.x && [S.front superview] == nav->view && [S.under frame].size.height == 647);
        TOOLBARS_END

        TOOLBARS("First the bar goes, then the toolbar", 1, [nav moveToolbar:YES animated:NO]; P->will = hide_both_later; heights(559, 647))
        TOOLBARS_END
    }

    app("Typing in the toolbar", "UINavigationController");
    C->tools = @"c", P->tools = @"p";
    [nav moveToolbar:YES animated:NO];
    heights(559, 559);
    UIView *search = [UIView new];
    [nav->tools addSubview:search];
    focus = search;
    typing = YES;
    part_way(100, 1);
    CHECK(focus == search && S.keys);
    PLACE(S.toolsNow, S.x, 647 - 44 - 6, 375, 50);
    up(YES);
    rest();
    CHECK(focus == search);
    clean();

    app("The toolbar still has the width from before the iPhone was turned", "UINavigationController");
    C->hidesTabs = YES;
    nav->_navigationControllerFlags = 0x100000;
    CGRect wide = {{0, 647}, {667, 32}};
    [nav->tools setFrame:wide];
    drag(100);
    CHECK(S.phase == FINGER && !S.tools && !S.toolsThen && [S.under frame].size.height == 603);
    up(YES);
    rest();
    clean();

    for (int back = 0; back < 2; back++) {
        app("A toolbar on both pages, and a tab bar only on the page before", "UINavigationController");
        C->tools = @"c", P->tools = @"p";
        UITabBarController *tabs = [UITabBarController new];
        CGRect low = {{0, 0}, {375, 49}};
        tabs->bar = [[UIView alloc] initWithFrame:low];
        tabs->bar->hidden = tabs->away = YES;
        tabs->selected = nav;
        nav->tabs = tabs;
        C->hidesTabs = YES;
        [nav moveToolbar:YES animated:NO];
        nav->_navigationControllerFlags |= 0x100000;
        heights(559, 510);
        part_way(100, 2);
        PLACE(S.toolsNow, S.x, 647 - 44 - 6, 375, 50);
        PLACE(S.toolsThen, BEHIND, 647 - 49 - 44 - 6, 375, 50);
        PLACE(S.tabs, BEHIND, 647 - 49 - 6, 375, 55);
        CHECK([S.toolsThen superview] == S.box && [S.toolsNow alpha] == 1 && [S.under frame].size.height == 510);
        up(!back);
        rest();
        placeP = [[P view] contentOffset].y;   // There's no real tab bar here
        clean();
    }

    app("The tab bar comes back, and a toolbar that never was doesn't", "UINavigationController");
    nav->tabs = tabs;
    tabs->selected = nav;
    C->hidesTabs = YES;
    nav->_navigationControllerFlags = 0x100000;
    drag(100);
    CHECK(S.tabs && !S.tools && !S.toolsThen && [S.under frame].size.height == 603 - 49);
    up(YES);
    rest();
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
