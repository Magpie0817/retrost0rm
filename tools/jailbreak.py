"""Saves the phone's files from the running iOS 15.

Only the running system opens its keychain, and the phone's own device key is nowhere else. So iOS 15 is started once
with the jailbreak palera1n, in the mode that lives in memory: Apple's system stays as it is, and the next restart ends
the jailbreak."""
from contextlib import contextmanager
import os
from pathlib import Path
import plistlib
import re
import select
import socket
import subprocess
import sys
import tempfile
import textwrap
import time

try:
    from . import device, guide, phone_files, ramdisk
    from .firmware import Download
except ImportError:
    import device, guide, phone_files, ramdisk
    from firmware import Download

RELEASE = "https://github.com/palera1n/palera1n/releases/download/v2.4/"
PALERA1N = {
    True: Download(RELEASE + "palera1n-macos-arm64", 4874592,
                   "950c357b6ae5df36128f6e42a3c6d371e55aeb69a5afcde276f096276210d0c9"),
    False: Download(RELEASE + "palera1n-macos-x86_64", 4853824,
                    "a1a798c4b9d9f0c74794f7d8c3bd3a4c01eee1c874b4980096d26e9403293047"),
}
FAILED = re.compile(r"Timed out waiting|error code:|Exploit Failed|sep race failed|SEPROM crashed|BPR is set")
QUIET = 10  # seconds without a word from palera1n until something has to be done, normal are up to 7
SILENCE = 90  # after so many, the start hangs
RESTARTS = 3  # palera1n sometimes overlooks a phone that waits in PongoOS, a new one finds it at once
STARTING = 240  # iOS 15 has to start, and then its new shell makes itself a key. That took 35 seconds
SETTLING = 30  # right after that, the rest of iOS may not answer yet
SHELL = 44  # the port of palera1n's root shell, only reachable through the cable
FOLDERS = ("/cores", "/private/var/root")  # the first one is in memory
RECOVERY = 0x1281
PASSCODE = "xsaMbRQ5rQ+eyKMKG+ZSSg"  # iOS's own short name for PasswordConfigured
TICKET = "kCTPostponementStatus"
NO_TICKET = ("The modem isn't activated yet, and without that there are no calls and no mobile data on iOS 6. "
             "Put in a SIM card that works and wait a few minutes. To go on without it, type skip and press Return.")

class Failed(ValueError):
    """The jailbreak didn't start. The phone with this ECID is as it was."""

    def __init__(self, message, ecid):
        super().__init__(message)
        self.ecid = ecid

def _wrap(text, first="", other=""):
    return textwrap.fill(text, 78, initial_indent=first, subsequent_indent=other)

def prepare(cache, offline=False):
    if sys.platform == "win32":
        raise RuntimeError("saving the device key needs the jailbreak (palera1n), which is not ported to Windows yet.\n"
                           "Use  python build.py save --without-key  to save the activation certificate and modem\n"
                           "ticket now; Siri and cellular work then, push notifications and iMessage need the key.")
    arm = subprocess.run(["/usr/sbin/sysctl", "-n", "hw.optional.arm64"], capture_output=True, text=True)
    tool, _ = PALERA1N[arm.stdout.strip() == "1"].obtain(cache, offline)
    tool.chmod(0o755)
    return tool

def build_reader(folder):
    subprocess.run(["bash", str(Path(__file__).with_name("identity") / "ios15/build.sh")], cwd=folder, check=True)
    return Path(folder) / "read_identity"

def _ask(kit, tool, *arguments):
    try:
        return subprocess.run([str(kit / "bin/macos" / tool), *arguments], capture_output=True, timeout=30).stdout
    except subprocess.TimeoutExpired:
        return b""

def _plist(data):
    try:
        data = plistlib.loads(data)
    except Exception:  # which one depends on what came instead
        return {}
    return data if isinstance(data, dict) else {}

def basics(kit):
    """What iOS says about itself, or None if no iPhone here trusts this Mac. Never log it, it identifies the phone."""
    facts = _plist(_ask(kit, "ideviceinfo", "-x"))
    return facts if "UniqueChipID" in facts else None

