// dk_core.m : dark mode for iOS 6 apps, "as if Apple had shipped it in 2012". Switch, hooks, colours, pictures, and the knowledge of what is dark.
//
// How it stays correct:
// - The switch comes first: com.skeuse.enhancements / darkMode. Off, missing or unreadable = the library does nothing at all.
// - The app's values are never replaced. A light background colour is swapped on its way into the layer (choose()) and the getters
//   still return the app's; text gets its colour at the moment its glyphs are drawn (dk_text.m), so textColor & co. aren't touched.
// - Text only gets lighter if the nearest thing behind it that paints was made dark by us: dk_on_dark(). Everything unknown counts as "stays".
// - Labels are drawn before or after their surroundings change. Every view remembers which answer it was drawn with; when views move or
//   backgrounds change, dk_refresh() asks again and redraws only those where the answer is a different one.
#include "dk.h"
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <mach-o/dyld.h>
#include <dispatch/dispatch.h>
#include <pthread.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <string.h>
#include <stdlib.h>
#include <unistd.h>
#include <math.h>

@interface UIWebTiledView : UIView - (BOOL)tilesOpaque; @end
typedef struct CGColorSpace *CGColorSpaceRef; typedef struct CGPattern *CGPatternRef;
extern CGColorSpaceRef CGColorSpaceCreateDeviceRGB(void), CGColorGetColorSpace(CGColorRef); extern int CGColorSpaceGetModel(CGColorSpaceRef);
extern CGColorRef CGColorCreate(CGColorSpaceRef, const float *), CGColorRetain(CGColorRef); extern void CGColorRelease(CGColorRef); extern float CGColorGetAlpha(CGColorRef);
extern CGPatternRef CGColorGetPattern(CGColorRef); extern CGImageRef CGPatternGetImage(CGPatternRef); extern CGAffineTransform CGPatternGetMatrix(CGPatternRef);
extern CGContextRef CGBitmapContextCreate(void *, size_t, size_t, size_t, size_t, CGColorSpaceRef, uint32_t); extern CGImageRef CGBitmapContextCreateImage(CGContextRef);
extern void CGContextDrawImage(CGContextRef, CGRect, CGImageRef), CGContextRelease(CGContextRef), CGImageRelease(CGImageRef); extern size_t CGImageGetWidth(CGImageRef), CGImageGetHeight(CGImageRef); extern int CGImageGetAlphaInfo(CGImageRef);

#define ALL(type, var, section) extern struct type first_##var __asm("section$start$__DATA$" section), last_##var __asm("section$end$__DATA$" section)
ALL(dk_hook, hook, "__dkhook"); ALL(dk_swap, swap, "__dkswap"); ALL(dk_class, class, "__dkclass"); ALL(dk_image_name, own, "__dkown"); ALL(dk_art, art, "__dkart");
extern void (*const first_start)(void) __asm("section$start$__DATA$__dkstart"), (*const last_start)(void) __asm("section$end$__DATA$__dkstart");
static pthread_mutex_t g_lock = PTHREAD_MUTEX_INITIALIZER;           // colours: UIKit also draws on the web thread

// ---- the switch
#define SETTINGS "/var/mobile/Library/Preferences/com.skeuse.enhancements.plist"
static const char *const g_never[] = {     // bundle ids that begin so: no bars and lists to darken, dark by design, or a service that draws content (SpringBoard & co. are no apps, see wanted())
    "com.apple.camera", "com.apple.purplebuddy", "com.apple.calculator", "com.apple.compass", "com.apple.stocks", "com.apple.weather", "com.apple.gamecenter", "com.apple.Shoebox", "com.apple.VoiceMemos", "com.apple.fieldtest",
    "com.apple.quicklook", "com.apple.TextInput", "com.apple.AdSheet", "com.apple.webapp" };

CFDictionaryRef dk_settings(void) {
    int f = open(SETTINGS, O_RDONLY); if (f < 0) return 0;                                 // read directly: CFPreferences looks inside the container of an App Store app
    enum { MOST = 262144 }; UInt8 *b = malloc(MOST); ssize_t n = b ? read(f, b, MOST) : 0; close(f); if (n <= 0) { free(b); return 0; }
    CFDataRef d = CFDataCreateWithBytesNoCopy(0, b, n, kCFAllocatorNull); CFPropertyListRef p = CFPropertyListCreateWithData(0, d, kCFPropertyListImmutable, 0, 0); CFRelease(d); free(b);
    if (p && CFGetTypeID(p) != CFDictionaryGetTypeID()) { CFRelease(p); p = 0; } return p;
}
static BOOL on(CFDictionaryRef d, CFStringRef key, BOOL otherwise) {
    CFTypeRef v = d ? CFDictionaryGetValue(d, key) : 0; int i = 0; if (!v) return otherwise;
    if (CFGetTypeID(v) == CFBooleanGetTypeID()) return v == kCFBooleanTrue; return CFGetTypeID(v) == CFNumberGetTypeID() ? CFNumberGetValue(v, kCFNumberIntType, &i) && i : otherwise;
}
BOOL dk_can(const char *id) { for (unsigned i = 0; i < sizeof g_never / sizeof *g_never; i++) if (!strncmp(id, g_never[i], strlen(g_never[i]))) return NO; return YES; }
BOOL dk_wants(CFDictionaryRef d, const char *id) {
    if (!on(d, CFSTR("darkMode"), NO)) return NO; if (!id || !*id) return YES; if (!dk_can(id)) return NO;
    CFStringRef key = CFStringCreateWithFormat(0, 0, CFSTR(DK_APP_KEY "%s"), id); BOOL yes = !key || on(d, key, YES); if (key) CFRelease(key); return yes;
}
BOOL dk_wanted_for(const char *id) { CFDictionaryRef d = dk_settings(); BOOL yes = dk_wants(d, id); if (d) CFRelease(d); return yes; }
static BOOL wanted(void) {
#ifdef DK_BENCH
    return YES;
#endif
    const char *me = _dyld_get_image_name(0); if (!me) return NO;
    if (strstr(me, "/SpringBoard.app/")) { dk_watch_switch(); return NO; }
    if (!strstr(me, "/Applications/") || !strstr(me, ".app/")) return NO;
    if (strstr(me, "/Preferences.app/")) dk_settings_page();
    CFStringRef id = CFBundleGetIdentifier(CFBundleGetMainBundle()); char s[200] = "";
    if (id && !CFStringGetCString(id, s, sizeof s, kCFStringEncodingUTF8)) *s = 0;
    return dk_wanted_for(s);
}

