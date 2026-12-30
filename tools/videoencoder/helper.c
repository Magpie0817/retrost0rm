/* skeuse_videoenc: compresses the pictures of one encoder session of iOS 6 with iOS 10's encoder, that is with the video chip.
 * The plug-in (plugin.c) starts it with a socket as file 0 and the pictures' shared memory as file 1. When something goes wrong
 * it simply ends: the plug-in keeps the pictures that aren't done and starts it again. */
#include <VideoToolbox/VideoToolbox.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <pthread.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>
#include "protocol.h"

static VTCompressionSessionRef session;
static pthread_mutex_t writing = PTHREAD_MUTEX_INITIALIZER;
static uint8_t described[1024];
static uint32_t described_bytes;

static void read_all(void *to, size_t bytes) {
    for (char *p = to; bytes;) {
        ssize_t n = read(0, p, bytes);
        if (n <= 0) _exit(0);
        p += n, bytes -= n;
    }
}
static void write_all(const void *from, size_t bytes) {
    for (const char *p = from; bytes;) {
        ssize_t n = write(0, p, bytes);
        if (n <= 0) _exit(0);
        p += n, bytes -= n;
    }
}
static void answer(int32_t kind, uint32_t number, OSStatus error) {
    Answer a = {.kind = kind, .number = number, .error = error};
    pthread_mutex_lock(&writing);
    write_all(&a, sizeof a);
    pthread_mutex_unlock(&writing);
}
static void fail(OSStatus error) { answer(FAILED, 0, error); _exit(1); }

static void coded(void *context, void *number, OSStatus error, VTEncodeInfoFlags flags, CMSampleBufferRef sample) {
    Answer a = {.kind = CODED, .number = (uint32_t)(uintptr_t)number};
    const uint8_t *avcc = NULL;
    if (error) fail(error);
    if (!sample || flags & kVTEncodeInfo_FrameDropped) return answer(CODED, a.number, 0);
    CFArrayRef list = CMSampleBufferGetSampleAttachmentsArray(sample, false);
    CFDictionaryRef about = list && CFArrayGetCount(list) ? CFArrayGetValueAtIndex(list, 0) : NULL;
    a.key = !about || CFDictionaryGetValue(about, kCMSampleAttachmentKey_NotSync) != kCFBooleanTrue;
    CFDictionaryRef atoms = CMFormatDescriptionGetExtension(CMSampleBufferGetFormatDescription(sample),
                                                            kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms);
    CFDataRef data = atoms ? CFDictionaryGetValue(atoms, CFSTR("avcC")) : NULL;
    CMBlockBufferRef block = CMSampleBufferGetDataBuffer(sample);
    if (!data || !block || CFDataGetLength(data) > (CFIndex)sizeof described) return fail(kVTParameterErr);
    avcc = CFDataGetBytePtr(data);
    a.description = CFDataGetLength(data), a.data = CMBlockBufferGetDataLength(block);
    pthread_mutex_lock(&writing);
    if (a.description == described_bytes && !memcmp(avcc, described, described_bytes)) a.description = 0;
    else memcpy(described, avcc, described_bytes = a.description);
    write_all(&a, sizeof a);
    write_all(avcc, a.description);
    for (size_t at = 0, piece; at < a.data; at += piece) {
        char *part;
        if (CMBlockBufferGetDataPointer(block, at, &piece, NULL, &part) || !piece) _exit(1);
        write_all(part, piece);
    }
    pthread_mutex_unlock(&writing);
}

static OSStatus set_new(CFStringRef key, CFTypeRef value) {
    OSStatus error = VTSessionSetProperty(session, key, value);
    CFRelease(value);
    return error;
}
static CFNumberRef integer(int32_t n) { return CFNumberCreate(NULL, kCFNumberSInt32Type, &n); }
static CFNumberRef real(double n) { return CFNumberCreate(NULL, kCFNumberDoubleType, &n); }

/* What may change while pictures are coming. An encoder that doesn't know one of these still works. */
static void apply(const Request *r) {
    set_new(kVTCompressionPropertyKey_AverageBitRate, integer(r->bit_rate));
    set_new(kVTCompressionPropertyKey_ExpectedFrameRate, real(r->frame_rate));
    set_new(kVTCompressionPropertyKey_MaxKeyFrameInterval, integer(r->key_pictures));
    set_new(kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration, real(r->key_seconds));
    if (r->limit_bytes && r->limit_seconds) {
        const void *pair[] = {integer(r->limit_bytes), real(r->limit_seconds)};
        set_new(kVTCompressionPropertyKey_DataRateLimits, CFArrayCreate(NULL, pair, 2, &kCFTypeArrayCallBacks));
        CFRelease(pair[0]), CFRelease(pair[1]);
    }
}

