# Windows port of retrost0rm (WIP)

Upstream: <https://github.com/channelramble/retrost0rm> (fork: `Magpie0817/retrost0rm`, branch `windows`).
Goal: build / install / boot **iOS 6.1.4 on iPhone 7 (A10)** on Windows 10/11 x64 natively
(no macOS, no WSL), reusing our existing Windows checkm8/turdus toolchain where possible.

> Status: **work in progress**. Host-side disk-image layer (`winplat`) is done and tested
> against both real images of a 6.1.4 build (see "Progress log"). Next: Mach-O / codesign
> tool replacements and the device side. Nothing can build end-to-end yet.

## Already done (scaffolding)

- `build.py`: optional `fcntl` import; platform-safe `ENDINGS`; `undisturbed()` no-op without
  `pthread_sigmask`; `workplace()`/`clear_leftovers()` Windows fallbacks; `caffeinate` only on
  macOS; `build()` accepts `win32`; `mounted()` delegates to `winplat.mounted()` on Windows.

## Porting checklist

### 1. Host build pipeline (main work)

| macOS dependency | Where | Windows plan |
|---|---|---|
| `hdiutil attach/detach` | `build.py` `mounted()` | `winplat.mounted()`: decode UDIF (koly/blkx) + read HFS+ ourselves and expose a **directory tree + metadata** (uid/gid/mode/symlink). 7-Zip can extract HFS+ but loses uid/gid, and `build_flash_image.Owners.lookup()` requires real `os.lstat()` uid/gid (`st_uid == 99` is rejected) -> need sidecar metadata (JSON per path) and patch `Owners.lookup`/`add_tree` on Windows. |
| `hdiutil info/detach` leftovers | `build.py` `clear_leftovers()` | plain `shutil.rmtree` fallback (done). |
| `codesign` (ad-hoc sign / remove-signature / dump entitlements / identifiers) | `hardware.py` (≈20 calls), `webkit6_fix.py` | Windows replacement: `ldid`-style Mach-O CodeDirectory builder, or pure-Python Mach-O editor (entitlements XML read + ad-hoc signature, `--preserve-metadata`, `--identifier`). |
| `lipo -thin <arch>` | `hardware.py` | pure-Python fat Mach-O splitter. |
| `otool -L` | `hardware.py` | parse `LC_LOAD_DYLIB` load commands in Python. |
| `install_name_tool -change/-add_rpath/...` | `hardware.py` | pure-Python Mach-O load-command editor (or `llvm-install-name-tool` if obtainable). |
| `xcrun clang` (assemble arm64 snippets to Mach-O) | `tools/kernel_patch.py` `_assemble()`, `tools/start_guard.py` | **keystone-engine** (pip, already installed 0.9.2) can assemble the arm64 snippets; build a minimal Mach-O object or make `_assemble()` return raw `__text`. `start_guard.py` is only a dev check: `device.py` ships precomputed `START_GUARD/START_FLUSH`. |
| macOS `libcompression` (LZFSE) | `tools/im4p.py` | pure-Python / compiled `liblzfse` (or `pylzfse` wheel from PyPI). |
| `skeuse-tools` modules (`vfdecrypt`, `overlay`, `extract_gles10`, `link_se_gpu_compat`, `compact_gpu_dylib`, `rebuild_gpu_dyld_info`) | downloaded from GitHub release | pure Python modules; must be checked on Windows (path handling, mmap, etc.). |
| FFmpeg 4.4.9 source | `sources.py` | needs an accessible mirror (ffmpeg.org is unreachable here; GitHub mirror via `gh api`). |

### 2. Downloads / network

- `firmware.Download.download()` hardcodes `/usr/bin/curl` -> use `curl.exe` / Python urllib.
- Apple CDN (`secure-appldnld.apple.com`) is unreachable from the dev machine -> IPSWs
  (`iPhone5,1_6.1.4_10B350_Restore.ipsw`, `iPhone_7_10.2.1_14D27_Restore.ipsw`) must be placed
  in the cache dir manually (or by the user).
- GitHub release assets (`KiwiOnGit/Skeuse` v1.2.0, palera1n, Legacy-iOS-Kit, etc.) are not
  reachable via plain HTTPS here; `gh api` works -> downloads need a `gh api`/local-mirror path.

### 3. Device side (install / boot / save files)

