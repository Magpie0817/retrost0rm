// dk_settings.m : runs in Settings, whether it is dark or not: the page "Dark Mode" with the main switch and one for each app. The row that opens it is
// in Settings.plist (tools/hardware.py), dk_switch.m does the rest.
#include "dk.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

@interface PSSpecifier : NSObject
+ (id)emptyGroupSpecifier; + (id)groupSpecifierWithName:(id)n; + (id)preferenceSpecifierNamed:(id)n target:(id)t set:(SEL)s get:(SEL)g detail:(Class)d cell:(int)c edit:(Class)e; - (void)setProperty:(id)v forKey:(id)k;
@end
@interface NSObject (DKPage) + (id)array; + (id)stringWithUTF8String:(const char *)s; + (id)numberWithBool:(BOOL)b; - (void)addObject:(id)o; - (void)setTitle:(id)t; @end

static id text(const char *s) { return [objc_getClass("NSString") stringWithUTF8String:s]; }
static id a_switch(id page, id name, const char *key, BOOL otherwise) {
    id s = [objc_getClass("PSSpecifier") preferenceSpecifierNamed:name target:page set:@selector(setPreferenceValue:specifier:) get:@selector(readPreferenceValue:) detail:0 cell:6 edit:0], n = objc_getClass("NSNumber");      // 6 = PSSwitchCell
    [s setProperty:text(key) forKey:@"key"]; [s setProperty:text(key) forKey:@"id"]; [s setProperty:[n numberWithBool:otherwise] forKey:@"default"]; [s setProperty:@"com.skeuse.enhancements" forKey:@"defaults"]; [s setProperty:@"com.skeuse.darkmode" forKey:@"PostNotification"]; return s;
}
static BOOL hidden(CFStringRef id_) {                    // apps without an icon
    CFStringRef (*where)(CFStringRef) = dlsym(RTLD_DEFAULT, "SBSCopyBundlePathForDisplayIdentifier"); CFStringRef p = where ? where(id_) : 0; if (!p) return YES;
    CFURLRef u = CFURLCreateWithFileSystemPath(0, p, kCFURLPOSIXPathStyle, YES); CFRelease(p); CFDictionaryRef d = u ? CFBundleCopyInfoDictionaryInDirectory(u) : 0; if (u) CFRelease(u); if (!d) return YES;
    CFTypeRef t = CFDictionaryGetValue(d, CFSTR("SBAppTags")); BOOL h = t && CFGetTypeID(t) == CFArrayGetTypeID() && CFArrayContainsValue(t, CFRangeMake(0, CFArrayGetCount(t)), CFSTR("hidden")); CFRelease(d); return h;
}
struct app { CFStringRef id_, name; };
static int by_name(const void *a, const void *b) { return (int)CFStringCompare(((const struct app *)a)->name, ((const struct app *)b)->name, kCFCompareCaseInsensitive | kCFCompareLocalized); }
static NSArray *specifiers(id self, SEL _cmd) {
    Ivar at = class_getInstanceVariable(objc_getClass("PSListController"), "_specifiers"); NSArray *all = at ? object_getIvar(self, at) : 0; if (all || !at) return all;
    id list = [[objc_getClass("NSMutableArray") array] retain], group = [objc_getClass("PSSpecifier") emptyGroupSpecifier];
    [group setProperty:@"Apps in the background are closed when you switch." forKey:@"footerText"]; [list addObject:group]; [list addObject:a_switch(self, @"Dark Mode", "darkMode", NO)];
    CFArrayRef (*apps)(BOOL, BOOL) = dlsym(RTLD_DEFAULT, "SBSCopyApplicationDisplayIdentifiers"); CFStringRef (*name)(CFStringRef) = dlsym(RTLD_DEFAULT, "SBSCopyLocalizedApplicationNameForDisplayIdentifier");
    CFArrayRef ids = apps && name ? apps(NO, NO) : 0; int n = ids ? (int)CFArrayGetCount(ids) : 0, m = 0; struct app *a = calloc(n + 1, sizeof *a);
    for (int i = 0; a && i < n; i++) {
        CFStringRef s = CFArrayGetValueAtIndex(ids, i); char c[200]; if (!CFStringGetCString(s, c, sizeof c, kCFStringEncodingUTF8) || !dk_can(c) || !strcmp(c, "com.apple.webapp") || hidden(s)) continue;
        CFStringRef t = name(s); if (t && CFStringGetLength(t)) a[m++] = (struct app){s, t}; else if (t) CFRelease(t);
    }
    if (m) {
        qsort(a, m, sizeof *a, by_name); group = [objc_getClass("PSSpecifier") groupSpecifierWithName:@"Dark Apps"]; [group setProperty:@"Apps that aren't listed always keep their look." forKey:@"footerText"]; [list addObject:group];
        for (int i = 0; i < m; i++) {
            char c[200], key[240] = DK_APP_KEY; CFStringGetCString(a[i].id_, c, sizeof c, kCFStringEncodingUTF8); strlcat(key, c, sizeof key); id s = a_switch(self, (id)a[i].name, key, YES);
            [s setProperty:[objc_getClass("NSNumber") numberWithBool:YES] forKey:@"useLazyIcons"]; [s setProperty:(id)a[i].id_ forKey:@"appIDForLazyIcon"]; [list addObject:s]; CFRelease(a[i].name);
        }
    }
    free(a); if (ids) CFRelease(ids); object_setIvar(self, at, list); return list;
}
void dk_settings_page(void) {
    Class up = objc_getClass("PSListController"), c = up && !objc_getClass("SkeuseDarkController") ? objc_allocateClassPair(up, "SkeuseDarkController", 0) : 0; if (!c) return;
    class_addMethod(c, @selector(specifiers), (IMP)specifiers, "@@:"); objc_registerClassPair(c);
}