def about(kit):
    """The basics, and what else the jailbreak has to know."""
    facts = basics(kit)
    if not facts:
        return None
    facts["FindMy"] = _ask(kit, "ideviceinfo", "-q", "com.apple.fmip", "-k", "IsAssociated").strip() == b"true"
    # PasswordProtected can be false while a phone with a passcode is unlocked.
    more = _plist(_ask(kit, "idevicediagnostics", "mobilegestalt", PASSCODE)).get("MobileGestalt", {})
    facts["Passcode"] = facts.get("PasswordProtected") or more.get(PASSCODE)
    return facts

def _connected(devices, product):
    return any((d.get("idVendor"), d.get("idProduct")) == (device.DFU_VID, product) for d in devices)

def to_do(facts, devices):
    """What is still missing, in words for the phone's owner. None if waiting for it makes no sense."""
    if len(device._normal_iphones(devices)) > 1:
        return ["Unplug all other iPhones, iPads and iPods."]
    if not facts:
        if _connected(devices, RECOVERY):
            return ["It's in recovery mode. If Finder is updating or restoring it right now, leave it alone. Otherwise "
                    f"restart it: {ramdisk.RESTART}. If iOS 6 is on it, press Control-C and start it with option 3 first."]
        return ["Plug it into this Mac, unlock it and tap Trust."]
    if facts.get("ProductType") not in device.BOARDS.values():
        return ["This is not an iPhone 7. Unplug it and connect the iPhone 7."]
    version = str(facts.get("ProductVersion"))
    if version.startswith("6."):  # its owner may restore it now, and a script that waits would take it from Finder
        return None
    if not version.startswith("15."):
        return [f"It runs iOS {version}. Update it to iOS 15: Settings > General > Software Update."]
    steps = []
    if facts.get("ActivationState") != "Activated":
        steps.append("It isn't activated yet. Put the SIM card in and go through its setup, on Wi-Fi.")
    if facts["Passcode"]:
        steps.append("Turn the passcode off: Settings > Touch ID & Passcode.")
    if facts["FindMy"]:
        steps.append("Turn Find My iPhone off: Settings > your name > Find My.")
    return steps

def _with_ios6(saves, ecid, log):
    """iOS 6 is on the phone already, which has none of the files. Says what that means for the phone's owner."""
    gaps = phone_files.missing(phone_files.folder(saves, ecid))
    if not gaps:
        return log("\nThis iPhone runs iOS 6 already, and its files are saved.\n"
                   "You don't need this step. If iOS 6 was installed without them, they only get\n"
                   "onto the iPhone when you install again (option 2), which erases it.")
    names = ", ".join(f"{part} (for {phone_files.NEEDED[part]})" for part in gaps)
    raise ValueError("this iPhone runs iOS 6 already, and only iOS 15 has its files.\n"
                     + _wrap(f"Missing in this folder, or no longer valid: {names}.") + "\n"
                     "- If you saved them with another project folder, see \"A newer version\" in the\n"
                     "  README for how to bring them over. If iOS 6 was installed without them, they\n"
                     "  only get onto the iPhone when you install again (option 2), which erases it.\n"
                     "- If you can do without them, you don't need this step.\n"
                     "- Otherwise go back to iOS 15, which erases the iPhone: restore it in Finder,\n"
                     "  set it up and take option 4 again. See \"Back to iOS 15\" in the README.")

def _skipped(seconds):
    """Waits that long for the word skip. Without a keyboard nobody can type it, that counts as well."""
    if not select.select([sys.stdin], [], [], seconds)[0]:
        return False
    typed = os.read(sys.stdin.fileno(), 1024)
    return not typed or b"skip" in typed.lower()

