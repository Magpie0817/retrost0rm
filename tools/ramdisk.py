from contextlib import contextmanager
from functools import partial
import gzip
import io
import os
from pathlib import Path
import plistlib
try:
    import pty
except ImportError:  # Windows
    pty = None
import re
import select
import shutil
import signal
import stat
import struct
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import unicodedata
from zipfile import ZipFile

try:
    from . import device, dmgio, firmware, phone_files
except ImportError:
    import device, dmgio, firmware, phone_files

KIT_URL = "https://github.com/LukeZGD/Legacy-iOS-Kit/archive/63179c3b4fe9d070bb0026f76feff8e763d1f37d.tar.gz"  # 16 December 2026
KIT_SHA256 = "224d514fde85ad2fa4c05b9dd5be70fbe89b7be3c3f8be90f741912a1761fa2d"  # without the compression, GitHub may change that
KIT_SERVERS = ("raw.githubusercontent.com", "updates.cdn-apple.com")  # there it gets the parts of its helper system
RD_BUILD = "19H422"
SSH_PORT = 6414
HFS_EPOCH = 2082844800
IDENTIFIER = re.compile(r"\b(?:0x)?[0-9A-Fa-f]{12,}\b")
RESTART = "hold Power + Volume Down until the Apple logo shows"
WINDOWS = sys.platform == "win32"

def _win_kit_dir(cache):
    folder = Path(cache) / "ramdisk-win"
    folder.mkdir(parents=True, exist_ok=True)
    return folder

def _win_ramdisk_paths(cache):
    """The SSH ramdisk image and the signed IPSW its tether boot uses (Windows has no Legacy-iOS-Kit)."""
    cache = Path(cache)
    img4 = Path(os.environ["RETROST0RM_SSHRD"]) if os.environ.get("RETROST0RM_SSHRD") else cache / "sshramdisk" / "rd1588_ssh.img4"
    ipsw = None
    if os.environ.get("RETROST0RM_RAMDISK_IPSW"):
        ipsw = Path(os.environ["RETROST0RM_RAMDISK_IPSW"])
    else:
        found = sorted(cache.glob("*15.8.8*Restore.ipsw")) + sorted(cache.glob("*15.8.8*.ipsw"))
        if found:
            ipsw = found[0]
    if not img4.is_file():
        raise ValueError("the SSH ramdisk image is missing. Set RETROST0RM_SSHRD to rd1588_ssh.img4, or put it at\n"
                         f"{cache / 'sshramdisk' / 'rd1588_ssh.img4'}")
    if ipsw is None or not ipsw.is_file():
        raise ValueError("the signed 15.8.8 IPSW for the SSH ramdisk is missing. Set RETROST0RM_RAMDISK_IPSW to it, or put\n"
                         f"iPhone_4.7_P3_15.8.8_19H422_Restore.ipsw into {cache}")
    return img4.resolve(), ipsw.resolve()

class _WinSSH:
    """Runs shell commands in the SSH ramdisk over usbmux (paramiko).  Returns subprocess.CompletedProcess-like results."""
    def __init__(self, transport):
        self.transport = transport

    def run(self, command, timeout=120, stdin=subprocess.DEVNULL):
        if self.transport is None or not self.transport.is_active():
            raise ValueError("the phone stopped answering")
        try:
            channel = self.transport.open_session(timeout=15)
        except Exception as exc:
            raise ValueError(f"the phone stopped answering ({exc})") from None
        full = "export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:$PATH; " + command
        channel.exec_command(full)
        if stdin is not None and stdin is not subprocess.DEVNULL:
            try:
                data = stdin.read() if hasattr(stdin, "read") else bytes(stdin)
            except Exception:
                data = b""
            if data:
                try:
                    channel.sendall(data)
                except Exception:
                    pass
        try:
            channel.shutdown_write()
        except Exception:
            pass
        out, err = bytearray(), bytearray()
        started = time.monotonic()
        try:
            while True:
                if time.monotonic() - started > timeout:
                    raise ValueError("the phone stopped answering")
                moved = False
                if channel.recv_ready():
                    chunk = channel.recv(65536)
                    if chunk:
                        out += chunk
                        moved = True
                if channel.recv_stderr_ready():
                    chunk = channel.recv_stderr(65536)
                    if chunk:
                        err += chunk
                        moved = True
                if channel.exit_status_ready() and not channel.recv_ready() and not channel.recv_stderr_ready():
                    break
                if not moved:
                    time.sleep(0.01)
            returncode = channel.recv_exit_status()
        finally:
            try:
                channel.close()
            except Exception:
                pass
        return subprocess.CompletedProcess(args=full, returncode=returncode, stdout=bytes(out), stderr=bytes(err))

