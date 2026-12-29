// dk_launch.m : runs in the Home Screen. While an app starts, it shows the app's launch picture (Default.png), a light one. For an app that will be dark
// the picture gets dark, too: launch_look.h does that. If anything isn't as expected, the picture stays as it is. The status bar above it gets black.
#include "dk.h"
#include <dispatch/dispatch.h>
#include <pthread.h>
#include "launch_look.h"
extern size_t CGImageGetWidth(CGImageRef), CGImageGetHeight(CGImageRef);

@interface NSObject (DKLaunch) - (NSString *)bundleIdentifier; - (BOOL)displayFlag:(unsigned)n; @end

static UIImage *(*old_launch)(id, SEL, int, float, int *);
static pthread_mutex_t g_one = PTHREAD_MUTEX_INITIALIZER; static int g_kind;
static void dark(uint32_t *p, int w, int h) { launch_look(p, w, h, g_kind); }
UIImage *dk_launch_image(UIImage *i, const char *id) {       // also for the test bench
    CGImageRef c = i ? [i CGImage] : 0; if (!c || CGImageGetWidth(c) * CGImageGetHeight(c) > 4000000) return i;
    pthread_mutex_lock(&g_one); g_kind = launch_kind(id); i = dk_redrawn(i, dark); pthread_mutex_unlock(&g_one); return i;
}
static UIImage *new_launch(id self, SEL _cmd, int way, float scale, int *turned) {
    UIImage *i = old_launch(self, _cmd, way, scale, turned); const char *s = i ? [[self bundleIdentifier] UTF8String] : 0;
    return s && dk_wanted_for(s) ? dk_launch_image(i, s) : i;
}
static UIColor *(*old_colour)(id, SEL);
static UIColor *new_colour(id self, SEL _cmd) {          // the status bar's: until the app runs and tells its own (flag 4), the Home Screen takes the one of a light app, also for the first moments in the app itself. None = black
    const char *s = [self displayFlag:4] ? 0 : [[self bundleIdentifier] UTF8String]; return s && dk_wanted_for(s) ? 0 : old_colour(self, _cmd);
}
static void take(const char *name, const char *types, void *with, void *old) {
    Method m = class_getInstanceMethod(objc_getClass("SBApplication"), sel_registerName(name)); const char *t = m ? method_getTypeEncoding(m) : 0;
    if (!t || strcmp(t, types)) { NSLog(@"SkeuseDark: skipped %s", name); return; }
    *(IMP *)old = method_getImplementation(m); method_setImplementation(m, (IMP)with);
}
void dk_watch_launch(void) {
    take("_defaultPNGForLaunchingOrientation:scale:orientation:", "@20@0:4i8f12^i16", new_launch, &old_launch);
    if (class_getInstanceMethod(objc_getClass("SBApplication"), sel_registerName("displayFlag:"))) take("statusBarTintColor", "@8@0:4", new_colour, &old_colour);
}