// ---- hooks
static void plain(const char *t, char *o, int n) {      // a type encoding without offsets, qualifiers and the inside of structs
    char *end = o + n - 3;
    while (*t && o < end) {
        if (*t == '{' || *t == '(') {
            while (*t && *t != '=' && *t != '}' && *t != ')' && o < end) *o++ = *t++;
            int deep = 1; if (*t == '=') while (*++t && deep) deep += *t == '{' || *t == '(' ? 1 : *t == '}' || *t == ')' ? -1 : 0; else if (*t) t++;
            *o++ = '}';
        } else { if (!strchr("0123456789rnNoORV", *t)) *o++ = *t; t++; }
    }
    *o = 0;
}
static BOOL g_home;                                      // this is SpringBoard
static void hook(struct dk_hook *h) {
    char mark = h->types[0]; if (g_home ? mark != '!' && mark != '&' : mark == '!') return;
    Class c = objc_getClass(h->cls); if (!c) return; BOOL meta = h->sel[0] == '+', later = mark == '?', skip = later || mark == '!' || mark == '&'; if (meta) c = object_getClass((id)c);
    SEL s = sel_registerName(h->sel + meta); Method m = class_getInstanceMethod(c, s); if ((!m && later) || __sync_lock_test_and_set(&h->state, 1)) return;      // once, whichever thread comes first
    const char *t = m ? method_getTypeEncoding(m) : 0; char a[256], b[256] = ""; plain(h->types + skip, a, sizeof a); if (t) plain(t, b, sizeof b);
    if (strcmp(a, b)) { NSLog(@"SkeuseDark: skipped %s %s (%s)", h->cls, h->sel, t ? t : "missing"); return; }
    *(IMP *)h->old = method_getImplementation(m);
    if (!class_addMethod(c, s, (IMP)h->with, t)) method_setImplementation(m, (IMP)h->with);
}
void dk_home(BOOL on) {
    g_home = YES;
    for (struct dk_hook *h = &first_hook; h < &last_hook; h++) {
        if (on && !h->state) hook(h); if (on || !h->state) continue; h->state = 0;
        Class c = objc_getClass(h->cls); Method m = c ? class_getInstanceMethod(h->sel[0] == '+' ? object_getClass((id)c) : c, sel_registerName(h->sel + (h->sel[0] == '+'))) : 0;
        if (m && method_getImplementation(m) == (IMP)h->with) method_setImplementation(m, *(IMP *)h->old);
    }
}
static void hook_all(void *late) { for (struct dk_hook *h = &first_hook; h < &last_hook; h++) if (!h->state) hook(h); }

static BOOL is_own(const char *path) {                   // is this program file one whose drawing code belongs to an app?
#ifdef DK_BENCH
    if (path == _dyld_get_image_name(0) || !strcmp(path, _dyld_get_image_name(0))) return YES;
#endif
    if (strstr(path, ".app/")) return YES;
    const char *n = strrchr(path, '/'); if (n) for (struct dk_image_name *o = &first_own; o < &last_own; o++) if (!strcmp(n + 1, o->name)) return YES;
    return NO;
}
static void swap_in(const struct mach_header *mh, intptr_t slide, int where) {     // points the image's import pointers to our functions
    const struct segment_command *edit = 0; const struct symtab_command *sy = 0; const struct dysymtab_command *dy = 0; const char *p = (const char *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
        uint32_t c = ((const struct load_command *)p)->cmd;
        if (c == LC_SEGMENT && !strcmp(((const struct segment_command *)p)->segname, SEG_LINKEDIT)) edit = (const void *)p; else if (c == LC_SYMTAB) sy = (const void *)p; else if (c == LC_DYSYMTAB) dy = (const void *)p;
    }
    if (!edit || !sy || !dy || !dy->nindirectsyms) return;
    const char *base = (const char *)(slide + edit->vmaddr - edit->fileoff), *names = base + sy->stroff; const struct nlist *syms = (const void *)(base + sy->symoff); const uint32_t *ind = (const void *)(base + dy->indirectsymoff);
    p = (const char *)(mh + 1);
    for (uint32_t i = 0; i < mh->ncmds; i++, p += ((const struct load_command *)p)->cmdsize) {
        const struct segment_command *g = (const void *)p; if (g->cmd != LC_SEGMENT) continue;
        const struct section *s = (const void *)(g + 1);
        for (uint32_t k = 0; k < g->nsects; k++, s++) {
            uint32_t type = s->flags & SECTION_TYPE; if (type != S_LAZY_SYMBOL_POINTERS && type != S_NON_LAZY_SYMBOL_POINTERS) continue;
            void **ptr = (void **)(slide + s->addr);
            for (uint32_t j = 0; j < s->size / 4; j++) {
                uint32_t x = ind[s->reserved1 + j]; if (x & (INDIRECT_SYMBOL_LOCAL | INDIRECT_SYMBOL_ABS) || x >= sy->nsyms) continue;
                const char *n = names + syms[x].n_un.n_strx; if (n[0] != '_' || (n[1] != 'C' && n[1] != 'U')) continue;
                for (struct dk_swap *w = &first_swap; w < &last_swap; w++) if (w->where & where && *(void **)w->old && !strcmp(n, w->name)) { ptr[j] = w->with; break; }
            }
        }
    }
}
static BOOL g_running;
static void image_added(const struct mach_header *mh, intptr_t slide) {
    Dl_info d; if (!dladdr(mh, &d) || !d.dli_fname) return;
    const char *n = strrchr(d.dli_fname, '/'); n = n ? n + 1 : d.dli_fname;
    int where = is_own(d.dli_fname) ? DK_APPS : !strcmp(n, "UIKit") ? DK_KIT : !strcmp(n, "CoreText") || !strcmp(n, "UIFoundation") || !strcmp(n, "WebCore") ? DK_TEXT : 0;
    if (where) swap_in(mh, slide, where);
    if (g_running) { hook_all(0); dispatch_async_f(dispatch_get_main_queue(), 0, hook_all); }     // its classes may only be known a moment later
}

// ---- colours
static float lin(float c) { return c <= .04045f ? c / 12.92f : powf((c + .055f) / 1.055f, 2.4f); }
static float seen(const float *c) { return .2126f * lin(c[0]) + .7152f * lin(c[1]) + .0722f * lin(c[2]); }          // luminance as the eye sees it
static float luma(const float *c) { return .299f * c[0] + .587f * c[1] + .114f * c[2]; }
static float spread(const float *c) { return fmaxf(c[0], fmaxf(c[1], c[2])) - fminf(c[0], fminf(c[1], c[2])); }