@contextmanager
def _windows_session(kit, ecid, log):
    """Starts our SSH ramdisk on the phone (checkm8 + tether boot with TURDUS_RAMDISK_FILE) and yields the SSH runner."""
    import paramiko
    cache = Path(kit).resolve().parent
    img4, ipsw = _win_ramdisk_paths(cache)
    turdus = device.prepare_turdus(cache, offline=True)
    log("Starting the SSH ramdisk (the phone must be in DFU mode)...")
    device.ask_for_dfu(log)
    info = device.wait_for_dfu(log)
    if ecid is not None and info["ecid"] != ecid:
        raise ValueError("this is a different phone than before, nothing on it was changed")
    device._win_ensure_usbmuxd(turdus)
    blobs = device._boot_blobs(turdus)
    tmpdir = tempfile.mkdtemp(prefix="retrora1n-")
    transport = None
    try:
        pongo = Path(tmpdir) / "pongo.bin"
        pongo.write_bytes(blobs["pongo_guard"])
        env = device._turdus_env() or dict(os.environ)
        env["TURDUS_RAMDISK_FILE"] = str(img4)
        env["TURDUS_NO_AUTO_PWN"] = "1"
        rc, _ = device.run_pty([device._turdus_bin(turdus, "turdusra1n"), "-D"], turdus, timeout=240, on_line=log, env=env)
        if rc != 0:
            raise ValueError("pwned DFU failed; re-enter DFU mode and try again")
        log("Booting the SSH ramdisk...")
        def boot_log(line):
            log("[ramdisk] " + line)
        def booter():
            try:
                device.run_pty([device._turdus_bin(turdus, "turdus_merula"), "-o", "-y", "-P", "-d",
                                "--override-pongo", str(pongo), str(ipsw)],
                               turdus, timeout=600, on_line=boot_log, env=env)
            except Exception:
                pass
        threading.Thread(target=booter, daemon=True).start()
        runner = None
        deadline = time.monotonic() + 240
        while time.monotonic() < deadline and runner is None:
            sock = device.win_mux_connect(22)
            if sock is not None:
                candidate = None
                try:
                    candidate = paramiko.Transport(sock)
                    candidate.banner_timeout = 30
                    candidate.handshake_timeout = 40
                    candidate.connect(username="root", password="alpine")
                    probe = _WinSSH(candidate)
                    if probe.run("[ -x /usr/bin/mount_filesystems ] && echo ready", timeout=15).returncode == 0:
                        transport, runner = candidate, probe
                        break
                    candidate.close()
                except Exception:
                    if candidate is not None:
                        try:
                            candidate.close()
                        except Exception:
                            pass
            time.sleep(1.5)
        if runner is None:
            raise ValueError("the SSH ramdisk did not answer in time")
        log("Ramdisk up.")
        try:
            yield runner.run
        finally:
            try:
                transport.close()
            except Exception:
                pass
    finally:
        shutil.rmtree(tmpdir, ignore_errors=True)

KIT_PATCHES = (
    (
        'if [[ ! -s ../saved/firstrun || $(cat ../saved/firstrun) != "$platform_ver" || $check_fail == 1 ]]; then',
        'if [[ $check_fail == 1 ]]; then',
    ),
    (
        'install_udev_rules() {\n    local rule="/etc/udev/rules.d/99-libirecovery.rules"',
        'install_udev_rules() {\n    return\n    local rule="/etc/udev/rules.d/99-libirecovery.rules"',
    ),
    (
        'install_depends() {\n    rm -f "../saved/firstrun"',
        'install_depends() {\n    if [[ $skeuse_dfu_only == 1 ]]; then\n        error "Missing tools"\n    fi\n    rm -f "../saved/firstrun"',
    ),
    (
        '    else\n        log "Finding device in Normal mode..."',
        '    elif [[ $skeuse_dfu_only == 1 ]]; then\n        log "Skipping Normal mode check (DFU mode)..."\n    else\n        log "Finding device in Normal mode..."',
    ),
)

