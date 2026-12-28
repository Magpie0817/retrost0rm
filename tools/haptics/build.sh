#!/bin/bash
# Builds SkeuseHaptics.dylib in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
name=SkeuseHaptics
xcrun clang -target armv7s-apple-ios6.0 -marm -O2 -ffreestanding -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-incompatible-sysroot -c "$src/$name.m" -o "$name.o"
# Every app with an interface has loaded what this uses.
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -dylib -undefined dynamic_lookup -w \
    -install_name "/Library/MobileSubstrate/DynamicLibraries/$name.dylib" -o "$name.dylib" "$name.o" "$src/../ondevice/tbd/libSystem.tbd"
codesign -f -s - "$name.dylib"
codesign --verify "$name.dylib"
