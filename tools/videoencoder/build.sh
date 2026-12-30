#!/bin/bash
# Builds the encoder iOS 6 loads and its 64-bit helper in the current folder.
set -euo pipefail
src=$(cd "$(dirname "$0")" && pwd)
od=$src/../ondevice
xcrun clang -O2 -Wall -Wextra -Werror -o test_pictures "$src/test_pictures.c"
./test_pictures

name=H264H2.videoencoder
xcrun clang -target armv7s-apple-ios6.0 -marm -O3 -fno-stack-protector -D_FORTIFY_SOURCE=0 -Wall -Werror \
    -Wno-incompatible-sysroot -c "$src/plugin.c" -o plugin.o
xcrun ld -arch armv7s -dylib -platform_version ios 6.0 6.0 -install_name "/System/Library/VideoEncoders/$name" \
    -exported_symbol _H264H2EncoderRegister -dead_strip -bind_at_load -o "$name" plugin.o "$od/tbd/libSystem.tbd"
codesign -f -s - "$name"

xcrun clang -target arm64-apple-ios10.0 -isysroot "$(xcrun --show-sdk-path)" -O2 -fno-stack-protector -D_FORTIFY_SOURCE=0 \
    -Wall -Werror -Wno-incompatible-sysroot -c "$src/helper.c" -o helper.o
for library in CF:CoreFoundation CM:CoreMedia CV:CoreVideo VT:VideoToolbox; do
    framework=${library#*:}
    cat > "$framework.tbd" <<TBD
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: /System/Library/Frameworks/$framework.framework/$framework
exports:
  - targets: [ arm64-ios ]
    symbols: [ $(xcrun nm -u helper.o | grep -E "^_+k?${library%:*}" | paste -sd, -) ]
...
TBD
done
xcrun ld -arch arm64 -platform_version ios 10.0 10.0 -bind_at_load -e _main -o skeuse_videoenc helper.o \
    {CoreFoundation,CoreMedia,CoreVideo,VideoToolbox}.tbd "$od/tbd64/libSystem.tbd"
"${PYTHON:-python3}" "$od/macho64_relink.py" skeuse_videoenc
codesign -f -s - skeuse_videoenc
