// dk_switch.m : the part that runs in the Home Screen. An app keeps the look it was started with, so when a switch in Settings is used,
// the apps it is for are ended if they wait in the background, and Settings is opened again. What plays music and a running call are left alone.
// The Home Screen's own search page (dk_home.m) changes its look at once.
#include "dk.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <notify.h>
#include <string.h>

@interface NSObject (DKHome)
+ (id)sharedInstance; + (id)sharedApplication; + (id)sharedTelephonyManagerCreatingIfNecessary:(BOOL)y;
- (NSArray *)allApplications; - (BOOL)isRunning; - (NSString *)path; - (NSString *)bundleIdentifier; - (NSString *)displayIdentifier;
- (id)nowPlayingApplication; - (BOOL)isPlaying; - (BOOL)activeCallExists; - (BOOL)launchApplicationWithIdentifier:(NSString *)i suspended:(BOOL)s; - (id)_accessibilityFrontMostApplication; - (void)flushSnapshots; - (BOOL)respondsToSelector:(SEL)s;
@end

static CFDictionaryRef g_was;                             // the settings the running apps were started with
#define HOME "com.apple.springboard"

static void look_again(void) {
    CFDictionaryRef was = g_was, now = dk_settings(); g_was = now;
    BOOL home = dk_wants(now, HOME); if (home != dk_wants(was, HOME)) { dk_home(home); dk_home_page(home); }
    void (*end)(NSString *, int, BOOL, NSString *) = dlsym(RTLD_DEFAULT, "BKSTerminateApplicationForReasonAndReportWithDescription");
    id board = [objc_getClass("SpringBoard") sharedApplication], media = [objc_getClass("SBMediaController") sharedInstance], front = [board _accessibilityFrontMostApplication];
    id playing = [media isPlaying] ? [media nowPlayingApplication] : 0; BOOL call = [[objc_getClass("SBTelephonyManager") sharedTelephonyManagerCreatingIfNecessary:NO] activeCallExists], again = NO;
    NSArray *all = [[objc_getClass("SBApplicationController") sharedInstance] allApplications];
    for (NSUInteger i = 0; end && i < [all count]; i++) {
        id app = [all objectAtIndex:i]; NSString *name = [app bundleIdentifier]; const char *s = [name UTF8String], *path = [[app path] UTF8String];
        if (!s || !path || !strstr(path, "/Applications/") || dk_wants(was, s) == dk_wants(now, s)) continue;
        if ([app isRunning] && app != playing && !(call && !strcmp(s, "com.apple.mobilephone"))) { if (!strcmp(s, "com.apple.Preferences")) again = app == front; end([app displayIdentifier], 1, NO, 0); }
        // The picture of its last page, shown while it starts, has the other look: without it the Home Screen takes the app's own launch picture (dk_launch.m).
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 400 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (app != playing && [app respondsToSelector:@selector(flushSnapshots)]) [app flushSnapshots]; });
    }
    if (was) CFRelease(was);
    if (again) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [board launchApplicationWithIdentifier:@"com.apple.Preferences" suspended:NO]; });
}

void dk_watch_switch(void) {
    static int token, last; g_was = dk_settings(); dk_watch_launch(); if (dk_wants(g_was, HOME)) dk_home(YES);
    notify_register_dispatch("com.skeuse.darkmode", &token, dispatch_get_main_queue(), ^(int t) {
        int mine = ++last; dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ if (mine == last) look_again(); });      // when the switch has come to rest
    });
}