| Upstream macOS tool | Usage | Windows plan |
|---|---|---|
| `turdus_m3rula_v1.3_*_macosx.tar.gz` (turdusra1n / turdus_merula) | `device.py` restore + boot, extracts embedded loader/KPF/Pongo by SHA-384 | our Windows fork `Magpie0817/turduswin` (turdus_merula / turdusra1n / sendboot / sendpongo / tetherpongo / xtest) + `Magpie0817/imagxhci`. Must map the exact flags & embedded blobs (pongo/kpf) used by retrost0rm. |
| `pty` / `termios` | `device.py` drives turdusra1n interactive terminal | drop `pty` import on Windows; drive our exes via subprocess pipes. |
| palera1n (macOS x86_64/arm64 binaries) | `jailbreak.py` step "save activation files + device key on iOS 15" | optional step (Siri/cellular need saved files); can use alternative checkm8 chain + SSH on Windows, or defer. |
| Legacy-iOS-Kit macOS bundle (`iproxy`, `sshpass`, `sshrd`) | `ramdisk.py` (`save`, `rebuild_var`) + `jailbreak.py` | use usbmuxd_lite + Python `sshx.py` (paramiko over usbmux Connect) instead of `iproxy`/`sshpass`; boot ramdisk with our Pongo/tether tools. `newfs_hfs` runs on-device, not host. |

## Milestones

1. Import & `build.py help` on Windows.
2. `winplat.mounted()` (UDIF decode + HFS+ tree w/ metadata) + Mach-O/codesign replacements.
3. `build` from `iPhone5,1 6.1.4` + `iPhone7 10.2.1` IPSWs on Windows (bit-exact check vs upstream?).
4. `install` / `boot` via Windows turdus chain.
5. Optional: `save` (activation/device key), cellular extras.


## Progress log

- 2027-01-01: `tools/winplat.py` added and wired into `build.py` (`mounted()`) and
  `build_flash_image.py` (`Owners.lookup`). It is a from-scratch
  reader for Apple UDIF disk images (koly trailer, blkx/mish tables, raw/zlib/bzip2 chunks,
  sparse zero chunks) and HFS+/HFSX volumes (catalog B-tree, extents overflow, symlinks,
  HFS+ compression `decmpfs` types 3 and 4 including multi-chunk streams and 0xFF raw chunks,
  10.5-style iNode hard links).
  - Tested on the decrypted iPhone5,1 6.1.4 rootfs (`stock.dmg`, 1.34 GB volume): 36,909 files,
    15,937 directories, 544 symlinks, 30,265 compressed files, 1.70 GB unpacked, 0 problems.
  - Tested on the iPhone7 10.2.1 donor (`058-66323-028.dmg`, 3.53 GB volume): 94,793 files,
    42,695 directories, 1,350 symlinks, 89,750 compressed files, 315 hard links (iNode).
  - All 30,265 + 89,750 decmpfs attributes decode to their exact declared size.
  - Metadata sidecar `<mount>.winplat.json` keeps uid/gid/mode/nlink/size; `winplat.lookup()`
    returns `os.stat_result`-compatible objects. Sample: `private/var/mobile` -> uid 501,
    gid 501, mode 0711; `/` -> 0:80, mode 01775.
  - Known gaps: `hdiutil`-style cleanup of a mount (rmtree) can be slow on Windows (many small
    files); extraction takes ~4.5 min for stock and ~8 min for donor due to per-file writes
    and zlib decoding; no caching of decompressed UDIF chunks between runs.

## Next steps (in order)

1. `codesign` replacement (`winplat`-style pure Python or a small compiled helper): ad-hoc
   Mach-O signature generation with entitlements + identifier, `-d --entitlements :-`,
   `--remove-signature`, `--verify` no-op. Needed by `hardware.py` (~20 calls),
   `skeuse-tools` modules and `webkit6_fix.py`.
2. Mach-O helpers: `lipo -thin arm64`, `otool -L`, `install_name_tool`
   (`hardware.runtime()` / `profiles()`), and `kernel_patch._assemble` (keystone-engine) +
   `start_guard.py`.
3. Download layer for Windows: `firmware.Download` (`/usr/bin/curl` hardcoded) -> curl.exe or
   urllib with resume; FFmpeg 4.4.9 mirror (GitHub accelerator / `gh api`).
4. Device side: replace `pty`-driven `turdusra1n`/`turdus_merula`/`turdus` (macOS tarball) with
   our Windows `tetherpongo`/`turdus_merula` chain; `ramdisk.py`/`jailbreak.py` ->
   `usbmuxd_lite` + `sshx.py`.
