# Windows port of retrost0rm (WIP)

Upstream: <https://github.com/channelramble/retrost0rm> (fork: `Magpie0817/retrost0rm`, branch `windows`).
Goal: build / install / boot **iOS 6.1.4 on iPhone 7 (A10)** on Windows 10/11 x64 natively
(no macOS, no WSL), reusing our existing Windows checkm8/turdus toolchain where possible.

> Status: **work in progress**. `build.py` now imports and runs `help` far enough to hit
> the next platform import (`device.py` -> `pty/termios`). Nothing can build yet.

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
