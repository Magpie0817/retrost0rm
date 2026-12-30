/* What HDISP.mediacapture (32 bits, inside iOS 6's media service) and h9stream (64 bits, with iOS 10's camera library) say to
 * each other over a socket. Every request gets an answer; pictures are BGRA without gaps between the rows: the preview, then the
 * photo if it has a size of its own. They lie in shared memory, or follow the answer when there is none. */
#pragma once
#include <stdint.h>

enum {
    CAMERA_PICTURE = 0x534e454c,   /* the next picture */
    CAMERA_FOCUS   = 0x534e454d,   /* focus, and the next picture */
    CAMERA_PHOTO   = 0x534e4550,   /* a photo, */
    CAMERA_FLASH   = 0x534e4546,   /* with the flash, */
    CAMERA_AUTO    = 0x534e4541,   /* with the flash if it is dark */
    CAMERA_TORCH   = 0x534e4554,   /* a: brightness in thousandths */
    CAMERA_SPOT    = 0x534e4557,   /* where to focus. a: x and y, b: width and height; 16 bits each, thousandths of the preview */
    CAMERA_METER   = 0x534e4545,   /* where to measure the light, given in the same way */
    CAMERA_HOLD    = 0x534e4548,   /* a: 1 keep the exposure, 2 keep the white balance */
    CAMERA_RATE    = 0x534e4552,   /* a, b: least and most pictures per second */
};
/* How careful h9stream is: the best the camera can do, the same without a size of our own, and the plainest way there is. */
enum { CAMERA_BEST, CAMERA_SIMPLE, CAMERA_PLAIN };

typedef struct { uint32_t what, a, b; } CameraRequest;

/* What the camera said about a picture. iOS 6 decides from it when to focus again. */
typedef struct {
    int32_t focus_status, focus_stable, focus_position, focus_score, exposure_ready, iso, exposure_us;
    int32_t age_us;                    /* how long ago it was taken */
    int32_t locked;                    /* what stays as it is: 1 the exposure, 2 the white balance, 4 the tone curve, 8 the tones of single parts */
    int32_t skew_us;                   /* from the first to the last row */
} CameraReport;

typedef struct {
    uint32_t what, width, height;      /* of the preview */
    uint32_t photo_width, photo_height, shared;
    CameraReport report;
} CameraAnswer;

_Static_assert(sizeof(CameraRequest) == 12 && sizeof(CameraAnswer) == 64, "layout");

/* Where the photo starts in the shared memory. */
static inline uint32_t camera_preview_bytes(uint32_t width, uint32_t height) { return (width * height * 4 + 16383) & ~16383u; }