5. Build an IPSW with `build.py build` and diff against the upstream macOS result (same hash if
   tool replacements are faithful), then install/boot on the iPhone 7.


### 2027-01-01 (later): Mach-O tool shims (codesign / lipo / otool / install_name_tool / sips)

- `tools/macshim.py` + `tools/launcher.c` added.  The ad-hoc signature mirrors Apple's own iOS
  images (CodeDirectory version 0x20100, flags 0x02, SHA-1, 4 KiB pages, 5 special slots, empty
  requirements blob, entitlements blob when given, empty wrapper blob).  Supported codesign
  options: `-f -s -`, `--identifier`, `--entitlements`, `--preserve-metadata=identifier[,entitlements]`,
  `--remove-signature`, `-d --entitlements :-`, `--verify`.  lipo: `-archs`, `-thin <arch>
  -output <file>`.  otool -L.  install_name_tool `-change`/`-id` (grows load commands if needed).
  sips `-s format png` (Pillow).
- Windows CreateProcess does not resolve `.cmd` on PATH, so the tools are tiny mingw launchers
  (`macshim_launcher.exe`, built from `launcher.c`, copied to `tools/winbin/codesign.exe`,
  `lipo.exe`, ... by `macshim.ensure_shims()`), reading `tools/winbin/python.txt` and forwarding
  to `python -X utf8 tools/macshim.py <tool> ...`.  `build.py` calls `ensure_shims()` and
  prepends `tools/winbin` to PATH on Windows.
- Tested on real files: stock lockdownd round-trip (entitlements dumped, signature rebuilt,
  all page hashes and special-slot hashes verified, identifier preserved, entitlements equal),
  re-sign / `--preserve-metadata=identifier,entitlements`, donor fat `ThermalMonitor` thinned to
  armv7s, `otool -L` (16 dylibs), `install_name_tool -change` rewriting all 16 names to
  `/usr/lib/libSkeuHeat.dylib`, thin binary remove-signature + re-sign.
- `device.py` / `ramdisk.py` / `message_copy.py`: `pty` / `fcntl` imports optional;
  `finder_waits()` is a no-op outside macOS; `ssh_key.py` locates `ssh-keygen` on Windows.
  `python build.py help` now runs on Windows (every host-side module imports).

### Still missing

1. `xcrun clang` + `xcrun ld` cross compilation for the build.sh scripts (armv7s-apple-ios6.0 and
   arm64-apple-ios10 targets, tbd stubs, blocks/objc runtime).  Needs clang + ld64.lld; cannot be
   replaced by keystone alone.  Best route: MSYS2 clang64 toolchain (`clang`, `lld`) and a thin
   `xcrun` shim that maps `xcrun clang`/`xcrun ld` to them.  Host-only tests (`test_heat.m`,
   `test_pictures.c`, ...) also call xcrun clang without a target.
2. `kernel_patch._assemble` / `start_guard.py` still call `xcrun clang`.
3. FFmpeg 4.4.9 source: ffmpeg.org and codeload.github.com unreachable here; GitHub API tarball
   (`gh api repos/FFmpeg/FFmpeg/tarball/n4.4.9`) works but is slow.  On Windows `sources.FFMPEG`
   needs that mirror; `h264/build.sh` also calls xcrun clang/ld.
4. `firmware.Download` still hardcodes `/usr/bin/curl`; tweak deb hosts (`repo.victorlobe.me`,
   `cydia.preloading.dev`) unreachable from this network (use `--extras none` for local tests).
5. Device side: pty-free driving of turdus on Windows, ramdisk/jailbreak via our
   `usbmuxd_lite` + `sshx.py` instead of Legacy-iOS-Kit/palera1n macOS binaries.

- Small Windows fixes while smoke-testing the real pipeline:
  - `tools/sources.py`: `requirements.txt` only carries hashes for upstream's macOS/Linux wheels;
    on Windows the inline `--hash=` options are stripped into `<cache>/requirements-win.txt`
    before `pip download` (same pinned versions, no hash check).
  - `tools/staging.py`: `relative()` now validates with `PurePosixPath` (release paths are always
    POSIX-style; `Path` turned them into backslashes on Windows).
  - Smoke test reached `staging.assemble()` (overlay manifest parsed, stock/donor lookups working)
    and stopped only because `D:/Dev/tmp/wptest_donor3` was being deleted at the same time (the
    test trees are scratch; winplat re-extracts them in ~9 min).