static BOOL ink_to(const float *c, float *o, float need) {
    if (seen(c) >= need) return NO;
    float top = fmaxf(c[0], fmaxf(c[1], c[2])), s = spread(c), hue = fminf(1, s * 2.2f), goal = fmaxf(need + .01f, lin(fmaxf(.585f, .94f - .85f * luma(c))) * (1 - hue) + .31f * hue), k = top > 0 ? fminf(1, s * 1.2f + .2f) : 0;
    for (int i = 0; i < 3; i++) o[i] = top > 0 ? 1 - k + k * c[i] / top : i == 2 ? 1.008f : 1;    // greys turn around, colours only get as light as needed and keep their hue
    BOOL down = seen(o) >= goal; float lo = 0, hi = 1, t[3];
    for (int n = 0; n < 12; n++) { float m = (lo + hi) / 2; for (int i = 0; i < 3; i++) t[i] = down ? o[i] * m : o[i] + (1 - o[i]) * m; if (seen(t) < goal) lo = m; else hi = m; }
    for (int i = 0; i < 3; i++) o[i] = down ? o[i] * hi : o[i] + (1 - o[i]) * hi;
    return YES;
}
static BOOL ink(const float *c, float *o) { return ink_to(c, o, .3f); }           // light enough for 4.5:1 on pages and boxes
static BOOL ink_high(const float *c, float *o) { return ink_to(c, o, .5f); }      // on raised controls, which are lighter
static BOOL pale(const float *c) { float top = fmaxf(c[0], fmaxf(c[1], c[2])); return luma(c) >= .5f && spread(c) <= top * .25f; }
static BOOL back(const float *c, float *o) {
    if (!pale(c)) return NO;
    if (fabsf(c[0] - .9137f) + fabsf(c[1] - .9412f) + fabsf(c[2] - .9804f) < .01f) { o[0] = .165f; o[1] = .22f; o[2] = .345f; return YES; }      // UIKit's colour for the chosen rows of a table being edited
    float y = luma(c), t = .123f * y * sqrtf(y); o[0] = c[0] / y * t * .96f; o[1] = c[1] / y * t * .99f; o[2] = c[2] / y * t * 1.1f; return YES;    // white = 30,31,35
}
static BOOL shape(const float *c, float *o) { return spread(c) < .3f && ink(c, o); }
static BOOL line(const float *c, float *o) {
    float y = luma(c); if (y < .35f || spread(c) > .3f) return NO;
    o[0] = y > .9f ? .225f : .07f; o[1] = y > .9f ? .235f : .072f; o[2] = y > .9f ? .25f : .08f; return YES;
}
static CGColorRef colour(int kind, const float *v) {      // v = red, green, blue, alpha; 0 = this map leaves it alone
    static struct { uint32_t key; char is; CGColorRef c; } t[6][128]; static BOOL (*const map[6])(const float *, float *) = {back, ink, line, 0, shape, ink_high}; static CGColorSpaceRef rgb;
    uint32_t key = 0; for (int i = 0; i < 4; i++) key = key << 8 | (uint32_t)(fminf(1, fmaxf(0, v[i])) * 255 + .5f);
    pthread_mutex_lock(&g_lock); __typeof__(&t[0][0]) e = &t[kind][key * 2654435761u >> 25];
    if (!e->is || e->key != key) {
        float o[4] = {v[0], v[1], v[2], v[3]}; BOOL yes = !map[kind] || map[kind](v, o); if (yes && (kind == 1 || kind == 5)) o[3] = fminf(1, v[3] * 1.5f);      // black at half strength on white is easier to read than white on black
        if (!rgb) rgb = CGColorSpaceCreateDeviceRGB();
        if (e->c) CGColorRelease(e->c); e->c = yes ? CGColorCreate(rgb, o) : 0; e->key = key; e->is = 1;
    }
    CGColorRef c = e->c ? CGColorRetain(e->c) : 0; pthread_mutex_unlock(&g_lock); return c ? (CGColorRef)[(id)c autorelease] : 0;
}
BOOL dk_parts(CGColorRef c, float *v) {
    const float *p = c ? CGColorGetComponents(c) : 0; int m = p ? CGColorSpaceGetModel(CGColorGetColorSpace(c)) : -1;
    if (m == 0) { v[0] = v[1] = v[2] = p[0]; v[3] = p[1]; } else if (m == 1) memcpy(v, p, 16); else return NO;
    return YES;
}
static CGColorRef mapped(int kind, CGColorRef c) { float v[4]; CGColorRef n = dk_parts(c, v) ? colour(kind, v) : 0; return n ? n : c; }
CGColorRef dk_ink(CGColorRef c) { return mapped(1, c); }
CGColorRef dk_ink_on(CGColorRef c, int dark) { return mapped(dark > 1 ? 5 : 1, c); }
CGColorRef dk_line(CGColorRef c) { return mapped(2, c); }
CGColorRef dk_shape(CGColorRef c) { return mapped(4, c); }
CGColorRef dk_rgb(int r, int g, int b, float a) { return colour(3, (float[4]){r / 255.f, g / 255.f, b / 255.f, a}); }

