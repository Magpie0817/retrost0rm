/* What a 64-bit program with iOS 10's libraries needs on this system. Call prepare() first. */
#pragma once
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/getsect.h>
#include <signal.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>

/* The kernel is changed to describe the planes of a picture (brightness, colour) the way iOS 6 reads them: 40 bytes each,
 * beginning with an address. iOS 10's IOSurface library expects 28 bytes and no address, so it would take one number for
 * another. It copies the kernel's answers with memcpy(), when it gets a picture and when it locks one: that's where they
 * are put right. */
enum { PLANES = 0x48, PLANE_IOS6 = 0x28, PLANE_IOS10 = 0x1c };
static void *copy_picture(void *to, const void *from, size_t bytes) {
    const uint8_t *in = from;
    size_t count = bytes > PLANES && bytes <= PLANES + 4 * PLANE_IOS10 && (bytes - PLANES) % PLANE_IOS10 == 0 ? (bytes - PLANES) / PLANE_IOS10 : 0;
    uint32_t planes = 0;
    if (count) memcpy(&planes, in + 0x30, sizeof planes);
    bool ios6 = count && planes == count;
    for (size_t i = 0; i < count && ios6; i++) ios6 = !memcmp(in + PLANES + PLANE_IOS6 * i, in + 8, 8);     /* the address is always the same */
    if (!ios6) return memcpy(to, from, bytes);
    memcpy(to, from, PLANES);
    for (size_t i = 0; i < count; i++) memcpy((uint8_t *)to + PLANES + PLANE_IOS10 * i, in + PLANES + PLANE_IOS6 * i + 8, PLANE_IOS10);
    return to;
}
static void prepare(void) {
    /* iOS 6's crash reporter never answers for a 64-bit program, so a crash would look like a hang. */
    static const int CRASHES[] = {SIGILL, SIGTRAP, SIGABRT, SIGFPE, SIGBUS, SIGSEGV, SIGSYS};
    for (unsigned i = 0; i < sizeof CRASHES / sizeof *CRASHES; i++) signal(CRASHES[i], _exit);

    static const char LIBRARY[] = "/System/Library/PrivateFrameworks/IOSurface.framework/IOSurface";
    void *copy = dlsym(RTLD_DEFAULT, "memcpy");
    unsigned changed = 0;
    if (!dlopen(LIBRARY, RTLD_NOW)) return;
    for (uint32_t i = 0; i < _dyld_image_count(); i++) {
        unsigned long bytes = 0;
        const char *path = _dyld_get_image_name(i);
        if (!path || strcmp(path, LIBRARY)) continue;
        void **functions = (void **)getsectiondata((const struct mach_header_64 *)_dyld_get_image_header(i), "__DATA_CONST", "__la_symbol_ptr", &bytes);
        for (unsigned long k = 0; functions && k < bytes / sizeof *functions; k++)
            if (functions[k] == copy) functions[k] = (void *)copy_picture, changed++;
    }
    if (!changed) fprintf(stderr, "iOS 10's picture library is not the expected one\n");
}
