#!/bin/bash
# build_dark.sh OUT [module.m ...] : builds SkeuseDark.dylib from the core (dk_core.m, dk_text.m) and the named modules; without names: all dk_*.m.
# DK_BENCH=1 = always on, for the test bench only (the program on the bench has no settings and is no app), and with a name of its own: with the same one the phone would take the library that is installed.
set -euo pipefail
OUT=$1; shift; H=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
M=("$H"/dk_core.m "$H"/dk_text.m); if [ $# -gt 0 ]; then for f in "$@"; do case $f in */*) M+=("$f");; *) M+=("$H/$f");; esac; done; else for f in "$H"/dk_*.m; do case $f in */dk_core.m|*/dk_text.m) ;; *) M+=("$f");; esac; done; fi
i=0; for f in "${M[@]}"; do i=$((i + 1)); xcrun clang -target armv7s-apple-ios6.0 -O2 -marm -fblocks -fno-stack-protector -fno-objc-arc -fno-builtin-objc_retain -Wall -Werror=implicit-function-declaration -Wno-incompatible-sysroot -Wno-objc-method-access ${DK_BENCH:+-DDK_BENCH} -I"$H" -c "$f" -o "$T/$(printf %02d $i).o" & done; wait
[ "$(ls "$T" | grep -c '\.o$')" = $i ] || { echo "build failed" >&2; exit 1; }
xcrun ld -arch armv7s -dylib -not_for_dyld_shared_cache -platform_version ios 6.0 6.0 -bind_at_load -undefined dynamic_lookup -install_name "${DK_BENCH:+/var/tmp/dk/bench/}${DK_BENCH:-/Library/MobileSubstrate/DynamicLibraries/}SkeuseDark.dylib" \
  -o "$OUT" "$T"/*.o "$H"/../compat/tbd/libSystem.tbd "$H"/../compat/tbd/CoreFoundation.tbd 2>&1 | grep -v "deprecated" || true
[ -f "$OUT" ] && codesign -f -s - "$OUT" 2>/dev/null