// ---- pictures
static char k_look, k_glyph, k_dark[256 * 64];
static uint32_t *pixels(CGImageRef i, size_t w, size_t h, CGContextRef *c) {      // premultiplied, alpha in the top byte
    CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB(); uint32_t *p = calloc(h, w * 4); *c = p ? CGBitmapContextCreate(p, w, h, 8, w * 4, rgb, 2 | 2 << 12) : 0; CFRelease(rgb);
    if (!*c) { free(p); return 0; }
    CGContextDrawImage(*c, dk_rect(0, 0, w, h), i); return p;
}
struct dk_look dk_look(UIImage *i) {
    uint32_t v = (uint32_t)(uintptr_t)objc_getAssociatedObject(i, &k_look); CGContextRef c; uint32_t *p; CGImageRef src = [i CGImage];
    if (!v && src && (p = pixels(src, 16, 16, &c))) {
        float a = 0, l = 0, s = 0; for (int k = 0; k < 256; k++) { float q[3] = {(p[k] >> 16 & 255) / 255.f, (p[k] >> 8 & 255) / 255.f, (p[k] & 255) / 255.f}; a += (p[k] >> 24) / 255.f; l += luma(q); s += spread(q); }
        CGContextRelease(c); free(p); BOOL clear = a < 128; int info = CGImageGetAlphaInfo(src); if (!info || info == 5 || info == 6) clear = NO;
        else if ([i _isResizable]) {                     // what stretches covers most of the view, not the corners with their shadows
            UIEdgeInsets e = [i capInsets]; float z = [i scale], w = CGImageGetWidth(src), h = CGImageGetHeight(src), x = floorf((e.left * z + w - e.right * z) / 2), y = floorf((e.top * z + h - e.bottom * z) / 2); uint32_t one = 0; CGColorSpaceRef rgb = CGColorSpaceCreateDeviceRGB();
            if ((c = CGBitmapContextCreate(&one, 1, 1, 8, 4, rgb, 2 | 2 << 12))) { CGContextDrawImage(c, dk_rect(-fminf(fmaxf(x, 0), w - 1), -(h - 1 - fminf(fmaxf(y, 0), h - 1)), w, h), src); CGContextRelease(c); clear = one >> 24 < 128; } CFRelease(rgb);
        }
        v = 1u << 31 | (uint32_t)clear << 30 | (uint32_t)(a / 256 * 127) << 16 | (uint32_t)(a > 0 ? fminf(1, l / a) * 255 : 0) << 8 | (uint32_t)(a > 0 ? fminf(1, s / a) * 255 : 0);
        objc_setAssociatedObject(i, &k_look, (id)(uintptr_t)v, OBJC_ASSOCIATION_ASSIGN);
    }
    return (struct dk_look){(v >> 8 & 255) / 255.f, (v & 255) / 255.f, (v >> 16 & 127) / 127.f, v >> 30 & 1};
}
static UIImage *picture(UIImage *i, CGContextRef c, uint32_t *p) {            // the changed pixels as a picture with the size, scale and caps of i
    CGImageRef n = CGBitmapContextCreateImage(c); CGContextRelease(c); free(p); if (!n) return 0;
    UIImage *r = [[[objc_getClass("UIImage") alloc] initWithCGImage:n scale:[i scale] orientation:[i imageOrientation]] autorelease]; CGImageRelease(n);
    return [i _isResizable] ? [r resizableImageWithCapInsets:[i capInsets] resizingMode:[i resizingMode]] : r;
}
UIImage *dk_image(UIImage *i, float white, float gamma) {
    CGImageRef src = [i CGImage]; const void *key = k_dark + ((int)(white * 255) & 255) * 64 + ((int)(gamma * 10) & 63); size_t w = src ? CGImageGetWidth(src) : 0, h = src ? CGImageGetHeight(src) : 0;
    if (!w || w * h > 1500000 || objc_getAssociatedObject(i, k_dark) || [i images]) return i;    // k_dark itself marks a picture that is a result
    UIImage *r = objc_getAssociatedObject(i, key); CGContextRef c; uint32_t *p; if (r) return r;
    BOOL grey = dk_look(i).colour < .2f; if (!(p = pixels(src, w, h, &c))) return i;
    uint32_t f[256][3]; for (int y = 0; y < 256; y++) {
        float o = white * powf(y / 255.f, gamma), k = y ? fminf(1, o * 255 / y) * 65536 : 0, t = grey ? fmaxf(.2f, fminf(1, 1.6f - 2 * o)) : 0;      // greys get the cool tint of dk_back, light ones hardly
        f[y][0] = k * (1 - .04f * t); f[y][1] = k * (1 - .01f * t); f[y][2] = k * (1 + .1f * t);
    }
    for (size_t k = 0; k < w * h; k++) {
        uint32_t x = p[k], a = x >> 24, b = x >> 16 & 255, g = x >> 8 & 255, d = x & 255; if (!a) continue;
        uint32_t y = (b * 77 + g * 150 + d * 29) >> 8, *s = f[a == 255 ? y : y >= a ? 255 : y * 255 / a]; b = b * s[0] >> 16; g = g * s[1] >> 16; d = d * s[2] >> 16; if (d > a) d = a;
        p[k] = a << 24 | b << 16 | g << 8 | d;
    }
    if (!(r = picture(i, c, p))) return i;
    objc_setAssociatedObject(r, k_dark, r, OBJC_ASSOCIATION_ASSIGN); objc_setAssociatedObject(i, key, r, OBJC_ASSOCIATION_RETAIN); return r;
}
UIImage *dk_glyph(UIImage *i) {
    UIImage *r = objc_getAssociatedObject(i, &k_glyph); if (r) return r; if (objc_getAssociatedObject(i, k_dark)) return i;
    CGImageRef src = [i CGImage]; CGSize z = [i size]; size_t w = src ? CGImageGetWidth(src) : 0, n = w ? w * CGImageGetHeight(src) : 0; int info = w ? CGImageGetAlphaInfo(src) : 0; CGContextRef c; uint32_t *p;
    if (n && z.width <= 60 && z.height <= 60 && n <= 180 * 180 && info && info != 5 && info != 6 && ![i _isResizable] && ![i images] && (p = pixels(src, w, n / w, &c))) {
        float sum = 0, top = 0, off = 0, q[3] = {0}, o[3]; int across = 0, down = 0, some = 0, edges = 0; for (size_t k = 0; k < n; k++) { float a = p[k] >> 24; sum += a; if (a > top) top = a; for (int j = 0; j < 3; j++) q[j] += p[k] >> (16 - 8 * j) & 255; }
        if (sum > 0) for (int j = 0; j < 3; j++) q[j] /= sum;
        for (size_t k = 0; k < n; k++) {
            int a = p[k] >> 24, b[2] = {k % w + 1 < w ? p[k + 1] >> 24 : a, k + w < n ? p[k + w] >> 24 : a}; for (int j = 0; j < 3; j++) off += fabsf((p[k] >> (16 - 8 * j) & 255) - q[j] * a);
            across |= abs(a - (int)(p[k / w * w] >> 24)) > 8; down |= abs(a - (int)(p[k % w] >> 24)) > 8; some += a > .1f * top; for (int j = 0; j < 2; j++) edges += (a < b[j] ? a : b[j]) <= .1f * top && (a < b[j] ? b[j] : a) >= .35f * top;
        }
        int side[4] = {0}; for (size_t k = 0; k < n; k++) if (p[k] >> 24 > .1f * top) { side[0] |= k < w; side[1] |= k % w == w - 1; side[2] |= k + w >= n; side[3] |= k % w == 0; }
        BOOL corner = side[0] + side[2] == 1 && side[1] + side[3] == 1;                     // touches just two sides next to each other: a piece of a frame
        if (across && down && !corner && edges > some * .035f && sum <= n * top * .75f && off <= sum * .15f && fmaxf(q[0], fmaxf(q[1], q[2])) < .6f && ink(q, o)) {      // has a shape with sharp edges (no line, fill, shadow) and one colour, a dark one
            for (size_t k = 0; k < n; k++) { uint32_t a = p[k] >> 24; p[k] = a << 24 | (uint32_t)(o[0] * a) << 16 | (uint32_t)(o[1] * a) << 8 | (uint32_t)(fminf(1, o[2]) * a); }
            r = picture(i, c, p);
        } else { CGContextRelease(c); free(p); }
    }
    objc_setAssociatedObject(i, &k_glyph, r ? r : i, r ? OBJC_ASSOCIATION_RETAIN : OBJC_ASSOCIATION_ASSIGN); return r ? r : i;
}
UIImage *dk_redrawn(UIImage *i, void (*with)(uint32_t *, int, int)) {
    UIImage *r = objc_getAssociatedObject(i, (void *)with); CGImageRef src = [i CGImage]; size_t w = src ? CGImageGetWidth(src) : 0, h = src ? CGImageGetHeight(src) : 0; CGContextRef c; uint32_t *p; if (r || !w || !(p = pixels(src, w, h, &c))) return r ? r : i;
    with(p, (int)w, (int)h); if (!(r = picture(i, c, p))) return i;
    objc_setAssociatedObject(r, k_dark, r, OBJC_ASSOCIATION_ASSIGN); objc_setAssociatedObject(i, (void *)with, r, OBJC_ASSOCIATION_RETAIN); return r;
}
void dk_tones(uint32_t *p, int n, const struct dk_tone *t, int count) {
    uint32_t f[256][3]; for (int y = 0, k = 0; y < 256; y++) {
        while (k < count - 2 && y >= t[k + 1].y) k++;
        const struct dk_tone *a = t + k, *b = a + 1; float m = fminf(1, fmaxf(0, (y - a->y) / (float)(b->y - a->y))); f[y][0] = a->r + (b->r - a->r) * m + .5f; f[y][1] = a->g + (b->g - a->g) * m + .5f; f[y][2] = a->b + (b->b - a->b) * m + .5f;
    }
    for (int k = 0; k < n; k++) {
        uint32_t x = p[k], a = x >> 24; if (!a) continue; uint32_t y = ((x >> 16 & 255) * 77 + (x >> 8 & 255) * 150 + (x & 255) * 29) >> 8, *c = f[a == 255 ? y : y >= a ? 255 : y * 255 / a];
        p[k] = a << 24 | c[0] * a / 255 << 16 | c[1] * a / 255 << 8 | c[2] * a / 255;
    }
}
BOOL dk_is_dark(UIImage *i) { return i && objc_getAssociatedObject(i, k_dark); }
static UIImage *twin(UIImage *o) {                       // the same picture once more, as one that was made dark
    static char key; UIImage *t = objc_getAssociatedObject(o, &key); if (t || ![o CGImage]) return t ? t : o;
    t = [[[objc_getClass("UIImage") alloc] initWithCGImage:[o CGImage] scale:[o scale] orientation:[o imageOrientation]] autorelease]; if ([o _isResizable]) t = [t resizableImageWithCapInsets:[o capInsets] resizingMode:[o resizingMode]];
    objc_setAssociatedObject(t, k_dark, t, OBJC_ASSOCIATION_ASSIGN); objc_setAssociatedObject(o, &key, t, OBJC_ASSOCIATION_RETAIN); return t;
}
static UIImage *dressed(const struct dk_art *a, UIImage *i, UIImage *(^other)(NSString *)) {
    UIImage *o; if (a->by && a->pair) { objc_setAssociatedObject(i, &k_glyph, a->by(i), OBJC_ASSOCIATION_RETAIN); return i; } if (a->by) return a->by(i); if (!a->as) return dk_image(i, a->white, a->gamma);
    if (!(o = other(a->as))) return i; if (!a->pair) return twin(o);
    objc_setAssociatedObject(i, &k_glyph, o, OBJC_ASSOCIATION_RETAIN); return i;
}
HOOK(UIImage *, art, "UISharedArtwork", "imageNamed:", "@@:@", NSString *name) {
    UIImage *i = old_art(self, _cmd, name); const char *n = i ? [name UTF8String] : 0;
    if (n) for (const struct dk_art *a = &first_art; a < &last_art; a++) if (!a->of && !strcmp(a->name, n)) return dressed(a, i, ^(NSString *o) { return old_art(self, _cmd, o); });
    return i;
}
@interface NSBundle : NSObject + (id)mainBundle; - (NSString *)bundlePath; @end
static UIImage *named_of(UIImage *i, NSString *name, id bundle, UIImage *(^other)(NSString *)) {      // pictures of Apple's apps and frameworks
    static char key; intptr_t own = i && bundle ? (intptr_t)objc_getAssociatedObject(bundle, &key) : -1; if (own < 0) return i;      // -1 = no rules for this bundle, else 1 + the first one
    const char *path = [[bundle bundlePath] UTF8String], *f = path ? strrchr(path, '/') : 0, *dot = f ? strrchr(f, '.') : 0; size_t z = dot ? dot - ++f : 0;
    if (!own) {
        own = -1; if (z && !strstr(path, "/mobile/Applications/")) for (const struct dk_art *a = &last_art; a-- > &first_art;) if (a->of && strlen(a->of) == z && !strncmp(a->of, f, z)) own = 1 + (a - &first_art);
        objc_setAssociatedObject(bundle, &key, (id)own, OBJC_ASSOCIATION_ASSIGN); if (own < 0) return i;
    }
    const char *n = [name UTF8String]; size_t l = n ? strlen(n) : 0; if (l > 4 && !strcmp(n + l - 4, ".png")) l -= 4;
    for (const struct dk_art *a = &first_art + own - 1; l && a < &last_art; a++) if (a->of && !strncmp(a->name, n, l) && !a->name[l] && strlen(a->of) == z && !strncmp(a->of, f, z)) return dressed(a, i, other);
    return i;
}
HOOK(UIImage *, named, "UIImage", "+imageNamed:", "@@:@", NSString *name) { return named_of(old_named(self, _cmd, name), name, [objc_getClass("NSBundle") mainBundle], ^(NSString *o) { return old_named(self, _cmd, o); }); }
HOOK(UIImage *, named_in, "UIImage", "+imageNamed:inBundle:", "@@:@@", NSString *name, id bundle) { return named_of(old_named_in(self, _cmd, name, bundle), name, bundle, ^(NSString *o) { return old_named_in(self, _cmd, o, bundle); }); }
HOOK(UIImage *, named_size, "UIImage", "+_deviceSpecificImageNamed:", "@@:@", NSString *name) { return named_of(old_named_size(self, _cmd, name), name, [objc_getClass("NSBundle") mainBundle], ^(NSString *o) { return old_named_size(self, _cmd, o); }); }      // for the size of the screen
HOOK(UIImage *, named_size_in, "UIImage", "+_deviceSpecificImageNamed:inBundle:", "@@:@@", NSString *name, id bundle) { return named_of(old_named_size_in(self, _cmd, name, bundle), name, bundle, ^(NSString *o) { return old_named_size_in(self, _cmd, o, bundle); }); }
static id same_pixels(id new, UIImage *from) {           // stretchable versions & co. of a dark picture are dark; those of one with a light twin have one, too
    UIImage *g; if (!new || new == from) return new; if (objc_getAssociatedObject(from, k_dark)) objc_setAssociatedObject(new, k_dark, new, OBJC_ASSOCIATION_ASSIGN);
    else if ((g = objc_getAssociatedObject(from, &k_glyph)) && g != from && [(UIImage *)new _isResizable] && ![g _isResizable]) objc_setAssociatedObject(new, &k_glyph, [g resizableImageWithCapInsets:[(UIImage *)new capInsets] resizingMode:[(UIImage *)new resizingMode]], OBJC_ASSOCIATION_RETAIN);
    return new;
}
HOOK(id, stretched, "_UIResizableImage", "initWithImage:capInsets:", "@@:@{UIEdgeInsets}", UIImage *i, UIEdgeInsets e) { return same_pixels(old_stretched(self, _cmd, i, e), i); }
HOOK(id, copied, "UIImage", "_initWithOtherImage:", "@@:@", UIImage *i) { return same_pixels(old_copied(self, _cmd, i), i); }
HOOK(id, side, "_UIResizableImage", "_resizableImageWithCapMask:", "@@:i", int m) { return same_pixels(old_side(self, _cmd, m), (UIImage *)self); }
HOOK(id, turned, "UIImage", "imageWithOrientation:", "?@@:i", int o) { return same_pixels(old_turned(self, _cmd, o), (UIImage *)self); }                       // comes with ChatKit
HOOK(id, part, "UIImage", "_subimageInRect:", "@@:{CGRect}", CGRect r) { return same_pixels(old_part(self, _cmd, r), (UIImage *)self); }
static CGColorRef pattern(CGColorRef c) {                // a light texture as background colour
    static struct { CGImageRef from; UIColor *to; } t[8]; static int next; CGPatternRef p = CGColorGetPattern(c); CGImageRef i = p ? CGPatternGetImage(p) : 0; if (!i) return c;
    pthread_mutex_lock(&g_lock); UIColor *r = 0; for (int k = 0; k < 8; k++) if (t[k].from == i) r = [[t[k].to retain] autorelease]; pthread_mutex_unlock(&g_lock);
    if (!r) {
        UIImage *u = [[[objc_getClass("UIImage") alloc] initWithCGImage:i scale:1 / fabsf(CGPatternGetMatrix(p).a) orientation:0] autorelease]; struct dk_look l = dk_look(u);
        float goal = .123f * l.light * sqrtf(l.light), g = fminf(6, l.light / goal);              // the texture stays as strong as it was
        r = l.light >= .5f && l.colour <= .2f && l.alpha > .9f ? [objc_getClass("UIColor") colorWithPatternImage:dk_image(u, goal / powf(l.light, g), g)] : dk_ui(c);
        pthread_mutex_lock(&g_lock); if (t[next].from) { CFRelease(t[next].from); [t[next].to release]; } t[next].from = (CGImageRef)CFRetain(i); t[next].to = [r retain]; next = (next + 1) & 7; pthread_mutex_unlock(&g_lock);
    }
    return [r CGColor];
}
CGColorRef dk_back(CGColorRef c) { return CGColorGetPattern(c) ? pattern(c) : mapped(0, c); }

