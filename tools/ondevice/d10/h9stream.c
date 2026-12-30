/* h9stream: runs one camera with iOS 10's camera library for HDISP.mediacapture (h6isp_mediacapture.c), which iOS 6 loads.
 * One process for each time the camera is on. When something goes wrong it ends, and the plug-in starts it again, more careful.
 *   h9stream CAMERA CARE WIDTH HEIGHT PHOTO_WIDTH PHOTO_HEIGHT SHARED    requests on file 0, SHARED bytes of memory as file 1
 *   h9stream t BRIGHTNESS                                                only the light, new levels on file 0, until it is closed */
#include <CoreMedia/CoreMedia.h>
#include <CoreVideo/CoreVideo.h>
#include <dlfcn.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <unistd.h>
#include "../helper64.h"
#include "camera.h"
#include "draw.h"

#ifndef CAMERA_LIBRARY
#define CAMERA_LIBRARY "/System/Library/MediaCapture/H9ISP.mediacapture"
#endif

typedef struct __attribute__((packed)) {
    uint32_t version;
    uint64_t size;
    void *reserved[4];
    OSStatus (*copy)(CFTypeRef, CFStringRef, CFAllocatorRef, void *);
    OSStatus (*set)(CFTypeRef, CFStringRef, CFTypeRef);
} Base;
typedef struct __attribute__((packed)) {
    uint32_t version;
    OSStatus (*start)(CFTypeRef), (*stop)(CFTypeRef);
} Stream;
typedef struct { uint64_t version; const Base *base; const Stream *stream; } Table;

static CFTypeRef camera;
static const Base *base;
static CMBufferQueueRef pictures;
static bool rear, plain;               /* plain: only what every version of this program did */
static float torch;
static uint32_t held;
static double kept[2] = {1, 1};        /* how much of the camera's picture the preview shows */
static CameraReport report = {4, 1, -1, 0, 1, 0, 0, 0};
static CMTime taken;

/* The library's names are variables of other libraries, called kFigCapture... */
static CFStringRef name(const char *what) {
    char full[128];
    snprintf(full, sizeof full, "kFigCapture%s", what);
    CFStringRef *value = dlsym(RTLD_DEFAULT, full);
    if (!value || !*value) fprintf(stderr, "h9stream: no %s\n", full);
    return value ? *value : NULL;
}
/* Takes over value. A setting this camera doesn't know is no reason to stop. */
static OSStatus set(const char *what, CFTypeRef value) {
    char full[96];
    snprintf(full, sizeof full, "StreamProperty_%s", what);
    CFStringRef key = name(full);
    OSStatus error = key && value ? base->set(camera, key, value) : -1;
    if (error) fprintf(stderr, "h9stream: %s failed (%d)\n", what, (int)error);
    if (value) CFRelease(value);
    return error;
}
static CFTypeRef word(const char *what) {
    CFStringRef value = name(what);
    return value ? CFRetain(value) : NULL;
}
static CFNumberRef number(int32_t n) { return CFNumberCreate(NULL, kCFNumberSInt32Type, &n); }
static CFDictionaryRef numbers(int count, const char *const *names, const int32_t *values) {
    CFMutableDictionaryRef d = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    for (int i = 0; i < count; i++) {
        CFStringRef key = name(names[i]);
        CFNumberRef n = number(values[i]);
        if (key) CFDictionarySetValue(d, key, n);
        CFRelease(n);
    }
    return d;
}
static void set_torch(float level) { set("TorchLevel", CFNumberCreate(NULL, kCFNumberFloat32Type, &level)); }
static void set_rate(uint32_t least, uint32_t most) {
    if (most && most < 1000) set("MaximumFrameRate", number(most));
    if (least && least < 1000) set("MinimumFrameRate", number(least));
}
static void hold(uint32_t what) {
    if ((what ^ held) & 1) {
        set(what & 1 ? "LockAENow" : "UnlockAENow", CFRetain(kCFBooleanTrue));
        /* Otherwise single parts still get brighter and darker, and a panorama gets stripes. */
        set(what & 1 ? "LockLTMNow" : "UnlockLTMNow", CFRetain(kCFBooleanTrue));
    }
    if ((what ^ held) & 2) set(what & 2 ? "LockAWBNow" : "UnlockAWBNow", CFRetain(kCFBooleanTrue));
    held = what;
}
/* A part of the preview becomes the same part of the camera's picture. */
static bool set_window(const char *what, const CameraRequest *r) {
    static const char *const names[] = {"PropertyValue_hStart", "PropertyValue_vStart", "PropertyValue_width", "PropertyValue_height",
                                        "PropertyValue_weight"};
    int32_t v[] = {r->a >> 16, r->a & 0xffff, r->b >> 16, r->b & 0xffff, 1};
    if (!v[2] || !v[3] || v[0] + v[2] > 1000 || v[1] + v[3] > 1000) return false;
    for (int i = 0; i < 2; i++) v[i] = lround(500 + (v[i] - 500) * kept[i]), v[i + 2] = fmax(1, floor(v[i + 2] * kept[i]));
    return !set(what, numbers(5, names, v));
}

