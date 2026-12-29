#include <dlfcn.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
typedef uint32_t U;
typedef void *P;
extern P CFStringCreateWithCString(P, const char *, U);
extern int CFStringGetCString(P, char *, long, U);
extern void CFRelease(P);
extern uint64_t mach_absolute_time(void);
typedef struct {
    U channels, bytes;
    void *data;
} Buffer;
typedef struct {
    U count;
    Buffer b[1];
} List;
typedef struct {
    double rate;
    U format, flags, bpp, fpp, bpf, channels, bits, reserved;
} Format;
typedef struct {
    volatile U magic, tick, level, media, ring, updates, starts, ends;
    volatile U fmt, flags, bits, channels, callbacks, frames, applied, nonzero, changes;
    char uid[48];
    volatile U speaker, nb, bytes, bufferchannels;
    volatile U loud; // iOS 6 is set to the loudspeaker, not to the earpiece
} State;
// The second page: the last device that played to the earpiece (Earpiece.c)
typedef struct {
    volatile U magic, dev, rate, calls, in, out, starts, dry;
    struct {
        volatile U channels, bytes, now, max; // loudness from 0 to 32767
    } b[8];                                   // four inputs, then outputs: codec, modem, unused, speaker
} Meter;
#define METER 0x4d455452u
__attribute__((unused)) static Meter *meter(State *s) { return (Meter *)((char *)s + 4096); }
enum { GAIN_ONE = 65536, GAIN_FALLBACK = GAIN_ONE / 4, GAIN_RAMP_FRAMES = 240,
       MAX_AUDIO_BYTES = 131072, LEVEL_TIMEOUT_TICKS = 72000000 };
#define FLAG 0xd1070102u
#define TARGET "/private/var/db/skeuse-d10-camera/speaker.state"
__attribute__((unused)) static State *mapState(void) {
    int (*op)(const char *, int, ...) = dlsym(RTLD_DEFAULT, "open");
    P (*map)(P, unsigned, int, int, int, int64_t) = dlsym(RTLD_DEFAULT, "mmap");
    if (!op || !map)
        return 0;
    int fd = op(TARGET, 2);
    if (fd < 0)
        return 0;
    if (lseek(fd, 0, SEEK_END) < (off_t)sizeof(State)) {
        close(fd);
        return 0;
    }
    P p = map(NULL, 16384, 3, 1, fd, 0);
    close(fd);
    return p == (P)-1 ? 0 : p;
}
