// dk.h : what the dark mode modules (dk_*.m) share. The rules are explained in dk_core.m.
//
// A module is a list of HOOK, SWAP and SURFACE lines, plus at most one START block. They register themselves through linker
// sections; the core installs them once it knows that dark mode is on. While it is off, nothing of this runs.
#include <CoreFoundation/CoreFoundation.h>      // also CGRect & co.
#include <objc/runtime.h>
#include <objc/NSObject.h>

typedef struct { float top, left, bottom, right; } UIEdgeInsets;
typedef struct CGColor *CGColorRef; typedef struct CGContext *CGContextRef; typedef struct CGImage *CGImageRef;
static inline CGRect dk_rect(float x, float y, float w, float h) { return (CGRect){{x, y}, {w, h}}; }

@class CALayer, UIView, UIImage;
@interface NSObject (DKPlain) + (id)alloc; - (id)autorelease; - (id)retain; - (oneway void)release; @end
@interface NSString : NSObject - (BOOL)isEqualToString:(id)s; - (const char *)UTF8String; @end
@interface NSArray : NSObject - (NSUInteger)count; - (id)objectAtIndex:(NSUInteger)i; - (NSUInteger)indexOfObjectIdenticalTo:(id)o; @end
@interface UIColor : NSObject
+ (UIColor *)colorWithCGColor:(CGColorRef)c; + (UIColor *)colorWithPatternImage:(UIImage *)i; + (UIColor *)clearColor; + (UIColor *)blackColor; - (CGColorRef)CGColor; - (void)set; - (void)setFill; - (void)setStroke;
@end
@interface UIImage : NSObject
+ (UIImage *)kitImageNamed:(id)n; - (id)initWithCGImage:(CGImageRef)i scale:(float)s orientation:(NSInteger)o; - (CGImageRef)CGImage; - (float)scale; - (CGSize)size; - (NSInteger)imageOrientation;
- (NSArray *)images; - (BOOL)_isResizable; - (UIEdgeInsets)capInsets; - (NSInteger)resizingMode; - (UIImage *)resizableImageWithCapInsets:(UIEdgeInsets)i resizingMode:(NSInteger)m; - (void)drawInRect:(CGRect)r;
@end
@interface CALayer : NSObject
- (id)delegate; - (CALayer *)superlayer; - (NSArray *)sublayers; - (CGRect)frame; - (BOOL)isHidden; - (float)contentsScale; - (id)contents; - (CGColorRef)backgroundColor; - (void)setBackgroundColor:(CGColorRef)c; - (BOOL)isOpaque;
@end
@interface UIView : NSObject
+ (Class)layerClass;
- (CALayer *)layer; - (UIView *)superview; - (NSArray *)subviews; - (id)window; - (CGRect)frame; - (CGRect)bounds; - (float)alpha; - (BOOL)isHidden; - (void)setNeedsDisplay; - (void)setNeedsLayout;
- (UIColor *)backgroundColor; - (void)setBackgroundColor:(UIColor *)c; - (CGColorRef)_backgroundCGColor; - (void)_setBackgroundCGColor:(CGColorRef)c withSystemColorName:(id)n; - (id)_backgroundColorSystemColorName;
@end
@interface UIImageView : UIView - (UIImage *)image; - (void)setImage:(UIImage *)i; - (void)_updateState; - (BOOL)isAnimating; - (void)startAnimating; - (void)stopAnimating; @end
extern void NSLog(id, ...); extern const float *CGColorGetComponents(CGColorRef);