// ---- what is behind a view
enum { MARK = 7, BACK = 8, DARK = 16, DRAWN = 32, DRAWN_DARK = 64, OWN = 7 << 8 };     // of a view: dk_mark's surface | its background colour is a light one | and is dark now | its text was drawn | as on a dark surface | the surface its drawRect: painted
static char k_state, k_back, k_was, k_now;                                 // state bits | the app's background colour | flat colour of a marked or painted view before and after
static int state(UIView *v) { return (int)(intptr_t)objc_getAssociatedObject(v, &k_state); }
static void set_state(UIView *v, int s) { objc_setAssociatedObject(v, &k_state, (id)(intptr_t)s, OBJC_ASSOCIATION_ASSIGN); }

struct facts { struct dk_class *e; char draws, stuff, guess; };            // of a class: its SURFACE line | has a drawRect: 1 = for a text or picture only, 2 = for anything, 3 = the app's own | its layer shows video, gradients, shapes | what the last one drawn has painted
static struct facts *facts(UIView *v) {
    static char key; static struct dk_class none; Class c = object_getClass(v); struct facts *f = (struct facts *)objc_getAssociatedObject((id)c, &key); if (f) return f;
    f = calloc(1, sizeof *f); for (Class k = c; k && !f->e; k = class_getSuperclass(k)) for (struct dk_class *e = &last_class; !f->e && e-- > &first_class;) if (!strcmp(e->name, class_getName(k))) f->e = e;
    if (!f->e) f->e = &none;
    static const char *const stuff[] = {"CAGradientLayer", "CAShapeLayer", "CATiledLayer", "CAEAGLLayer", "AVPlayerLayer", "AVCaptureVideoPreviewLayer"}; for (Class l = [c layerClass]; l; l = class_getSuperclass(l)) for (int i = 0; i < 6; i++) if (!strcmp(class_getName(l), stuff[i])) f->stuff = 1;
    SEL s = @selector(drawRect:); Method m = class_getInstanceMethod(c, s); Dl_info d; BOOL own = m && dladdr((void *)method_getImplementation(m), &d) && d.dli_fname && is_own(d.dli_fname);
    f->draws = own ? f->stuff ? 1 : 3 : !m || m == class_getInstanceMethod(objc_getClass("UIView"), s) ? 0 : [v isKindOfClass:objc_getClass("UILabel")] || [v isKindOfClass:objc_getClass("UIImageView")] ? 1 : 2;
    objc_setAssociatedObject((id)c, &key, (id)f, OBJC_ASSOCIATION_ASSIGN); return f;
}
int dk_draws_itself(UIView *v) { int d = facts(v)->draws; return d ? d - 1 : 0; }
static CGColorRef own_back(UIView *v);                                     // its background colour as it is in the layer

