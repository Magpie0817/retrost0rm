import base64
from contextlib import contextmanager
import hashlib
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
import struct
import subprocess
import sys
import tarfile
import tempfile
import time
import zlib

try:
    from . import firmware
except ImportError:
    import firmware

TURDUS = firmware.Download(
    "https://sep.lol/files/releases/v1.3r3/"
    "721382e5b616c761ecf15ae315aa812def9fc9d6c91d05d75d0322f4606fd8d4cfff8144d33a7e7e703b50096a7c411a/"
    "turdus_m3rula_v1.3_1fc7203b_macosx.tar.gz",
    3445459,
    "21acd38b6213c2f25f3fe6fb5b46047e1f9a7fdc67b641cb11c425b64113a7bd",
)
TURDUS_SHA384 = "721382e5b616c761ecf15ae315aa812def9fc9d6c91d05d75d0322f4606fd8d4cfff8144d33a7e7e703b50096a7c411a"
BINARIES = {
    "turdusra1n": "4dfdc78cd31984924c670c074cdfad8ace8802ffa46f458ff0fbe027c63d2b52",
    "turdus_merula": "46403a86c9fc3cbc27fa6758984d8aee40363a13b8071fb7438a27d0a304c460",
}
KPF_RAW_SHA384 = "168cb0e99d8684abe7a30e05a9fc9e27096e622fd0238f07f592fd86e21e147c6af997596eeea2a0d41bfb6b67bfdb80"
KPF_SHA256 = "c37c341dc6198480349934cf2d6b2cffe651fba58892f9ebbd0d353f1467f7d8"
KPF_CMD = 0x7134
KPF_PROLOGUE = bytes.fromhex("ff4304d1")
KPF_RET = bytes.fromhex("c0035fd6")
PONGO_RAW_SHA384 = "203ee2b4b8ab310e2c536b790d1e7051e37deaa2f05252aeab97ccef8b457db0ad16d5bb786c09856463e6f3693be0b5"
PONGO_SHA256 = {
    True: "30b822dbd29ada24d8a0952fc08caed1f4f75b0abe020057413ca30fe63c786e",
    False: "6b2ac202b748ec17b588687d2214b327dee92431b85c1c4a5aca198a386c8851",
}
# The last code before the kernel, from start_guard.S. It goes into unused space of PongoOS.
START_FLUSH = 0x718
START_GUARD = zlib.decompress(base64.b64decode(
    "eNrtU19IVGkUP3e+e+/cJkc/ZSCZ1HFzFkSWMDR2zP582rQPEUTXWYolmNxJDZJAaaGWdruIWmGRd+ghNBhrG4W79IcQdqTAP5D7IFts8vmq6x+03bVp9sWZdut27jhKD7uv60sXfnzn"
    "nHv+/M453/cGwOUpJnyjAB/rb2j9cubjNA/0cpbPZ0hk6uP8/19sx/nnIA5KoDtVHw9KkPhR6OpxgvbCmazmVwWn4Uxu5Wn9dUZ/vabvzehFPLKP8GlE8JqQ2A8QiAvnHm3HneZk9vqW"
    "FBkvic1wYNxmRBZiuAb4ppH8dNyc57JKxL7WZoAbZKWah+a/DZOVrdyS50zzJyu/55LCPd8o67UIdKtznr7WIMbkjvq46V+1l8xUr/t4UW4HMhHJZ4mQaQamD6/F3lQNgMF0fIYzyuoh"
    "zCU+FHTJ4neCJNoIBDpPNfgaASqjIuh/m+aWdpC6GijQfhdL2ztd4HuL9gXiMGRBU3dgjnuSpl5D+wLZbMiipn6GtlU9y5AVTS3N6J9u+2KyEzTVi3oEoOpuaI8eKWV/1QurfBaIaOzG"
    "fx2g6Lus2cwM53WArH+etmXrO/E8kAX0rp/FRAEq+/EcQNybOBkbFuTTNdjzwIQ3lkR+6Rl+ML93pNAwCQt7avK5gP3aEAQxQoJT4xSODHjHexazIM8shZZXI5AbPy7k/rzjuvsS8pZN"
    "c6flJxPthehiKamApexelloEeWKeSr3RPy9M2lhNVfActMwSUvYbzvfrAsirPVtU17RbqZstcFU0Had4Oira/BCLUkiMIlcrZz+wIbt2R50G++l6nH8jAbooAl0mkvEMe7t/AGL4748f"
    "0D8ba+dgbYq16Sz8mr0rpze+fGHyPoXUAxek/ovDGeQwVuiqOIMcxgodFXfKYciqDQJQAVjKJrIUoWyoBLnVZrhZbxX+5Sturj/bsAegIExhtgiOtOE+D93ym0v2iFtB+djtp6a2V1O1"
    "x5qa/HIbXJHZ+U12TT2J8pIDBo9i3icoX86FwauZGut3nPp4KHkxHEp+FyZ09a18+A5KoIqLuLMO0d/V4H3aE1VYeFiBRMgGARHcaX8JffrRjjvVB8pJ3TId+Sra7Kx7Rexlzz/5xf2w"
    "eNwdF2hZXBDLDn+v8GcStBzEfvG+t/z+zgy0K6BHfJCY+8cMrPHqm7Lm060S2td6Ee/WexyBg60="
))
PONGO_GUARD = 0x31800
GUARD_TRIES = 3  # after so many starts that hang, PongoOS's own last steps get a chance
PONGO_USB = {0x4250: (0x37080088, 0xd503201f)}  # place: (PongoOS's instruction, ours). Shut USB down now instead of waiting for it
PONGO_WORDS = {
    0x4a68: (0x97fff72e, 0x94000000 | PONGO_GUARD + START_FLUSH - 0x4a68 >> 2),  # turn the caches off with start_flush
    0x4b0c: (0xaa1303e2, 0x91410262),  # the last jump goes through a page 256 KB further: the kernel makes its first page tables in this one
    0x1040: (0x10000183, 0x10000003 | PONGO_GUARD - 0x1040 >> 2 << 5),  # what is copied there: start_guard
    0x1044: (0x91027064, 0x91000064 | START_FLUSH << 10),  # and how much
}
BOOTARGS = "debug=0x14e wdt=-1 amfi_get_out_of_my_way=1 cs_enforcement_disable=1 msgbuf=1048576"
DFU_VID = 0x05AC
DFU_PID = 0x1227
PONGO_PID = 0x4141
CHIP_ID = 0x8010
BOARDS = {0x08: "iPhone9,1", 0x0C: "iPhone9,3"}
USB_WATCH_SECONDS = 180
USB_HINT_SECONDS = 30  # a start that works shows up after 10 to 17 seconds
# What Finder uses to look at every iPhone
FINDER = ("AMPDevicesAgent", "AMPDeviceDiscoveryAgent", "MobileDeviceUpdater")
ANSI = re.compile(r"\x1b\[[0-9;?]*[A-Za-z]")

