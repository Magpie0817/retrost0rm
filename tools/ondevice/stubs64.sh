#!/bin/bash
# stubs64.sh OBJECT PREFIX:FRAMEWORK... : writes FRAMEWORK.tbd here, with what a 64-bit object file takes from that framework of iOS 10
set -euo pipefail
object=$1
shift
for library; do
    framework=${library#*:}
    cat > "$framework.tbd" <<TBD
--- !tapi-tbd
tbd-version: 4
targets: [ arm64-ios ]
install-name: /System/Library/Frameworks/$framework.framework/$framework
exports:
  - targets: [ arm64-ios ]
    symbols: [ $(xcrun nm -u "$object" | grep -E "^_+k?${library%:*}" | paste -sd, -) ]
...
TBD
done