static BOOL covered(UIView *v) {                         // by a layer that somebody put into it without a view
    NSArray *a = [[v layer] sublayers]; NSUInteger n = [a count]; if (n <= [[v subviews] count]) return NO;
    CGRect b = [v bounds]; for (NSUInteger i = 0; i < n; i++) {
        CALayer *l = [a objectAtIndex:i]; CGRect f = [l frame]; if (f.size.width * f.size.height < b.size.width * b.size.height * .5f || [l isHidden] || [[l delegate] isKindOfClass:objc_getClass("UIView")]) continue;
        if ([l contents] || ([l backgroundColor] && CGColorGetAlpha([l backgroundColor]) >= .4f) || [l isKindOfClass:objc_getClass("CAGradientLayer")]) return YES;
    }
    return NO;
}
static int paints(UIView *v, BOOL drawn, CGColorRef *was, CGColorRef *now) {       // drawn: also what its drawRect: puts there
    int s = state(v), m = s & MARK; struct facts *f = facts(v); *was = *now = 0; if (!m && (m = f->e->ask ? f->e->ask(v, was, now) : f->e->surface)) return m;
    if (!m && drawn && f->draws > 1 && (m = s & OWN ? (s & OWN) >> 8 : f->guess) == DK_NONE) m = 0;
    if (m) { *was = (CGColorRef)objc_getAssociatedObject(v, &k_was); *now = (CGColorRef)objc_getAssociatedObject(v, &k_now); return m; }
    CGColorRef c = own_back(v); if (c && CGColorGetAlpha(c) >= .4f) { if (s & DARK) { *was = (CGColorRef)objc_getAssociatedObject(v, &k_back); *now = c; } return s & DARK ? DK_DARK : DK_KEEP; }
    if ([v isKindOfClass:objc_getClass("UIImageView")]) {
        UIImage *i = [(UIImageView *)v image]; if (!i) return DK_NONE;
        return dk_look(i).clear ? DK_NONE : objc_getAssociatedObject(i, k_dark) ? DK_DARK : DK_KEEP;
    }
    return f->stuff || (!f->draws && [[v layer] contents]) || covered(v) ? DK_KEEP : DK_NONE;
}
int dk_surface(UIView *v) { CGColorRef a, b; return paints(v, YES, &a, &b); }
static BOOL seen_there(UIView *v) { return ![v isHidden] && [v alpha] >= .4f; }
// The background of a table moves along while the table scrolls. A header or footer that is just coming in lies outside of it at first, but never will when it is seen.
// The rows of a picker are the same: they are drawn above or below their wheel, before they roll onto it.
@interface UIView (DKTable) - (UIView *)backgroundView; @end
static BOOL goes_along(UIView *up, UIView *x, float px) {
    if ([up isKindOfClass:objc_getClass("UITableView")]) return [up backgroundView] == x;
    CGRect f = [x frame]; return px >= f.origin.x && px <= f.origin.x + f.size.width && [x isKindOfClass:objc_getClass("_UIPickerWheelView")];
}
static int behind(UIView *v, BOOL own, UIView **who) {   // the nearest surface behind the middle of v, and the view that paints it (0 = nobody does)
    CGRect b = [v bounds]; CGPoint p = {b.origin.x + b.size.width / 2, b.origin.y + b.size.height / 2}; if (who) *who = 0;
    CGColorRef c, d; for (UIView *w = v, *up; w; w = up) {
        int s = w == v && !own ? DK_NONE : paints(w, w != v, &c, &d); if (s != DK_NONE) { if (who) *who = w; return s == DK_DARK ? s : DK_KEEP; }
        if (!(up = [w superview])) break;
        CGRect f = [w frame], q = [w bounds]; p.x += f.origin.x - q.origin.x; p.y += f.origin.y - q.origin.y;
        NSArray *all = [up subviews]; int at = (int)[all indexOfObjectIdenticalTo:w];
        for (int i = at - 1, n = 0; i >= 0; i--, n++) {                                            // what lies below it: the nearest eight and the lowest three
            if (n == 8 && i > 2) i = 2;
            UIView *x = [all objectAtIndex:i]; f = [x frame]; if (!seen_there(x)) continue;
            BOOL off = p.x < f.origin.x || p.y < f.origin.y || p.x > f.origin.x + f.size.width || p.y > f.origin.y + f.size.height; if (off && !goes_along(up, x, p.x)) continue;
            NSArray *in = [x subviews]; s = dk_surface(x); if (s != DK_NONE) { if (who) *who = x; return s == DK_DARK ? s : DK_KEEP; }
            q = [x bounds]; float px = p.x - f.origin.x + q.origin.x, py = p.y - f.origin.y + q.origin.y; if (off) { px = fminf(fmaxf(px, q.origin.x), q.origin.x + q.size.width); py = fminf(fmaxf(py, q.origin.y), q.origin.y + q.size.height); }
            for (int k = (int)[in count] - 1, z = 0; k >= 0 && z < 8; k--, z++) {
                UIView *y = [in objectAtIndex:k]; CGRect g = [y frame]; if (!seen_there(y) || px < g.origin.x || py < g.origin.y || px > g.origin.x + g.size.width || py > g.origin.y + g.size.height) continue;
                s = dk_surface(y); if (s != DK_NONE) { if (who) *who = y; return s == DK_DARK ? s : DK_KEEP; }
            }
        }
    }
    return DK_KEEP;
}
static BOOL raised(UIView *v) { UIImage *i = [v isKindOfClass:objc_getClass("UIImageView")] ? [(UIImageView *)v image] : 0; return i && objc_getAssociatedObject(i, k_dark) && dk_look(i).light > .2f; }
int dk_on_dark(UIView *v) { UIView *who; return pthread_main_np() ? behind(v, YES, &who) == DK_DARK ? 1 + (who && raised(who)) : 0 : (state(v) & DRAWN_DARK) != 0; }      // on other threads (WebKit's) views may be changing: there the last answer counts
static BOOL leave_it(UIView *v) { int m = state(v) & MARK; struct dk_class *e = facts(v)->e; CGColorRef a, b; return (m ? m : e->ask ? e->ask(v, &a, &b) : e->surface) == DK_LEAVE; }
#ifdef DK_BENCH
extern int printf(const char *, ...);
void dk_explain(UIView *v) {                             // for the test bench: what is behind it, and who says so
    UIView *who, *up = v; int d = dk_on_dark(v); behind(v, YES, &who); CGRect f = [v frame]; printf("why %s %.0f,%.0f %.0fx%.0f on_dark=%d by %s state=%x light=%.2f :", class_getName(object_getClass(v)), f.origin.x, f.origin.y, f.size.width, f.size.height, d, who ? class_getName(object_getClass(who)) : "nobody", state(v), who && [who isKindOfClass:objc_getClass("UIImageView")] ? dk_look([(UIImageView *)who image]).light : 0);
    static const char *const n[] = {"auto", "none", "KEEP", "DARK", "LEAVE"}; for (int i = 0; up && i < 6; i++, up = [up superview]) printf(" %s=%s", class_getName(object_getClass(up)), n[dk_surface(up)]); printf("\n");
}
int dk_stale(UIView *v) { int s = state(v); return (s & DRAWN) && !dk_on_dark(v) != !(s & DRAWN_DARK); }      // the same: drawn for another ground than it has now
#endif
BOOL dk_left_alone(UIView *v) { for (; v; v = [v superview]) if (leave_it(v)) return YES; return NO; }
static void ask_again(void *v) { dk_drawn(v, NO); dk_refresh(v); [(id)v release]; }
void dk_drawn(UIView *v, BOOL dark) {
    int s = state(v), n = (s & ~(DRAWN | DRAWN_DARK)) | DRAWN | (dark ? DRAWN_DARK : 0); if (pthread_main_np()) { if (n != s) set_state(v, n); }
    else if (!(s & DRAWN)) dispatch_async_f(dispatch_get_main_queue(), [v retain], ask_again);
}

