// Runs iOS 10's heat service. launchd starts this program (com.skeuse.heat.plist).
#include <dlfcn.h>
#include <string.h>

typedef const void *CFTypeRef;
extern CFTypeRef CFBundleCreate(CFTypeRef, CFTypeRef), CFBundleGetFunctionPointerForName(CFTypeRef, CFTypeRef), CFRunLoopGetCurrent(void),
    CFRunLoopObserverCreate(CFTypeRef, unsigned long, unsigned char, long, void *, void *), CFStringCreateWithCString(CFTypeRef, const char *, unsigned),
    CFURLCreateFromFileSystemRepresentation(CFTypeRef, const char *, long, unsigned char), kCFRunLoopCommonModes;
extern unsigned char CFBundleLoadExecutable(CFTypeRef);
extern void CFRunLoopAddObserver(CFTypeRef, CFTypeRef, CFTypeRef), CFRunLoopRun(void), objc_autoreleasePoolPop(void *), skeuse_heat_leave(const char *), skeuse_heat_prepare(void);
extern void *objc_autoreleasePoolPush(void);

static void *pool;

// The service leaves this to the program that loads it.
static void empty_pool(CFTypeRef observer, unsigned long activity, void *context) {
    objc_autoreleasePoolPop(pool);
    pool = objc_autoreleasePoolPush();
}

int main(void) {
    static const char path[] = "/usr/lib/SkeuHeat.bundle";
    enum { BEFORE_WAITING = 1 << 5, UTF8 = 0x08000100 };
    pool = objc_autoreleasePoolPush();
    skeuse_heat_prepare();
    CFTypeRef bundle = CFBundleCreate(0, CFURLCreateFromFileSystemRepresentation(0, path, strlen(path), 1));
    if (!bundle || !CFBundleLoadExecutable(bundle))
        return 1;
    void (*load)(CFTypeRef, int) = CFBundleGetFunctionPointerForName(bundle, CFStringCreateWithCString(0, "load", UTF8));
    if (!load)
        return 1;
    CFRunLoopAddObserver(CFRunLoopGetCurrent(), CFRunLoopObserverCreate(0, BEFORE_WAITING, 1, 0, empty_pool, 0), kCFRunLoopCommonModes);
    load(bundle, 0);
    CFRunLoopRun();
    skeuse_heat_leave("nothing is left to do");
    return 1;
}
