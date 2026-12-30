#!/bin/bash
# Builds skeuse_identity in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
xcrun clang -target armv7s-apple-ios6.0 -marm -O1 -fno-stack-protector -D_FORTIFY_SOURCE=0 -Wall -Wextra -Werror \
    -Wno-incompatible-sysroot -c "$src/skeuse_identity.c" -o skeuse_identity.o
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -bind_at_load -e _main -o skeuse_identity skeuse_identity.o \
    "$src/Security.tbd" "$src"/../ondevice/tbd/{CoreFoundation,libSystem}.tbd
codesign -f -s - --entitlements "$src/skeuse_identity.ent.plist" skeuse_identity
codesign --verify skeuse_identity
