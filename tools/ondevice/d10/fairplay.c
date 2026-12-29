// libSkeuseFairPlay.dylib : lets iOS 10's DRM service accept the phone's own certificate on iOS 6's data partition.
//
// The service reads the certificate and then sets the file's protection class. On iOS 10 that always works, but this data
// partition has no file protection, so the kernel answers ENOTSUP. The service then turns the certificate down, and Siri's
// sign-in ends with -42052. There's nothing to set on such a partition, so this says that it's done.
//
// It loads next to Skeuse's libSkeuSEFairPlay10.dylib. As described there, the service keeps an import as its address plus a
// number, which is why this looks for fcntl in its place in iOS 10.2.1 (14D27) and leaves everything alone if it isn't there.
// Skeuse's library also stands in for open_dprotected_np, but loses the mode of a new file on the way, because arm64 passes the
// arguments after "..." differently. The service then can't read its own files anymore. This replaces that one.
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <stdint.h>
#include <mach-o/dyld.h>

#define FCNTL_PLACE 0x1184A28
#define FCNTL_NUMBER 0x114E8DA7
#define OPEN_PLACE 0x1185D58
#define OPEN_NUMBER 0x51A900F

static int file_control(int file, int command, ...) {
    va_list list;
    va_start(list, command);
    void *argument = va_arg(list, void *);
    va_end(list);
    int result = fcntl(file, command, argument);
    return result == -1 && command == F_SETPROTECTIONCLASS && errno == ENOTSUP ? 0 : result;
}

static int open_protected(const char *path, int flags, int class, int options, ...) {
    va_list list;
    va_start(list, options);
    int mode = flags & O_CREAT ? va_arg(list, int) : 0;
    va_end(list);
    return open_dprotected_np(path, flags, class, options, mode);
}

__attribute__((constructor)) static void start(void) {
    uintptr_t base = (uintptr_t)_dyld_get_image_header(0), *import = (uintptr_t *)(base + FCNTL_PLACE);
    if (*import != (uintptr_t)fcntl + FCNTL_NUMBER)
        return;
    *import = (uintptr_t)file_control + FCNTL_NUMBER;
    *(uintptr_t *)(base + OPEN_PLACE) = (uintptr_t)open_protected + OPEN_NUMBER;
}