static bool receive(void *to, size_t bytes) {
    for (char *p = to; bytes;) {
        ssize_t n = read(0, p, bytes);
        if (n <= 0) return false;
        p += n, bytes -= n;
    }
    return true;
}
static bool send_all(const void *from, size_t bytes) {
    for (const char *p = from; bytes;) {
        ssize_t n = write(0, p, bytes);
        if (n <= 0) return false;
        p += n, bytes -= n;
    }
    return true;
}
static bool hung_up(void) {
    struct pollfd p = {0, POLLIN, 0};
    return poll(&p, 1, 0) > 0 && p.revents & (POLLHUP | POLLERR | POLLNVAL);
}

static CMTime now(void) { return CMClockGetTime(CMClockGetHostTimeClock()); }
static double since(CMTime then) { return CMTimeGetSeconds(CMTimeSubtract(now(), then)); }
static double about(CFDictionaryRef d, CFStringRef key, double missing) {
    CFTypeRef n = CFDictionaryGetValue(d, key);
    if (n && CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberDoubleType, &missing);
    return missing;
}
static bool yes(CFDictionaryRef d, CFStringRef key) {
    CFTypeRef b = CFDictionaryGetValue(d, key);
    return b && CFGetTypeID(b) == CFBooleanGetTypeID() && CFBooleanGetValue(b);
}
static void read_report(CMSampleBufferRef picture, bool more) {
    CFStringRef key = name("SampleBufferAttachmentKey_MetadataDictionary");
    CFDictionaryRef d = key ? CMGetAttachment(picture, key, NULL) : NULL;
    CameraReport *r = &report, old = *r;
    taken = CMSampleBufferGetPresentationTimeStamp(picture);
    if (!d) return;
    r->focus_status = about(d, CFSTR("AFStatus"), 4);
    r->focus_stable = about(d, CFSTR("AFStable"), 1);
    r->focus_position = about(d, CFSTR("CurrentFocusPosition"), -1);
    /* iOS 6 calculates with 32 bits and expects smaller sharpness values. */
    r->focus_score = fmin(about(d, CFSTR("AverageFocusScore"), 0) / 64, 50000000);
    r->exposure_ready = about(d, CFSTR("AEStable"), 1) || about(d, CFSTR("AELimitsReached"), 0);
    r->iso = about(d, CFSTR("ISOSpeedRating"), 0);
    r->exposure_us = about(d, CFSTR("ExposureTime"), 0) * 1e6;
    r->skew_us = about(d, CFSTR("RollingShutterSkew"), 0);
    r->locked = yes(d, CFSTR("AELocked")) | yes(d, CFSTR("AWBLocked")) << 1 | yes(d, CFSTR("DynamicToneCurveLocked")) << 2 |
                (yes(d, CFSTR("LTMLocked")) || !about(d, CFSTR("LTMEnabled"), 0)) << 3;
    /* Of the pictures a scan went through unseen the sharpest one counts. */
    if (more && old.focus_status == 2 && r->focus_status == 2 && old.focus_stable &&
        (!r->focus_stable || old.focus_score > r->focus_score)) {
        r->focus_stable = 1;
        r->focus_position = old.focus_position;
        r->focus_score = old.focus_score;
    }
}
static CMSampleBufferRef waiting(void) { return (CMSampleBufferRef)CMBufferQueueDequeueAndRetain(pictures); }
/* The next picture. One more may stay for later, so that a short delay doesn't cost any; older ones are skipped.
 * None within two seconds: this way of using the camera doesn't work. */
