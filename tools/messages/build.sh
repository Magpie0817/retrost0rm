#!/bin/bash
# Builds what message_copy.py needs in the current folder: convert for this Mac and sql for the iPhone.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
xcrun clang -fobjc-arc -O2 -Wall -Wextra -Werror -mmacosx-version-min=12.0 "$src/convert.m" -o convert \
    -framework AVFoundation -framework CoreGraphics -framework CoreMedia -framework Foundation -framework ImageIO
xcrun clang -target armv7s-apple-ios6.0 -marm -O1 -fno-builtin -fno-stack-protector -D_FORTIFY_SOURCE=0 -Wall -Wextra -Werror \
    -Wno-incompatible-sysroot -c "$src/sql.c" -o sql.o
xcrun ld -arch armv7s -platform_version ios 6.0 6.0 -bind_at_load -e _main -o sql sql.o \
    "$src/libsqlite3.tbd" "$src/../ondevice/tbd/libSystem.tbd"
codesign -f -s - sql
codesign --verify sql