def _digest(path, algorithm):
    h = hashlib.new(algorithm)
    with Path(path).open("rb") as f:
        for block in iter(lambda: f.read(4 * 1024**2), b""):
            h.update(block)
    return h.hexdigest()

def _sha256(path):
    return _digest(path, "sha256")

def _sha384(path):
    return _digest(path, "sha384")

def turdus_dir(cache):
    return Path(cache) / "turdus"

def _valid_turdus(folder):
    folder = Path(folder)
    for name, expected in BINARIES.items():
        path = folder / "bin" / name
        if not path.is_file() or _sha256(path) != expected:
            return False
    return (folder / "image4").is_dir() and (folder / "block").is_dir()

def prepare_turdus(cache, offline=False):
    cache = Path(cache).resolve()
    target = turdus_dir(cache)
    if _valid_turdus(target):
        for name in BINARIES:
            (target / "bin" / name).chmod(0o755)  # a cloud drive or a backup doesn't always keep that
        return target
    cache.mkdir(parents=True, exist_ok=True)
    archive, _ = TURDUS.obtain(cache, offline)
    if _sha384(archive) != TURDUS_SHA384:
        raise ValueError("turdus archive SHA-384 mismatch")
    staging = Path(tempfile.mkdtemp(prefix="turdus.tmp-", dir=cache))
    try:
        with tarfile.open(archive, "r:gz") as tar:
            for member in tar.getmembers():
                name = member.name
                if (member.issym() or member.islnk() or member.isdev()
                        or name.startswith("/") or ".." in Path(name).parts
                        or not (member.isfile() or member.isdir())):
                    raise ValueError(f"unsafe entry in turdus archive: {name}")
            if hasattr(tarfile, "data_filter"):
                tar.extractall(staging, filter="data")
            else:
                tar.extractall(staging)
        for name, expected in BINARIES.items():
            path = staging / "bin" / name
            if not path.is_file() or _sha256(path) != expected:
                raise ValueError(f"{name} SHA-256 mismatch")
            path.chmod(0o755)
        (staging / "image4").mkdir(exist_ok=True)
        (staging / "block").mkdir(exist_ok=True)
        # In a folder whose programs are damaged or missing, what starts this phone has to stay (image4 and block).
        shutil.copytree(staging, target, dirs_exist_ok=True)
    finally:
        if staging.exists():
            shutil.rmtree(staging, ignore_errors=True)
    return target