class _ZipSlice:
    def __init__(self, stream, start, size):
        self._s, self._start, self._size, self._pos = stream, start, size, 0

    def seek(self, offset, whence=0):
        if whence == 0:
            self._pos = offset
        elif whence == 1:
            self._pos += offset
        elif whence == 2:
            self._pos = self._size + offset
        else:
            raise ValueError("invalid whence")
        self._pos = max(0, min(self._pos, self._size))
        return self._pos

    def tell(self):
        return self._pos

    def read(self, n=-1):
        rem = self._size - self._pos
        if rem <= 0:
            return b""
        take = rem if n is None or n < 0 else min(n, rem)
        self._s.seek(self._start + self._pos)
        data = self._s.read(take)
        self._pos += len(data)
        return data

def _kit_dir(cache):
    base = Path(cache) / "legacy-ios-kit"
    if not base.is_dir():
        return None
    for child in sorted(base.iterdir()):
        if child.is_dir() and (child / "restore.sh").is_file():
            return child
    return None

def _patch_kit(kit):
    sh = Path(kit) / "restore.sh"
    src = sh.read_text(encoding="utf-8")
    changed = False
    for old, new in KIT_PATCHES:
        if new in src:
            continue
        if src.count(old) != 1:
            raise ValueError(f"this Legacy iOS Kit doesn't fit: {kit}\nDelete this folder and try again, the script downloads the right one then")
        src = src.replace(old, new)
        changed = True
    if changed:
        sh.write_text(src, encoding="utf-8")

