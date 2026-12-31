#include <stddef.h>
#include <stdint.h>
#include <string.h>
#include <dlfcn.h>
#include <syslog.h>
#include <unistd.h>

/* How fast the processor runs while something moves on the screen.
 * iOS 10's kernel decides it by the picture. If its buffer has the mark "CAWindowServerSurface", the picture is the
 * system's own and a busy processor speeds up at once. Without the mark it counts as a game's, and after five seconds of
 * motion being busy is no reason to speed up any more. iOS 10's QuartzCore marks the buffers of the screen where it gets
 * them. iOS 6's doesn't know the mark, so everything on the screen was a game to the kernel: while a long list moved, the
 * processor stayed at a third of its speed and the list fell to 40 pictures a second.
 * iOS 6's own IOSurfaceSetValue can't set the mark: this kernel refuses the older form of its call. */

struct mach_header;
extern uint32_t _dyld_image_count(void);
extern const struct mach_header *_dyld_get_image_header(uint32_t i);
extern const char *_dyld_get_image_name(uint32_t i);
extern const char *getprogname(void);

#define OFF_PATH    "/private/var/tmp/skeuse_no_uimark"
#define QC_NAME     "/System/Library/Frameworks/QuartzCore.framework/QuartzCore"
#define QC_TEXT     0x32d2c000u
#define CREATE_PTR  0x39794d00u     /* QuartzCore's pointer to IOSurfaceCreate */
#define CREATE_FN   0x34fe7585u
#define DEFAULT_PTR 0x39794dc0u     /* ... and to IOMobileFramebufferGetLayerDefaultSurface */
#define DEFAULT_FN  0x34fdf0b1u
#define CONNECTION  0x3a69c918u     /* where IOSurface keeps its connection to the kernel, open once there is a surface */
#define SET_VALUE   9

static void *(*g_create)(const void *);
static int (*g_default)(void *, int, void **);
static uint32_t (*g_id)(void *);
static int (*g_call)(unsigned, uint32_t, const uint64_t *, uint32_t, const void *, size_t, uint64_t *, uint32_t *,
                     void *, size_t *);
static const unsigned *g_connection;

static void mark(void *surface) {
    static const char value[] = "<array><true/><string>CAWindowServerSurface</string></array>";
    struct { uint32_t id, zero; char text[sizeof value]; } in = { g_id(surface), 0, { 0 } };
    uint32_t seed = 0;
    size_t size = sizeof seed;
    memcpy(in.text, value, sizeof value);
    int r = g_call(*g_connection, SET_VALUE, NULL, 0, &in, sizeof in, NULL, NULL, &seed, &size);
    static int said;
    if (r && !said) {
        said = 1;
        syslog(LOG_ERR, "skeuse_ui_mark: a buffer of the screen can't be marked: %#x", (unsigned)r);
    }
}

static void *w_create(const void *properties) {
    void *surface = g_create(properties);
    if (surface) mark(surface);
    return surface;
}

static int w_default(void *framebuffer, int layer, void **surface) {
    int r = g_default(framebuffer, layer, surface);
    if (!r && surface && *surface) mark(*surface);
    return r;
}

__attribute__((constructor))
static void skeuse_ui_mark_init(void) {
    const char *me = getprogname();
    if (!me || strcmp(me, "backboardd") || !access(OFF_PATH, F_OK)) return;
    int (*protect)(unsigned, uint32_t, uint32_t, int, int);
    *(void **)&protect = dlsym(RTLD_DEFAULT, "vm_protect");
    const unsigned *self = dlsym(RTLD_DEFAULT, "mach_task_self_");
    *(void **)&g_id = dlsym(RTLD_DEFAULT, "IOSurfaceGetID");
    *(void **)&g_call = dlsym(RTLD_DEFAULT, "IOConnectCallMethod");
    const struct mach_header *qc = NULL;
    for (uint32_t i = 0, n = _dyld_image_count(); i < n && !qc; i++) {
        const char *name = _dyld_get_image_name(i);
        if (name && !strcmp(name, QC_NAME)) qc = _dyld_get_image_header(i);
    }
    if (!protect || !self || !g_id || !g_call || !qc) {
        syslog(LOG_ERR, "skeuse_ui_mark: something is missing, nothing gets marked");
        return;
    }
    uint32_t slide = (uint32_t)(uintptr_t)qc - QC_TEXT;
    void **create = (void **)(uintptr_t)(CREATE_PTR + slide), **standard = (void **)(uintptr_t)(DEFAULT_PTR + slide);
    if ((uint32_t)(uintptr_t)*create != CREATE_FN + slide || (uint32_t)(uintptr_t)*standard != DEFAULT_FN + slide ||
        protect(*self, (CREATE_PTR + slide) & ~0xfffu, 0x1000, 0, 3 /* read and write */)) {
        syslog(LOG_ERR, "skeuse_ui_mark: QuartzCore isn't as expected, nothing gets marked");
        return;
    }
    g_connection = (const unsigned *)(uintptr_t)(CONNECTION + slide);
    *(void **)&g_create = *create;
    *(void **)&g_default = *standard;
    *create = (void *)w_create;
    *standard = (void *)w_default;
    syslog(LOG_NOTICE, "skeuse_ui_mark: the buffers of the screen get the system's mark");
}