def _extract_embedded(turdusra1n, sha384, max_bytes):
    import zstandard
    data = Path(turdusra1n).read_bytes()
    for match in re.finditer(re.escape(b"\x28\xb5\x2f\xfd"), data):
        try:
            raw = zstandard.ZstdDecompressor().decompressobj().decompress(data[match.start():match.start() + max_bytes])
        except Exception:
            continue
        if hashlib.sha384(raw).hexdigest() == sha384:
            return raw
    raise ValueError(f"embedded module {sha384[:16]} not found in turdusra1n")

def build_kpf(turdusra1n):
    raw = _extract_embedded(turdusra1n, KPF_RAW_SHA384, 40000)
    if raw[KPF_CMD:KPF_CMD + 4] != KPF_PROLOGUE:
        raise ValueError("unexpected KPF prologue")
    patched = bytearray(raw)
    patched[KPF_CMD:KPF_CMD + 4] = KPF_RET
    result = bytes(patched)
    if hashlib.sha256(result).hexdigest() != KPF_SHA256:
        raise ValueError("KPF SHA-256 mismatch")
    return result

def build_pongo(turdusra1n, guard=True):
    """guard=False: with PongoOS's own last steps."""
    raw = _extract_embedded(turdusra1n, PONGO_RAW_SHA384, 200000)
    patched = bytearray(raw)
    for place, (theirs, ours) in {**PONGO_USB, **(PONGO_WORDS if guard else {})}.items():
        if struct.unpack_from("<I", raw, place)[0] != theirs:
            raise ValueError(f"unexpected PongoOS code at {place:#x}")
        struct.pack_into("<I", patched, place, ours)
    if guard:
        if any(raw[PONGO_GUARD:PONGO_GUARD + len(START_GUARD)]):
            raise ValueError("no space for the start guard in PongoOS")
        patched[PONGO_GUARD:PONGO_GUARD + len(START_GUARD)] = START_GUARD
    result = bytes(patched)
    if hashlib.sha256(result).hexdigest() != PONGO_SHA256[guard]:
        raise ValueError("PongoOS SHA-256 mismatch")
    return result

def _write_pongo(folder, turdusra1n):
    """PongoOS with the start guard and without it. Returns a function that picks one by the number of starts that hung."""
    files = [Path(folder) / name for name in ("pongo.bin", "pongo-plain.bin")]
    for path, guard in zip(files, (True, False)):
        path.write_bytes(build_pongo(turdusra1n, guard))
    return lambda hung: files[hung >= GUARD_TRIES]