static CMSampleBufferRef next_picture(void) {
    CMTime start = now();
    CMSampleBufferRef picture, newer;
    while (!(picture = waiting())) {
        if (hung_up() || since(start) > 2) return NULL;
        usleep(2000);
    }
    read_report(picture, false);
    while (CMBufferQueueGetBufferCount(pictures) > 1 && (newer = waiting())) {
        CFRelease(picture);
        read_report(picture = newer, true);
    }
    return picture;
}
/* After the light went on, the exposure has to follow. */
static bool settle(void) {
    CMTime start = now();
    for (int i = 0; i < 6 || (!report.exposure_ready && since(start) < 1); i++) {
        CMSampleBufferRef picture = next_picture();
        if (!picture) return false;
        CFRelease(picture);
    }
    return true;
}

/* The planes of a picture, NULL if it isn't one of the two kinds the camera makes. */
static const Colours *look_at(CVPixelBufferRef p, Frame *f) {
    OSType type = CVPixelBufferGetPixelFormatType(p);
    if (CVPixelBufferGetPlaneCount(p) != 2 || (type != '420v' && type != '420f')) return NULL;
    *f = (Frame){CVPixelBufferGetBaseAddressOfPlane(p, 0), CVPixelBufferGetBaseAddressOfPlane(p, 1), CVPixelBufferGetBytesPerRowOfPlane(p, 0),
                 CVPixelBufferGetBytesPerRowOfPlane(p, 1), CVPixelBufferGetWidth(p) & ~1u, CVPixelBufferGetHeight(p) & ~1u};
    if (!f->y || !f->colour || f->width < 64 || f->height < 64 || f->width > DRAW_MAX || f->height > DRAW_MAX ||
        f->y_row < f->width || f->colour_row < f->width) return NULL;
    CFTypeRef matrix = CVBufferGetAttachment(p, kCVImageBufferYCbCrMatrixKey, NULL);
    if (type == '420f') return &FULL_601;
    return matrix && CFEqual(matrix, kCVImageBufferYCbCrMatrix_ITU_R_601_4) ? &VIDEO_601 : &VIDEO_709;
}

