// libSkeuSEAkdShim.dylib: for iOS 10's service for sign-ins (akd), when it runs on iOS 6.
#include <objc/objc.h>
#include <stdio.h>
#include "version.h"

__attribute__((constructor)) static void start(void) {
    if (!tell_version())
        fprintf(stderr, "akd: can't set the version\n");
}