# A program of its own, so that Finder goes on even if this one crashes or gets killed: its input ends with this one, and nothing
# else ends it, not even "killall Python". macOS starts Finder's helpers whenever something asks for them, so it looks again and again.
# All windows of the script share one lock. The last one that lets go of it wakes Finder up.
FINDER_WAITS = """
import fcntl, select, signal, subprocess, sys
for number in (signal.SIGHUP, signal.SIGINT, signal.SIGTERM):
    signal.signal(number, signal.SIG_IGN)
def tell(what):
    subprocess.run(["/usr/bin/killall", what, *sys.argv[2:]], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
with open(sys.argv[1], "w") as lock:
    fcntl.flock(lock, fcntl.LOCK_SH)
    tell("-STOP")
    try:
        print(flush=True)
    except OSError:
        pass  # the script is gone already
    while not select.select([sys.stdin], [], [], 2)[0]:
        tell("-STOP")
    fcntl.flock(lock, fcntl.LOCK_UN)
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit()
    tell("-CONT")
"""
_finder_waits = 0

@contextmanager
def finder_waits():
    """Finder looks at every iPhone that appears, also at one in DFU mode while something else talks to it. It stands still
    until this is over, and always goes on then: without that, it sees no iPhone until its user logs out."""
    global _finder_waits
    if sys.platform != "darwin":  # no Finder watching USB devices on Windows or Linux
        yield
        return
    _finder_waits += 1
    helper = None
    try:
        if _finder_waits == 1:  # a step can be part of a longer one
            helper = subprocess.Popen([sys.executable, "-I", "-c", FINDER_WAITS, Path(tempfile.gettempdir()) / "retrora1n-finder", *FINDER],
                                      stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, start_new_session=True)
            helper.stdout.readline()
        yield
    finally:
        _finder_waits -= 1
        if helper:
            helper.communicate()

def _usb_devices():
    if sys.platform != "darwin":
        raise ValueError("macOS required")
    devices = {}
    for classname in ("IOUSBHostDevice", "IOUSBDevice"):
        for _ in range(3):
            try:
                result = subprocess.run(
                    ["/usr/sbin/ioreg", "-a", "-r", "-c", classname, "-d", "1"],
                    capture_output=True, timeout=10,
                )
                break
            except subprocess.TimeoutExpired:
                pass
        else:
            raise ValueError("macOS doesn't list the connected USB devices, restart the Mac and try again")
        if result.returncode != 0 or not result.stdout.strip():
            continue
        try:
            parsed = plistlib.loads(result.stdout)
        except (ValueError, plistlib.InvalidFileException):
            continue
        if isinstance(parsed, dict):
            parsed = [parsed]
        if not isinstance(parsed, list):
            continue
        for item in parsed:
            if not isinstance(item, dict):
                continue
            loc = item.get("locationID")
            if loc is None:
                loc = item.get("IORegistryEntryLocation")
            key = (item.get("idVendor"), item.get("idProduct"), loc) if loc is not None else (
                item.get("idVendor"), item.get("idProduct"), item.get("USB Serial Number"), item.get("IORegistryEntryID"),
            )
            if key in devices:
                for field in ("USB Serial Number", "USB Product Name"):
                    if not devices[key].get(field) and item.get(field):
                        devices[key][field] = item[field]
            else:
                devices[key] = dict(item)
    return list(devices.values())

def dfu_info(devices=None):
    devices = _usb_devices() if devices is None else devices
    found = [d for d in devices if d.get("idVendor") == DFU_VID and d.get("idProduct") == DFU_PID]
    if not found:
        return None
    by_ecid = {}
    for d in found:
        serial = str(d.get("USB Serial Number", ""))
        fields = {k.upper(): v for k, v in re.findall(r"\b(CPID|BDID|ECID):([0-9A-Fa-f]+)\b", serial)}
        if not all(k in fields for k in ("CPID", "BDID", "ECID")):
            continue
        ecid = int(fields["ECID"], 16)
        prev = by_ecid.get(ecid)
        by_ecid[ecid] = {
            "cpid": int(fields["CPID"], 16),
            "bdid": int(fields["BDID"], 16),
            "pwned": (prev["pwned"] if prev else False) or ("PWND" in serial.upper()),
            "ecid": ecid,
        }
    if not by_ecid:
        raise ValueError("could not read DFU board ID")
    if len(by_ecid) > 1:
        raise ValueError("multiple DFU devices connected; connect only the iPhone 7")
    dev = next(iter(by_ecid.values()))
    if dev["cpid"] != CHIP_ID or dev["bdid"] not in BOARDS:
        raise ValueError("unsupported device (need iPhone 7 iPhone9,1 or iPhone9,3)")
    return {"pwned": dev["pwned"], "ecid": dev["ecid"], "product": BOARDS[dev["bdid"]]}