// ---- hooks
// HOOK(return type, name, "Class", "selector:", "types", arguments...) { ... }     "+selector:" = class method. Inside: self, _cmd and old_NAME(self, _cmd, ...).
// types = the method's type encoding without the numbers and without what is inside of structs: v@:@  {CGSize}@:{CGSize}f  ^{CGColor}@:  (listed in uikit_classes.txt).
// A method that is missing or has other types is left alone and logged once. If the class isn't loaded yet, the hook waits for it.
// "?" before the types: another framework adds this method to the class, the hook waits for it, too.
// "!" before the types: only in the Home Screen. "&": there, too. Nothing else of the library runs in it.
struct dk_hook { const char *cls, *sel, *types; void *with, *old; int state; };
#define HOOK(ret, name, cls_, sel_, types_, ...) \
    static ret (*old_##name)(id, SEL, ##__VA_ARGS__); static ret new_##name(id self, SEL _cmd, ##__VA_ARGS__); \
    static struct dk_hook hook_##name __attribute__((used, section("__DATA,__dkhook"))) = {cls_, sel_, types_, (void *)new_##name, &old_##name, 0}; \
    static ret new_##name(id self, SEL _cmd, ##__VA_ARGS__)

// SWAP(return type, function, where, arguments...) { ... }     replaces a C function for its callers in the images named by `where`. Inside: old_FUNCTION(...).
enum { DK_APPS = 1, DK_TEXT = 2, DK_KIT = 4 };           // the app itself (and frameworks listed with OWN_DRAWING) | CoreText, UIFoundation, WebCore | UIKit
struct dk_swap { const char *name; int where; void *with, *old; };
#define SWAP(ret, name, where_, ...) \
    static ret (*old_##name)(__VA_ARGS__); static ret new_##name(__VA_ARGS__); \
    static struct dk_swap swap_##name __attribute__((used, section("__DATA,__dkswap"))) = {"_" #name, where_, (void *)new_##name, &old_##name}; \
    static ret new_##name(__VA_ARGS__)

// START { ... }     runs once, before the hooks go in.
#define START static void dk_start_here(void); static void (*const dk_start_at)(void) __attribute__((used, section("__DATA,__dkstart"))) = dk_start_here; static void dk_start_here(void)

// ---- surfaces: what a view paints over its whole area. Text may only get lighter on DK_DARK.
enum {
    DK_AUTO,      // look at its background colour or image
    DK_NONE,      // nothing: what is behind it counts (also for things that only come and go, like a selection)
    DK_KEEP,      // something the library left as it was
    DK_DARK,      // something light that the library made dark
    DK_LEAVE      // hands off: this view and everything in it stays as it was
};
// SURFACE("Class", DK_...)     for all views of a class and its subclasses. The last line for a class wins, so a module can overrule the core.
// SURFACE_BY("Class", function)     the function answers for each view, whenever it matters; it may also tell the flat colour before and after (then
// views on it that had the same colour keep blending in). When its answer changes, call dk_refresh(view). It must not call dk_on_dark or dk_left_alone.
typedef int (*dk_ask)(UIView *v, CGColorRef *was, CGColorRef *now);
struct dk_class { const char *name; int surface; dk_ask ask; };
#define SURFACE(name_, surface_) static struct dk_class DK_CAT(dk_class_, __COUNTER__) __attribute__((used, section("__DATA,__dkclass"))) = {name_, surface_, 0};
#define SURFACE_BY(name_, ask_) static struct dk_class DK_CAT(dk_class_, __COUNTER__) __attribute__((used, section("__DATA,__dkclass"))) = {name_, DK_AUTO, ask_};
#define DK_CAT(a, b) DK_CAT2(a, b)
#define DK_CAT2(a, b) a##b
// OWN_DRAWING("ChatKit")     the drawRect: code of this framework is treated like an app's: light fills get dark, strings on them light.
struct dk_image_name { const char *name; };
#define OWN_DRAWING(name_) static struct dk_image_name DK_CAT(dk_own_, __COUNTER__) __attribute__((used, section("__DATA,__dkown"))) = {name_};

void dk_mark(UIView *v, int surface, CGColorRef was, CGColorRef now);   // the same for one view, stays until the next call; was / now may be 0
int dk_surface(UIView *v);                                              // what v itself paints
int dk_on_dark(UIView *v);                                              // not 0 if what is really behind the content of v was made dark by us, 2 on a raised control, which is lighter (on threads other than the main one: the answer v was last drawn with)
CGColorRef dk_was(UIView *v);                                           // its background colour as the app has set it; 0 = none
BOOL dk_left_alone(UIView *v);                                          // YES if v is a DK_LEAVE view or in one
UIColor *dk_edge(UIView *v, UIColor *c);                                // for classes that draw an engraved edge as a second string: c = its colour. Returns what to use while v is drawn on a dark surface: a light edge
                                                                        // gets dark (then turn its offset around: it belongs on the other side), a dark one stays; strings in this colour don't get lighter
void dk_set_paper(UIView *web, int surface); int dk_paper(UIView *web);   // for web views: DK_DARK = its page has no backgrounds of its own, so the white gets dark while it is painted; DK_NONE = one sees through it, on something dark (dk_web.m); anything else = the page stays as it is
int dk_paper_surface(UIView *web, CGColorRef *was, CGColorRef *now);    // for SURFACE_BY lines of such web views
void dk_sheet(BOOL on);                                                  // while on: light areas get dark that the app fills in pictures it makes
void dk_white_edges(BOOL on);                                            // while on: white strings of the view being drawn are the light edges of engraved ones, drawn first and a point lower
void dk_refresh(UIView *v);                                             // what v paints has changed: redraws the texts in and on it where the answer changed (dk_mark does this by itself)

// ---- colours. All maps give the same result when applied twice; the colours returned live as long as an autoreleased object.
CGColorRef dk_back(CGColorRef c);                                       // flat backgrounds: light and pale (white, greys, cream) becomes dark in the same tint, everything else stays
CGColorRef dk_ink(CGColorRef c);                                        // text and drawings on a dark surface: as light as needed (contrast 4.5:1), hue stays
CGColorRef dk_ink_on(CGColorRef c, int dark);                           // the same for an answer of dk_on_dark
CGColorRef dk_shape(CGColorRef c);                                      // the same for icons and lines somebody draws: only greys, colours stay
CGColorRef dk_line(CGColorRef c);                                       // separators and borders: white -> faint light edge, greys -> dark line
CGColorRef dk_rgb(int r, int g, int b, float a);
BOOL dk_parts(CGColorRef c, float *rgba);                               // red, green, blue, alpha (0...1) of a grey or RGB colour; NO = something else, such as a pattern
static inline UIColor *dk_ui(CGColorRef c) { return [objc_getClass("UIColor") colorWithCGColor:c]; }
static inline UIColor *dk_map(CGColorRef (*map)(CGColorRef), UIColor *c) { CGColorRef o = [c CGColor], n = o ? map(o) : 0; return n == o ? c : dk_ui(n); }

// ---- for the core only
#define DK_APP_KEY "darkMode "                                             // and the bundle id: the switch of one app, on if missing
CFDictionaryRef dk_settings(void);                                      // the file with the switches as it is right now, to be released; 0 = none
BOOL dk_wants(CFDictionaryRef settings, const char *id);                // is this app to be dark? "" = the main switch only
BOOL dk_wanted_for(const char *id);                                     // the same with the settings of right now
BOOL dk_can(const char *id);                                            // NO for apps that always keep their look
BOOL dk_is_page(UIView *v); void dk_page_ground(UIView *v, BOOL dark);  // the page of a UIWebView; it lies on something dark, or not any more (dk_web.m)
void dk_watch_switch(void), dk_watch_launch(void), dk_settings_page(void);      // dk_switch.m, dk_launch.m, dk_settings.m
void dk_home(BOOL on), dk_home_page(BOOL dark);                          // the hooks of the Home Screen in or out; its search page in the look of the switch (dk_home.m)
int dk_draws_itself(UIView *v);                                         // 0 = no (or only a text or picture), 1 = in a drawRect: of a framework, 2 = of the app
void dk_settle(UIView *v), dk_drawn(UIView *v, BOOL dark), dk_painted(UIView *v, int surface, CGColorRef was, CGColorRef now);      // v is about to be drawn; its text was drawn, as on a dark surface or not; what its drawRect: painted over its area

// ---- pictures (interface artwork only, never content)
UIImage *dk_image(UIImage *i, float white, float gamma);                // the same picture with the lights down: luminance Y becomes white * Y^gamma, so light stays above and gloss stays gloss. Alpha, scale and caps stay, greys get the cool tint of dk_back. Remembered with the image.
// ART("UISegmentButton.png", .3f, 2)     UIKit gets this picture of its own artwork always with the lights down: dk_image(picture, .3f, 2). The first line for a name counts.
// ART_AS("UISearchBarDefaultBackground.png", "UISearchBarBlackBackground.png")     UIKit gets the second picture, Apple's own dark one, instead of the first.
// ART_ON_DARK("UIButtonBarInfoDark.png", "UIButtonBarInfo.png")     image views on a dark surface show the second picture instead of the first (also stretched versions of it).
// ART_BY("UIStepperPlus.png", function)     UIKit gets what the function makes of it: a new picture, remembered by the function.
// ART_OF("ChatKit", "PhotoButton", .3f, 2), ART_OF_AS(...), ART_OF_BY(...), ART_OF_ON_DARK(...), ART_OF_ON_DARK_BY(...)     the same for a picture that one of Apple's apps or frameworks (name of its folder, without .app or .framework) loads by its name, here without .png.
struct dk_art { const char *name; float white, gamma; NSString *as; int pair; UIImage *(*by)(UIImage *); const char *of; };
#define DK_ART(...) static struct dk_art DK_CAT(dk_art_, __COUNTER__) __attribute__((used, section("__DATA,__dkart"))) = {__VA_ARGS__};
#define ART(name_, white_, gamma_) DK_ART(name_, white_, gamma_, 0, 0)
#define ART_AS(name_, as_) DK_ART(name_, 0, 0, @as_, 0)
#define ART_ON_DARK(name_, as_) DK_ART(name_, 0, 0, @as_, 1)
#define ART_BY(name_, by_) DK_ART(name_, 0, 0, 0, 0, by_)
#define ART_OF(of_, name_, white_, gamma_) DK_ART(name_, white_, gamma_, 0, 0, 0, of_)
#define ART_OF_BY(of_, name_, by_) DK_ART(name_, 0, 0, 0, 0, by_, of_)
#define ART_OF_AS(of_, name_, as_) DK_ART(name_, 0, 0, @as_, 0, 0, of_)
#define ART_OF_ON_DARK(of_, name_, as_) DK_ART(name_, 0, 0, @as_, 1, 0, of_)
#define ART_OF_ON_DARK_BY(of_, name_, by_) DK_ART(name_, 0, 0, 0, 1, by_, of_)
UIImage *dk_redrawn(UIImage *i, void (*with)(uint32_t *px, int w, int h));     // a copy with changed pixels (premultiplied, alpha in the top byte), counts as made dark, remembered with the image
// TONES(function, {0, 0,0,0}, {221, 62,64,70}, {255, 98,101,108})     makes a function for ART_BY and ART_OF_BY: luminance 0 becomes the first colour, 221 the second and so on, what is between is mixed. Alpha stays.
struct dk_tone { unsigned char y, r, g, b; };
void dk_tones(uint32_t *px, int n, const struct dk_tone *t, int count);
#define TONES(name_, ...) static void name_##_px(uint32_t *p, int w, int h) { static const struct dk_tone t[] = {__VA_ARGS__}; dk_tones(p, w * h, t, sizeof t / sizeof *t); } static UIImage *name_(UIImage *i) { return dk_redrawn(i, name_##_px); }
BOOL dk_is_dark(UIImage *i);                                            // YES if this picture was made dark by one of these ways
UIImage *dk_glyph(UIImage *i);                                          // a small shape with sharp edges in one dark colour (arrow, check mark, icon; no shadow, line or fill): the same in the colour dk_ink gives it; any other picture: i itself. Image views on a dark surface do this by themselves, for the frames of animations, too.
struct dk_look { float light, colour, alpha; BOOL clear; };             // averages, 0...1; clear: one sees through it (a stretchable picture: in the part that stretches); remembered with the image
struct dk_look dk_look(UIImage *i);