static void serve(uint32_t width, uint32_t height, uint32_t photo_width, uint32_t photo_height, uint8_t *memory, bool shared) {
    uint8_t *photo_memory = memory + camera_preview_bytes(width, height);
    unsigned bright = 255;
    for (CameraRequest r; receive(&r, sizeof r);) {
        bool photo = false, flash = false;
        switch (r.what) {
        case CAMERA_TORCH:
            torch = r.a > 1000 ? 1 : r.a * .001f;
            if (rear) set_torch(torch);
            break;
        case CAMERA_SPOT:
            if (rear) set_window("AFWindowParams", &r);
            break;
        case CAMERA_METER:
            /* A small part counts alone, the usual large one like in iOS 10. */
            if (!plain && set_window("AEWindowParams", &r))
                set("AEMeteringMode", word((r.b >> 16) * (r.b & 0xffff) < 500000 ? "StreamPropertyValue_MeteringModeSpot"
                                                                                 : "StreamPropertyValue_MeteringModeSceneDynamic"));
            break;
        case CAMERA_HOLD:
            if (!plain) hold(r.a);
            break;
        case CAMERA_RATE:
            if (!plain) set_rate(r.a, r.b);
            break;
        case CAMERA_FOCUS:
            if (rear) set("AutoFocusNow", CFRetain(kCFBooleanTrue));
            break;
        case CAMERA_FLASH: flash = rear; photo = true; break;
        case CAMERA_AUTO: flash = rear && bright < 65; photo = true; break;
        case CAMERA_PHOTO: photo = true; break;
        case CAMERA_PICTURE: break;
        default: return;
        }
        if (!photo && r.what != CAMERA_PICTURE && r.what != CAMERA_FOCUS) {
            if (!send_all(&r, sizeof r)) return;
            continue;
        }

        uint32_t keep = held;
        if (flash) {
            hold(held & ~1u);
            set_torch(1);
            if (!settle()) return;
        }
        CMSampleBufferRef picture = next_picture();
        if (flash) {
            set_torch(torch);
            hold(keep);
        }
        if (!picture) return;
        CVPixelBufferRef pixels = CMSampleBufferGetImageBuffer(picture);
        Frame f;
        const Colours *colours = NULL;
        photo = photo && photo_width;
        if (pixels && !CVPixelBufferLockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly)) {
            if ((colours = look_at(pixels, &f))) {
                draw(&f, colours, memory, width, height);
                if (photo) draw(&f, colours, photo_memory, photo_width, photo_height);
                draw_kept(&f, width, height, kept);
                bright = brightness(&f);
            }
            CVPixelBufferUnlockBaseAddress(pixels, kCVPixelBufferLock_ReadOnly);
        }
        CFRelease(picture);
        if (!colours) return;
        double age = since(taken);
        report.age_us = age > 0 && age < .5 ? age * 1e6 : 0;
        CameraAnswer a = {r.what, width, height, photo ? photo_width : 0, photo ? photo_height : 0, shared, report};
        if (!send_all(&a, sizeof a) || (!shared && (!send_all(memory, 4 * width * height) ||
                                                    (photo && !send_all(photo_memory, 4 * photo_width * photo_height))))) return;
    }
}
static void light_up(void) {
    struct pollfd p = {0, POLLIN, 0};
    CMSampleBufferRef picture;
    uint32_t level[16];
    set_torch(torch);
    for (;;) {
        while ((picture = waiting())) CFRelease(picture);
        if (poll(&p, 1, 33) < 1) continue;
        ssize_t bytes = read(0, level, sizeof level);
        if (bytes < (ssize_t)sizeof *level) return;
        set_torch(torch = fmin(level[bytes / sizeof *level - 1], 1000) * .001f);     /* of several the last one counts */
    }
}

/* The camera library's list of formats belongs to the sensor. Rear: 0 = 4032x3024, 1 = 1440x1080, 3 = 1024x768, 8 = 1920x1080,
 * 10 = 1920x1080 with up to 30 pictures per second, 12 = 1280x720. Front: 4 and 10 = 1440x1080, 5 = 1024x768, 7 = 1920x1080,
 * 8 = 1280x720. */
static int choose(int care, uint32_t width, uint32_t height) {               /* the larger one of preview and photo */
    bool wide = width * 2 > height * 3, simple = care == CAMERA_SIMPLE;
    if (care == CAMERA_PLAIN) return rear ? 3 : 5;
    if (rear && width > (wide ? 1920 : 1440)) return 0;
    if (rear) return wide ? (width > 1280 ? (simple ? 8 : 10) : (simple ? 10 : 12)) : width > 1024 && !simple ? 1 : 3;
    return wide ? (width > 1280) != simple ? 7 : 8 : width > 1024 ? (simple ? 4 : 10) : 5;
}
static void set_up(int care, uint32_t width, uint32_t height, uint32_t photo_width, uint32_t photo_height) {
    static const char *const size[] = {"StreamPropertyValue_OutputWidth", "StreamPropertyValue_OutputHeight"};
    uint32_t w = photo_width > width ? photo_width : width, h = photo_width > width ? photo_height : height;
    int format = choose(care, w, h);
    bool own_size = care == CAMERA_BEST && rear && !format;
    Frame f = {.width = own_size ? w : 4, .height = own_size ? h : 3};
    if (rear ? format >= 8 : format == 7 || format == 8) f.width = 16, f.height = 9;
    draw_kept(&f, width, height, kept);                           /* a window can come before the first picture */
    set("FormatIndex", number(format));
    if ((plain = care == CAMERA_PLAIN)) return;
    if (own_size) set("AlternateOutputSize", numbers(2, size, (int32_t[]){w, h}));
    set("ColorRange", word("PropertyValue_ColorRangeFull"));
}

