/* What the 32-bit encoder plug-in and its 64-bit helper say to each other. Pictures lie in shared memory (420v, luma rows
 * first), everything else goes over a socket. Both sides must see the same layout: fixed sizes, 64-bit fields first. */
#pragma once
#include <stdint.h>

enum { SLOTS = 3, MAX_SIDE = 4096 };
enum { START = 1, CHANGE, PICTURE, FINISH };   /* to the helper */
enum { CODED = 1, FINISHED, FAILED };          /* back */

typedef struct {
    int64_t time, duration;                    /* PICTURE */
    int32_t kind;
    uint32_t number;                           /* PICTURE: its slot is number % SLOTS. FINISH: the last one to wait for */
    int32_t scale, duration_scale, key;        /* PICTURE: duration_scale 0 = unknown */
    int32_t width, height, hd;                 /* START: hd = colours as in ITU-R 709, otherwise 601 */
    int32_t bit_rate, limit_bytes;             /* START and CHANGE from here on; 0 = the encoder decides */
    float limit_seconds, key_seconds, frame_rate;
    int32_t key_pictures, real_time;
    char profile[36];
} Request;

typedef struct {
    int32_t kind;
    uint32_t number;
    int32_t error, key;
    uint32_t description, data;                /* that many bytes follow: avcC (only when it changed), then the picture */
} Answer;

_Static_assert(sizeof(Request) == 112 && sizeof(Answer) == 24, "layout");

static inline uint32_t row_bytes(int width) { return (width + 63) & ~63; }
static inline uint32_t slot_bytes(int width, int height) { return (row_bytes(width) * (height + (height + 1) / 2) + 16383) & ~16383; }
