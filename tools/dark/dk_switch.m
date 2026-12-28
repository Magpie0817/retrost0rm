// dk_switch.m : the part that runs in the Home Screen. An app keeps the look it was started with, so when the switch in Settings is used,
// the apps that wait in the background are ended and Settings is opened again. What plays music and a running call are left alone.
#include "dk.h"
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <notify.h>
#include <string.h>

@interface NSObject (DKHome)
+ (id)sharedInstance; + (id)sharedApplication; + (id)sharedTelephonyManagerCreatingIfNecessary:(BOOL)y;
- (NSArray *)allApplications; - (BOOL)isRunning; - (NSString *)path; - (NSString *)bundleIdentifier; - (NSString *)displayIdentifier;
- (id)nowPlayingApplication; - (BOOL)isPlaying; - (BOOL)activeCallExists; - (BOOL)launchApplicationWithIdentifier:(NSString *)i suspended:(BOOL)s; - (id)_accessibilityFrontMostApplication;
@end

static BOOL g_was;

static void look_again(void) {
    BOOL now = dk_wanted_now(); if (now == g_was) return; g_was = now;
    void (*end)(NSString *, int, BOOL, NSString *) = dlsym(RTLD_DEFAULT, "BKSTerminateApplicationForReasonAndReportWithDescription"); if (!end) return;
    id board = [objc_getClass("SpringBoard") sharedApplication], media = [objc_getClass("SBMediaController") sharedInstance], front = [board _accessibilityFrontMostApplication];
    id playing = [media isPlaying] ? [media nowPlayingApplication] : 0; BOOL call = [[objc_getClass("SBTelephonyManager") sharedTelephonyManagerCreatingIfNecessary:NO] activeCallExists], again = NO;
    NSArray *all = [[objc_getClass("SBApplicationController") sharedInstance] allApplications];
    for (NSUInteger i = 0; i < [all count]; i++) {
        id app = [all objectAtIndex:i]; NSString *name = [app bundleIdentifier]; const char *s = [name UTF8String], *path = [[app path] UTF8String];
        if (!s || !path || !strstr(path, "/Applications/") || ![app isRunning] || app == playing || (call && !strcmp(s, "com.apple.mobilephone"))) continue;
        if (!strcmp(s, "com.apple.Preferences")) again = app == front;
        end([app displayIdentifier], 1, NO, 0);
    }
    if (again) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 700 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ [board launchApplicationWithIdentifier:@"com.apple.Preferences" suspended:NO]; });
}

void dk_watch_switch(void) {
    static int token; g_was = dk_wanted_now();
    notify_register_dispatch("com.skeuse.darkmode", &token, dispatch_get_main_queue(), ^(int t) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 500 * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{ look_again(); });      // when the switch has come to rest
    });
}