int main(int argc, char **argv) {
    const char *libraries[] = {"/usr/lib/libMobileGestalt.dylib", "/System/Library/Frameworks/MediaToolbox.framework/MediaToolbox", CAMERA_LIBRARY};
    bool light = argc == 3 && !strcmp(argv[1], "t");
    uint32_t v[7] = {0};
    if (!light && argc != 8) return 2;
    for (int i = 0; i < 7 && !light; i++) v[i] = strtoul(argv[i + 1], NULL, 10);
    rear = !v[0];
    if (light) torch = fmin(strtoul(argv[2], NULL, 10), 1000) * .001f;
    else if (v[0] > 1 || v[1] > CAMERA_PLAIN || v[2] < 32 || v[3] < 32 || (v[2] | v[3] | v[4] | v[5]) & 1 || v[2] > DRAW_MAX || v[3] > DRAW_MAX ||
             v[4] > DRAW_MAX || v[5] > DRAW_MAX || !v[4] != !v[5]) return 2;

    size_t bytes = camera_preview_bytes(v[2], v[3]) + 4 * v[4] * v[5];
    void *memory = v[6] >= bytes ? mmap(NULL, v[6], PROT_READ | PROT_WRITE, MAP_SHARED, 1, 0) : MAP_FAILED;
    bool shared = memory != MAP_FAILED;
    if (!light && !shared && !(memory = malloc(bytes))) return 1;
    dup2(2, 1);                                                   /* what the library says must not get into the pictures */
    signal(SIGPIPE, SIG_IGN);
    prepare();

    for (int i = 0; i < 3; i++)
        if (!dlopen(libraries[i], RTLD_NOW | RTLD_GLOBAL)) return fprintf(stderr, "h9stream: %s\n", dlerror()), 1;
    OSStatus (*create)(CFAllocatorRef, CFDictionaryRef, CFTypeRef *) = dlsym(RTLD_DEFAULT, "H9ISPCaptureDeviceCreate");
    const Table *(*table)(CFTypeRef) = dlsym(RTLD_DEFAULT, "CMBaseObjectGetVTable");
    CFTypeRef device = NULL;
    CFArrayRef cameras = NULL;
    CFStringRef list = name("DeviceProperty_StreamArray"), queue = name("StreamProperty_BufferQueue");
    if (!create || !table || !list || !queue || create(NULL, NULL, &device) || !device) return 3;
    const Table *t = table(device);
    if (!t->base || t->base->version != 1 || t->base->size != 232 || t->base->copy(device, list, NULL, &cameras) || !cameras ||
        CFArrayGetCount(cameras) <= (CFIndex)v[0]) return 3;
    camera = CFArrayGetValueAtIndex(cameras, v[0]);
    t = table(camera);
    if (!t->base || !t->stream || t->stream->version != 2 || (base = t->base)->copy(camera, queue, NULL, &pictures) || !pictures) return 4;
    set_up(light ? CAMERA_PLAIN : v[1], v[2], v[3], v[4], v[5]);
    if (t->stream->start(camera)) return 5;
    if (light) light_up();
    else serve(v[2], v[3], v[4], v[5], memory, shared);
    shutdown(0, SHUT_RDWR);                                       /* the plug-in needn't wait for a camera that hangs */
    if (rear) set_torch(0);
    t->stream->stop(camera);
    CFRelease(pictures), CFRelease(cameras), CFRelease(device);
    return 0;
}