### 2027-01-01 (evening): ARM64 assembler, LZFSE, curl

- `tools/winasm.py` added: keystone-engine based ARM64 assembler front-end used by
  `kernel_patch.asm()` instead of `xcrun clang`.  Handles named labels, numeric local labels
  (`1:` / `1f` / `1b`), a label sharing a line with an instruction, `.inst NAME` placeholders
  (rewritten to `.word` sentinels and patched with the callback results afterwards), and the
  `.asciz` / `.ascii` / `.word` / `.p2align` directives.  All 40 asm snippets in
  `kernel_patch.py` assemble (branch / CBZ / TBZ / B.cond / ADR targets stay inside each snippet).
- `tools/im4p.py`: outside macOS use the PyPI `lzfse` package (0.4.2 win_amd64 wheel) for
  `decompress()` / `compress()`; `tools/sources.py` appends `lzfse` to `requirements-win.txt`.
- `tools/firmware.py`: `Download.download()` locates curl with `shutil.which("curl")` when
  `/usr/bin/curl` is missing (Windows' built-in curl works).

### 2027-01-01 (night): toolchain (clang + Apple ld64 + SDK) and `xcrun`

- **Compiler**: LLVM/Clang taken from `llvm-mingw` (Windows x64, clang 23, includes `ld.lld` for
  64-bit Mach-O + `llvm-ar`/`llvm-nm`).  `clang -target armv7s-apple-ios6.0 -isysroot <SDK>`
  produces correct Mach-O ARM objects (the only warning is `-Wincompatible-sysroot`, already
  suppressed by the build scripts).
- **32-bit ARM linker**: LLVM lld-macho dropped 32-bit ARM (LLVM 18, D150544), so Apple `ld64`
  is built natively for Windows from <https://github.com/touchHLE/cctools-port> (CMake +
  llvm-mingw clang; needs dlfcn-win32 for `dlfcn.h`/`libdl.a`, `<algorithm>` forced for C++ with
  a newer libc++, Windows `--defsym` replaced by a tiny `blocks_alias.c`, `pthread` linked via
  winpthreads).  Output: `tools/winbin/ld64.exe`.  64-bit links still go through
  `ld.lld -flavor darwin`.
- **SDK headers**: macOS 15.5 SDK headers (does not link anything; only headers/`.tbd` stubs are
  used).  Layout expected by the shims in `tools/winbin/`:
  - `llvm.txt` -> llvm bin dir (clang.exe, ld.lld.exe, llvm-ar.exe ...)
  - `sdk.txt`  -> `.../MacOSX15.5.sdk`
  - `ld64.exe` (or `ld64.txt` -> path of the cctools-port Windows `ld.exe`)