def dfu_ecids():
    return {int(ecid, 16) for d in _usb_devices() if d.get("idVendor") == DFU_VID
            for ecid in re.findall(r"\bECID:([0-9A-Fa-f]+)\b", str(d.get("USB Serial Number", "")))}

def wait_for_dfu(log=None, poll=1.0, hint=45):
    hint_at = time.monotonic() + hint
    announced = False
    hinted = False
    noted_rec = False
    while True:
        devices = _usb_devices()
        info = dfu_info(devices)
        if info:
            return info
        if not announced and log:
            log("Waiting for DFU...")
            announced = True
        if not hinted and log and time.monotonic() >= hint_at:
            log("Nothing found yet. If the screen is black already, unplug the cable at the Mac and plug it "
                "back in: the phone stays in DFU. If it shows anything, try DFU again.")
            hinted = True
        if not noted_rec and log and any(
            d.get("idVendor") == DFU_VID and d.get("idProduct") == 0x1281 for d in devices
        ):
            log("Device is in Recovery mode — enter DFU.")
            noted_rec = True
        time.sleep(poll)

def in_dfu():
    return any(d.get("idVendor") == DFU_VID and d.get("idProduct") == DFU_PID for d in _usb_devices())

def ask_for_dfu(log):
    """If the phone is in DFU mode already, a try starts right away, and the buttons would end it."""
    log(dfu_instructions("It's in DFU mode already. If this try fails, enter DFU mode again:") if in_dfu() else dfu_instructions())

def renew_dfu(log):
    """Asks for DFU mode again. After a failed try the old one is no use, so this waits until it has ended."""
    log(dfu_instructions("Enter DFU mode again, even if the screen is black:"))
    while in_dfu():
        time.sleep(1)

def dfu_instructions(title="Enter DFU mode on iPhone 7:"):
    return (f"{title}\n"
            "  1. Hold Power + Volume Down for 8s\n"
            "  2. Release Power, keep holding Volume Down ~5s (black screen)")

def run_pty(command, cwd, timeout=300, watch=None, on_line=None, abort_if=None, env=None):
    master, slave = pty.openpty()
    try:
        process = subprocess.Popen(
            [str(p) for p in command], cwd=str(cwd), stdin=slave,
            stdout=slave, stderr=slave, start_new_session=True, close_fds=True, env=env,
        )
    except BaseException:
        os.close(master)
        raise
    finally:
        os.close(slave)
    lines, buf, started = [], b"", time.monotonic()
    input_fd = None
    try:
        if sys.stdin.isatty():
            input_fd = sys.stdin.fileno()
    except (AttributeError, OSError, ValueError):
        pass

    def emit(raw, notify=True):
        line = ANSI.sub("", raw.decode("utf-8", "replace")).strip()
        if line:
            lines.append(line)
            if on_line:
                on_line(line)
            if watch and notify and process.poll() is None:
                watch(line, master, process)

    try:
        while True:
            if time.monotonic() - started > timeout:
                if buf.strip():
                    emit(buf, False)
                raise TimeoutError(f"{Path(command[0]).name} timed out after {int(timeout)}s")
            if abort_if and abort_if():
                raise TimeoutError("PongoOS stalled (A10 SEP race). Re-enter DFU and retry.")
            readers = [master] if input_fd is None else [master, input_fd]
            ready, _, _ = select.select(readers, [], [], 0.2)
            if input_fd is not None and input_fd in ready:
                typed = os.read(input_fd, 4096)
                if typed:
                    try:
                        os.write(master, typed)
                    except OSError:
                        pass
                else:
                    input_fd = None
            if master in ready:
                try:
                    data = os.read(master, 65536)
                except OSError as exc:
                    import errno
                    if exc.errno != errno.EIO:
                        raise
                    data = b""
                if not data:
                    if process.poll() is not None:
                        break
                    time.sleep(0.05)
                    continue
                buf += data
                parts = re.split(rb"[\r\n]+", buf)
                buf = parts.pop()
                for raw in parts:
                    emit(raw)
            elif process.poll() is not None:
                break
        if buf.strip():
            emit(buf, False)
        return process.wait(), lines
    finally:
        os.close(master)
        try:
            os.killpg(process.pid, signal.SIGKILL)
        except (ProcessLookupError, PermissionError):
            pass
        if process.poll() is None:
            try:
                process.kill()
            except ProcessLookupError:
                pass
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass

