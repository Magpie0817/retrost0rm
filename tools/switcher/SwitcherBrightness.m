// Puts a brightness slider in the app switcher, in the place of the volume slider.
//
// SpringBoard has one on the iPad. On the iPhone the code behind it is there too, only the slider is missing.
// It's built without an iOS SDK, so this declares what it uses.
typedef struct { float width, height; } CGSize;
typedef struct { float x, y, width, height; } CGRect;
typedef struct CGContext *CGContextRef;
typedef struct objc_method *Method;
typedef void (*IMP)(void);

extern Class objc_getClass(const char *);
extern Method class_getInstanceMethod(Class, SEL);
extern signed char class_addMethod(Class, SEL, IMP, const char *);
extern IMP method_setImplementation(Method, IMP);
extern void *object_getInstanceVariable(id, const char *, void *);
extern void *object_setInstanceVariable(id, const char *, void *);

extern void UIGraphicsBeginImageContextWithOptions(CGSize, signed char, float);
extern CGContextRef UIGraphicsGetCurrentContext(void);
extern id UIGraphicsGetImageFromCurrentImageContext(void);
extern void UIGraphicsEndImageContext(void);
extern void CGContextSaveGState(CGContextRef);
extern void CGContextRestoreGState(CGContextRef);
extern void CGContextTranslateCTM(CGContextRef, float, float);
extern void CGContextRotateCTM(CGContextRef, float);
extern void CGContextFillRect(CGContextRef, CGRect);
extern void CGContextFillEllipseInRect(CGContextRef, CGRect);

@interface NSObject
+ (id)alloc;
+ (id)sharedInstance;
- (id)initWithFrame:(CGRect)frame;
- (id)retain;
- (void)release;
- (signed char)isKindOfClass:(Class)class;
- (void)addSubview:(id)view;
- (void)removeFromSuperview;
- (void)setImage:(id)image;
- (void)addTarget:(id)target action:(SEL)action forControlEvents:(unsigned)events;
- (void)setSuppressHUD:(signed char)suppress;
- (void)backlightLevelChanged;
@end
@interface UIColor : NSObject
+ (UIColor *)blackColor;
+ (UIColor *)whiteColor;
- (void)set;
@end

static id get(id object, const char *name) {
    id value = 0;
    object_getInstanceVariable(object, name, &value);
    return value;
}

// As large as the speaker it replaces, and like that one it's white with its shape in black below.
static id sun(void) {
    UIGraphicsBeginImageContextWithOptions((CGSize){17, 19}, 0, 0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    for (int white = 0; white < 2; white++) {
        CGContextSaveGState(context);
        CGContextTranslateCTM(context, 8.5f, white ? 8.5f : 10.5f);
        [white ? [UIColor whiteColor] : [UIColor blackColor] set];
        CGContextFillEllipseInRect(context, (CGRect){-3.5f, -3.5f, 7, 7});
        for (int ray = 0; ray < 8; ray++) {
            CGContextFillRect(context, (CGRect){-1, 5.5f, 2, 3});
            CGContextRotateCTM(context, 3.14159265f / 4);
        }
        CGContextRestoreGState(context);
    }
    id image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();
    return image;
}

static id (*originalViews)(id, SEL);
static id views(id bar, SEL cmd) {
    id pages = originalViews(bar, cmd);
    id page = get(bar, "_airPlayView"), volume = get(page, "_volumeSlider");
    if (![volume isKindOfClass:objc_getClass("SBAppSwitcherVolumeSlider")])
        return pages;  // It's replaced already.
    id slider = [[objc_getClass("SBAppSwitcherSlider") alloc] initWithFrame:(CGRect){0, 0, 0, 0}];
    [slider addTarget:bar action:@selector(_brightnessSliderChanged:) forControlEvents:1 << 12];
    [slider addTarget:bar action:@selector(_brightnessSliderTouchEnded:) forControlEvents:1 << 6 | 1 << 7 | 1 << 8];
    [page addSubview:slider];
    [volume removeFromSuperview];
    [get(page, "_speakerIcon") setImage:sun()];
    object_setInstanceVariable(page, "_volumeSlider", slider);
    // The bar and its view each own their slider.
    object_setInstanceVariable(bar, "_volumeSlider", slider);
    [volume release];
    object_setInstanceVariable(get(bar, "_barView"), "_brightnessSlider", [slider retain]);
    [bar backlightLevelChanged];  // Moves the slider to the current brightness.
    return pages;
}

// Both sliders use the same picture of a knob, this one shows it a point too high on the track.
static CGRect (*originalKnob)(id, SEL, CGRect, CGRect, float);
static CGRect knob(id slider, SEL cmd, CGRect bounds, CGRect track, float value) {
    CGRect frame = originalKnob(slider, cmd, bounds, track, value);
    frame.y += 1;
    return frame;
}

// The bar also sends its volume slider these two. When the page shows up, it turns off the volume display and then
// sends the first one. The volume buttons need that display now.
static void setIsOffScreen(id slider, SEL cmd, signed char off) {
    if (!off)
        [[objc_getClass("SBMediaController") sharedInstance] setSuppressHUD:0];
}
static void setSliderEnabled(id slider, SEL cmd, signed char enabled, double duration) {}

static IMP replace(Class class, SEL name, IMP code) {
    return method_setImplementation(class_getInstanceMethod(class, name), code);
}

__attribute__((constructor)) static void start(void) {
    Class slider = objc_getClass("SBAppSwitcherSlider");
    class_addMethod(slider, @selector(_setIsOffScreen:), (IMP)setIsOffScreen, "v@:c");
    class_addMethod(slider, @selector(setSliderEnabled:withDuration:), (IMP)setSliderEnabled, "v@:cd");
    originalKnob = (void *)replace(slider, @selector(thumbRectForBounds:trackRect:value:), (IMP)knob);
    originalViews = (void *)replace(objc_getClass("SBNowPlayingBar"), @selector(views), (IMP)views);
}
