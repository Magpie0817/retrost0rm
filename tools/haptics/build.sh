#!/bin/bash
# Tests everything that can be tested on a Mac, and builds SkeuseHaptics.dylib in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
name=SkeuseHaptics
xcrun clang -target armv7s-apple-ios6.0 -marm -O2 -ffreestanding -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-incompatible-sysroot -c "$src/$name.m" -o "$name.o"
# Every app with an interface has loaded what this uses. If anything is missing anyway, the library doesn't load at all.
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -dylib -undefined dynamic_lookup -bind_at_load -w \
    -install_name "/Library/MobileSubstrate/DynamicLibraries/$name.dylib" -o "$name.dylib" "$name.o" "$src/../ondevice/tbd/libSystem.tbd"
codesign -f -s - "$name.dylib"
codesign --verify "$name.dylib"

xcrun clang -O1 -Wall -Wextra -Werror "$src/test_logic.c" -o test_logic
./test_logic
# -w because the stand-ins for iOS 6 only have what the test needs
xcrun clang -fno-objc-arc -w "$src/test_taps.m" -framework Foundation -o test_taps
./test_taps "$name.dylib"