// ---- background colours
extern bool CGColorEqualToColor(CGColorRef, CGColorRef);
CGColorRef dk_was(UIView *v) { return state(v) & BACK ? (CGColorRef)objc_getAssociatedObject(v, &k_back) : own_back(v); }
HOOK(CGColorRef, get, "UIView", "_backgroundCGColor", "^{CGColor}@:") { return state(self) & BACK ? (CGColorRef)objc_getAssociatedObject(self, &k_back) : old_get(self, _cmd); }     // the app's getters get their own colour back
static CGColorRef own_back(UIView *v) { return old_get ? old_get(v, @selector(_backgroundCGColor)) : 0; }
static void (*old_set)(id, SEL, CGColorRef, id);
static BOOL near(CGColorRef a, CGColorRef b) { float x[4], y[4]; if (!dk_parts(a, x) || !dk_parts(b, y)) return NO; for (int i = 0; i < 4; i++) if (fabsf(x[i] - y[i]) > .06f) return NO; return YES; }

static CGColorRef choose(UIView *v, CGColorRef was, BOOL leave) {     // what the light colour `was` becomes in this place
    if (leave) return was;
    CGRect b = [v bounds]; float thin = fminf(b.size.width, b.size.height); UIView *who; BOOL dark = behind(v, NO, &who) == DK_DARK;
    if (who && !dark && (thin <= 12 || CGColorGetAlpha(was) < .4f || [v isKindOfClass:objc_getClass("UILabel")])) return was;       // labels, small and nearly clear things go with what they lie on
    if (thin > 0 && thin <= 1.5f) return dk_line(was);
    if (dark) {                                                                                         // had the colour of what is behind it: still has
        CGColorRef then, now; paints(who, YES, &then, &now); if (then && now && near(was, then)) return now;
    }
    return dk_back(was);
}
static void paint(UIView *v, CGColorRef was, id name, BOOL leave) {
    int s = state(v) & ~(BACK | DARK); CGColorRef n = choose(v, was, leave); set_state(v, s); old_set(v, @selector(_setBackgroundCGColor:withSystemColorName:), n, name);
    objc_setAssociatedObject(v, &k_back, (id)was, OBJC_ASSOCIATION_RETAIN); set_state(v, s | BACK | (n != was ? DARK : 0));
}
static void above(UIView *v, CGRect f, UIView *up, BOOL all);
static void settle(UIView *v, BOOL leave) {
    CGColorRef was = (CGColorRef)objc_getAssociatedObject(v, &k_back); UIView *up; if (CGColorEqualToColor(choose(v, was, leave), own_back(v))) return;
    paint(v, was, [v _backgroundColorSystemColorName], leave); if ((up = [v superview]) && [v window]) above(v, [v frame], up, NO);
}
void dk_settle(UIView *v) { if (state(v) & BACK) settle(v, dk_left_alone(v)); }      // just before v is drawn: now everything around it has its place
static BOOL store(UIView *v);
static BOOL dark_itself(UIView *v) { float k[4]; CGColorRef c = own_back(v); return c && dk_parts(c, k) && k[3] > .9f && k[0] * .299f + k[1] * .587f + k[2] * .114f < .35f; }      // by its own colour
static void check(UIView *v, BOOL leave) {               // are the answers still right for v and everything in it?
    int s = state(v); leave = leave || leave_it(v);
    if (s & BACK) settle(v, leave);
    if (dk_is_page(v)) dk_page_ground(v, !leave && (dk_on_dark(v) || (store(v) && dark_itself(v)))); else if (s & DRAWN && !dk_on_dark(v) != !(s & DRAWN_DARK)) {
        UIImageView *i = [v isKindOfClass:objc_getClass("UIImageView")] ? (UIImageView *)v : 0; if (!i) [v setNeedsDisplay]; else { if ([i isAnimating]) { [i stopAnimating]; [i startAnimating]; } [i _updateState]; }
    }
    NSArray *a = [v subviews]; for (NSUInteger i = 0, n = [a count]; i < n; i++) check([a objectAtIndex:i], leave);
}
static BOOL apart(CGRect a, CGRect b) { return a.origin.x >= b.origin.x + b.size.width || b.origin.x >= a.origin.x + a.size.width || a.origin.y >= b.origin.y + b.size.height || b.origin.y >= a.origin.y + a.size.height; }
static void above(UIView *v, CGRect f, UIView *up, BOOL all) {     // the same for what lies on the area f of v in this superview, or may have done so before (all)
    int leave = -1; CGRect g; NSArray *a = [up subviews]; NSUInteger i = all ? 0 : [a indexOfObjectIdenticalTo:v] + 1, n = [a count];
    for (; i < n; i++) {
        UIView *x = [a objectAtIndex:i]; g = [x frame]; if (x == v || (g.size.width && g.size.height && apart(f, g))) continue;       // subviews of an empty one may still be there
        if (leave < 0) leave = dk_left_alone(up); check(x, leave);
    }
    if ((v = [up superview]) && dk_surface(up) == DK_NONE) {                      // it shows through: behind() looks at the views in a neighbour, too
        CGRect o = [up frame], b = [up bounds]; f.origin.x += o.origin.x - b.origin.x; f.origin.y += o.origin.y - b.origin.y; above(up, f, v, NO);
    }
}
void dk_refresh(UIView *v) { UIView *up = [v superview]; if (pthread_main_np()) { check(v, dk_left_alone(up)); if (up) above(v, [v frame], up, NO); } }
static BOOL flat(UIView *v, CGColorRef was, CGColorRef now) {       // remembers the two colours; YES if they are new
    CGColorRef o = (CGColorRef)objc_getAssociatedObject(v, &k_now); if (o == now || (o && now && CGColorEqualToColor(o, now))) return NO;
    objc_setAssociatedObject(v, &k_was, (id)was, OBJC_ASSOCIATION_RETAIN); objc_setAssociatedObject(v, &k_now, (id)now, OBJC_ASSOCIATION_RETAIN); return YES;
}
void dk_mark(UIView *v, int surface, CGColorRef was, CGColorRef now) {
    int s = state(v); if (!flat(v, was, now) && (s & MARK) == surface) return;
    set_state(v, (s & ~MARK) | surface); if ([v window]) dk_refresh(v);
}
void dk_painted(UIView *v, int surface, CGColorRef was, CGColorRef now) {      // labels on the first view of a class are drawn before the view has shown what it paints; later ones go by the one before
    int s = state(v), old = (s & OWN) >> 8; if (s & MARK) return;
    struct facts *f = facts(v); if (!old) old = f->guess ? f->guess : DK_NONE; f->guess = surface;
    BOOL other = flat(v, was, now); set_state(v, (s & ~OWN) | surface << 8); if ((other || old != surface) && [v window]) dk_refresh(v);
}
HOOK(void, set, "UIView", "_setBackgroundCGColor:withSystemColorName:", "v@:^{CGColor}@", CGColorRef c, id name) {
    int s = state(self), old = [self window] ? dk_surface(self) : 0; BOOL light = c && dk_back(c) != c;
    if (light) paint(self, c, name, dk_left_alone(self)); else { if (s & BACK) { set_state(self, s & ~(BACK | DARK)); objc_setAssociatedObject(self, &k_back, 0, OBJC_ASSOCIATION_RETAIN); } old_set(self, _cmd, c, name); }
    if (old && dk_surface(self) != old) dk_refresh(self);
}
HOOK(void, moved, "UIView", "_postMovedFromSuperview:", "v@:@", UIView *from) {
    old_moved(self, _cmd, from); if (!pthread_main_np()) return;
    if ([self window]) dk_refresh(self);
    if (from && from != [self superview] && [from window]) above(self, [self frame], from, YES);
}
static void appears(UIView *v) { UIView *up; if ([v window] && pthread_main_np() && (up = [v superview])) above(v, [v frame], up, NO); }
HOOK(void, hide, "UIView", "setHidden:", "v@:c", BOOL h) { BOOL was = seen_there(self); old_hide(self, _cmd, h); if (seen_there(self) != was) appears(self); }
HOOK(void, fade, "UIView", "setAlpha:", "v@:f", float a) { BOOL was = seen_there(self); old_fade(self, _cmd, a); if (seen_there(self) != was) appears(self); }
static void reordered(UIView *up, UIView *v) { if ([v superview] == up && [up window] && pthread_main_np()) { check(v, dk_left_alone(up)); above(v, [v frame], up, YES); } }
HOOK(void, again, "UIView", "_addSubview:positioned:relativeTo:", "v@:@i@", UIView *v, int where, id to) { BOOL same = [v superview] == self; old_again(self, _cmd, v, where, to); if (same) reordered(self, v); }
HOOK(void, front, "UIView", "bringSubviewToFront:", "v@:@", UIView *v) { NSArray *a = [self subviews]; NSUInteger n = [a count]; BOOL is = n && [a objectAtIndex:n - 1] == v; old_front(self, _cmd, v); if (!is) reordered(self, v); }
HOOK(void, rear, "UIView", "sendSubviewToBack:", "v@:@", UIView *v) { old_rear(self, _cmd, v); reordered(self, v); }
HOOK(void, swapped, "UIView", "exchangeSubviewAtIndex:withSubviewAtIndex:", "v@:ii", int i, int j) {
    old_swapped(self, _cmd, i, j); NSArray *a = [self subviews]; int n = (int)[a count]; if (i < n && j < n) { reordered(self, [a objectAtIndex:i]); reordered(self, [a objectAtIndex:j]); }
}
HOOK(void, image, "UIImageView", "setImage:", "v@:@", UIImage *i) { BOOL other = [self image] != i; old_image(self, _cmd, i); if (other && [self window]) dk_refresh(self); }