def _tee_log(cache, prefix, log):
    folder = Path(cache) / "logs"
    folder.mkdir(parents=True, exist_ok=True)
    stamp = time.strftime("%Y%m%d-%H%M%S")
    path = folder / f"{prefix}-{stamp}.log"
    suffix = 1
    while True:
        try:
            with path.open("x", encoding="utf-8"):
                pass
            break
        except FileExistsError:
            path = folder / f"{prefix}-{stamp}-{suffix}.log"
            suffix += 1

    def emit(line):
        now = time.time()
        with path.open("a", encoding="utf-8") as handle:
            handle.write(f"{time.strftime('%H:%M:%S', time.localtime(now))}.{int(now % 1 * 1000):03d} {line}\n")
        log(line)

    return emit, path

@finder_waits()
def restore(cache, archive, log=None, offline=False, attempts=4, check=None):
    """Before each try, check gets what's known about the phone. It can stop the restore with an error, the first time before anything
    is erased."""
    log = log or (lambda line: None)
    cache = Path(cache).resolve()
    turdus = prepare_turdus(cache, offline)
    log, log_path = _tee_log(cache, "restore", log)
    archive = Path(archive)
    log(f"Log: {log_path}")
    log(f"IPSW: {archive.name} ({archive.stat().st_size} bytes, sha256={_sha256(archive)[:16]})")
    ask_for_dfu(log)
    with tempfile.TemporaryDirectory(prefix="retrora1n-") as tmpdir:
        pongo, hung = _write_pongo(tmpdir, turdus / "bin" / "turdusra1n"), 0
        for attempt in range(1, attempts + 1):
            info = wait_for_dfu(log)
            if check:
                check(info)
            if not info["pwned"]:
                log("Entering pwned DFU...")
                try:
                    rc, _ = run_pty([turdus / "bin" / "turdusra1n", "-D"], turdus, timeout=240, on_line=log)
                except TimeoutError as exc:
                    log(str(exc))
                    rc = 1
                if rc != 0:
                    log("pwned DFU failed." + (" Re-enter DFU to retry..." if attempt < attempts else ""))
                    continue
            state = {"pick": False, "yes": 0, "stall_at": None, "limit": 0}

            def watch(line, master, process):
                if not state["pick"] and re.match(r"\s*\[1\]\s", line):
                    state["pick"] = True
                    os.write(master, b"1\n")
                if state["yes"] < 2 and "YES" in line and re.search(r"type|enter|confirm|continue", line, re.I):
                    state["yes"] += 1
                    os.write(master, b"YES\n")
                if line == "Booting":
                    state["stall_at"], state["limit"] = time.monotonic(), 35
                elif line == "Waiting for device to enter restore mode...":
                    state["stall_at"], state["limit"] = time.monotonic(), 45
                elif state["stall_at"] is not None and line != "Waiting for device to disconnect...":
                    state["stall_at"] = None

            def stalled():
                return state["stall_at"] is not None and (time.monotonic() - state["stall_at"] > state["limit"])

            log(f"Restoring iOS 6.1.4 (attempt {attempt}/{attempts})...")
            try:
                rc, _ = run_pty([turdus / "bin" / "turdus_merula", "-o", "-P", "-d",
                                 "--override-pongo", pongo(hung), str(archive.resolve())],
                                turdus, timeout=7200, watch=watch, on_line=log, abort_if=stalled)
            except TimeoutError as exc:
                log(str(exc))
                hung += 1
                if attempt < attempts:
                    log("Re-enter DFU to retry restore...")
                continue
            if rc == 0:
                files = find_boot_files(turdus, ecid=info["ecid"], product=info["product"])
                log("Part 1 of 2 is done. Leave this window open, part 2 needs DFU mode again.")
                return files
            if attempt < attempts:
                log("Restore interrupted. Re-enter DFU to retry...")
    raise ValueError("part 1 didn't work this time. Take option 2 again, as often as you like. If it\n"
                     "keeps failing, use another cable (USB-A is best) or another port, and restart the\n"
                     f"Mac. Until it works, the iPhone may show a cable or stay black (log: {log_path})")

