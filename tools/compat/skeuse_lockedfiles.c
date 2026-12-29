#include <dlfcn.h>
#include <string.h>

/* iOS ends an app that goes to sleep with a file locked, because another program could wait for it
 * (0xdead10cc). backboardd spares the folders that belong to the app, but doesn't know these two: the engine
 * of "Modern Safari" keeps the websites' databases in one, Cydia its list of packages in the other. Nothing of
 * the system waits for them, only another app with the same website could, so the lock may stay. */
typedef const void *CFTypeRef;
extern const char *getprogname(void);
static const char *const g_own[] = { "/private/var/lib/webkit6/", "/private/var/mobile/Library/Cydia/" };
static void *(*g_locked)(void *, void *);
static long (*g_count)(void *);
static void (*g_values)(void *, CFTypeRef *), (*g_remove)(void *, CFTypeRef);
static unsigned char (*g_text)(CFTypeRef, char *, long, unsigned);

static void *locked_files(void *self, void *sel) {   /* the paths of the locked files, or nil */
    enum { MOST = 64 };
    void *set = g_locked(self, sel);
    long n = set ? g_count(set) : 0;
    if (n < 1 || n > MOST) return set;
    CFTypeRef path[MOST];
    g_values(set, path);
    for (long i = 0; i < n; i++) {
        char p[1024];
        if (!g_text(path[i], p, sizeof p, 0x08000100)) continue;
        for (unsigned k = 0; k < sizeof g_own / sizeof *g_own; k++)
            if (!strncmp(p, g_own[k], strlen(g_own[k]))) { g_remove(set, path[i]); break; }
    }
    return set;
}

__attribute__((constructor)) static void lockedfiles_init(void) {
    if (!getprogname() || strcmp(getprogname(), "backboardd")) return;
    void *(*class)(const char *), *(*sel)(const char *), *(*method)(void *, void *), *(*replace)(void *, void *);
#define S(f, n) *(void **)&f = dlsym(RTLD_DEFAULT, n); if (!f) return
    S(class, "objc_getClass"); S(sel, "sel_registerName"); S(method, "class_getInstanceMethod");
    S(replace, "method_setImplementation"); S(g_count, "CFSetGetCount"); S(g_values, "CFSetGetValues");
    S(g_remove, "CFSetRemoveValue"); S(g_text, "CFStringGetCString");
    void *c = class("BKProcess"), *m = c ? method(c, sel("lockedFilePathsIgnoringAllowed")) : NULL, *was;
    S(was, "method_getImplementation");
    if (!m) return;
    g_locked = (void *(*)(void *, void *))((void *(*)(void *))was)(m);
    if (g_locked) replace(m, (void *)locked_files);
}