HOOK(UIImage *, show, "UIImageView", "_cachedPretiledImageForImage:", "@@:@", UIImage *i) {              // asked for each picture it shows and each frame of an animation; nil = i itself
    UIImage *o = old_show(self, _cmd, i), *g = i && !o ? dk_glyph(i) : i; if (g == i) return o;
    BOOL dark = dk_on_dark(self); dk_drawn(self, dark); return dark ? g : o;                             // arrows, check marks, icons in one dark colour
}

// A web page on its own paper is content. A transparent one is text on what is behind it; text views and fields being edited have such a page inside, too.
// The pages of the App Store and the iTunes Store are the app itself, though they come from Apple's servers. Some have a dark ground of their own, for the
// colours of one app. For those Apple sends white text on boxes that are light, which nobody can read, so there the boxes get dark as well.
static BOOL store(UIView *v) { Class c = objc_getClass("SUWebView"); for (int i = 0; c && v && i < 3; i++, v = [v superview]) if ([v isKindOfClass:c]) return YES; return NO; }
static int page(UIView *v, CGColorRef *was, CGColorRef *now) { return [(UIWebTiledView *)v tilesOpaque] && !store(v) ? DK_LEAVE : DK_AUTO; }
static int web(UIView *v, CGColorRef *was, CGColorRef *now) { return [[v layer] isOpaque] && !store(v) ? DK_LEAVE : DK_AUTO; }
SURFACE_BY("UIWebDocumentView", page) SURFACE_BY("UIWebView", web) SURFACE("MKMapView", DK_LEAVE) SURFACE("UIStatusBar", DK_LEAVE)
SURFACE("UIKeyboard", DK_LEAVE) SURFACE("UIKeyboardLayout", DK_LEAVE) SURFACE("UIAlertView", DK_LEAVE) SURFACE("UIActionSheet", DK_LEAVE) SURFACE("UIPickerView", DK_LEAVE) SURFACE("UISwitch", DK_LEAVE)
SURFACE("UITableViewCellSelectedBackground", DK_NONE)
HOOK(UIView *, cursor, "UITextSelectionView", "caretView", "@@:") { UIView *v = old_cursor(self, _cmd); if (v && !leave_it(v)) dk_mark(v, DK_LEAVE, 0, 0); return v; }     // its colour is that of the letters, not that of a ground

__attribute__((constructor)) static void start(void) {
    if (!wanted()) return;
    for (struct dk_swap *w = &first_swap; w < &last_swap; w++) *(void **)w->old = dlsym(RTLD_DEFAULT, w->name + 1);
    for (void (*const *f)(void) = &first_start; f < &last_start; f++) (*f)();
    hook_all(0); _dyld_register_func_for_add_image(image_added); g_running = YES;
}