def find_boot_files(turdus, ecid=None, product=None):
    image4 = Path(turdus) / "image4"
    products = (product,) if product else tuple(BOARDS.values())
    groups = {}
    for prod in products:
        suffix = f"-{prod}-10.2.1-iBoot.img4"
        for iboot in image4.glob("*" + suffix):
            prefix = iboot.name[:-len(suffix)]
            sep_im4p = image4 / f"{prefix}-{prod}-10.2.1-SEP.im4p"
            sep_img4 = image4 / f"{prefix}-{prod}-signed-SEP.img4"
            if not prefix or not all(p.is_file() and p.stat().st_size > 0 for p in (iboot, sep_im4p, sep_img4)):
                continue
            try:
                number = int(prefix, 10) if prefix.isdecimal() else int(prefix, 16)
            except ValueError:
                continue
            if ecid is not None and number != ecid:
                continue
            groups[(prefix, prod)] = {"iboot": iboot.resolve(), "sep_img4": sep_img4.resolve(), "sep_im4p": sep_im4p.resolve()}
    if not groups:
        raise ValueError("this folder doesn't have the files that start this iPhone. If iOS 6 is\n"
                         "on it already, use the project folder that you installed it with, or move\n"
                         "its folder inputs in here, see \"A newer version\" in the README. If you don't\n"
                         "have that folder anymore, install again, which erases the iPhone: options 1\n"
                         "and 2. If the iPhone still has iOS 15, take option 4 before that")
    if len(groups) != 1:
        raise ValueError("multiple device boot-file sets found")
    return next(iter(groups.values()))

def _normal_iphones(devices):
    found = set()
    for d in devices:
        if d.get("idVendor") != DFU_VID:
            continue
        pid = d.get("idProduct")
        if not isinstance(pid, int) or pid in (DFU_PID, 0x1281, PONGO_PID, 0x1338):
            continue
        name = str(d.get("USB Product Name", "")).strip().lower()
        if name not in ("iphone", "ipod", "ipod touch") and not (0x1290 <= pid <= 0x12af):
            continue
        found.add((pid, str(d.get("USB Serial Number", "")),
                   str(d.get("locationID", d.get("IORegistryEntryLocation", "")))))
    return found

def wait_until_alone(log):
    """Waits as long as an iPhone, iPad or iPod is connected that isn't in DFU mode."""
    while _normal_iphones(_usb_devices()):
        log("Unplug all other iPhones, iPads and iPods.")
        time.sleep(5)

