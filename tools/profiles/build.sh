#!/bin/bash
# Tests what can be tested on a Mac, then builds SkeuseProfiles.dylib in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
name=SkeuseProfiles
# -w because the stand-ins only have what the test needs
xcrun clang -fno-objc-arc -w "$src/test_profiles.m" -framework Foundation -o test_profiles
./test_profiles
xcrun clang -target armv7s-apple-ios6.0 -marm -O2 -ffreestanding -fno-objc-arc -fno-stack-protector -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-incompatible-sysroot -c "$src/$name.m" -o "$name.o"
# Safari has loaded what this uses. If anything is missing anyway, the library doesn't load at all.
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -dylib -undefined dynamic_lookup -bind_at_load -w \
    -install_name "/Library/MobileSubstrate/DynamicLibraries/$name.dylib" -o "$name.dylib" "$name.o" "$src/../ondevice/tbd/libSystem.tbd"
codesign -f -s - "$name.dylib"
codesign --verify "$name.dylib"
