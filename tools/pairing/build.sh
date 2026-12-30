#!/bin/bash
# build.sh LOCKDOWND : tests the question's rules on a Mac and whether the library fits this lockdownd, then builds
# libSkeusePairing.dylib in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
xcrun clang -O1 -Wall -Wextra -Werror "$src/test_pairing.c" -framework CoreFoundation -o test_pairing
./test_pairing "$1"

name=libSkeusePairing.dylib
for source in "$src/skeuse_pairing.c" "$src/../compat/skeuse_akslock.c"; do
    xcrun clang -target armv7s-apple-ios6.0 -marm -O1 -fno-stack-protector -D_FORTIFY_SOURCE=0 -Wall -Wextra -Werror \
        -Wno-incompatible-sysroot -c "$source" -o "$(basename "$source" .c).o"
done
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -dylib -not_for_dyld_shared_cache -bind_at_load \
    -install_name "/usr/lib/$name" -compatibility_version 1.0 -current_version 1.0 -o "$name" skeuse_pairing.o skeuse_akslock.o \
    "$src/MobileKeyBag.tbd" "$src"/../ondevice/tbd/{CoreFoundation,libSystem}.tbd
codesign -f -s - "$name"
codesign --verify "$name"
