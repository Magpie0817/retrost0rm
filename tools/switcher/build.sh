#!/bin/bash
# Builds the tweak as a Cydia package, SwitcherBrightness.deb in the current folder.
set -euo pipefail
umask 022
src=$(cd "$(dirname "$0")" && pwd)
name=SwitcherBrightness
folder=Library/MobileSubstrate/DynamicLibraries
mkdir -p "data/$folder"

xcrun clang -target armv7s-apple-ios6.0 -marm -O2 -ffreestanding -Wall -Wextra -Werror \
    -Wno-unused-parameter -Wno-incompatible-sysroot -c "$src/$name.m" -o "$name.o"
# SpringBoard has loaded everything that this uses.
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -dylib -undefined dynamic_lookup -w \
    -install_name "/$folder/$name.dylib" -o "data/$folder/$name.dylib" "$name.o" "$src/../ondevice/tbd/libSystem.tbd"
codesign -f -s - "data/$folder/$name.dylib"
codesign --verify "data/$folder/$name.dylib"
install -m 644 "$src/$name.plist" "data/$folder"
install -m 644 "$src/control" .

# dpkg can't read the attributes that macOS would add.
export COPYFILE_DISABLE=1
options=(--format ustar --uid 0 --gid 0 --uname root --gname wheel)
/usr/bin/tar "${options[@]}" -czf control.tar.gz ./control
/usr/bin/tar "${options[@]}" -czf data.tar.gz -C data ./Library
echo 2.0 > debian-binary
rm -f "$name.deb"
xcrun ar -qcS "$name.deb" debian-binary control.tar.gz data.tar.gz