def wait_until_ready(kit, log, started=False, ticket=True):
    """Says what is missing until nothing is. Returns what iOS says, or None if the phone waits for palera1n already.

    started: iOS 15 has just been started with the jailbreak."""
    told, patience = None, time.monotonic() + (SETTLING if started else 0)
    while True:
        devices = device._usb_devices()
        if not started and (device.dfu_info(devices) or _connected(devices, device.PONGO_PID)):
            log("\nIt's ready for the jailbreak already. The list above is checked afterwards.")
            return None
        facts, patient = about(kit), time.monotonic() < patience
        if started and facts and facts.get("ActivationState") != "Activated" and not patient:
            # iOS 15 throws the key away by itself when it isn't content with its activation.
            raise ValueError("iOS 15 isn't activated. Restart the phone, activate it and save again")
        steps = to_do(facts, devices)
        if steps is None:
            return facts
        waiting = ticket and not steps and facts.get(TICKET) not in (None, "kCTPostponementStatusActivated")
        if waiting:
            steps = [NO_TICKET]
        if not steps:
            return facts
        if steps != told and not patient:
            log("\nStill to do on the iPhone, the script goes on by itself then:")
            for step in steps:
                log(_wrap(step, "  - ", "    "))
            told = steps
        if not waiting:
            time.sleep(3)
        elif _skipped(3):
            return facts