def _make_runnable(kit):
    """A copy from the Internet, a cloud drive or a backup can lack the right to run its programs."""
    bins = kit / "bin" / "macos"
    for path in bins.rglob("*"):
        if path.is_file():
            try:
                path.chmod(0o755)
            except OSError:
                pass
    if bins.is_dir():
        subprocess.run(["/usr/bin/xattr", "-dr", "com.apple.quarantine", str(bins)],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def prepare_kit(cache, offline=False, log=None):
    cache = Path(cache).resolve()
    if WINDOWS:  # no Legacy-iOS-Kit on Windows: the SSH ramdisk is started by our own tools
        return _win_kit_dir(cache)
    kit = _kit_dir(cache)
    if kit is not None:
        _patch_kit(kit)
        _make_runnable(kit)
        return kit
    if offline:
        raise FileNotFoundError(f"missing Legacy iOS Kit in {cache / 'legacy-ios-kit'}; run fetch online first")
    base = cache / "legacy-ios-kit"
    base.mkdir(parents=True, exist_ok=True)
    if log:
        log("Downloading Legacy iOS Kit...")
    with tempfile.TemporaryDirectory(dir=base) as scratch:
        tgz = Path(scratch) / "kit.tar.gz"
        for wait in (3, 10, 30, 0):
            if not subprocess.run(["/usr/bin/curl", "--http1.1", "-fL", "-#", "--proto", "=https", "--proto-redir", "=https",
                                   "--connect-timeout", "30", "--speed-limit", "1024", "--speed-time", "30",
                                   "-o", str(tgz), KIT_URL]).returncode:
                break
            time.sleep(wait)
        else:
            raise ValueError("Legacy iOS Kit can't be downloaded. Check the Internet connection and try again")
        with gzip.open(tgz) as stream:
            if firmware.digest(stream).hex() != KIT_SHA256:
                raise ValueError(f"SHA-256 mismatch: {KIT_URL}")
        staging = Path(scratch) / "extract"
        staging.mkdir()
        with tarfile.open(tgz, "r:gz") as tar:
            for member in tar.getmembers():
                name = member.name
                if name.startswith("/") or ".." in Path(name).parts or member.isdev():
                    raise ValueError(f"unsafe entry in Legacy iOS Kit: {name}")
            if hasattr(tarfile, "data_filter"):
                tar.extractall(staging, filter="data")
            else:
                tar.extractall(staging)
        roots = [p for p in staging.iterdir() if p.is_dir() and (p / "restore.sh").is_file()]
        if len(roots) != 1:
            raise ValueError("unexpected Legacy iOS Kit layout")
        target = base / "Legacy-iOS-Kit-main"  # the README names this folder
        if target.exists():
            shutil.rmtree(target)
        shutil.move(str(roots[0]), str(target))
    _make_runnable(target)
    _patch_kit(target)
    return target

def check_parts(kit, offline=False, product="iPhone9,*"):
    """The kit fetches the parts of its helper system when it starts it for the first time. When installing, the phone is already
    erased by then, so this looks beforehand whether that will work."""
    if WINDOWS:
        _win_ramdisk_paths(Path(kit).resolve().parent)
        return
    if any(kit.glob(f"saved/{product}/ramdisk_{RD_BUILD}/*.trustcache")):  # the last part
        return
    if offline:
        raise ValueError("part 2 of installing needs files that it downloads the first time.\n"
                         "Leave out --offline this once. Nothing on the iPhone was changed")
    for server in KIT_SERVERS:
        for _ in range(3):
            if not subprocess.run(["/usr/bin/curl", "-s", "-o", "/dev/null", "--max-time", "20", f"https://{server}/"]).returncode:
                break
            time.sleep(1)
        else:
            raise ValueError(f"this Mac can't reach {server}, and part 2 of installing needs it.\n"
                             "Check the Internet connection or use another network. Nothing on the iPhone was changed")

def _read_extents(dmg, hfs_off, bs, size, extents):
    rem = size
    for start, count in extents:
        if not count or rem <= 0:
            break
        pos = hfs_off + start * bs
        avail = min(rem, count * bs)
        while avail > 0:
            take = min(avail, 1 << 20)
            yield dmg.read(pos, take)
            pos += take
            avail -= take
            rem -= take

class _ExtentReader(io.RawIOBase):
    def __init__(self, dmg, hfs_off, bs, size, extents):
        self._it = _read_extents(dmg, hfs_off, bs, size, extents)
        self._buf = b""

    def readable(self):
        return True

    def read(self, n=-1):
        if n is None or n < 0:
            chunks = [self._buf] if self._buf else []
            self._buf = b""
            chunks.extend(self._it)
            return b"".join(chunks)
        while len(self._buf) < n:
            try:
                self._buf += next(self._it)
            except StopIteration:
                break
        out, self._buf = self._buf[:n], self._buf[n:]
        return out

def _extract_var_from_dmg(dmg, out_path):
    hfs_off = dmg.hfs_offset()
    vh = dmg.read(hfs_off + 1024, 512)
    if vh[:2] != b"HX":
        raise ValueError("not an HFSX volume")
    bs = struct.unpack_from(">I", vh, 40)[0]
    cat_size, _, cat_total = struct.unpack_from(">QII", vh, 272)
    cat_ext = [struct.unpack_from(">II", vh, 272 + 16 + 8 * i) for i in range(8)]
    if sum(c for _, c in cat_ext) != cat_total:
        raise ValueError("catalog overflow extents unsupported")
    cdata = b"".join(dmg.read(hfs_off + s * bs, c * bs) for s, c in cat_ext if c)[:cat_size]
    nsz = struct.unpack_from(">H", cdata, 32)[0]
    node = struct.unpack_from(">I", cdata, 24)[0]

    children = {}
    while node:
        base = node * nsz
        nrec = struct.unpack_from(">H", cdata, base + 10)[0]
        for i in range(nrec):
            ro = struct.unpack_from(">H", cdata, base + nsz - 2 * (i + 1))[0]
            p = base + ro
            klen = struct.unpack_from(">H", cdata, p)[0]
            parent = struct.unpack_from(">I", cdata, p + 2)[0]
            nl = struct.unpack_from(">H", cdata, p + 6)[0]
            name = cdata[p + 8:p + 8 + nl * 2].decode("utf-16-be")
            dd = p + 2 + klen
            dd += dd & 1
            typ = struct.unpack_from(">h", cdata, dd)[0]
            if typ not in (1, 2):
                continue
            cnid = struct.unpack_from(">I", cdata, dd + 8)[0]
            mtime = max(0, struct.unpack_from(">I", cdata, dd + 16)[0] - HFS_EPOCH)
            uid, gid = struct.unpack_from(">II", cdata, dd + 32)
            mode = struct.unpack_from(">H", cdata, dd + 42)[0]
            if typ == 1:
                children.setdefault(parent, []).append(("d", name, cnid, uid, gid, mode, mtime, 0, ()))
            else:
                fsize = struct.unpack_from(">Q", cdata, dd + 88)[0]
                ext = tuple(struct.unpack_from(">II", cdata, dd + 104 + 8 * j) for j in range(8))
                children.setdefault(parent, []).append(("f", name, cnid, uid, gid, mode, mtime, fsize, ext))
        node = struct.unpack_from(">I", cdata, base)[0]

    def find_child(parent_cnid, target):
        for entry in children.get(parent_cnid, ()):
            if entry[0] == "d" and unicodedata.normalize("NFC", entry[1]) == target:
                return entry
        return None

    priv = find_child(2, "private")
    var = find_child(priv[2], "var") if priv else None
    if var is None:
        raise ValueError("missing /private/var in IPSW")

    count = 0
    saw_mobile = False
    with gzip.open(out_path, "wb", compresslevel=1) as gz:
        with tarfile.open(fileobj=gz, mode="w", format=tarfile.GNU_FORMAT) as tf:
            root_ti = tarfile.TarInfo(".")
            root_ti.type = tarfile.DIRTYPE
            root_ti.uid, root_ti.gid = var[3], var[4]
            root_ti.mode = var[5] & 0o7777
            root_ti.mtime = var[6]
            tf.addfile(root_ti)
            count += 1

            def emit_dir(cnid, prefix):
                nonlocal count, saw_mobile
                for kind, name, cid, uid, gid, mode, mtime, fsize, ext in sorted(children.get(cnid, ()), key=lambda e: e[1]):
                    rel = f"{prefix}/{name}" if prefix else name
                    if rel == "mobile":
                        saw_mobile = True
                    ti = tarfile.TarInfo("./" + rel)
                    ti.uid, ti.gid, ti.uname, ti.gname = uid, gid, "", ""
                    ti.mode = mode & 0o7777
                    ti.mtime = mtime
                    if kind == "d":
                        ti.type = tarfile.DIRTYPE
                        tf.addfile(ti)
                        count += 1
                        emit_dir(cid, rel)
                    elif stat.S_ISLNK(mode):
                        ti.type = tarfile.SYMTYPE
                        ti.linkname = b"".join(_read_extents(dmg, hfs_off, bs, fsize, ext)).decode("utf-8")
                        tf.addfile(ti)
                        count += 1
                    else:
                        ti.type = tarfile.REGTYPE
                        ti.size = fsize
                        tf.addfile(ti, _ExtentReader(dmg, hfs_off, bs, fsize, ext) if fsize else io.BytesIO(b""))
                        count += 1

            emit_dir(var[2], "")
    if count < 50 or not saw_mobile:
        raise ValueError(f"incomplete /private/var ({count} entries)")
    return count

def extract_var_tar_gz(ipsw_path, out_path, log=None):
    ipsw_path = Path(ipsw_path)
    with ZipFile(ipsw_path) as archive:
        manifest = plistlib.loads(archive.read("BuildManifest.plist"))
        paths = {item["Manifest"]["OS"]["Info"]["Path"]
                 for item in manifest["BuildIdentities"]
                 if item["Info"]["DeviceClass"] in ("d10ap", "d101ap")}
        if len(paths) != 1:
            raise ValueError("missing D10/D101 OS entry in BuildManifest")
        info = archive.getinfo(paths.pop())
        if info.compress_type == 0:
            with ipsw_path.open("rb") as raw:
                raw.seek(info.header_offset)
                nlen, xlen = struct.unpack_from("<HH", raw.read(30), 26)
                dmg = dmgio.Dmg(_ZipSlice(raw, info.header_offset + 30 + nlen + xlen, info.file_size))
                count = _extract_var_from_dmg(dmg, out_path)
        else:
            with tempfile.TemporaryDirectory(dir=Path(out_path).parent) as scratch:
                tmp_dmg = Path(scratch) / "os.dmg"
                with archive.open(info) as src, tmp_dmg.open("wb") as dst:
                    shutil.copyfileobj(src, dst, 4 * 1024**2)
                dmg = dmgio.Dmg(tmp_dmg)
                try:
                    count = _extract_var_from_dmg(dmg, out_path)
                finally:
                    dmg.close()
    if log:
        log(f"Prepared /private/var ({count} entries, {Path(out_path).stat().st_size / 1e6:.1f} MB).")
    return count

class LockedOut(ValueError):
    """The phone answers, but neither the key nor the password opens it."""

def _ssh(sshpass, command, timeout=120, stdin=subprocess.DEVNULL, port=SSH_PORT, key=None):
    """Runs a command as root, with the password alpine. If there is a key it comes first: iOS 6 opens with nothing else."""
    ssh = ["/usr/bin/ssh", "-p", str(port), "-o", "StrictHostKeyChecking=no", "-o", "UserKnownHostsFile=/dev/null",
           "-o", "HostKeyAlgorithms=+ssh-rsa", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=10"]
    ways = [[str(sshpass), "-p", "alpine", *ssh, "-o", "PubkeyAuthentication=no"]]
    if key and key.exists():
        key.chmod(0o600)  # ssh ignores a key that others could read, for example one from a backup
        ways.insert(0, [*ssh, "-i", str(key), "-o", "IdentitiesOnly=yes", "-o", "BatchMode=yes"])
    for way in ways:
        try:
            result = subprocess.run([*way, "root@127.0.0.1", "export PATH=/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:$PATH; " + command],
                                    stdin=stdin, capture_output=True, timeout=timeout)
        except subprocess.TimeoutExpired:
            raise ValueError("the phone stopped answering") from None
        if 0 <= result.returncode < 255:
            return result
        reason = result.stderr.decode("utf-8", "replace").strip()
        if "Permission denied" not in reason:
            raise ValueError(f"no connection to the phone, check the cable ({reason})")
    raise LockedOut(f"the phone doesn't let this Mac in ({reason})")

def _text(result):
    return (result.stdout + result.stderr).decode("utf-8", "replace").strip()

def _clean(raw):
    return IDENTIFIER.sub("<id>", device.ANSI.sub("", raw.decode("utf-8", "replace")))

@contextmanager
def session(kit, ecid, log):
    """Start the kit's helper system on this phone, gives a function that runs commands in it."""
    if WINDOWS:
        with _windows_session(kit, ecid, log) as run:
            yield run
        return
    sshpass = kit / "bin" / "macos" / "sshpass"
    if not sshpass.is_file():
        raise ValueError(f"missing sshpass: {sshpass}")
    # Only this phone may be connected, its files must never reach another one.
    device.wait_until_alone(log)
    for stale in kit.glob("tmp*"):
        shutil.rmtree(stale, ignore_errors=True)

    cmd = ["bash", str(kit / "restore.sh"),
           "--no-version-check", "--no-color", "--no-finder", "--no-internet-check", "--old-menu", "--sshrd"]
    env = dict(os.environ, TERM="xterm", device_rd_build=RD_BUILD, skeuse_dfu_only="1")
    master, slave = pty.openpty()
    try:
        proc = subprocess.Popen(
            cmd, cwd=str(kit), env=env, stdin=slave, stdout=slave, stderr=slave,
            start_new_session=True, close_fds=True,
        )
    except BaseException:
        os.close(master)
        raise
    finally:
        os.close(slave)

    ready, done, tail, leave = threading.Event(), threading.Event(), [], []

    def reader():
        buf = b""
        while not done.is_set():
            r, _, _ = select.select([master], [], [], 0.25)
            if r:
                try:
                    data = os.read(master, 65536)
                except OSError:
                    break
                if not data:
                    break
                buf += data
                parts = re.split(rb"[\r\n]+", buf)
                buf = parts.pop()
                for raw in parts:
                    line = _clean(raw).strip()
                    if not line:
                        continue
                    tail.append(line)
                    if len(tail) > 40:
                        del tail[:-40]
                    log("[ramdisk] " + line)
                    if re.search(r"Password: alpine \| Port: ?%d|SSH Ramdisk Menu" % SSH_PORT, line):
                        ready.set()
                    leave.extend(re.findall(r"\b\d+(?=\) Exit\b)", line))
                    if "Press Enter" in line:
                        try:
                            os.write(master, b"\n")
                        except OSError:
                            pass
                    elif "(Y/n)" in line or "(y/N)" in line:
                        try:
                            os.write(master, b"y\n")
                        except OSError:
                            pass
                if buf:
                    prompt = _clean(buf)
                    if "Press Enter" in prompt:
                        log("[ramdisk] " + prompt.strip())
                        buf = b""
                        try:
                            os.write(master, b"\n")
                        except OSError:
                            pass
                    elif "(Y/n)" in prompt or "(y/N)" in prompt:
                        log("[ramdisk] " + prompt.strip())
                        buf = b""
                        try:
                            os.write(master, b"y\n")
                        except OSError:
                            pass
            elif proc.poll() is not None:
                break

    reading = threading.Thread(target=reader, daemon=True)
    reading.start()
    try:
        started = time.monotonic()
        while not ready.is_set():
            if proc.poll() is not None:
                raise ValueError("ramdisk exited early:\n" + "\n".join(tail[-8:]))
            if time.monotonic() - started > 900:
                raise ValueError("ramdisk timed out")
            if device.dfu_ecids() - {ecid}:
                raise ValueError("a different phone is in DFU mode; connect only one")
            time.sleep(1)

        log("Ramdisk up.")
        run, problem = partial(_ssh, sshpass), None
        for _ in range(40):
            try:
                # Only the helper system has this script. A jailbroken phone could answer as well.
                if run("[ -x /usr/bin/mount_filesystems ]", timeout=15).returncode == 0:
                    break
                problem = "not the helper system"
            except ValueError as error:
                problem = error
            time.sleep(2)
        else:
            raise ValueError(f"ramdisk SSH failed: {problem}")
        yield run
    finally:
        if leave:  # the other numbers in the kit's menu can erase the phone
            try:
                os.write(master, f"{leave[-1]}\n".encode())
            except OSError:
                pass
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            pass
        done.set()
        reading.join(timeout=2)
        os.close(master)
        for sig in (signal.SIGTERM, signal.SIGKILL):
            if proc.poll() is not None:
                break
            try:
                os.killpg(proc.pid, sig)
            except (ProcessLookupError, PermissionError):
                pass
            try:
                proc.send_signal(sig)
            except (ProcessLookupError, PermissionError):
                pass
            try:
                proc.wait(timeout=2)
            except subprocess.TimeoutExpired:
                pass
        for stale in kit.glob("tmp*"):
            shutil.rmtree(stale, ignore_errors=True)

def _restart(run):
    try:
        run("for n in 2 6 1 7; do umount /mnt$n; done 2>/dev/null; sync; /sbin/reboot", timeout=30)
    except (ValueError, OSError):
        pass
    time.sleep(3)

@device.finder_waits()
def save(cache, saves, offline=False, log=None):
    """Saves what lies on the data partition. The device key doesn't, only jailbreak.py gets it."""
    log = log or (lambda line: None)
    cache, saves = Path(cache).resolve(), Path(saves)
    log, log_path = device._tee_log(cache, "save", log)
    log(f"Log: {log_path}")
    kit = prepare_kit(cache, offline=offline, log=log)

    log("The phone must run stock iOS 15, be activated and have no passcode. Its data\n"
        "is only read. The device key for push notifications and iMessage can't be saved\n"
        "this way.")
    device.ask_for_dfu(log)
    ecid = device.wait_for_dfu(log)["ecid"]
    target = phone_files.folder(saves, ecid)
    if target.exists() and phone_files.missing(target).keys() <= {phone_files.KEY}:
        raise FileExistsError(f"this phone is already saved in {saves}, nothing was changed. To leave DFU mode, {RESTART}")
    saves.mkdir(parents=True, exist_ok=True)
    run = None
    try:
        with tempfile.TemporaryDirectory(dir=saves) as scratch, session(kit, ecid, log) as run:
            try:
                log("Opening the phone's storage...")
                opened = run(phone_files.OPEN)
                log(IDENTIFIER.sub("<id>", _text(opened)))
                if opened.returncode != 0:
                    raise ValueError("could not open the phone's storage. It needs stock iOS 15 without a passcode")
                copy = Path(scratch) / "copy"
                phone_files.fetch(run, copy, log)
                gaps = phone_files.keep(copy, target, log)
                log(f"Saved in {saves}. Keep these files private, they only work on this phone.")
            finally:
                log(f"Restarting the phone. If it stays black,\n{RESTART}.")
                _restart(run)
    finally:
        if not run:
            log(f"Nothing on the phone was changed. To restart it, {RESTART}.")
    no_key = gaps.pop(phone_files.KEY, None)  # said at the beginning
    for part in gaps:
        log(phone_files.warning(part))
    if not no_key:  # this way never reads one, so it's from an earlier save
        log(phone_files.OLD_KEY)
    elif not gaps:
        log("Done. The phone goes back to iOS 15, installing puts the files back.")

@device.finder_waits()
def rebuild_var(cache, ipsw_path, choose, offline=False, log=None):
    """choose gets the phone's ECID before anything is erased and returns the files to put back."""
    log = log or (lambda line: None)
    cache = Path(cache).resolve()
    log, log_path = device._tee_log(cache, "ramdisk", log)
    log(f"Log: {log_path}")
    kit = prepare_kit(cache, offline=offline, log=log)

    log("Rebuilding /private/var as plain HFS+...")
    with tempfile.TemporaryDirectory(dir=cache) as scratch:
        var_tgz = Path(scratch) / "var.tar.gz"
        extract_var_tar_gz(ipsw_path, var_tgz, log=log)

        device.ask_for_dfu(log)
        ecid = device.wait_for_dfu(log)["ecid"]
        files = choose(ecid)

        with session(kit, ecid, log) as run:
            log("Formatting /private/var...")
            out = _text(run(
                "[ -x /usr/bin/mount_filesystems ] || exit 1; "  # never format another phone
                "umount /mnt1 /mnt2 2>/dev/null; "
                "dd if=/dev/zero of=/dev/rdisk0s1s2 bs=1048576 count=8 2>&1; "
                "mkdir -p /mnt1 /mnt2; "
                "/sbin/newfs_hfs -s -J -v Data /dev/rdisk0s1s2 2>&1 && "
                "/sbin/mount_hfs /dev/disk0s1s2 /mnt2 2>&1; mount | grep mnt2"
            ))
            log(out)
            if "/mnt2" not in out or "protect" in out:
                raise ValueError("failed to format plain HFS+ /private/var")

            log("Writing /private/var...")
            with var_tgz.open("rb") as stream:
                out = _text(run(
                    "cd /mnt2 && gunzip -c | tar --numeric-owner -xpf - 2>&1; echo TAR_RC=$?",
                    timeout=900, stdin=stream,
                ))
            log(out[-400:])
            if "TAR_RC=0" not in out:
                raise ValueError("failed extracting /private/var")

            try:
                if files:
                    phone_files.put_back(run, files)
                    log("This phone's saved files are back in place.")
            finally:
                # Also after an error above, iOS 6 can boot without these files.
                out = _text(run(
                    "mkdir -p /mnt2/wireless/baseband_data && "
                    "chown 25:25 /mnt2/wireless/baseband_data && "
                    "chmod 755 /mnt2/wireless/baseband_data; "
                    "nvram -d obliteration 2>/dev/null; nvram -d boot-command 2>/dev/null; "
                    "sync; umount /mnt2; echo UMOUNT=$?"
                ))
                log(out)
                if "UMOUNT=0" not in out:
                    raise ValueError("failed unmounting /mnt2")

                log("/private/var ready, rebooting...")
                _restart(run)