def _wait_for_normal_usb(before, log, guard, timeout=USB_WATCH_SECONDS):
    started = time.monotonic()
    deadline = started + timeout
    last_state = None
    hinted = False
    while time.monotonic() < deadline:
        devices = _usb_devices()
        state = tuple(sorted({
            f"{d.get('USB Product Name', 'Apple USB')} ({d.get('idProduct', 0):#06x})"
            for d in devices if d.get("idVendor") == DFU_VID and isinstance(d.get("idProduct"), int)
        }))
        if state != last_state:
            log(f"USB: {', '.join(state) if state else 'none'} (+{time.monotonic() - started:.1f}s)")
            last_state = state
        if _normal_iphones(devices) - before:
            log("iPhone USB connected — booting iOS 6.")
            return True
        if time.monotonic() - started > 8 and any(
            d.get("idVendor") == DFU_VID and d.get("idProduct") in (DFU_PID, 0x1281) for d in devices
        ):
            log("Dropped to DFU/Recovery.")
            return False
        if time.monotonic() - started > 20 and any(
            d.get("idVendor") == DFU_VID and d.get("idProduct") == PONGO_PID for d in devices
        ):
            log("PongoOS stalled (>20s after bootux). Re-enter DFU to retry.")
            return False
        if not hinted and time.monotonic() - started > USB_HINT_SECONDS:
            line = "look at the colour of the thin line at its lower end, then " if guard else ""  # only the guard draws it
            log("No iPhone on USB yet, this start probably hangs. If the screen is black, stays at \"Booting\" or on the "
                f"Apple logo, {line}enter DFU again. If iOS 6 is there, unplug the cable at the Mac and plug it back in.")
            hinted = True
        time.sleep(2)
    log("Timed out waiting for iPhone USB.")
    return False

@finder_waits()
def boot(cache, log=None, offline=False, attempts=5):
    log = log or (lambda line: None)
    cache = Path(cache).resolve()
    turdus = prepare_turdus(cache, offline)
    log, log_path = _tee_log(cache, "boot", log)
    log(f"Log: {log_path}")
    ask_for_dfu(log)
    with tempfile.TemporaryDirectory(prefix="retrora1n-") as tmpdir:
        kpf = Path(tmpdir) / "kpf.bin"
        kpf.write_bytes(build_kpf(turdus / "bin" / "turdusra1n"))
        pongo, hung = _write_pongo(tmpdir, turdus / "bin" / "turdusra1n"), 0
        original_ecid = None
        for attempt in range(1, attempts + 1):
            info = wait_for_dfu(log)
            if original_ecid is None:
                original_ecid = info["ecid"]
            elif info["ecid"] != original_ecid:
                raise ValueError("different device connected between attempts")
            files = find_boot_files(turdus, ecid=original_ecid, product=info["product"])
            before = _normal_iphones(_usb_devices())
            log(f"Booting (attempt {attempt}/{attempts}{'' if hung < GUARD_TRIES else ', without the start guard'})...")
            command = [
                turdus / "bin" / "turdusra1n",
                "-t", files["iboot"], "-i", files["sep_img4"], "-p", files["sep_im4p"],
                "-k", pongo(hung), "-K", kpf, "-V", "-e", BOOTARGS,
            ]
            pwn_at = [None]

            def watch(line, _master, _proc):
                if "Sent pwn_seprom msg" in line:
                    pwn_at[0] = time.monotonic()
                elif "Sent kpf_tethered" in line or "Sent bootux" in line:
                    pwn_at[0] = None

            def stalled():
                return pwn_at[0] is not None and (time.monotonic() - pwn_at[0] > 65)

            try:
                _, lines = run_pty(command, turdus, timeout=180, watch=watch, on_line=log, abort_if=stalled)
            except TimeoutError as exc:
                lines = []
                log(str(exc))
            sent_boot = any(re.search(r"\bSent\s+bootux\b", line, re.I) for line in lines)
            if sent_boot:
                if _wait_for_normal_usb(before, log, hung < GUARD_TRIES):
                    if hung >= GUARD_TRIES:
                        log("This was a start without the start guard: push notifications and iMessage only work after the next restart.")
                    return files
                hung += 1
                if attempt < attempts:  # the hint during a start that hangs asks for DFU mode, too
                    log("It's in DFU mode, trying again. Leave the buttons alone." if in_dfu() else "Re-enter DFU for next attempt...")
                continue
            if attempt < attempts:
                log("Failed before bootux. Re-enter DFU...")
    raise ValueError("iOS 6 didn't start. Nothing on the iPhone is lost, take option 3 again.\n"
                     f"If installing was never finished, take option 2 instead (log: {log_path})")