@contextmanager
def shell(kit, port=SHELL, key=None):
    """Gives a function that runs commands as root on the phone, if a root shell answers at this port there."""
    with socket.socket() as probe:
        probe.bind(("127.0.0.1", 0))
        local = probe.getsockname()[1]
    proxy = subprocess.Popen([str(kit / "bin/macos/iproxy"), str(local), str(port), "-s", "127.0.0.1"],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

    def run(command, **options):
        return ramdisk._ssh(kit / "bin/macos/sshpass", command, port=local, key=key, **options)
    try:
        for _ in range(50):
            with socket.socket() as probe:
                if probe.connect_ex(("127.0.0.1", local)) == 0:
                    break
            time.sleep(0.1)
        yield run
    finally:
        proxy.terminate()
        proxy.wait()

def answers(kit, seconds=0):
    """Whether the root shell is there. Waits for it that long, or until the phone is in DFU mode again."""
    end = time.monotonic() + seconds
    while True:
        try:
            with shell(kit) as run:
                if run("id -u", timeout=20).stdout.strip() == b"0":
                    return True
        except ValueError:
            pass
        if time.monotonic() >= end or _connected(device._usb_devices(), device.DFU_PID):
            return False
        time.sleep(3)

def _replug(log):
    log(f"Nothing moves. {guide.REPLUG[0].upper()}{guide.REPLUG[1:]} now, once.")

def _palera1n(tool, log, patience):
    """Runs palera1n once. Returns "started" if it got as far as starting iOS 15, and "overlooked" if the phone waits
    in PongoOS, but palera1n doesn't see it."""
    device.wait_until_alone(log)  # palera1n would send other iPhones to recovery mode
    seen, last, told, overlooked = [], time.monotonic(), False, False

    def line(text):
        nonlocal last
        last = time.monotonic()
        seen.append(text)
        log("[palera1n] " + ramdisk.IDENTIFIER.sub("<id>", text))

    def stuck():
        nonlocal told, overlooked
        quiet = time.monotonic() - last
        if quiet > patience and not any("Found PongoOS" in text for text in seen):
            overlooked = _connected(device._usb_devices(), device.PONGO_PID)
            if not (overlooked or told) and seen and re.search(r"Checkmate!|Booting PongoOS", seen[-1]):
                _replug(log)
                told = True
        # When something fails, palera1n doesn't end by itself.
        return overlooked or quiet > SILENCE or any(FAILED.search(text) for text in seen)

    with tempfile.TemporaryDirectory(prefix="retrora1n-") as folder:
        try:
            device.run_pty([tool, "-l", "-v"], folder, on_line=line, abort_if=stuck, env={**os.environ, "TMPDIR": folder})
        except TimeoutError:
            pass
    if any("Booting Kernel" in text for text in seen):
        return "started"
    return "overlooked" if overlooked else "failed"

def _run(tool, log):
    """Lets palera1n start iOS 15 on the phone in DFU mode or PongoOS. Returns whether it did."""
    result = _palera1n(tool, log, QUIET)
    for _ in range(RESTARTS):
        if result == "overlooked":
            log("The phone waits, but palera1n doesn't see it. Starting palera1n again, leave the\n"
                "phone and the cable alone...")
            result = _palera1n(tool, log, QUIET)
    if result == "overlooked":
        _replug(log)
        result = _palera1n(tool, log, 4 * QUIET)
    return result == "started"

def start(tool, kit, log, ecid=None, attempts=4):
    """Starts iOS 15 with the jailbreak. Every attempt needs DFU mode again, only a phone that waits in PongoOS already
    is taken as it is. Returns the phone's ECID, or None if it never was in DFU mode here."""
    devices = device._usb_devices()
    waits = _connected(devices, device.PONGO_PID)
    if not (waits or _connected(devices, device.DFU_PID)):
        log("\n" + guide.DFU + "\n")
    for attempt in range(1, attempts + 1):
        if attempt > 1 or not waits:
            found = device.wait_for_dfu(log)["ecid"]
            if ecid not in (None, found):
                raise ValueError("this is a different phone than before, nothing on it was changed")
            ecid = found
        log(f"Starting iOS 15 with the jailbreak (attempt {attempt}/{attempts})...")
        started = _run(tool, log)
        if started:
            log("iOS 15 is starting, this takes about a minute...")
            if answers(kit, STARTING):
                return ecid
        if attempt < attempts:
            log("That didn't work, and nothing on the phone was changed.")
            if not (started and _connected(device._usb_devices(), device.DFU_PID)):  # that would be a new one already
                device.renew_dfu(log)
    raise Failed(f"the jailbreak didn't work. If the phone stays black, {ramdisk.RESTART}", ecid)

def read_identity(run, reader):
    """Runs the program from tools/identity/ios15 once on the phone and removes it again."""
    problem = ""
    for folder in FOLDERS:
        program = f"{folder}/skeuse_read_identity"
        with reader.open("rb") as stream:
            result = run(f"cat > {program} && chmod 700 {program} && {{ {program}; code=$?; }} || code=99; "
                         f"rm -f {program}; exit $code", stdin=stream)
        if result.returncode == 0 and result.stdout:
            return result.stdout
        said = ramdisk.IDENTIFIER.sub("<id>", result.stderr.decode("utf-8", "replace"))
        problem = "; ".join(said.split("\n")).strip("; ") or f"error {result.returncode}"
        if result.returncode == 1:  # it ran and said why
            break
    raise ValueError(f"iOS 15 didn't give it ({problem})")

def save(cache, saves, offline=False, log=None):
    log = log or (lambda line: None)
    cache, saves = Path(cache).resolve(), Path(saves)
    log, log_path = device._tee_log(cache, "save", log)
    log(f"Log: {log_path}")
    kit = ramdisk.prepare_kit(cache, offline=offline, log=log)
    tool = prepare(cache, offline)
    with tempfile.TemporaryDirectory() as folder:
        reader = build_reader(folder)
        log("\n" + guide.before_saving())
        facts = wait_until_ready(kit, log)
        if facts and facts["ProductVersion"].startswith("6."):
            return _with_ios6(saves, facts["UniqueChipID"], log)
        if facts:
            log(f"\niOS {facts['ProductVersion']}, activated, no passcode: fine.")
        if not (facts and answers(kit)):
            ecid = start(tool, kit, log, facts and facts["UniqueChipID"])
            facts = wait_until_ready(kit, log, started=True, ticket=not facts)
            if ecid not in (None, facts["UniqueChipID"]):
                raise ValueError("this is a different phone than before, nothing on it was changed")

        log("\nReading the files...")
        target = phone_files.folder(saves, facts["UniqueChipID"])
        saves.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=saves) as scratch, shell(kit) as run:
            copy, pair = Path(scratch) / "copy", None
            try:  # first of all, because iOS 15 can replace the key at any time
                found = read_identity(run, reader)
                state = f"found, valid until {phone_files.valid_until(found)}"
                pair = found
            except ValueError as error:
                state = str(error)
            log(_wrap(f"{phone_files.KEY}: {state}", "  ", "    "))
            phone_files.fetch(run, copy, log, "/private/var")
            if pair:
                phone_files.keep_identity(copy, pair)
            gaps = phone_files.keep(copy, target, log)
    for part in gaps:
        log(phone_files.warning(part))
    if not pair and phone_files.KEY not in gaps:
        log(phone_files.OLD_KEY)
    log("\n" + guide.after_saving(saves, pair and not gaps))
