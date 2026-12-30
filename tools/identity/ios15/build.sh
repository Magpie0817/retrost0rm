#!/bin/bash
# Builds read_identity in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
xcrun clang -target arm64-apple-ios15.0 -isysroot "$(xcrun --show-sdk-path)" -O1 -fno-stack-protector -D_FORTIFY_SOURCE=0 \
    -Wall -Wextra -Werror -Wno-incompatible-sysroot -c "$src/read_identity.c" -o read_identity.o
xcrun ld -arch arm64 -platform_version ios 15.0 15.0 -e _main -o read_identity read_identity.o \
    "$src"/{Security,CoreFoundation}.tbd "$src/../../ondevice/tbd64/libSystem.tbd"
codesign -f -s - --entitlements "$src/read_identity.ent.plist" read_identity
codesign --verify read_identity