static OSStatus open_session(const Request *r, const char *profile) {
    CFMutableDictionaryRef pictures = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFDictionaryRef shared = CFDictionaryCreate(NULL, NULL, NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
    CFNumberRef format = integer(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange), width = integer(r->width), height = integer(r->height);
    CFDictionarySetValue(pictures, kCVPixelBufferPixelFormatTypeKey, format);
    CFDictionarySetValue(pictures, kCVPixelBufferWidthKey, width);
    CFDictionarySetValue(pictures, kCVPixelBufferHeightKey, height);
    CFDictionarySetValue(pictures, kCVPixelBufferIOSurfacePropertiesKey, shared);
    OSStatus error = VTCompressionSessionCreate(NULL, r->width, r->height, kCMVideoCodecType_H264, NULL, pictures, NULL, coded, NULL, &session);
    CFRelease(format), CFRelease(width), CFRelease(height), CFRelease(shared), CFRelease(pictures);
    if (error) return error;
    VTSessionSetProperty(session, kVTCompressionPropertyKey_RealTime, r->real_time ? kCFBooleanTrue : kCFBooleanFalse);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse);     /* iOS 6 wants them in order */
    VTSessionSetProperty(session, kVTCompressionPropertyKey_YCbCrMatrix,
                         r->hd ? kCVImageBufferYCbCrMatrix_ITU_R_709_2 : kCVImageBufferYCbCrMatrix_ITU_R_601_4);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_ColorPrimaries,
                         r->hd ? kCVImageBufferColorPrimaries_ITU_R_709_2 : kCVImageBufferColorPrimaries_SMPTE_C);
    VTSessionSetProperty(session, kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2);
    if (*profile) error = set_new(kVTCompressionPropertyKey_ProfileLevel, CFStringCreateWithCString(NULL, profile, kCFStringEncodingUTF8));
    apply(r);
    if (!error) error = VTCompressionSessionPrepareToEncodeFrames(session);
    if (error) VTCompressionSessionInvalidate(session), CFRelease(session), session = NULL;
    return error;
}

/* The level an app asks for may be too low for its own picture size, then the encoder chooses it. */
static void begin(Request *r) {
    r->profile[sizeof r->profile - 1] = 0;
    char fitting[64] = "", *end;
    if (!strncmp(r->profile, "H264_", 5) && (end = strchr(r->profile + 5, '_'))) {
        size_t length = end - r->profile;
        memcpy(fitting, r->profile, length);
        strcpy(fitting + length, "_AutoLevel");
    }
    OSStatus error = open_session(r, r->profile);
    if (error && *fitting) error = open_session(r, fitting);
    if (error && *r->profile) error = open_session(r, "");
    if (error) fail(error);
}

static void encode(const Request *start, const Request *r, const uint8_t *from) {
    CVPixelBufferRef picture = NULL;
    CVPixelBufferPoolRef pool = VTCompressionSessionGetPixelBufferPool(session);
    OSStatus error = pool ? CVPixelBufferPoolCreatePixelBuffer(NULL, pool, &picture) : kVTInvalidSessionErr;
    if (!error) error = CVPixelBufferLockBaseAddress(picture, 0);
    if (error) fail(error);
    for (int part = 0; part < 2; part++) {
        int rows = part ? (start->height + 1) / 2 : start->height, bytes = part ? (start->width + 1) & ~1 : start->width;
        uint8_t *to = CVPixelBufferGetBaseAddressOfPlane(picture, part);
        size_t step = CVPixelBufferGetBytesPerRowOfPlane(picture, part);
        for (int y = 0; y < rows; y++, from += row_bytes(start->width), to += step) memcpy(to, from, bytes);
    }
    CVPixelBufferUnlockBaseAddress(picture, 0);
    CVPixelBufferFillExtendedPixels(picture);       /* the chip works in blocks of 16 */
    const void *key = kVTEncodeFrameOptionKey_ForceKeyFrame, *yes = kCFBooleanTrue;
    CFDictionaryRef options = r->key ? CFDictionaryCreate(NULL, &key, &yes, 1, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks) : NULL;
    CMTime duration = r->duration_scale > 0 ? CMTimeMake(r->duration, r->duration_scale) : kCMTimeInvalid;
    /* The plug-in keeps the real times. The encoder wants them to go up. */
    static CMTime last = {.value = -1, .timescale = 600, .flags = kCMTimeFlags_Valid};
    CMTime time = CMTimeMake(r->time, r->scale);
    if (r->scale <= 0 || CMTimeCompare(time, last) <= 0) time = CMTimeAdd(last, CMTimeMake(1, 600));
    last = time;
    error = VTCompressionSessionEncodeFrame(session, picture, time, duration, options, (void *)(uintptr_t)r->number, NULL);
    if (options) CFRelease(options);
    CVPixelBufferRelease(picture);
    if (error) fail(error);
}

int main(void) {
    Request start = {0}, r;
    const uint8_t *pictures = MAP_FAILED;
    for (int file = 2, end = getdtablesize(); file < end; file++) close(file);      /* the parent's */
    if (open("/dev/null", O_RDWR) < 0) {}           /* file 2, for libraries that print */
    /* Otherwise VideoToolbox looks for a 64-bit mediaserverd to do the work, and iOS 6 has none. */
    void (*be_the_server)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "FigServer_Initialize");
    if (be_the_server) be_the_server();
    for (;;) {
        read_all(&r, sizeof r);
        if (r.kind == START && !session) {
            if (r.width < 2 || r.height < 2 || r.width > MAX_SIDE || r.height > MAX_SIDE) fail(kVTParameterErr);
            pictures = mmap(NULL, SLOTS * (size_t)slot_bytes(r.width, r.height), PROT_READ, MAP_SHARED, 1, 0);
            if (pictures == MAP_FAILED) fail(kVTAllocationFailedErr);
            start = r;
            begin(&start);
        } else if (!session)
            _exit(1);
        else if (r.kind == CHANGE)
            apply(&r);
        else if (r.kind == PICTURE)
            encode(&start, &r, pictures + r.number % SLOTS * (size_t)slot_bytes(start.width, start.height));
        else if (r.kind == FINISH) {
            OSStatus error = VTCompressionSessionCompleteFrames(session, kCMTimeInvalid);
            if (error) fail(error);
            answer(FINISHED, r.number, 0);
        }
    }
}
