// Apple's server learns which software signs in. That's iOS 10.2.1's here, but it asks the system for its version, and the
// answer would be iOS 6.1.4, which can't show the server's pages. This is for both sides: Apple's service and our program.
#ifndef VERSION_H
#define VERSION_H
#include <objc/runtime.h>

static const void *version_of(id self, SEL command) { return __builtin___CFStringMakeConstantString("10.2.1"); }
static const void *build_of(id self, SEL command) { return __builtin___CFStringMakeConstantString("14D27"); }

// Returns 0 if AuthKit doesn't have what this replaces.
static int tell_version(void) {
    Class device = objc_getMetaClass("AKDevice");
    Method version = class_getInstanceMethod(device, sel_registerName("_osVersion"));
    Method build = class_getInstanceMethod(device, sel_registerName("_buildNumber"));
    if (!version || !build)
        return 0;
    method_setImplementation(version, (IMP)version_of);
    method_setImplementation(build, (IMP)build_of);
    return 1;
}
#endif
