#!/bin/bash
# Builds skeuse_poweroff and the launcher for iOS 10's programs in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
od=$src/../ondevice
for source in "$src/skeuse_poweroff.c" "$od/cellular/skeuse_xpc6launch.c"; do
    name=$(basename "$source" .c)
    xcrun clang -target armv7s-apple-ios6.0 -marm -O1 -fno-builtin -fno-stack-protector -D_FORTIFY_SOURCE=0 -Wall -Wextra -Werror \
        -Wno-incompatible-sysroot -c "$source" -o "$name.o"
    xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -bind_at_load -e _main -o "$name" "$name.o" "$od/tbd/libSystem.tbd"
    codesign -f -s - "$name"
    codesign --verify "$name"
done