- `tools/macshim.py` `xcrun` command:
  - `--show-sdk-path` prints the SDK; `-f <tool>` maps to the llvm bin;
  - `clang`/`clang++`: darwin targets get `-isysroot` (when missing) + `-Wno-incompatible-sysroot`;
    host-only compiles/tests (no Apple target) produce a no-op `#!/bin/sh` script instead of a
    macOS executable (the build's host tests cannot run on Windows);
  - `ld`: arm64 -> local `ld.lld -flavor darwin`; armv7s/armv7 -> `ld64.exe` with
    `-platform_version ios 6.0 6.0` rewritten to `-ios_version_min 6.0` and `.tbd` inputs
    converted from tbd v4 to the old `archs:`/`platform:` text stub syntax ld64-253 parses
    (objc-classes prefixed with `_` because that ld64 writes `_OBJC_CLASS_$` + name);
  - `nm -u` implemented in Python (Mach-O symbol table); `ar` -> `llvm-ar`; `python3` forwards
    to the current interpreter.
  - MSYS/Git-Bash path conversion turns `-install_name /usr/lib/x.dylib` into
    `C:/Program Files/.../usr/lib/x.dylib`; `_macho_arg_fixes()` uses `cygpath -u` to restore
    arguments of `-install_name`/`-rpath`.
- `tools/launcher.c` rewritten: assembles the command line with MSVCRT quoting rules and starts
  it with `CreateProcessW` (`_wspawnv` did not quote arguments, splitting paths with spaces).
- `tools/ld64_remote.py`: optional fallback that sends 32-bit links to a Linux box over SSH
  (only used when `ld64.exe` is missing and `ld64_remote.json` is configured).
- `tools/kernel.py`: rebuilt kernelcache IM4P is verified by decompressing it again when the
  byte-for-byte hash differs (the portable `lzfse` encoder stream is equivalent, not identical
  to Apple `libcompression`); the stock/patch raw hashes stay exact.
- `tools/winasm.py`: literal `.inst 0x........` words are emitted as `.word` (keystone ignores
  `.inst`), which made the patched kernel hash match upstream exactly.
- Verified on real inputs: 6.1.4 stock + 10.2.1 donor mounts, overlay staging (`staging.assemble`
  58,425 owners), patched 10.2.1 kernelcache (raw SHA-256 equals upstream `PATCHED_RAW`), and
  every component `build.sh` (compat, dark, haptics, identity, lockscreen, poweroff, profiles,
  signin, siri, swipeback, videoencoder, messages, heat) builds + signs on Windows.
  `switcher/build.sh` fails only on `/usr/bin/tar --uid` (GNU tar vs bsdtar; optional
  "brightness" extra).

### 2027-01-01 (late night): h264 / FFmpeg 4.4.9 build + Git Bash

- `subprocess.run(["bash", ...])` on Windows silently started the WSL launcher
  (`C:\Windows\System32\bash.exe` wins the CreateProcess search order before PATH), so every
  `build.sh` step died with WSL's "no distribution installed" message.  `macshim.find_git_bash()`
  + `install_bash_shim()` now locate Git for Windows / PortableGit's `bash.exe` and rewrite
  `bash`/`sh` argv in `subprocess.run`/`Popen`.  (MSYS2's bash is tried last: its runtime
  mangles `sed` expressions containing `#`.)
- `h264/build.sh` (FFmpeg 4.4.9 decoders for `H264H2.videodecoder`):
  - `tar xf *.tar.xz` fails in Git Bash (no `xz`); `hardware.video_decoder` unpacks the tarball
    with Python on win32 and `build.sh` accepts either the tarball or a directory.
  - `sed -i ''` (BSD) -> portable `sed -i.bak`; `-Wno-unused-but-set-global` added for clang 23's
    new `-Wall` warning in `h264sw_videodecoder.c`.
  - `libSystem.tbd`: export `_memset_pattern4/8/16` (LLVM >= 20 turns pattern stores into
    `memset_pattern16()` calls on Darwin targets; iOS 6's libSystem has them).
- `tools/macshim.py`:
  - `xcrun clang` compile+link driver: ffmpeg's `configure` probes (`xcrun clang ... -o test
    test.o`) now compile sources with the real clang and link through `xcrun ld`
    (ld64 for armv7s, lld for arm64), parsing `-Wl,`, `-platform_version`, `-framework`, `-L/-l`.
  - new shims `ar` / `ranlib` / `strip` / `nm` -> `llvm-ar` / `llvm-ranlib` / `llvm-strip` /
    `llvm-nm` (ffmpeg's build invokes plain `ar` for `libavcodec.a` / `libavutil.a`).
- Verified: `H264H2.videodecoder` built (1.47 MB), linked with ld64 and ad-hoc signed
  (`codesign --verify` OK, links only `/usr/lib/libSystem.B.dylib`).

### 2027-01-02 (night): first complete iOS 6 IPSW built on Windows

`build.py build --offline --extras none` now runs to the end on Windows (no WSL, no Linux):
`out2/test6.ipsw` (1,677,513,770 bytes), `build.py check` says
`D10AP/D101AP / 14D27 — IPSW OK (patched kernel + rootfs)`. Fixes needed after the h264 step:

- `tools/roots.py` `subject()`: on non-macOS, normalize the certificate subject in pure Python
  (same algorithm as Apple's `createNormalizedX501Name()` in Security `SecCertificate.c`:
  PrintableString upper-cased, blank runs collapsed, DER lengths re-encoded).  Verified byte-exact
  against the 5 existing rows of iOS 6's `TrustStore.sqlite3` (their `data` column is the
  certificate, `subj` the normalized subject).
- `tools/build_flash_image.py`: Windows bootstrap at import time (macshim shims + Git Bash
  redirect + tolerant cleanup) because it runs as a child process and `subprocess.run(["bash"])`
  otherwise hit `System32\bash.exe` (the WSL launcher).  `add_tree()` now builds tar member names
  with `/` (it used `os.path.join`, which produced backslashes on Windows and a flat HFS catalog
  with no `/bin/launchctl`).  `Owners.lookup` paths (`stock_prefix + "/" + rel`) are POSIX too.
- `tools/macshim.py`: `xcrun dyld_info -imports <macho>` (parses Mach-O bind / lazy_bind opcode
  streams and prints `  _symbol from <dylib>`; used by `ondevice/d10/build.sh` to generate
  `CoreAudio.tbd`); `tolerate_cleanup_errors()` wraps `TemporaryDirectory._rmtree` / `_cleanup`
  and `shutil.rmtree` so a blocked/timed-out deletion leaves `<dir>.leftover` instead of
  `SystemExit(1)` taking the build down; `build.py` puts scratch temp files under
  `out/temp` (or `RETROST0RM_TMP`) instead of the small C: drive.
- `tools/firmware.py`: `_patched_kernel_ok()` — the portable LZFSE encoder emits an equivalent
  IM4P stream with another hash than `PATCHED_KERNEL`; verify by decompressing and comparing
  `PATCHED_RAW` (same rule as `kernel.build()`), in `package()`, read-back and `check_archive()`.
- `tools/hardware.py`: `video_decoder()` accepts `RETROST0RM_H264_DECODER=<path>` on Windows to
  reuse a previously built `H264H2.videodecoder` (FFmpeg's build takes ~25 min).
- `tools/roots.py`, `tools/firmware.py`: removed the last host-macOS-only call path.
- Whole pipeline pieces run on Windows: winplat mount/unmount, keystone ARM64 asm/wasm patcher
  (175 patches + 3428 cave bytes), lzfse IM4P, HFS+ writer + UDZO dmg, ZipFile packaging, and
  every component `build.sh` including `ondevice/d10` (start/Level/Gain/h9stream/FairPlay/
  HDISP.mediacapture/heartbeat/radio/sleepwatch/skeuse_homebtn + haptics/siri/compat dylibs).

Still to do: a clean from-scratch `build.py build` end-to-end re-run (the successful IPSW was
finished by resuming the last three steps from a leftover work dir), and the device side
(`install`/`boot` via the Windows checkm8/turdus chain instead of the macOS tools).

### 2027-01-02 (early morning): device side on Windows

No WSL, no macOS binaries at run time.  `device.py`, `ramdisk.py` and `build.py` now have a
`sys.platform == "win32"` path that drives our turduswin tools (imagxhci + checkm8 + turdus_merula
+ usbmuxd_lite); the macOS path is unchanged.

- **turduswin tools** live in the folder given by `RETROST0RM_TURDUSWIN` (or `TURDUSWIN_DIR`,
  `inputs/turduswin`, `cache/turduswin`): `turdusra1n.exe`, `turdus_merula.exe`,
  `usbmuxd_lite.exe`, `irecovery.exe`.  `device.prepare_turdus()` only checks that folder and
  creates `cache/turdus/{image4,block,blobs}` (no download of the macOS tarball).
- **Boot blobs** (KPF + PongoOS with/without the start guard): on Windows they are generated once
  from the upstream macOS `turdusra1n` file kept at `cache/turdus/blobs/turdusra1n` (pure Python
  zstandard extraction, same SHA-256 as upstream: KPF `c37c34…`, Pongo `30b8…`/`6b2a…`) and
  cached as `kpf.bin`, `pongo-guard.bin`, `pongo-plain.bin`.
- **USB / DFU state**: `device._usb_devices()` on Windows combines `irecovery.exe -q` (DFU,
  pwned DFU, Recovery, PongoOS; `irecovery.c` now also prints `PID:` and `SERIAL:`) with
  `usbmuxd_lite` ListDevices on `127.0.0.1:27016` (normal-mode devices).  `irecovery.exe` was
  rebuilt from our libirecovery fork with those two extra lines.
- **Process runner**: `run_pty()` on Windows is a pipe + reader thread (`_run_pipe`); watch
  callbacks answer through `_Terminal.write()` (child's stdin) instead of a pty master.  Restore
  passes `-y` to our `turdus_merula.exe` (no interactive `[1]`/`YES` prompts); the watch logic
  stays harmless.  Our fork prints the same "Booting" / "Waiting for device to enter restore
  mode..." / "Waiting for device to disconnect..." lines the stall detection looks for.
- **usbmuxd_lite**: started automatically before restore/boot/ramdisk (`USBMUXD_LITE_PORT=27016`,
  `USBMUXD_LITE_RATE_KBPS=3500`) and `USBMUXD_SOCKET_ADDRESS=127.0.0.1:27016` is passed to the
  turdus programs.
- **`turdusra1n.c`** (in the turduswin repo): added `-k/--override-pongo`, `-K/--override-kpf`,
  `-R/--override-sep-racer`, a non-jailbreak `xargs <bootargs> [-v]` before `bootux`, and prints
  the `Sent pwn_seprom msg` / `Sent kpf_tethered` / `Sent bootux` lines that `device.boot()`
  watches for.  Rebuilt with mingw-w64 gcc; help shows the new options.
- **`ramdisk.py`**: `prepare_kit()` returns a stub folder (`cache/ramdisk-win`) on Windows;
  `session()` starts our SSH ramdisk instead of Legacy-iOS-Kit: pwn DFU with `turdusra1n -D`,
  run `turdus_merula -o -y --override-pongo` with `TURDUS_RAMDISK_FILE=<rd1588_ssh.img4>` and
  the signed 15.8.8 IPSW, then connect with paramiko over `usbmuxd_lite` to port 22 (root/alpine).
  `_WinSSH.run()` returns `subprocess.CompletedProcess` (binary stdin/stdout) so `phone_files`,
  `save()` and `rebuild_var()` work unchanged.  `extract_var_tar_gz()` tested on the built
  `test6.ipsw` (229 entries, 260 MB tar.gz).  Configuration: `RETROST0RM_SSHRD` (default
  `cache/sshramdisk/rd1588_ssh.img4`) and `RETROST0RM_RAMDISK_IPSW` (default a `*15.8.8*.ipsw` in
  cache).  Our `rd1588_ssh` ramdisk contains `newfs_hfs`, `mount_filesystems`, `sshd`/`dropbear`.
- **`jailbreak.py`**: `save --without-key` works on Windows; the device key (palera1n) still
  raises a clear message (not ported yet).  `build.py fetch` skips the palera1n download on
  Windows.
- Still needs the driver switched to imagxhci for a real run (device currently on usbxhci):
  `build.py install` (part 1 + part 2) and `build.py boot` are wired but untested on hardware.

### What next (evaluation, 2027-01-02)

1. **Hardware test of the device side** (first priority once the driver may be switched): `python build.py
   save --without-key` on the activated iOS 15.8.8 phone, then `build.py build`/`install`/`boot` with
   `RETROST0RM_SSHRD` and `RETROST0RM_RAMDISK_IPSW` set.  Everything up to the USB layer is tested
   offline (pipes, blobs, IPSW parser, `_WinSSH` against a local paramiko server, `extract_var_tar_gz`).
2. **iOS 26 port (amy-and-nicole/iphone-7-7p-ios-26)**: repo 177 MB, but needs a Mac (macOS 12+) and
   ~30 GB free + ~22 GB of Apple downloads (`deps/`: iPadOS 26.7.5 A12X ~9.5 GB, iOS 26.6.2 SE2 ~7.3 GB,
   iOS 15.8.8 ~5 GB, iPadOS 17.7/18.7.13 parts).  `run.tool` is a 1386-line zsh script using macOS
   `bspatch`, `hdiutil`, `diskutil`, `xattr`, palera1n/SSHRD_Script and prebuilt Mach-O tools
   (`iBootpatch2`, `openra1n`, `pongoterm`, `gaster`, `lzvn`, `hfsplus`, `aeadec` — sources exist only for
   aeadec, bsdiff and some dylibs).  A Windows port is a multi-day project: Windows builds of
   aeadec/bspatch/lzvn/hfsplus, a Python rewrite of the zsh/hdiutil steps, and our turduswin chain for
   DFU/checkm8/tether boot.  Blocked today by disk space (D: has ~11 GB free; deleting the leftover build
   work dir `out2/building-mdoy4xja`, `wpmount2`, old `wpmount` and friends frees roughly 30+ GB).
3. **iOS 4/5 or iOS 1**: no existing ecosystem to build on (Skeuse's compatibility layer, dyld cache
   patches and overlay are specific to 6.1.4; iOS 5/4 would need a new compat suite; iOS 1 is armv6 with
   a completely different ABI).  Research-only; not recommended before iOS 26.
