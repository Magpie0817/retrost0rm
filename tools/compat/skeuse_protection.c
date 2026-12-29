#include <errno.h>
#include <fcntl.h>

/* The data partition of this port has no file protection, so the kernel turns F_SETPROTECTIONCLASS down. iOS 6 takes
 * that for a failure: a database with a protection class doesn't open at all, a protected file isn't written. Core Data
 * asks for a class by default in every app made for iOS 5 or later, so such an app couldn't keep anything. The file is
 * there and works, so say yes. */
static int my_fcntl(int file, int command, void *argument) {
    int result = fcntl(file, command, argument);
    return result == -1 && command == F_SETPROTECTIONCLASS && errno == ENOTSUP ? 0 : result;
}
__attribute__((used)) static const struct { const void *r, *o; } _ip_protection
    __attribute__((section("__DATA,__interpose"))) = { (const void *)my_fcntl, (const void *)fcntl };
