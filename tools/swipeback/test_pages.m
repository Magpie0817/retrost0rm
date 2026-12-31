// Runs the whole swipe on a Mac, with small stand-ins for UIKit that do what iOS 6.1.4 does in the same places: calls to
// controllers are counted, going back is one step, and everything that was moved has to be back in its place at the end.
// xcrun clang -fno-objc-arc -w tools/swipeback/test_pages.m -framework Foundation -o /tmp/test_pages && /tmp/test_pages
#define objc_getClass stand_in
#include "SkeuseSwipeBack.m"
#undef objc_getClass
#include <stdio.h>
extern char *strcat(char *, const char *), *strchr(const char *, int);
extern int atoi(const char *);

extern Class objc_getClass(const char *);
extern void *objc_autoreleasePoolPush(void);
extern void objc_autoreleasePoolPop(void *);
@interface NSObject (Count)
- (unsigned long)retainCount;
- (float)floatValue;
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
static id watched;  // the one that nobody may want to arrange again, and how often somebody did
static int marked;
static double pretended;
static BOOL by_itself;   // the page in front changes its bars while it's being moved
static void (*later)(void);   // what an app does at the end of an animation. If somebody takes that away, it's a moment later
static BOOL due;
static void moment(void) {
    void (*what)(void) = later;
    if (!due || !what)
        return;
    due = NO, later = 0, by_itself = YES;
    what();
    by_itself = NO;
}
double CACurrentMediaTime(void) { return pretended; }
// Somebody wants to know when a turn of the run loop ends
static void (*turn)(void *, unsigned long, void *), (*made)(void *, unsigned long, void *);
void *CFRunLoopGetMain(void) { return &turn; }
void *CFRunLoopObserverCreate(const void *a, unsigned long when, unsigned char again, long order, void (*what)(void *, unsigned long, void *), void *c) {
    CHECK(when == 0xa0 && again && order == 1999999 && !turn);
    made = what;
    return CFDataCreate(0, 0, 0);
}
void CFRunLoopAddObserver(void *loop, void *observer, const void *mode) { CHECK(loop == &turn && observer && mode == kCFRunLoopCommonModes); turn = made; }
void CFRunLoopObserverInvalidate(void *observer) { CHECK(turn); turn = 0; }
// Everything here is one program, so the test says who asks
static BOOL uikit_asks;
static const void *ordinary;   // UIKit's own answer to whether a page may go
int dladdr(const void *address, Origin *o) {
    o->start = uikit_asks || address == (const void *)original_top || address == ordinary ? &uikit_asks : _dyld_get_image_header(0);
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
static int colors;
@interface UIColor : NSObject { @public int whose; } @end
@implementation UIColor
+ (id)colorWithWhite:(float)white alpha:(float)alpha { return [[self new] autorelease]; }
- (id)init { colors++; return self; }
- (void)dealloc { colors--; [super dealloc]; }
@end
@interface StandInLayer : NSObject { @public UIView *view; float moved; int ways; id keys[8], shows[8]; CGRect part; } @end
static int all_ways;
static void stopped(UIView *view);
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
@interface UITextField : UIView @end
@interface UIViewControllerWrapperView : UIView @end
@implementation UIView {
@public
    CGRect frame;
    float alpha;
    BOOL hidden, locked, dirty, clips, stiff, waits;   // the last one for the keyboard, as long as it isn't on the screen
    UIView *super_;
    NSMutableArray *subs, *pans;
    StandInLayer *layer;
    id owner, paint;
    UIImage *image;
}
- (id)init { CGRect r = {{0, 0}, {0, 0}}; return [self initWithFrame:r]; }
- (id)initWithFrame:(CGRect)f {
    frame = f;
    alpha = dirty = 1;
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
- (void)setHidden:(BOOL)h { hidden = h; }
- (BOOL)isUserInteractionEnabled { return !locked; }
- (UIView *)superview { return super_; }
- (UIView *)window { return is(self, "UIWindow") ? self : [super_ window]; }
- (id)subviews { return subs; }
- (id)layer { return layer; }
- (id)nextResponder { return owner ? owner : super_; }
- (id)gestureRecognizers { return pans; }
- (id)firstResponder { return focus; }
- (BOOL)becomeFirstResponder { CHECK(!S.told && focus != self); focus = self; return YES; }
- (BOOL)isDescendantOfView:(UIView *)view { return self == view || [super_ isDescendantOfView:view]; }
- (void)setFrame:(CGRect)f { if (f.size.width != frame.size.width || f.size.height != frame.size.height) dirty = YES; frame = f; }
- (void)setAlpha:(float)a { alpha = a; }
- (void)setBackgroundColor:(id)c { paint = c; }
- (void)setClipsToBounds:(BOOL)c { clips = c; }
- (void)setAutoresizesSubviews:(BOOL)r { stiff = !r; }
// iOS 6 takes the keyboard away from a view that's switched off, and from everything inside
- (void)setUserInteractionEnabled:(BOOL)e { locked = !e; if (locked && [focus isDescendantOfView:self]) focus = nil; }
static int held_back;
+ (void)_beginDisablingPromoteDescendantToFirstResponder { held_back++; }
+ (void)_endDisablingPromoteDescendantToFirstResponder { held_back--; }
- (UIView *)_findFirstSubviewWantingToBecomeFirstResponder {
    UIView *found = nil;
    for (unsigned i = 0; i < [subs count] && !found; i++) {
        UIView *view = [subs objectAtIndex:i];
        found = view->waits ? view : [view _findFirstSubviewWantingToBecomeFirstResponder];
    }
    return found;
}
- (BOOL)_becomeFirstResponderWhenPossible { waits = YES; return NO; }
- (void)insert:(UIView *)view at:(unsigned long)index {
    [view retain];
    UIView *field = [view _findFirstSubviewWantingToBecomeFirstResponder];
    if (view->super_)
        [view removeFromSuperview];
    [subs insertObject:view atIndex:index > [subs count] ? [subs count] : index];
    view->super_ = self;
    dirty = YES;
    if (field && [self window])   // It's only forgotten if it leaves the screen
        field->waits = held_back != 0, focus = held_back ? focus : field;
    [view release];
}
- (void)addSubview:(UIView *)view { [self insert:view at:1000]; }
- (void)insertSubview:(UIView *)v belowSubview:(UIView *)o { CHECK(o->super_ == self); [[v retain] removeFromSuperview]; [self insert:v at:[subs indexOfObjectIdenticalTo:o]]; [v release]; }
- (void)insertSubview:(UIView *)v aboveSubview:(UIView *)o { CHECK(o->super_ == self); [[v retain] removeFromSuperview]; [self insert:v at:[subs indexOfObjectIdenticalTo:o] + 1]; [v release]; }
- (void)removeFromSuperview {
    UIView *from = super_, *field = [self window] ? [self _findFirstSubviewWantingToBecomeFirstResponder] : nil;
    if (field)
        field->waits = NO;
    super_ = nil;
    if (from) {
        [from->subs removeObjectIdenticalTo:self];
        from->dirty = YES;
    }
}
- (void)setNeedsLayout { dirty = YES; marked += self == watched; }
- (void)layoutIfNeeded {
    if (dirty && [owner respondsToSelector:@selector(layOut)])
        [owner layOut];
    dirty = NO;
    for (unsigned i = 0; i < [subs count]; i++)
        [[subs objectAtIndex:i] layoutIfNeeded];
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
@implementation UIScrollView { @public CGPoint offset; CGSize content; UIEdgeInsets inset; }
- (id)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; content.width = f.size.width; content.height = 1000; offset.y = 1000 - f.size.height; return self; }
- (CGPoint)contentOffset { return offset; }
- (CGSize)contentSize { return content; }
- (UIEdgeInsets)contentInset { return inset; }
- (void)setContentOffset:(CGPoint)o { offset = o; dirty = YES; }
// Whenever it's taken out, it goes back into its limits, even if it's nowhere
- (void)removeFromSuperview {
    float last = content.height + inset.bottom - [self bounds].size.height;
    if (offset.y > last)
        offset.y = last;
    [super removeFromSuperview];
}
- (void)setFrame:(CGRect)f {
    [super setFrame:f];
    float last = content.height + inset.bottom - f.size.height;
    if (offset.y > last)
        offset.y = last;
    // Lists in a list are as high as it
    for (unsigned i = 0; i < [[self subviews] count]; i++)
        if (is([[self subviews] objectAtIndex:i], "UIScrollView"))
            [[[self subviews] objectAtIndex:i] setFrame:f];
}
@end
@interface UITableView : UIScrollView @end
@implementation UITableView @end
@implementation UIWindow @end
@implementation UIImageView @end
@implementation UISlider @end
@implementation UITextField
- (void)insertText:(id)text {}
@end
@implementation UIViewControllerWrapperView
// A list at its end slips when its page gets taller, and stays there
- (void)setFrame:(CGRect)f {
    [super setFrame:f];
    [[[self subviews] lastObject] setFrame:[self bounds]];
}
@end
@implementation StandInLayer
- (void)setHidden:(BOOL)h { view->hidden = h; }
- (void)renderInContext:(void *)c { CHECK(!view->hidden); drawn = is(view, "UIToolbar") ? [view items] : nil; }
- (void)setContentsRect:(CGRect)r { part = r; }
- (void)removeAllAnimations { all_ways -= ways; if (ways) stopped(view), due = later != 0; ways = 0; }
- (void)addAnimation:(id)a forKey:(id)k { CHECK(a && k && ways < 8); [self removeAnimationForKey:k]; shows[ways] = a, keys[ways++] = k; all_ways++; }
- (void)removeAnimationForKey:(id)k {
    for (int i = 0; i < ways; i++)
        if (keys[i] == k)
            shows[i] = shows[ways - 1], keys[i] = keys[--ways], all_ways--;
}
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
@implementation UINavigationBar { @public NSMutableArray *items; int still, style; unsigned _navbarFlags; id color, images[2], letters, shadow; }
- (id)initWithFrame:(CGRect)f { self = [super initWithFrame:f]; items = [NSMutableArray new]; return self; }
- (UINavigationItem *)topItem { return [items lastObject]; }
- (id)items { return items; }
#define SHINES(bar) ((bar)->_navbarFlags >> 19 & 1)
// Without a color, the last style shines through by itself. Everything here changes how much room the page gets
- (BOOL)isTranslucent { return SHINES(self) || (!color && style == 2); }
- (void)setTranslucent:(BOOL)t { if (t == SHINES(self)) return; _navbarFlags ^= 1 << 19; if (!t && style == 2) style = 1; [[self superview] setNeedsLayout]; }
- (int)barStyle { return style; }
- (void)setBarStyle:(int)s { style = s; [[self superview] setNeedsLayout]; }
- (id)tintColor { return color; }
- (void)setTintColor:(id)c { [c retain]; [color release]; color = c; [[self superview] setNeedsLayout]; }
- (id)backgroundImageForBarMetrics:(int)m { return images[m]; }
- (void)setBackgroundImage:(id)i forBarMetrics:(int)m { [i retain]; [images[m] release]; images[m] = i; [[self superview] setNeedsLayout]; }
- (id)titleTextAttributes { return letters; }
- (void)setTitleTextAttributes:(id)a { [a retain]; [letters release]; letters = a; }
- (id)shadowImage { return shadow; }
- (void)setShadowImage:(id)i { [i retain]; [shadow release]; shadow = i; }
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
@implementation UIToolbar { @public id items, color, images[2]; unsigned _toolbarFlags; int style; }
- (id)items { return items; }
- (void)setItems:(id)i animated:(BOOL)a { CHECK(!a); if ([focus isDescendantOfView:self]) focus = nil; items = i; }
// The last style shines through with any color, and stays when that's switched off
- (BOOL)isTranslucent { return _toolbarFlags || style == 2; }
- (void)setTranslucent:(BOOL)t { _toolbarFlags = t << 6; [[self superview] setNeedsLayout]; }
- (int)barStyle { return style; }
- (void)setBarStyle:(int)s { style = s; [[self superview] setNeedsLayout]; }
- (id)tintColor { return color; }
- (void)setTintColor:(id)c { [c retain]; [color release]; color = c; }
- (id)backgroundImageForToolbarPosition:(int)p barMetrics:(int)m { CHECK(!p); return images[m]; }
- (void)setBackgroundImage:(id)i forToolbarPosition:(int)p barMetrics:(int)m { CHECK(!p); [i retain]; [images[m] release]; images[m] = i; }
@end
// Buttons are strings here
@interface NSString (Buttons) @end
@implementation NSString (Buttons)
- (unsigned)count { return [self length] > 0; }
@end

static void ask(UIViewController *page, const char *what);
static int bars_to_find(void);
static BOOL noTime;   // the bar with the time is hidden
static int timeStyle;
#define HIGH (noTime ? 667 : 647)

@implementation UISearchDisplayController { @public BOOL goes_on; }
- (BOOL)hidNavigationBar { return goes_on; }
@end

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
    void (*will)(BOOL), (*loads)(void);
    UIView *unloaded;
    id tools;
    UISearchDisplayController *search;
    int found, begun;
    const char *final;
    BOOL mailboxes, bookmark, recording, slideshow;
    int _editingField;
    unsigned _outToLabels;
    id _transitionsController, _airPlayRoutesController;
}
// Every page here counts like the ones in Music, and one can be from another app
- (BOOL)isKindOfClass:(Class)c {
    return c == objc_getClass("IUiPodViewController") || (final && c == objc_getClass(final)) ||
           (mailboxes && c == objc_getClass("MailboxPickerController")) || (bookmark && c == objc_getClass("BookmarkInfoViewController")) ||
           (recording && c == objc_getClass("RCRecordingDetailViewController")) ||
           (slideshow && c == objc_getClass("PLSlideshowSettingsViewController")) || [super isKindOfClass:c];
}
- (int)selectedSourceType { return 3; }
- (BOOL)isTransitioning { return begun > 0; }
- (void)endTransition { begun--; }
// What the page finds when it arranges its things: whether there's a title bar (1) and a toolbar (2)
- (void)layOut { found = bars_to_find(); }
- (id)toolbarItems { return tools; }
- (id)searchDisplayController { return search; }
- (id)init { CGRect r = {{0, 0}, {375, 603}}; view = [[UIScrollView alloc] initWithFrame:r]; view->owner = self; item = [UINavigationItem new]; return self; }
- (UIView *)view {
    if (!view && loads)
        view = unloaded, loads();
    return view;
}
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
    begun++;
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
    begun--;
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
    UIEdgeInsets inset;   // what the list of the page in front has got
    BOOL deferred;   // the pages have changed, but nobody has heard of it yet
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
    CGRect r = {{0, shown ? HIGH - 44 : HIGH}, {375, 44}};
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
- (void)setToolbarHidden:(BOOL)h animated:(BOOL)a { [self moveToolbar:!h animated:a]; }
// A page can do without the bar at the bottom. That's the tab bar if there is one, and else the toolbar. If there's nothing left
// to do for it, the note about it (bit 20) stays as it is
- (void)hideOrShowBottom {
    BOOL away = NO, was = (_navigationControllerFlags & 0x100000) != 0;
    for (unsigned i = 0; i < [pages count]; i++)
        away |= [[pages objectAtIndex:i] hidesBottomBarWhenPushed];
    if (away == was || (![tabs selected] && away == [self isToolbarHidden]))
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
// The bar comes back above everything else. If it's animated, it goes at the end of that, unless it's wanted again by then
- (void)barStopped {
    if (!barHidden)
        return;
    [bar setHidden:YES];
    [bar removeFromSuperview];
}
- (void)setNavigationBarHidden:(BOOL)h animated:(BOOL)a {
    if (h == barHidden)
        return;
    BOOL before = uikit_asks;
    uikit_asks = YES;
    barHidden = h;
    if (!h) {
        [bar setHidden:NO];
        [view addSubview:bar];
    }
    if (a) {
        [bar->layer addAnimation:bar forKey:@"position"];
        [[[[[pages lastObject] view] superview] layer] addAnimation:bar forKey:@"position"];
    } else {
        [self barStopped];
    }
    [self layOut];
    uikit_asks = before;
}
- (BOOL)needsDeferredTransition { return NO; }
- (BOOL)_isTransitioning { return NO; }
- (BOOL)_shouldPopFromLandscapeToPortraitOrientation { return NO; }
- (BOOL)navigationBar:(id)b shouldPopItem:(id)i { return YES; }
// A bar that nobody can see doesn't take any room, and one that shines through lies above the page
- (BOOL)seesBar { return !barHidden && ![bar isHidden] && [bar alpha] > 0; }
- (CGRect)_frameForViewController:(UIViewController *)c {
    BOOL b = [self seesBar] && ![bar isTranslucent];
    CGRect r = {{0, b ? 44 : 0}, {375, b ? HIGH - 44 : HIGH}};
    if (![self isToolbarHidden] && ![tools isTranslucent])
        r.size.height -= 44;
    return r;
}
// Below and above bars that shine through, the list of the page in front gets some room, and moves along
- (void)timeBarComes:(BOOL)comes {
    CGRect all = {{0, comes ? 20 : 0}, {375, HIGH}}, inside = {{0, 0}, all.size}, low = [tools frame], page = [[[[pages lastObject] view] superview] frame];
    float more = comes ? -20 : 20;
    BOOL before = uikit_asks;
    uikit_asks = YES;
    [view setFrame:all];
    [stage setFrame:inside];
    low.origin.y += more, page.size.height += more;
    [tools setFrame:low];
    if ([[[[pages lastObject] view] superview] isDescendantOfView:stage])
        [[[[pages lastObject] view] superview] setFrame:page];
    uikit_asks = before;
}
- (UIEdgeInsets)_expectedContentInsetDeltaForViewController:(UIViewController *)c {
    UIEdgeInsets i = {[self seesBar] && [bar isTranslucent] ? 44 : 0, 0, ![self isToolbarHidden] && [tools isTranslucent] ? 44 : 0, 0};
    return i;
}
- (void)_applyScrollContentInsetDelta:(UIEdgeInsets)d toScrollView:(UIScrollView *)list {
    CGPoint place = [list contentOffset];
    place.y -= d.top;
    list->inset.top += d.top, list->inset.bottom += d.bottom;
    [list setContentOffset:place];
}
- (void)layOut {
    UIViewController *page = [pages lastObject];
    if (!page || deferred)
        return;
    UIEdgeInsets now = [self _expectedContentInsetDeltaForViewController:page], more = {now.top - inset.top, 0, now.bottom - inset.bottom, 0};
    if (more.top || more.bottom)
        [self _applyScrollContentInsetDelta:more toScrollView:[page view]];
    inset = now;
    // As long as a page that comes isn't on the stage yet, its size stays
    if ([[[page view] superview] isDescendantOfView:stage])
        [[[page view] superview] setFrame:[self _frameForViewController:page]];
}
- (void)show:(UIViewController *)to from:(UIViewController *)from {
    deferred = YES;
    [self hideOrShowBottom];
    deferred = NO;
    if (![self isToolbarHidden])
        [tools setItems:[to toolbarItems] animated:NO];
    // The page that comes is arranged before anybody hears of it, and once more after that
    UIEdgeInsets less = {-inset.top, 0, -inset.bottom, 0}, none = {0, 0, 0, 0};
    inset = none;
    [self layOut];
    UIView *old = [[from view] superview], *new = [UIView wrapperViewForView:[to view] frame:[self _frameForViewController:to]];
    [from beginAppearanceTransition:NO animated:NO];
    [to beginAppearanceTransition:YES animated:NO];
    CHECK(!from || [[stage subviews] lastObject] == old);
    [new setFrame:[self _frameForViewController:to]];
    [stage addSubview:new];
    // A search that goes on in a page takes the bar away, and gives it back when it opens another page
    if ([[to searchDisplayController] hidNavigationBar])
        [self setNavigationBarHidden:YES animated:NO];
    else if ([[from searchDisplayController] hidNavigationBar])
        [self setNavigationBarHidden:NO animated:NO];
    [[from view] removeFromSuperview];
    [old removeFromSuperview];
    [self layOut];
    if (from)
        [self _applyScrollContentInsetDelta:less toScrollView:[from view]];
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
- (void)popToFirst { [self popTo:1 animated:YES]; }
- (id)popViewControllerAnimated:(BOOL)animated { return refuses ? nil : [self popTo:[pages count] - 1 animated:animated]; }
- (id)popTo:(unsigned)count animated:(BOOL)animated {
    BOOL before = uikit_asks;
    uikit_asks = YES;
    UIViewController *from = [[[self topViewController] retain] autorelease];
    // Several in one go: UIKit makes style 2 out of style 1 if the bar shines through. It looks the same.
    if ([pages count] > count + 1 && SHINES(bar) && [bar barStyle] == 1)
        [bar setBarStyle:2];
    while ([pages count] > count) {
        [pages removeLastObject];
        [bar disableAnimation];
        [bar popNavigationItem];
        [bar enableAnimation];
    }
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
static void stopped(UIView *view) { if (nav && view == nav->bar) [nav barStopped]; }
static int bars_to_find(void) { return [nav seesBar] + 2 * ![nav isToolbarHidden]; }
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
static id accounts;   // what's open in Mail
static int source;
@implementation UIApplication
+ (UIApplication *)sharedApplication { static id a; return a ? a : (a = [self new]); }
- (id)selectedAccounts { return accounts; }
- (void)setSelectedAccounts:(id)a { [a retain]; [accounts release]; accounts = a; }
- (void)setSelectedSourceType:(int)t { source = t; }
- (void)beginIgnoringInteractionEvents { ignored++; }
- (void)endIgnoringInteractionEvents { ignored--; }
- (BOOL)isStatusBarHidden { return noTime; }
- (void)setStatusBarHidden:(BOOL)h withAnimation:(int)a { if (h == noTime) return; noTime = h; [target status:nil]; [nav timeBarComes:!h]; }
- (int)statusBarStyle { return timeStyle; }
- (void)setStatusBarStyle:(int)s animated:(BOOL)a { timeStyle = s; }
@end
static BOOL typing;
@implementation UIPeripheralHost
+ (UIPeripheralHost *)sharedInstance { static id a; return a ? a : (a = [self new]); }
- (BOOL)isOnScreen { return typing; }
- (UIView *)view { static id v; return v ? v : (v = [UIView new]); }
@end
static int timers;
@interface StandInMotion : NSObject { @public BOOL timer; CGPoint point; CGRect rect; id path, from, curve, reports; double lasts; } @end
@implementation StandInMotion
+ (id)timerWithTimeInterval:(double)t target:(id)o selector:(SEL)s userInfo:(id)i repeats:(BOOL)r { CHECK(t > 0 && t < .11 && r); StandInMotion *m = [[self new] autorelease]; m->timer = YES; return m; }
+ (id)mainRunLoop { return [[self new] autorelease]; }
- (void)addTimer:(id)t forMode:(id)m { CHECK(t && m); timers++; }
- (void)invalidate { CHECK(timer); timers--; }
+ (id)valueWithCGPoint:(CGPoint)p { StandInMotion *m = [[self new] autorelease]; m->point = p; return m; }
+ (id)valueWithCGRect:(CGRect)r { StandInMotion *m = [[self new] autorelease]; m->rect = r; return m; }
+ (id)functionWithControlPoints:(float)a :(float)b :(float)c :(float)d { return [[self new] autorelease]; }
+ (id)animationWithKeyPath:(id)p { StandInMotion *m = [[self new] autorelease]; m->path = p; return m; }
- (void)setFromValue:(id)v { from = v; }
- (void)setDuration:(double)d { CHECK(d >= .1 && d < .36); lasts = d; }
- (void)setTimingFunction:(id)f { curve = f; }
- (void)setDelegate:(id)d { reports = d; }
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
static SEL calls_later;
static double calls_in;
@implementation SkeuseSwipeBack (Later)
- (void)performSelector:(SEL)what withObject:(id)object afterDelay:(double)delay { calls_later = what, calls_in = delay; }
@end
@interface UIPanGestureRecognizer : UIGestureRecognizer @end
@implementation UIPanGestureRecognizer @end
@interface IUiPodViewController : UIViewController @end
@implementation IUiPodViewController @end
@interface APSettingsController : UIViewController @end
@implementation APSettingsController @end
@interface SoftwareUpdatePrefController : UIViewController @end
@implementation SoftwareUpdatePrefController @end
@interface PHSettingsNumberEditingController : UIViewController @end
@implementation PHSettingsNumberEditingController @end
@interface EKEditItemViewController : UIViewController @end
@implementation EKEditItemViewController @end
@interface MailboxPickerController : UIViewController @end
@implementation MailboxPickerController @end
@interface BookmarkInfoViewController : UIViewController @end
@implementation BookmarkInfoViewController @end
@interface RCRecordingDetailViewController : UIViewController @end
@implementation RCRecordingDetailViewController @end
@interface PLSlideshowSettingsViewController : UIViewController @end
@implementation PLSlideshowSettingsViewController @end
static BOOL asks_first(id nav, SEL cmd, id bar, id item) { return NO; }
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
static int countViews, countColors;
static float placeC, placeP, usual;   // where the lists are, and the alpha of the bar
static BOOL off;   // the app has hidden the bar by itself
static BOOL noTools;   // there was no toolbar when the finger came
static void remember(void) { placeC = [[C view] contentOffset].y, placeP = [[P view] contentOffset].y; }
static void app(const char *name, const char *class) {
    title = name;
    pool = objc_autoreleasePoolPush();
    CGRect screen = {{0, 0}, {375, 667}}, inside = {{0, 20}, {375, 647}}, bar = {{0, 0}, {375, 44}};
    window = [[UIWindow alloc] initWithFrame:screen];
    nav = nil, noTime = NO;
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
    same_background = usual = 1;
    off = NO;
    calls[0] = answered[0] = 0;
    objc_autoreleasePoolPop(inner);
    remember();
    countP = [P retainCount], countC = [C retainCount], countList = [[C view] retainCount], countViews = alive;
    countColors = colors;
}
static void shown(void);
static BOOL near(float a, float b) { return a - b < .001f && b - a < .001f; }
static BOOL at(UIView *view, float x, float y, float width, float height) {
    CGRect r = [view frame];
    return r.origin.x == x && r.origin.y == y && r.size.width == width && r.size.height == height;
}
// The page before gets lighter, the shadow goes along with the edge, and everything in the bar is on its way
static void in_place(void) {
    float x = S.x, part = x / 375;
    CHECK(x == whole_pixels(x) && at(S.box, S.pageFrame.origin.x, 0, x, HIGH) && at(S.dim, 0, 0, x, HIGH) && at(S.shadow, x - 10, 0, 10, HIGH));
    CHECK(near([S.dim alpha], .1f - .1f * part) && near([S.shadow alpha], 1 - part * part));
    CHECK([[S.box subviews] objectAtIndex:0] == S.under && [[S.box subviews] lastObject] == S.shadow && [S.dim superview] == S.box);
    CHECK((!S.tabs || [S.tabs superview] == S.box) && (!S.toolsThen || S.toolsStay || [S.toolsThen superview] == S.box));
    CHECK(!S.front || at(S.front, S.barFrame.origin.x + (S.barLeaves ? x : 0), S.barFrame.origin.y, 375, S.barFrame.size.height));
    CHECK(!S.front || S.barFrame.size.height == [S.bar frame].size.height + 6);
    // Nothing gets out of the box, nothing in it moves by itself, and nobody can press anything there
    CHECK(S.box->clips && S.box->stiff && S.box->locked && S.dim->paint && (!S.front || (S.front->clips && S.front->locked)) && L.count <= 8);
    // One toolbar changes into the other one, and if they don't shine through, the lower one is there all the time
    CHECK(!S.toolsNow || (at(S.toolsNow, S.toolsStay ? 0 : x, S.toolsNowFrame.origin.y, S.toolsNowFrame.size.width, S.toolsNowFrame.size.height) &&
                          near([S.toolsNow alpha], S.toolsStay ? 1 - part : 1)));
    CHECK(!S.toolsThen || near([S.toolsThen alpha], S.toolsStay && (tools_shine(&S.before.dress) || tools_shine(&S.then.dress)) ? part : 1) || (S.toolsStay && S.toolsSolid));
    for (int i = 0; i < S.count; i++) {
        const Part *p = &S.parts[i];
        CGRect r = [p->view frame];
        CHECK(near(r.origin.x, whole_pixels(p->from * (1 - part) + p->to * part)) && r.origin.y == p->y && [p->view superview] == S.front);
        CHECK(near([p->view alpha], p->first * (1 - part) + p->last * part) && p->first >= 0 && p->first <= 1 && p->last >= 0 && p->last <= 1);
    }
}
// When the finger lets go, everything that changes shows the way from where it was, and only the page reports the end
static struct { UIView *view; CGPoint position; CGSize size; float alpha, moved; } was[50];
static int moving;
static void note_places(void) {
    UIView *all[] = {S.page, S.box, S.under, S.tabs, S.dim, S.shadow, S.front, S.toolsNow, S.toolsThen, S.keys};
    moving = 0;
    for (int i = 0; i < 10 + S.count; i++) {
        UIView *view = i < 10 ? all[i] : S.parts[i - 10].view;
        StandInLayer *layer = [view layer];
        if (!view)
            continue;
        was[moving].view = view, was[moving].position = [layer position], was[moving].size = [view bounds].size;
        was[moving].alpha = [view alpha], was[moving++].moved = layer->moved;
    }
}
static StandInMotion *way_of(StandInLayer *layer, id key, const char *path) {
    for (int i = 0; i < layer->ways; i++)
        if (layer->keys[i] == key) {
            StandInMotion *way = layer->shows[i];
            char said[100] = "";
            CFStringGetCString(way->path, said, sizeof said, 0x08000100);
            CHECK(!strcmp(said, path) && way->from && way->curve && near(way->lasts, S.ends - pretended));
            CHECK(way->reports == (S.page && layer == [S.page layer] && key == GLIDE_POSITION ? target : nil));
            return way;
        }
    return nil;
}
static void glides(BOOL rested) {
    // From where it is, and as fast as the finger was
    double whole = swipe_time(S.to ? 375 - (was[0].position.x - 375 / 2.f) : was[0].position.x - 375 / 2.f, 375, 0), lasts = S.ends - pretended;
    CHECK(rested ? near(lasts, whole) : lasts < whole + .001);
    for (int i = 0; i < moving; i++) {
        UIView *view = was[i].view;
        StandInLayer *layer = [view layer];
        CGPoint p = [layer position];
        CGSize s = [view bounds].size;
        if (view == S.keys) {
            StandInMotion *way = way_of(layer, GLIDE_POSITION, "sublayerTransform.translation.x");
            CHECK(way && near([way->from floatValue], was[i].moved) && layer->moved == S.to - 375 * S.keysCome);
            continue;
        }
        StandInMotion *place = way_of(layer, GLIDE_POSITION, "position"), *size = way_of(layer, GLIDE_BOUNDS, "bounds"), *alpha = way_of(layer, GLIDE_OPACITY, "opacity");
        CHECK(!place == (p.x == was[i].position.x && p.y == was[i].position.y) && !size == (s.width == was[i].size.width && s.height == was[i].size.height));
        CHECK(!alpha == ([view alpha] == was[i].alpha));
        CHECK(!place || (((StandInMotion *)place->from)->point.x == was[i].position.x && ((StandInMotion *)place->from)->point.y == was[i].position.y));
        CHECK(!size || (((StandInMotion *)size->from)->rect.size.width == was[i].size.width && ((StandInMotion *)size->from)->rect.size.height == was[i].size.height));
        CHECK(!alpha || near([alpha->from floatValue], was[i].alpha));
    }
}
static void act(void) {
    static int last;
    [nav->view layoutIfNeeded];
    if ([pan state] >= BEGAN && [pan state] <= CANCELLED)
        [target pan:pan];
    last = [pan state];
    if (last >= ENDED)
        [pan reset];
    shown();
}
// The end of a turn, and then everybody can see everything. UIKit always finds something to arrange here.
static void shown(void) {
    if (S.phase)
        [nav->view setNeedsLayout];
    if (turn)
        turn(0, 0, 0);
    [nav->view layoutIfNeeded];
    if (S.phase == FINGER || S.phase == REST)
        in_place();
    if (S.phase == FINGER)
        note_places();
    if (S.phase == REST)
        CHECK([S.page frame].origin.x == S.to && [S.page frame].size.height == S.pageFrame.size.height);
    if (S.phase == FINGER) {
        CHECK([S.page frame].origin.x == S.x && [S.page frame].origin.y == S.pageFrame.origin.y);
        CHECK([S.page frame].size.height == S.pageFrame.size.height);
        // Another finger can't reach anything
        CGRect all = [[[nav->view subviews] lastObject] frame];
        CHECK([[nav->view subviews] lastObject] == S.shield && all.origin.x == 0 && all.origin.y == 0);
        CHECK(all.size.width == 375 && all.size.height == HIGH && [S.shield isUserInteractionEnabled]);
        CHECK([[C view] contentOffset].y == placeC);
        CHECK(!((StandInLayer *)[S.page layer])->ways && !((StandInLayer *)[nav->bar layer])->ways);
        // Whatever the page before does to the bars, they're the ones of this page until it's back
        CHECK(!nav->barHidden && ![nav->bar isHidden] && [nav->bar alpha] > 0 && [nav isToolbarHidden] == noTools);
    }
}
static void down(float x, float y) {
    noTools = [nav isToolbarHidden];
    touch->p.x = x, touch->p.y = y;
    [pan touchesBegan:[NSSet setWithObject:touch] withEvent:nil];
    act();
}
static void move(float x, float y) {
    moment();
    pretended += 1 / 60.;
    touch->t = pretended;
    touch->p.x = x, touch->p.y = y;
    [pan touchesMoved:[NSSet setWithObject:touch] withEvent:nil];
    act();
    [target tick:nil];
    shown();
}
static void drag(float to) {
    down(10, 300);
    for (float x = 10; x <= to; x += 10)
        move(x, 300);
}
static void up(BOOL rested) {
    moment();
    pretended += rested ? 1 : .001;
    touch->t = pretended;
    BOOL moves = S.phase == FINGER;
    [pan touchesEnded:[NSSet setWithObject:touch] withEvent:nil];
    act();
    if (moves && S.phase == REST)
        glides(rested);
}
static void rest(void) {
    for (int i = 0; i < 60 && S.phase; i++) {
        moment();
        shown();
        pretended += 1 / 60.;
        [target tick:nil];
    }
}
static void hide_bar(BOOL a) { [nav setNavigationBarHidden:a animated:YES]; }
static void show_tools(BOOL a) { [nav moveToolbar:a animated:YES]; }
static void hide_tools(BOOL a) { [nav moveToolbar:!a animated:YES]; }
static void hide_tools_only(BOOL a) { if (a) hide_tools(a); }
static void slip(BOOL a) { CGPoint p = {0, 100}; [C->view setContentOffset:p]; }
static void loads_black(void) { [nav->bar setBarStyle:1]; }
static void own_style(BOOL a) { if (a) [nav->bar setBarStyle:2]; }
static void other_buttons(BOOL a) { if (a) [nav->tools setItems:@"other" animated:NO]; }
static void full_tools(BOOL a) { if (a) [nav->tools setAlpha:1]; }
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
    CHECK([nav->bar alpha] == usual && [nav->bar isHidden] == (nav->barHidden || off) && [nav->bar isUserInteractionEnabled]);
    UIView *page = [[[nav topViewController] view] superview];
    CHECK([page superview] == nav->stage && [page frame].origin.x == 0 && [page isUserInteractionEnabled]);
    CHECK(!((StandInLayer *)[page layer])->ways);
    CHECK([page frame].origin.y == (![nav seesBar] || [nav->bar isTranslucent] ? 0 : 44));
    CHECK([page frame].size.height == 647 - [page frame].origin.y - (tools && ![nav->tools isTranslucent] ? 44 : 0));
    CHECK([nav->bar topItem] == [[nav topViewController] navigationItem] && !nav->bar->still);
    CHECK([[nav->bar subviews] count] == ([nav->pages count] > 1 ? 2 : 1));
    for (unsigned i = 0; i < [[nav->bar subviews] count]; i++)
        CHECK(![[[nav->bar subviews] objectAtIndex:i] isHidden]);
    for (unsigned i = 0; i < [nav->pages count]; i++) {
        UIViewController *c = [nav->pages objectAtIndex:i];
        UIEdgeInsets inset = [[c view] contentInset], front = [nav _expectedContentInsetDeltaForViewController:c];
        CHECK(c->level == 0 && !c->begun && c->state == (c == [nav topViewController] ? 2 : 0));
        CHECK(inset.top == (c == [nav topViewController] ? front.top : 0) && inset.bottom == (c == [nav topViewController] ? front.bottom : 0));
    }
    CHECK(C->level == 0 && P->level == 0 && !C->begun && !P->begun && !S.told && !L.count);
    // The page in front, and its list, are where they were
    if ([nav topViewController] == C || !P->will)
        CHECK([[[nav topViewController] view] contentOffset].y == ([nav topViewController] == C ? placeC : placeP));
    objc_autoreleasePoolPop(pool);
}
#define CALLS(what) CHECK(!strcmp(calls, what)); if (strcmp(calls, what)) printf("   %s\n", calls)
#define ANSWERS(what) CHECK(!strcmp(answered, what)); if (strcmp(answered, what)) printf("%s", answered)

static UIScrollView *shorter;   // the app takes something out of this list, or shows it in another size
static BOOL lower;
static void shorten(void) {
    CGPoint start = {0, 10};
    CGRect low = {{0, 0}, {375, 300}};
    if (lower)
        [shorter setFrame:low];
    else
        shorter->content.height = 900;
    [shorter setContentOffset:start];
}
static void shortens(BOOL a) { if (!a) shorten(); }
static void shortens_again(BOOL a) { if (a) shorten(); }
static void pop_now(BOOL a) { if (!a) { C->will = 0; [nav popViewControllerAnimated:YES]; } }
static int lifts;   // the finger, during the next call to a page
static void lift(BOOL a) {
    if (!lifts)
        return;
    [pan setState:lifts];
    lifts = 0;
    [target pan:pan];
    [pan reset];
}
static void put_away(BOOL a) { if (!a) focus = nil; }
static void type_elsewhere(BOOL a) { if (a) focus = P->view; }
static void brings_keyboard(BOOL a) { typing = a; }
static void open_account(id account) { [[UIApplication sharedApplication] setSelectedAccounts:account]; source = account ? 3 : 0; }
static void no_account(BOOL a) { if (a) open_account(nil); }
static id found_account;
static void finds_account(BOOL a) { if (a) found_account = accounts; }
static const char *typed, *title_line, *address_line;
static void hand_over(BOOL a) {
    if (a)
        return;
    if (P->_editingField == 0)
        title_line = typed;
    if (P->_editingField == 1)
        address_line = typed;
    P->_editingField = -1;
}
static void hand_over_and_leave(BOOL a) { hand_over(a); pop_now(a); }
// In Voice Memos and in Photos, the page before does that itself when it comes
static const char *taken;
static int noted(void) { return P->_outToLabels || P->_transitionsController || P->_airPlayRoutesController; }
static void take_over(BOOL a) {
    if (!a || !noted())
        return;
    taken = typed;
    P->_outToLabels = 0;
    id *page = P->_transitionsController ? &P->_transitionsController : &P->_airPlayRoutesController;
    [*page release];
    *page = nil;
}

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
    CHECK(!((StandInLayer *)[nav->tools layer])->ways && [nav->tools alpha] == (S.tools ? .001f : .999f));
    // Above the picture of this page's toolbar, there's nothing but the clear sheet, the picture of the bar, and what nobody can see
    id all = [nav->view subviews];
    for (unsigned i = [all count]; S.toolsNow && --i && [all objectAtIndex:i] != S.toolsNow;)
        CHECK(i && ([all objectAtIndex:i] == S.shield || [all objectAtIndex:i] == S.front || [[all objectAtIndex:i] alpha] == FAINT));
    CHECK(!S.toolsNow || S.toolsNow->image->shows == [C toolbarItems]);
    CHECK(!S.toolsThen || S.toolsThen->image->shows == [P toolbarItems]);
}

// What a page does to the bars when it comes. Many apps only put that right again when they open the next page.
enum { NO_BAR = 1, BAR_OFF = 2, BAR_CLEAR = 4, BAR_FULL = 8, TOOLS_ON = 16, TOOLS_OFF = 32, STYLE = 64, COLOR = 128, SHINES = 256, PICTURE = 512,
       SEARCH = 1024, SHONE = 2048, STYLED = 4096, DRESSED = 8192 };
static int does;
static id color_of(int whose) { UIColor *c = [[UIColor new] autorelease]; c->whose = whose; return c; }
static int whose(UIColor *c) { return c ? c->whose : 0; }
static void looks(BOOL a) {
    if (does & STYLE)
        [nav->bar setBarStyle:a ? 1 : does & STYLED ? 2 : 0];
    // Only the bar keeps these
    void *inner = objc_autoreleasePoolPush();
    if (does & COLOR)
        [nav->bar setTintColor:a ? color_of(1) : does & DRESSED ? color_of(2) : nil];
    if (does & SHINES)
        [nav->bar setTranslucent:a];
    for (int i = 0; does & PICTURE && i < 2; i++)
        [nav->bar setBackgroundImage:a ? color_of(3 + i) : does & DRESSED ? color_of(5 + i) : nil forBarMetrics:i];
    objc_autoreleasePoolPop(inner);
}
static void changes(BOOL a) {
    if (!a)
        return;
    if (does & NO_BAR)
        [nav setNavigationBarHidden:YES animated:YES];
    if (does & BAR_OFF)
        [nav->bar setHidden:YES];
    if (does & BAR_CLEAR)
        [nav->bar setAlpha:0];
    if (does & BAR_FULL)
        [nav->bar setAlpha:1];
    if (does & (TOOLS_ON | TOOLS_OFF))
        [nav setToolbarHidden:(does & TOOLS_OFF) != 0 animated:YES];
    looks(YES);
}
static void black_bar(BOOL a) { if (a) [nav->bar setBarStyle:3]; }
static void hide_bar_only(BOOL a) { if (a) [nav setNavigationBarHidden:YES animated:YES]; }
static void hide_when_gone(BOOL a) { [nav setNavigationBarHidden:!a animated:YES]; }
static void open_next(void) {
    if (does & NO_BAR)
        [nav setNavigationBarHidden:NO animated:NO];
    if (does & BAR_OFF)
        [nav->bar setHidden:NO];
    if (does & (BAR_CLEAR | BAR_FULL))
        [nav->bar setAlpha:does & BAR_FULL ? .6f : 1];
    if (does & TOOLS_OFF)
        [nav setToolbarHidden:NO animated:NO];
    looks(NO);
    [nav push:C];
    CGPoint end = {0, 1000 - [C->view frame].size.height};
    [C->view setContentOffset:end];
    remember();
}
// UIKit's own animations come to an end by themselves, but at the end of a swipe nothing moves anymore
static void settle(void) {
    [nav->tools->layer removeAllAnimations];
    [nav->bar->layer removeAllAnimations];
    [[[[[nav topViewController] view] superview] layer] removeAllAnimations];
}
static void still(void) {
    CHECK(!nav->tools->layer->ways && !nav->bar->layer->ways && !((StandInLayer *)[[[[nav topViewController] view] superview] layer])->ways);
}
// Everything about the bars and the page in front that somebody could notice
typedef struct { double v[19]; } Sight;
static Sight see(void) {
    UIViewController *page = [nav topViewController];
    UINavigationBar *b = nav->bar;
    [window layoutIfNeeded];
    CGRect r = [[[page view] superview] frame], t = [nav->tools frame];
    Sight s = {{page == C, nav->barHidden, [b isHidden], [b alpha], [b barStyle], [b isTranslucent], SHINES(b), whose([b tintColor]),
                whose([b backgroundImageForBarMetrics:0]), whose([b backgroundImageForBarMetrics:1]), nav->_navigationControllerFlags,
                [nav->tools isHidden], t.origin.y, r.origin.y, r.size.height, [[page view] contentOffset].y,
                [[page view] contentInset].top, page->found, [[page view] contentInset].bottom}};
    return s;
}
#define SAME(one, other) do { Sight a = one, b = other; for (unsigned i = 0; i < sizeof a / sizeof *a.v; i++) if (a.v[i] != b.v[i]) \
    { failed++; printf("%s, line %d: %u is %g and not %g\n", title, __LINE__, i, a.v[i], b.v[i]); } } while (0)
static void app_that(const char *name, int what) {
    app(name, "UINavigationController");
    does = what;
    C->tools = @"c", P->tools = @"p";
    C->hidesTabs = (what & TOOLS_ON) != 0;
    if (what & SEARCH)
        P->search = [UISearchDisplayController new], P->search->goes_on = YES;
    if (what & SHONE)
        [nav->bar setTranslucent:YES];
    if (what & STYLED)
        [nav->bar setBarStyle:2];
    P->will = changes;
    [window layoutIfNeeded];
    [nav popViewControllerAnimated:YES];
    settle();
    [window layoutIfNeeded];
    open_next();
    [window layoutIfNeeded];
    calls[0] = answered[0] = 0;
}
static void end_app(void) {
    UINavigationBar *b = nav->bar;
    usual = [b alpha];
    off = [b isHidden];
    clean();
    // Only the bar still keeps its color and its pictures
    CHECK(colors - countColors == (b->color != nil) + (b->images[0] != nil) + (b->images[1] != nil));
}

// ---- Pages of every kind, with and without a swipe
// Each page can do something to the bars when it comes, when it goes, or both, and some note how it was before. Whatever they do:
// if the finger lets go early, everything goes on as if it had never been there, and if it goes back, it's the same as with the
// back button. So each app runs twice, first without a finger.
static UIColor *paints[4];
static int which(id paint) { for (int i = 1; i < 4; i++) if (paint == paints[i]) return i; return paint ? 9 : 0; }
static int get_hidden(void) { return [nav isNavigationBarHidden]; }
static void set_hidden(int v) { [nav setNavigationBarHidden:v animated:YES]; }
static int get_off(void) { return [nav->bar isHidden]; }
static void set_off(int v) { [nav->bar setHidden:v]; }
static int get_clear(void) { return [nav->bar alpha] == 1 ? 0 : [nav->bar alpha] == 0 ? 1 : 2; }
static void set_clear(int v) { [nav->bar setAlpha:v == 2 ? .5f : !v]; }
static int get_no_tools(void) { return [nav isToolbarHidden]; }
static void set_no_tools(int v) { [nav setToolbarHidden:v animated:YES]; }
static int get_clear_tools(void) { return [nav->tools alpha] == 1 ? 0 : [nav->tools alpha] == 0 ? 1 : 2; }
static void set_clear_tools(int v) { [nav->tools setAlpha:v == 2 ? .5f : !v]; }
#define KNOB(name, thing, getter, setter, type) \
    static int get_##name(void) { return type([nav->thing getter]); } static void set_##name(int v) { [nav->thing setter]; }
KNOB(style, bar, barStyle, setBarStyle:v, )
KNOB(shines, bar, isTranslucent, setTranslucent:v, )
KNOB(color, bar, tintColor, setTintColor:paints[v], which)
KNOB(letters, bar, titleTextAttributes, setTitleTextAttributes:paints[v], which)
KNOB(shadow, bar, shadowImage, setShadowImage:paints[v], which)
KNOB(picture, bar, backgroundImageForBarMetrics:0, setBackgroundImage:paints[v] forBarMetrics:0, which)
KNOB(low_picture, bar, backgroundImageForBarMetrics:1, setBackgroundImage:paints[v] forBarMetrics:1, which)
KNOB(tools_style, tools, barStyle, setBarStyle:v, )
KNOB(tools_shine, tools, isTranslucent, setTranslucent:v, )
KNOB(tools_color, tools, tintColor, setTintColor:paints[v], which)
KNOB(tools_picture, tools, backgroundImageForToolbarPosition:0 barMetrics:0, setBackgroundImage:paints[v] forToolbarPosition:0 barMetrics:0, which)
KNOB(low_tools_picture, tools, backgroundImageForToolbarPosition:0 barMetrics:1, setBackgroundImage:paints[v] forToolbarPosition:0 barMetrics:1, which)
static int get_no_time(void) { return noTime; }
static void set_no_time(int v) { [[UIApplication sharedApplication] setStatusBarHidden:v withAnimation:0]; }
static int get_time_style(void) { return timeStyle; }
static void set_time_style(int v) { timeStyle = v; }
static const struct { const char *name; int (*get)(void); void (*set)(int); int values; } knobs[] = {
#define ENTRY(name, values) {#name, get_##name, set_##name, values}
    ENTRY(hidden, 2), ENTRY(off, 2), ENTRY(clear, 3), ENTRY(no_tools, 2), ENTRY(clear_tools, 3), ENTRY(style, 3), ENTRY(shines, 2),
    ENTRY(color, 2), ENTRY(letters, 2), ENTRY(shadow, 2), ENTRY(picture, 2), ENTRY(low_picture, 2), ENTRY(tools_style, 3), ENTRY(tools_shine, 2),
    ENTRY(tools_color, 2), ENTRY(tools_picture, 2), ENTRY(low_tools_picture, 2), ENTRY(no_time, 2), ENTRY(time_style, 3),
};
enum { KNOBS = sizeof knobs / sizeof *knobs };
// What a page does: nothing, changes it when it comes (then opening the next page puts it right), and puts it right itself when it goes,
// notes how it was and puts that back when it goes, notes its own way when it goes and takes that again when it comes, fades it out,
// or changes it a moment after it has come
enum { NOTHING_AT_ALL, CHANGES, CLEANS, NOTES, KEEPS, FADES, LATE, KINDS };
typedef struct { int kind, knob, value, noted; BOOL keeps; } Habit;
static Habit habits[3];
static BOOL alone_below;   // this page hides the bar at the bottom while it's open
static int apps;
static int usually[KNOBS];
static void faded_bar(void) { [nav setNavigationBarHidden:YES animated:NO]; [nav->bar setAlpha:1]; }
static void faded_tools(void) { [nav setToolbarHidden:YES animated:NO]; [nav->tools setAlpha:1]; }
static Habit *late;
static void change_late(void) { knobs[late->knob].set(late->value); }
static void live(Habit *h, BOOL comes) {
    int now = knobs[h->knob].get();
    switch (h->kind) {
        case CHANGES: if (comes) knobs[h->knob].set(h->value); break;
        case CLEANS: knobs[h->knob].set(comes ? h->value : usually[h->knob]); break;
        case NOTES: if (comes) h->noted = now; knobs[h->knob].set(comes ? h->value : h->noted); break;
        case KEEPS:
            if (!comes) h->noted = now, h->keeps = YES;
            knobs[h->knob].set(!comes ? usually[h->knob] : h->keeps ? h->noted : h->value);
            break;
        case FADES:
            if (!comes)
                break;
            [(h->value ? nav->tools : nav->bar) setAlpha:0];
            [[(h->value ? nav->tools : nav->bar) layer] addAnimation:nav forKey:nav];
            later = h->value ? faded_tools : faded_bar;
            break;
        case LATE:
            if (comes) late = h, later = change_late, due = YES;
            else if (later == change_late && late == h) later = 0;
            break;
    }
}
static void live_C(BOOL a) { live(&habits[0], a); }
static void live_P(BOOL a) { live(&habits[1], a); }
static void live_D(BOOL a) { live(&habits[2], a); }
static void everything_ends(void) {
    due = YES, moment();
    settle();
    // Not every change makes UIKit look after the page again, so if there was one in the meantime, it's asked to
    if (habits[0].kind == LATE || habits[1].kind == LATE || habits[2].kind == LATE)
        [nav->view setNeedsLayout];
    [window layoutIfNeeded];
}
static void open_page(UIViewController *page) {
    Habit *h = &habits[1];
    if (page == C && (h->kind == CHANGES || h->kind == LATE))
        knobs[h->knob].set(usually[h->knob]);
    if (page == C && h->kind == FADES) {
        if (h->value) [nav setToolbarHidden:usually[3] animated:YES];
        else [nav setNavigationBarHidden:NO animated:YES];
    }
    [nav push:page];
    settle();
    everything_ends();
}
typedef struct { double v[60]; } View;
static View view_of(void) {
    View w = {{0}};
    Sight s = see();
    int n = 0;
    for (unsigned i = 0; i < sizeof s.v / sizeof *s.v; i++)
        if (i < 7 || i > 9)
            w.v[n++] = s.v[i];
    w.v[n++] = nav->tools->_toolbarFlags;
    w.v[n++] = [nav isToolbarHidden] ? 0 : (long)[nav->tools items] % 100003;
    w.v[n++] = [nav topViewController] == P;
    w.v[n++] = [nav topViewController] == A;
    for (int i = 0; i < KNOBS; i++)
        w.v[n++] = knobs[i].set != set_style ? knobs[i].get() : 0;
    // The style is among the first ones. If the bar shines through, 1 looks like 2.
    if (SHINES(nav->bar) && w.v[4] == 1)
        w.v[4] = 2;
    return w;
}
static BOOL loud;
static void go_away(void) {
    // Tabs don't count the calls, and don't care what this page knows already
    UIViewController *page = [nav topViewController];
    page->state = 3, page->appears = NO;   // It's one beginning and one end, as well as in the next one
    by_itself = YES;
    if (page->will)
        page->will(NO);
    by_itself = NO;
    page->state = page->level = 0;
}
static void come_back(void) {
    UIViewController *page = [nav topViewController];
    page->state = 1, page->appears = YES;
    if (page->will)
        page->will(YES);
    page->state = 2;
}
// One app. The steps: e = lets go early, s = goes back by finger, b = the back button, o = opens the next page again, d = the app opens a page
// while the finger is there, x = and closes it, r = it goes to the first page, i = it goes back, t = another tab for a while, f = it refuses.
static void one_app(const char *steps, const int *use, const Habit *use_habits, BOOL finger, View *seen) {
    app("Pages of every kind", "UINavigationController");
    for (int i = 0; i < 3; i++)
        habits[i] = use_habits[i];
    later = 0, due = NO, timeStyle = 0;
    C->tools = @"c", P->tools = @"p", A->tools = @"a";
    [nav popTo:1 animated:NO];
    for (int i = 0; i < KNOBS; i++) {
        usually[i] = use[i];
        if (knobs[i].get() != use[i])
            knobs[i].set(use[i]);
    }
    settle();
    P->will = live_P, C->will = live_C;
    C->hidesTabs = alone_below;
    C->final = !use_habits[0].kind && apps % 2 ? "APSettingsController" : 0;   // the ones in Settings do nothing to the bars
    UIViewController *D = [UIViewController new];
    D->name = "D", D->tools = @"d", D->will = live_D;
    CGPoint top = {0, 0};
    [D->view setContentOffset:top];
    open_page(P);
    open_page(C);
    [window layoutIfNeeded];
    int n = 0;
    seen[n++] = view_of();
    for (const char *step = steps; *step; step++) {
        BOOL touches = finger && strchr("esdritf", *step), refuses = *step == 'f';
        nav->refuses = refuses;
        if (touches) {
            touch->view = [nav topViewController]->view;
            remember();
            drag(*step == 'e' ? 100 : 200);
        }
        switch (*step) {
            case 'e': if (touches) up(YES), rest(); break;
            case 'f': if (touches) up(NO), rest(); break;
            case 's': if (!touches || !S.phase) [nav popViewControllerAnimated:YES]; else up(NO), rest(); break;
            case 'b': case 'x': [nav popViewControllerAnimated:YES]; break;
            case 'i': [nav popViewControllerAnimated:YES]; break;
            case 'r': [nav popToFirst]; break;
            case 'd': [nav push:D]; break;
            case 'o': open_page(C); break;
            case 't': [nav->view removeFromSuperview]; go_away(); if (touches) [target tick:nil]; [window addSubview:nav->view]; come_back(); break;
        }
        if (touches && S.phase)
            [target tick:nil];
        if (touches && [pan state])
            [pan reset];
        pan->tracking = NO;
        nav->refuses = NO;
        settle();
        everything_ends();
        CHECK(!S.phase && !S.told && !L.count && !timers && !rotation && !ignored && !A->begun && !P->begun && !C->begun && !D->begun);
        seen[n++] = view_of();
    }
    [D release];
    objc_autoreleasePoolPop(pool);
}
static int wrong;
// The app has opened a page or gone back by itself while the finger was there
static BOOL step_of(const char *steps, unsigned k, const Habit *p) {
    for (; k; k--)
        if (strchr("dri", steps[k - 1]))
            return YES;
        else if (p->kind != LATE)
            break;
    return NO;
}
static void compare(const char *steps, const int *use, const Habit *use_habits) {
    static View without[20], with[20];
    // One thing is known. UIKit tells this page about another tab before anybody else hears of it, and if the page notes then how visible
    // its bar is, that's not at all.
    const Habit *c = &use_habits[0], *p = &use_habits[1];
    void (*set)(int) = knobs[c->knob].set, (*other_set)(int) = knobs[p->knob].set;
    BOOL tab = strchr(steps, 't') != 0, alone = other_set == set_off || other_set == set_clear || other_set == set_shines ||
                                                other_set == set_style || other_set == set_color;
    if (c->kind == KEEPS && tab && (set == set_clear || set == set_clear_tools))
        return;
    // If a page notes that a bar shines through because of the style or the color of the next page, it gets that wrong by itself, sooner or
    // later. And if one lets UIKit hide the title bar and another one does it alone, it depends on when UIKit's animation ends.
    if (p->kind == KEEPS && ((other_set == set_shines && (set == set_style || set == set_color)) ||
                             (other_set == set_tools_shine && set == set_tools_style)))
        return;
    if (set == set_hidden && knobs[use_habits[2].knob].set == set_off)
        return;
    // If UIKit brings back the toolbar and this page shows it as well when it goes, nobody can tell them apart. That only matters if the app
    // then opens another page after all.
    if (alone_below && set == set_no_tools && c->kind >= CLEANS && strchr(steps, 'd'))
        return;
    // During the swipe, everything is as this page has it. If the page before wants just that a moment after it has come, although this page
    // or UIKit has changed it when it went, nobody can see that it does.
    if (p->kind == LATE && ((c->kind >= CLEANS && (c->knob == p->knob || (set == set_hidden && other_set == set_off))) ||
                            (alone_below && other_set == set_no_tools)))
        return;
    // And a hidden toolbar that was clear all the time looks the same after a fade as after becoming visible.
    if (alone_below && p->kind == FADES && p->value && (set == set_clear_tools || use[4] == 1))
        return;
    alone |= p->kind == LATE && (other_set == set_tools_style || other_set == set_tools_shine);
    one_app(steps, use, use_habits, NO, without);
    one_app(steps, use, use_habits, YES, with);
    apps++;
    for (unsigned k = 0; k <= strlen(steps); k++)
        for (unsigned i = 0; i < sizeof with->v / sizeof *with->v; i++)
            // In UIKit itself, a list at its end can slip if a bar begins to shine through while a page comes. With a finger, it needn't. But it
            // can if this page changes the bars when somebody opens another tab, or if the one before did that without telling UIKit. The same
            // goes for a toolbar that UIKit took away for this page, if the app then opens another one. And if a list was there while the bar
            // with the time was hidden, and has something at its bottom later, it was too high for its end.
            if (with[k].v[i] != without[k].v[i] && (i != 12 || !((tab && c->kind >= CLEANS) || (alone && step_of(steps, k, p)) ||
                                                                ((set == set_no_time || knobs[use_habits[2].knob].set == set_no_time) && strchr(steps, 'd')) ||
                                                                (alone_below && other_set == set_no_tools && strchr(steps, 'd')) ||
                                                                (with[k].v[i] > without[k].v[i] && with[k].v[i] < 1000 + with[k].v[15] - with[k].v[11]) ||
                                                                with[k].v[i] == 1000 + with[k].v[15] - with[k].v[11]))) {
                failed++;
                if (wrong++ < (loud ? 400 : 12)) {
                    printf("Pages of every kind, steps %s, step %u (%c): %u is %g and not %g;", steps, k, k ? steps[k - 1] : '-', i, with[k].v[i], without[k].v[i]);
                    for (int h = 0; h < 3; h++)
                        printf(" %c: kind %d %s %d,", "CPD"[h], use_habits[h].kind, knobs[use_habits[h].knob].name, use_habits[h].value);
                    printf(" usually %d%s\n", use[use_habits[1].knob], alone_below ? ", hides the bottom" : "");
                }
                return;
            }
}
static unsigned long seed = 1;
static int roll(int sides) { seed = seed * 6364136223846793005ull + 1442695040888963407ull; return (int)((seed >> 33) % sides); }
static void every_kind(int more) {
    static const char *const steps[] = {"e", "eb", "eeb", "es", "s", "sob", "sos", "eedxb", "dxb", "dxs", "er", "r", "i", "iob", "tb", "ts", "eteb", "fb", "fs"};
    enum { STEPS = sizeof steps / sizeof *steps };
    int use[KNOBS] = {0};
    // Rare ones that have been wrong before: the knobs' numbers are their places in the list above
    static const struct { const char *steps; BOOL below; int tools, style, shines; Habit h[3]; } rare[] = {
        {"er", YES, 0, 0, 0, {{NOTES, 3, 1}, {CLEANS, 3, 0}}},     // this page notes that the toolbar is there, although it's one without
        {"er", NO, 1, 0, 1, {{CLEANS, 5, 1}, {CLEANS, 5, 2}}},     // several pages go, and UIKit changes the style by itself
        {"s", NO, 1, 1, 0, {{CLEANS, 6, 1}, {LATE, 5, 2}}},        // the page before does the same a moment later, and means it
        {"s", NO, 1, 0, 1, {{CLEANS, 5, 2}, {LATE, 6, 0}}},        // it isn't to shine through anymore, and UIKit makes style 1 out of 2
    };
    for (unsigned i = 0; i < sizeof rare / sizeof *rare; i++) {
        memset(use, 0, sizeof use);
        use[3] = rare[i].tools, use[5] = rare[i].style, use[6] = rare[i].shines;
        alone_below = rare[i].below;
        compare(rare[i].steps, use, rare[i].h);
    }
    alone_below = NO;
    // One thing, and what both pages can do to it
    for (int knob = 0; knob < KNOBS; knob++)
        for (int usual = 0; usual < 2; usual++)
            for (int c = 0; c < 2 * KINDS; c++)
                for (int p = 0; p < 2 * KINDS; p++)
                    for (int k = 0; k < STEPS; k++) {
                        if (c == 1 || p == 1 || (more < 2 && (c * 5 + p * 7 + k + knob) % 6))
                            continue;   // nothing at all, once is enough
                        Habit h[3] = {{c / 2, knob, c % 2}, {p / 2, knob, p % 2}, {(c + p + k) % KINDS, knob, k % 2}};
                        memset(use, 0, sizeof use);
                        use[3] = 1;   // usually there's no toolbar
                        use[knob] = usual;
                        compare(steps[k], use, h);
                    }
    // Everything at random
    for (int i = 0; i < more * 6000; i++) {
        Habit h[3];
        for (int k = 0; k < KNOBS; k++)
            use[k] = roll(3) ? k == 3 : roll(knobs[k].values);
        for (int k = 0; k < 3; k++) {
            int knob = roll(KNOBS);
            Habit one = {roll(KINDS), knob, roll(knobs[knob].values)};
            h[k] = one;
        }
        alone_below = !roll(4);
        compare(steps[roll(STEPS)], use, h);
    }
}
// Every pair of things that this page and the one before can do, in everything somebody can do with them. "./test_pages all" takes some
// minutes, "./test_pages all 0 4" is the first quarter.
static void every_pair(int part, int of) {
    static const char *const steps[] = {"e", "eb", "es", "s", "sob", "dxb", "dxs", "tb", "er", "fb"};
    static Habit all[KINDS * KNOBS * 3];
    int count = 1, n = 0, use[KNOBS] = {0};   // the first one does nothing
    for (int kind = 1; kind < KINDS; kind++)
        for (int knob = 0; knob < (kind == FADES ? 1 : KNOBS); knob++)
            for (int value = 0; value < (kind == FADES ? 2 : knobs[knob].values); value++) {
                Habit one = {kind, knob, value};
                all[count++] = one;
            }
    for (int c = 0; c < count; c++)
        for (int p = 0; p < count; p++)
            for (int usual = 0; usual < 4; usual++)
                for (int below = 0; below < 2; below++)
                    for (unsigned k = 0; k < sizeof steps / sizeof *steps; k++) {
                        if (n++ % of != part)
                            continue;
                        int knob = roll(KNOBS);
                        Habit h[3] = {all[c], all[p], {roll(KINDS), knob, roll(knobs[knob].values)}};
                        memset(use, 0, sizeof use);
                        use[3] = 1;   // usually there's no toolbar
                        use[all[c].knob] = usual & 1;
                        use[all[p].knob] = usual >> 1;
                        alone_below = below;
                        compare(steps[k], use, h);
                    }
}

#define PLACE(view, a, b, c, d) do { CGRect r = [view frame]; CHECK(r.origin.x == (a) && r.origin.y == (b) && r.size.width == (c) && r.size.height == (d)); } while (0)
#define BEHIND whole_pixels(-.3f * (375 - S.x))

int main(int count, char **words) {
    void *whole = objc_autoreleasePoolPush();
    target = [[SkeuseSwipeBack alloc] init];
    ordinary = (const void *)class_getMethodImplementation(objc_getClass("UINavigationController"), @selector(navigationBar:shouldPopItem:));
    ordinary_should_pop = ordinary_answer();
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
    for (float x = 60; x <= 250; x += 5.3f)
        move(x, 330);
    up(YES);
    CHECK(S.phase == REST && ignored == 1);
    rest();
    CALLS("C- P+ C-- P++ N! ");
    CHECK([nav topViewController] == P && ![C->view window]);
    clean();
    CHECK([P retainCount] == countP && [C retainCount] == countC - 1 && [[C view] retainCount] == countList - 1 && alive == countViews);

    app("The list slips whenever the page comes or goes, like in a contact with the keyboard", "UINavigationController");
    C->will = slip;
    for (int i = 0; i < 2; i++) {
        drag(100);
        up(YES);
        rest();
        CHECK([[C view] contentOffset].y == placeC);
    }
    clean();

    app("The page hides the toolbar when it comes, and shows it later", "UINavigationController");
    C->tools = @"c", P->tools = @"p";
    C->will = hide_tools_only;
    [nav moveToolbar:YES animated:NO];
    heights(559, 559);
    drag(100);
    up(YES);
    rest();
    CHECK(![nav isToolbarHidden]);
    clean();

    app("The page has another size than UIKit would give it", "UINavigationController");
    [window layoutIfNeeded];
    CGRect odd = {{0, 44}, {375, 500}};
    [[C->view superview] setFrame:odd];
    heights(500, 603);
    drag(100);
    CHECK(S.phase == FINGER && [S.page frame].size.height == 500);
    up(YES);
    rest();
    placeC = [[C view] contentOffset].y;   // UIKit looks after the page again
    clean();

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

    // Somebody was typing on the page before when this one was opened, or on both
    for (int both = 0; both < 2; both++) {
        app(both ? "The page before had the keyboard, and this one has it now" : "The page before had the keyboard", "UINavigationController");
        UIView *before = [UITextField new], *here = both ? [UITextField new] : nil;
        [P->view addSubview:before];
        before->waits = YES;
        if (both)
            [C->view addSubview:here];
        focus = here, typing = both;
        for (int i = 0; i < 2; i++) {
            drag(200);
            CHECK(S.phase == FINGER && focus == here && before->waits && !held_back);
            up(YES);
            rest();
            CHECK([nav topViewController] == C && focus == here && before->waits);
        }
        drag(200);
        up(NO);
        rest();
        CHECK([nav topViewController] == P && focus == before && !before->waits && !held_back);
        CHECK(((StandInLayer *)[[[UIPeripheralHost sharedInstance] view] layer])->moved == 0);
        clean();
        CHECK([before retainCount] == 2 && (!here || [here retainCount] == 2));
    }

    // The page before brings the keyboard along, like a search in Contacts. It comes from the left, and leaves there if the finger lets go early.
    app("The page before brings the keyboard", "UINavigationController");
    UIView *search_field = [UITextField new];
    [P->view addSubview:search_field];
    search_field->waits = YES;
    P->will = brings_keyboard;
    StandInLayer *board = [[[UIPeripheralHost sharedInstance] view] layer];
    for (int i = 0; i < 2; i++) {
        calls_later = 0;
        drag(100);
        CHECK(S.phase == FINGER && S.keys && S.x > 0 && board->moved == S.x - 375);
        up(YES);
        rest();
        CHECK(!typing && board->moved == -375 && calls_later == @selector(keyboard:));
        [target keyboard:nil];
        CHECK(board->moved == 0);
    }
    calls_later = 0;
    drag(200);
    CHECK(board->moved == S.x - 375);
    up(NO);
    rest();
    CHECK([nav topViewController] == P && focus == search_field && board->moved == 0 && !calls_later);
    clean();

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

    app("To the background while the page glides back", "UINavigationController");
    drag(100);
    up(YES);
    CHECK(S.phase == REST && S.to == 0);
    [target stop:nil];
    CALLS("C- P+ P- P-- C+ C++ ");
    clean();

    app("A call makes the bar with the time taller", "UINavigationController");
    drag(100);
    [target status:nil];
    CHECK(!S.phase);
    CALLS("C- P+ P- P-- C+ C++ ");
    up(NO);
    clean();

    app("The list still rolls while the finger is there, and then a bar goes away", "UINavigationController");
    drag(100);
    for (int i = 0; i < 10; i++) {
        CGPoint place = {0, placeC -= 7};
        [C->view setContentOffset:place];
        move(100 + i, 300);
    }
    [nav setNavigationBarHidden:YES animated:YES];
    [target animationDidStop:nil finished:YES];   // of something else
    move(112, 300);
    CHECK(S.phase == FINGER && [[C view] contentOffset].y == placeC);
    up(YES);
    rest();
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

    // The title bar and the toolbar are always as with the back button. If the finger lets go early, they're as before, and the
    // next swipe works, too.
    static const struct { const char *name; int what; BOOL no_bar; float height; } kinds[] = {
        {"Changes nothing", 0, NO, 603},
        {"Hides the title bar when it comes", NO_BAR, YES, 647},
        {"Switches the title bar off when it comes", BAR_OFF, YES, 647},
        {"Makes the title bar clear when it comes", BAR_CLEAR, YES, 647},
        {"Has a full title bar, the next page doesn't", BAR_FULL, NO, 603},
        {"Shows its toolbar when it comes", TOOLS_ON, NO, 559},
        {"Hides the toolbar when it comes", TOOLS_OFF, NO, 603},
        {"Hides both bars when it comes", NO_BAR | TOOLS_OFF, YES, 647},
        {"Hides the title bar and shows its toolbar", NO_BAR | TOOLS_ON, YES, 603},
        {"A search goes on", SEARCH, YES, 647},
        {"A search goes on above a toolbar", SEARCH | TOOLS_ON, YES, 603},
        {"The bar shines through, and nothing changes", SHONE, NO, 647},
        {"The bar shines through, and is hidden", SHONE | NO_BAR, YES, 647},
        {"The bar shines through, and is switched off", SHONE | BAR_OFF, YES, 647},
        {"The bar shines through, and is made clear", SHONE | BAR_CLEAR, YES, 647},
        {"The bar shines through, and a search goes on", SHONE | SEARCH, YES, 647},
        {"Another style", STYLE, NO, 603},
        {"Another color", COLOR, NO, 603},
        {"Another picture", PICTURE, NO, 603},
        {"Another color and other pictures than the next page", COLOR | PICTURE | DRESSED, NO, 603},
        {"The bar begins to shine through", SHINES, NO, 647},
        {"Everything looks different", STYLE | COLOR | PICTURE | SHINES, NO, 647},
        {"The style shines through, until there's another one", STYLED | STYLE, NO, 603},
        {"The style shines through, until there's a color", STYLED | COLOR, NO, 603},
    };
    for (unsigned i = 0; i < sizeof kinds / sizeof *kinds; i++) {
        const char *name = kinds[i].name;
        int what = kinds[i].what;
        app_that(name, what);
        Sight open = see();
        [nav popViewControllerAnimated:YES];
        settle();
        Sight list = see();
        open_next();
        SAME(see(), open);
        end_app();

        for (int way = 0; way < 5; way++) {
            // Somebody is typing in the title bar, so there's no picture of it. The real one stays until the page is back.
            BOOL covered = way != 4 || kinds[i].no_bar;
            app_that(name, what);
            if (way == 4) {
                UIView *field = [UIView new];
                [nav->bar addSubview:field];
                focus = field;
            }
            SAME(see(), open);
            for (int early = 0; way == 0 && early < 2; early++) {
                drag(100);
                CHECK(S.phase == FINGER);
                up(YES);
                rest();
                still();
                SAME(see(), open);
            }
            // The page before may have to arrange its things at the start, and then it finds its own bars, not the ones of this page.
            // Only a search takes the bar away at the end.
            [P->view setNeedsLayout];
            drag(200);
            CHECK(P->found == (int)list.v[17] + ((what & SEARCH) != 0));
            CHECK(S.phase == FINGER && !S.front == !covered && S.barLeaves == kinds[i].no_bar && [S.bar alpha] == (covered ? .001f : (float)open.v[3] * .999f));
            CHECK([S.under frame].size.height == kinds[i].height && [S.under frame].origin.y == 647 - kinds[i].height - 44 * ((what & TOOLS_ON) != 0));
            // If it does that again later, it's done once more at the end
            [P->view setNeedsLayout];
            [window layoutIfNeeded];
            if (way == 2) {
                [nav popViewControllerAnimated:YES];
                move(210, 300);
                up(NO);
            } else if (way == 3) {
                nav->refuses = YES;
                up(NO);
                rest();
                still();
                SAME(see(), open);
                nav->refuses = NO;
                drag(200);
                up(NO);
                rest();
            } else {
                up(NO);
                rest();
            }
            if (way == 2)
                settle();
            still();
            Sight back = list;
            // UIKit gives the page more room at first if it knows nothing about the page's own bars yet, and a list at its end moves
            if (way == 2 && kinds[i].height < open.v[14])
                back.v[15] = [[P view] contentOffset].y;
            SAME(see(), back);
            if (way == 1) {
                // And once more, now that the finger has gone back before
                open_next();
                SAME(see(), open);
                drag(200);
                up(NO);
                rest();
                still();
                SAME(see(), list);
            }
            end_app();
        }
    }

    for (int i = 1; i < 4; i++)
        paints[i] = [UIColor new];
    loud = count > 1;
    if (count > 2)
        seed = atoi(words[2]);
    every_kind(loud ? atoi(words[1]) : 1);
    if (loud && !strcmp(words[1], "all"))
        every_pair(count > 3 ? atoi(words[2]) : 0, count > 3 ? atoi(words[3]) : 1);
    printf("%d apps with pages of every kind\n", apps);

    // The page before is only loaded by the swipe, and chooses how the bar looks. That stays, but not above the look of this page.
    for (int own = 0; own < 2; own++) {
        app("The page before wasn't loaded yet", "UINavigationController");
        P->unloaded = P->view, P->view = nil, P->loads = loads_black;
        if (own)
            C->will = own_style, own_style(YES);
        [window layoutIfNeeded];
        placeC = [C->view contentOffset].y;
        for (int early = 0; early < 2; early++) {
            drag(100);
            CHECK(S.phase == FINGER && P->view && [nav->bar barStyle] == (own ? 2 : early));
            up(YES);
            rest();
            CHECK([nav->bar barStyle] == (own ? 2 : 1));
        }
        C->will = 0;
        drag(200);
        up(NO);
        rest();
        CHECK([nav topViewController] == P && [nav->bar barStyle] == (own ? 2 : 1));
        [nav->bar setBarStyle:0];
        [window layoutIfNeeded];
        placeP = [[P view] contentOffset].y;
        clean();
    }

    // In a page that somebody leafs through, there are more lists. The ones in rows don't matter, but there may be many.
    for (int rows = 0; rows < 2; rows++) {
        app("A list inside of another one", "UINavigationController");
        CGRect whole = {{0, 0}, {375, 603}}, row = {{0, 0}, {375, 44}};
        UITableView *table = [[UITableView alloc] initWithFrame:whole];
        for (int i = 0; i < 9; i++)
            [table addSubview:[[UIScrollView alloc] initWithFrame:row]];
        if (rows)
            [C->view addSubview:table];
        UIScrollView *inside = [[UIScrollView alloc] initWithFrame:whole];
        [C->view addSubview:inside];
        P->will = hide_bar_only;
        drag(100);
        CHECK(S.phase == FINGER && [inside contentOffset].y == 397);
        up(YES);
        rest();
        CHECK([inside contentOffset].y == 397 && [C->view contentOffset].y == 397);
        clean();
    }

    // Buttons that the app has put right into the toolbar. UIKit would only show the page's own ones again.
    for (int kind = 0; kind < 3; kind++) {
        app("Other buttons in the toolbar", "UINavigationController");
        C->tools = kind ? @"c" : nil, P->tools = @"p";
        [nav moveToolbar:YES animated:NO];
        [nav->tools setItems:@"edit" animated:NO];
        [window layoutIfNeeded];
        P->will = hide_tools_only;
        if (kind == 2)
            C->will = other_buttons;
        for (int early = 0; early < 2; early++) {
            placeC = [C->view contentOffset].y;
            drag(100);
            CHECK(S.phase == FINGER);
            up(YES);
            rest();
            CHECK(![nav isToolbarHidden] && [nav->tools items] == (kind == 2 ? @"other" : @"edit"));
        }
        C->will = 0;
        [nav->tools setItems:C->tools animated:NO];
        clean();
    }

    // Nobody can see this toolbar, so there's no picture of it
    for (int kind = 0; kind < 2; kind++) {
        app("A toolbar that's faded out", "UINavigationController");
        C->tools = @"c", P->tools = @"p";
        [nav moveToolbar:YES animated:NO];
        [nav->tools setAlpha:0];
        [window layoutIfNeeded];
        P->will = kind ? full_tools : 0;
        remember();
        drag(100);
        CHECK(S.phase == FINGER && !S.toolsNow && !S.toolsThen == !kind);
        up(YES);
        rest();
        CHECK([nav->tools alpha] == 0);
        [nav->tools setAlpha:1];
        clean();
    }

    // The app exchanges the page before, and this one stays. So it isn't told that it goes, and the next swipe goes to the new page.
    app("Another page takes the place of the one before", "UINavigationController");
    UIViewController *Q = [UIViewController new];
    Q->name = "Q";
    drag(100);
    [nav->pages removeObjectIdenticalTo:P];
    [nav->pages insertObject:Q atIndex:1];
    [nav->bar->items removeObjectIdenticalTo:P->item];
    [nav->bar->items insertObject:Q->item atIndex:1];
    move(110, 300);
    up(NO);
    CALLS("C- P+ P- P-- C+ C++ ");
    CHECK(!S.phase && C->state == 2 && P->state == 0);
    calls[0] = 0;
    drag(200);
    up(NO);
    rest();
    CALLS("C- Q+ C-- Q++ N! ");
    CHECK([nav topViewController] == Q);
    clean();

    // The page before isn't back when the app opens another page in the meantime, or goes back to the first one. So whatever it has
    // changed is undone, but not what the other page does.
    static const int all[] = {NO_BAR, BAR_OFF, BAR_CLEAR, BAR_FULL, TOOLS_ON, TOOLS_OFF, NO_BAR | TOOLS_OFF, STYLE | COLOR | PICTURE | SHINES, STYLED | COLOR};
    for (unsigned i = 0; i < sizeof all / sizeof *all; i++)
        for (int first = 0; first < 2; first++)
            for (int own = 0; own < 3; own++) {
                Sight without;
                for (int swiped = 0; swiped < 2; swiped++) {
                    app_that(first ? "The app goes back to its first page while dragging" : "The app opens a page while dragging", all[i]);
                    D = first ? A : [UIViewController new];
                    D->name = "D";
                    D->will = own ? own == 1 ? black_bar : hide_bar_only : 0;
                    if (swiped)
                        drag(100);
                    first ? [nav popToFirst] : [nav push:D];
                    settle();
                    [nav->view layoutIfNeeded];
                    if (swiped) {
                        move(110, 300);
                        up(NO);
                        CHECK(!S.phase && [nav topViewController] == D && P->state == 0 && C->state == 0);
                        SAME(see(), without);
                        end_app();
                    } else {
                        without = see();
                        objc_autoreleasePoolPop(pool);
                    }
                }
            }

    // The bars change while the page is being moved, because this page hides them after a while, or the one before does it late. If
    // the finger lets go early, everything is as before anyway, or there may be no way back anymore.
    for (int kind = 0; kind < 16; kind++) {
        app("The bars go away while dragging", "UINavigationController");
        C->tools = @"c", P->tools = @"p";
        if (kind & 4)
            [nav moveToolbar:YES animated:NO];
        if (kind & 8)
            [nav->bar setTranslucent:YES];
        [window layoutIfNeeded];
        CGPoint middle = {0, 200};   // At its end, the list would move when the page gets taller
        [C->view setContentOffset:middle];
        remember();
        Sight open = see();
        drag(100);
        by_itself = YES;
        if (kind % 4 == 3)
            [nav->bar setTintColor:[[UIColor new] autorelease]];
        else if (kind % 4 == 2)
            [nav->bar setAlpha:0];
        else if (kind % 4)
            [nav->bar setHidden:YES];
        else
            [nav setNavigationBarHidden:YES animated:YES];
        if (kind & 4)
            [nav setToolbarHidden:YES animated:YES];
        [nav->view setNeedsLayout];
        up(YES);
        rest();
        still();
        by_itself = NO;
        SAME(see(), open);
        drag(100);
        CHECK(S.phase == FINGER);
        up(YES);
        rest();
        end_app();
    }

    // The page isn't on the screen anymore: another tab was opened, or the sheet with it was closed
    for (int sheet = 0; sheet < 2; sheet++) {
        app("The page goes away while dragging", "UINavigationController");
        drag(100);
        CALLS("C- P+ ");
        [nav->view removeFromSuperview];
        [C beginAppearanceTransition:NO animated:NO];
        [C endAppearanceTransition];
        if (sheet)
            C->state = 0;
        [target tick:nil];
        CHECK(!S.phase && [nav->bar alpha] == 1 && ![P->view superview]);
        CALLS(sheet ? "C- P+ P- P-- " : "C- P+ P- P-- C-- ");
        calls[0] = 0;
        [window addSubview:nav->view];
        [C beginAppearanceTransition:YES animated:NO];
        [C endAppearanceTransition];
        C->level = 0;
        CALLS("C+ C++ ");
        up(NO);
        clean();
    }

    app("The window is gone, and nobody said so", "UINavigationController");
    drag(100);
    [nav->view removeFromSuperview];
    [target tick:nil];
    CHECK(!S.phase && ![P->view superview] && C->state == 0);
    CALLS("C- P+ P- P-- C-- ");
    [window addSubview:nav->view];
    [C beginAppearanceTransition:YES animated:NO];
    [C endAppearanceTransition];
    up(NO);
    clean();

    app("More lists than anybody needs, one in another and side by side", "UINavigationController");
    for (int i = 0; i < 30; i++) {
        UIScrollView *more = [[[UIScrollView alloc] initWithFrame:[C->view frame]] autorelease];
        [(i % 3 ? [[C->view subviews] lastObject] : C->view) addSubview:more];
    }
    countViews = alive;
    drag(100);
    up(YES);
    rest();
    clean();

    // A page that goes isn't arranged for the bars of the next one. An app may keep it, and in the end it would still look like that.
    for (int itself = 0; itself < 2; itself++) {
        app("The page that goes isn't arranged again", "UINavigationController");
        CGPoint middle = {0, 200};
        [P->view setContentOffset:middle];
        remember();
        C->will = hide_when_gone;
        drag(200);
        [window layoutIfNeeded];
        CHECK(![nav isNavigationBarHidden]);
        watched = C->view, marked = 0;
        if (itself) {
            D = [UIViewController new];
            D->name = "D";
            [nav push:D];
            settle();
            [nav->view layoutIfNeeded];
            placeP = [[D view] contentOffset].y;   // of the page in front
        }
        up(NO);
        rest();
        CHECK(!S.phase && [nav topViewController] == (itself ? D : P) && [nav isNavigationBarHidden] && !marked);
        watched = nil;
        end_app();
    }

    // A page for which it's the end when it hears that it goes. It only hears that when it's sure.
    static const char *const for_good[] = {"APSettingsController", "SoftwareUpdatePrefController", "PHSettingsNumberEditingController",
                                           "EKEditItemViewController"};
    for (int which = 0; which < 4; which++) {
        app(for_good[which], "UINavigationController");
        C->final = for_good[which];
        for (int i = 0; i < 2; i++) {
            drag(100);
            CHECK(S.phase == FINGER);
            up(YES);
            rest();
            CALLS("P+ P- P-- ");
            CHECK([nav topViewController] == C);
            calls[0] = 0;
        }
        clean();
    }
    app("A page in Settings goes", "UINavigationController");
    C->final = "APSettingsController";
    drag(200);
    answered[0] = 0;
    up(NO);
    rest();
    CALLS("P+ C- C-- P++ N! ");
    ANSWERS("C- 10 2 PP 2C\nC-- 10 2 PP 2C\nP++ 00 2+ PP 2C\n");
    CHECK([nav topViewController] == P && ![C->view window]);
    clean();
    for (int away = 0; away < 2; away++) {
        app(away ? "Another tab over a page in Settings" : "The app opens a page over one in Settings", "UINavigationController");
        C->final = "APSettingsController";
        drag(200);
        D = [UIViewController new];
        D->name = "D";
        if (away) {
            [nav->view removeFromSuperview];
            go_away();
            [target tick:nil];
            [window addSubview:nav->view];
            come_back();
        } else
            [nav push:D];
        up(NO);
        rest();
        CALLS(away ? "P+ P- P-- " : "P+ P- P-- C- D+ C-- D++ ");
        CHECK(!S.phase && [nav topViewController] == (away ? C : D) && !C->begun && !P->begun && !D->begun && !C->level && !P->level);
        end_app();
    }

    // The list of mailboxes in Mail forgets which account is open as soon as it comes. If it goes again, that's back before anybody asks.
    id one = [UIView new], two = [UIView new];
    for (int what = 0; what < 6; what++) {
        static const char *const names[] = {"Lets go of an account in Mail", "Back to the mailboxes", "Mail opens a page over an account",
                                            "Mail opens a page of another account", "Mail goes away with an account", "No account in Mail"};
        app(names[what], "UINavigationController");
        P->mailboxes = YES, P->will = no_account, C->will = finds_account;
        id before = what == 5 ? nil : one, after = what == 1 ? nil : what == 3 ? two : before;
        for (int i = 0; i < (what ? 1 : 2); i++) {
            open_account(before);
            source = 3, found_account = nil;
            drag(200);
            CHECK(S.phase == FINGER && !accounts && !source);
            if (what == 2 || what == 3) {
                D = [UIViewController new];
                D->name = "D", D->will = finds_account;
                if (what == 3)
                    open_account(two);
                [nav push:D];
            } else if (what == 4) {
                [nav->view removeFromSuperview];
                go_away();
                [target tick:nil];
                CHECK(accounts == one && source == 3);
                [window addSubview:nav->view];
                come_back();
            }
            up(what != 1);
            rest();
            CHECK(!S.phase && [nav topViewController] == (what == 1 ? P : what == 2 || what == 3 ? D : C));
            CHECK(accounts == after && found_account == after && source == (what == 1 ? 0 : 3));
        }
        open_account(nil);
        end_app();
    }
    CHECK([one retainCount] == 1 && [two retainCount] == 1);

    // In Safari, the page of a bookmark takes the text of one line, once
    for (int which = 0; which < 2; which++)
        for (int what = 0; what < 6; what++) {
            static const char *const names[] = {"Lets go of a bookmark's line in Safari", "Another tab over it", "A page over it",
                                                "It goes at once", "It isn't the page of a bookmark", "The app notes the other line"};
            app(names[what], "UINavigationController");
            P->bookmark = what != 4, P->_editingField = which, C->will = what == 3 ? hand_over_and_leave : hand_over;
            title_line = address_line = "old", typed = "first";
            drag(200);
            CHECK(P->_editingField == -1 && !strcmp(which ? address_line : title_line, "first") && (S.phase == FINGER || what == 3));
            if (what == 1) {
                [nav->view removeFromSuperview];
                go_away();
                [target tick:nil];
                CHECK(P->_editingField == which);
                [window addSubview:nav->view];
                come_back();
                P->_editingField = which;   // that was this test's other tab, which isn't a swipe
            } else if (what == 2) {
                D = [UIViewController new];
                D->name = "D";
                [nav push:D];
                CHECK(P->_editingField == which);
                P->_editingField = which;
                [nav popViewControllerAnimated:NO];
                [nav->view layoutIfNeeded];
            } else if (what == 5) {
                P->_editingField = !which;
            }
            up(YES);
            rest();
            CHECK(!S.phase && [nav topViewController] == (what == 3 ? P : C));
            CHECK(P->_editingField == (what == 5 ? !which : what >= 3 ? -1 : which));
            typed = "second";
            if (what < 3) {
                drag(200);
                up(NO);
                rest();
                CHECK([nav topViewController] == P && P->_editingField == -1);
                CHECK(!strcmp(which ? address_line : title_line, "second") && !strcmp(which ? title_line : address_line, "old"));
            }
            end_app();
        }

    // The label of a recording in Voice Memos and the two pages for a slideshow in Photos are taken over once, too
    for (int which = 0; which < 3; which++)
        for (int what = 0; what < 5; what++) {
            static const char *const names[] = {"Lets go of a page that's noted", "Another tab over it", "A page over it", "It isn't noted",
                                                "Another page is noted"};
            app(names[what], "UINavigationController");
            P->recording = !which, P->slideshow = which > 0, P->will = take_over;
            id other = what == 4 && which ? [UIView new] : nil;
            int count = [C retainCount], mine = which && what < 3;
            if (!which)
                P->_outToLabels = what != 3;
            else if (what != 3)
                *(which == 1 ? &P->_transitionsController : &P->_airPlayRoutesController) = [other ? other : (id)C retain];
            taken = "old", typed = "first";
            void *inner = objc_autoreleasePoolPush();
            drag(200);
            CHECK(S.phase == FINGER && !strcmp(taken, what == 3 ? "old" : "first") && !noted());
            if (what == 1) {
                [nav->view removeFromSuperview];
                go_away();
                [target tick:nil];
                CHECK(noted());
                [window addSubview:nav->view];
                come_back();
            } else if (what == 2) {
                D = [UIViewController new];
                D->name = "D";
                [nav push:D];
                CHECK(noted());
                [nav popViewControllerAnimated:NO];
                [nav->view layoutIfNeeded];
            }
            up(YES);
            rest();
            CHECK(!S.phase && [nav topViewController] == C && noted() == (what < 3 || (what == 4 && !which)));
            CHECK(P->_transitionsController == (which == 1 && mine ? C : nil) && P->_airPlayRoutesController == (which == 2 && mine ? C : nil));
            objc_autoreleasePoolPop(inner);
            CHECK([C retainCount] == count + mine && (!other || [other retainCount] == 1));
            typed = "second";
            inner = objc_autoreleasePoolPush();
            drag(200);
            up(NO);
            rest();
            objc_autoreleasePoolPop(inner);
            CHECK([nav topViewController] == P && !noted() && !strcmp(taken, what == 3 ? "old" : other ? "first" : "second"));
            CHECK([C retainCount] == count - 1);
            end_app();
        }

    // When it hears that it goes, or that it comes again, the app may change the list itself, and then it knows best
    for (int kind = 0; kind < 4; kind++) {
        app("The app changes the list while the finger is there", "UINavigationController");
        UIView *around = [[[UIView alloc] initWithFrame:[C->view frame]] autorelease];
        shorter = [[[UIScrollView alloc] initWithFrame:[C->view frame]] autorelease];
        [C->view addSubview:around];
        [around addSubview:shorter];
        lower = kind % 2, C->will = kind < 2 ? shortens : shortens_again;
        drag(100);
        CHECK([shorter contentOffset].y == (kind < 2 ? 10 : 397));
        up(YES);
        rest();
        CHECK([shorter contentOffset].y == 10);
        clean();
    }

    // An app can let time pass while its pages hear about the swipe. The finger is gone when it goes on.
    for (int which = 0; which < 4; which++) {
        app("The finger lifts while the pages hear about it", "UINavigationController");
        lifts = which & 1 ? ENDED : CANCELLED;
        (which & 2 ? P : C)->will = lift;
        drag(40);
        CHECK(!S.phase && !timers && [nav topViewController] == C && !lifts);
        CALLS("C- P+ P- P-- C+ C++ ");
        C->will = P->will = 0;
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
    for (int kind = 0; kind < 3; kind++) {
        P->hidesTabs = kind == 0, tabs->away = kind != 1, tabs->selected = kind == 2 ? other : nav;
        drag(100);
        CHECK(S.phase && !S.tabs && [S.under frame].size.height == 603);
        up(YES);
        rest();
    }
    P->hidesTabs = tabs->away = YES, tabs->selected = nav, calls_later = 0;
    drag(100);
    CHECK(S.phase && !S.tabs);
    up(NO);
    rest();
    // It stays outside until it's gone
    CHECK(keys->moved == 375 && !keys->ways && calls_later == @selector(keyboard:) && calls_in > .3 && calls_in < .6);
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

        TOOLBARS("Two toolbars that shine through", 2, nav->tools->_toolbarFlags = 64; [nav moveToolbar:YES animated:NO])
        PLACE(S.toolsNow, 0, 647 - 44 - 6, 375, 50);
        PLACE(S.toolsThen, 0, 647 - 44 - 6, 375, 50);
        CHECK([S.toolsNow alpha] == 1 - S.x / 375 && [S.toolsThen alpha] == S.x / 375);
        CHECK(!((StandInLayer *)[S.toolsNow layer])->part.size.height && [S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("This page doesn't want the toolbar, which shines through", 1, nav->tools->_toolbarFlags = 64; nav->tools->items = @"c"; nav->_navigationControllerFlags = 0x100000; C->hidesTabs = YES)
        CHECK(S.toolsThen && [S.under frame].size.height == 603);
        TOOLBARS_END

        TOOLBARS("The same toolbar on both pages", 0, C->tools = P->tools; [nav moveToolbar:YES animated:NO]; heights(559, 559))
        CHECK([nav->tools alpha] == .999f && ![nav isToolbarHidden]);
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
    CHECK(S.phase == FINGER && S.toolsThen && [S.under frame].size.height == 559);
    PLACE(S.toolsThen, BEHIND, 647 - 44 - 6, 375, 50);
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
    // The same in a category, so it's in every navigation controller of the app
    Method answer = class_getInstanceMethod(objc_getClass("UINavigationController"), @selector(navigationBar:shouldPopItem:));
    IMP uikits = method_setImplementation(answer, (IMP)asks_first);
    ordinary_should_pop = ordinary_answer();
    app("Asks first, in a category", "UINavigationController");
    drag(300);
    CHECK(!S.phase && !calls[0] && !ordinary_should_pop);
    clean();
    method_setImplementation(answer, uikits);
    ordinary_should_pop = ordinary_answer();
    CHECK(ordinary_should_pop == uikits);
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
