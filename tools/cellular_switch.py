"""Turns cellular on iOS 6 on or off, over the cable. The switch on the phone, skeuse-cellular, does the work."""
import plistlib
import re
import tempfile
import time

try:
    from . import device, jailbreak, phone_files, ramdisk
except ImportError:
    import device, jailbreak, phone_files, ramdisk

SSH = 22
WRONG_PASSWORD = 5  # what sshpass returns then
SWITCH = "/usr/libexec/skeuse-cellular"
POWEROFF = "/usr/libexec/skeuse_poweroff"  # see tools/poweroff
PREFERENCES = "/private/var/mobile/Library/Preferences"
SETTINGS = "com.skeuse.enhancements"  # of the page Cellular Data Network in Settings, see cellular.py
APN = re.compile(r"[A-Za-z0-9._-]{1,100}")
CHOICES = (
    ("Calls, texts and mobile data. Your carrier may charge for the data.", ("enable", "data-enable")),
    ("Calls and texts only", ("enable", "data-disable")),
    ("Everything off", ("disable",)),
)

def _read(run, path):
    """A settings file from the phone, an empty one if there is none yet."""
    result = run(f"if [ -e {path} ]; then cat {path}; else exit {phone_files.NOT_FOUND}; fi")
    if result.returncode == phone_files.NOT_FOUND:
        return {}
    try:
        settings = plistlib.loads(result.stdout)
    except Exception:  # which one depends on the damage
        settings = None
    if result.returncode or not isinstance(settings, dict):
        raise ValueError(f"could not read {path.rpartition('/')[2]} on the iPhone")
    return settings

def _switch(run, action):
    result = run(f"{SWITCH} {action}")
    said = result.stdout.decode("ascii", "replace").strip()
    if result.returncode or said not in ("enabled", "disabled"):
        reason = result.stderr.decode("utf-8", "replace").strip() or said or f"error {result.returncode}"
        raise ValueError(f"the iPhone could not switch cellular ({ramdisk.IDENTIFIER.sub('<id>', reason)})")
    return said == "enabled"

def _missing(kit, run):
    """What has to be done first, in words for the phone's owner. Also returns what iOS says about itself."""
    if len(device._normal_iphones(device._usb_devices())) > 1:
        return "Unplug all other iPhones, iPads and iPods.", None
    facts = jailbreak.basics(kit)
    if not facts:
        return "Connect the iPhone to this Mac and unlock it. It has to run iOS 6 (option 3).", None
    if facts.get("ProductType") not in device.BOARDS.values() or not str(facts.get("ProductVersion")).startswith("6."):
        return "This is not an iPhone 7 with iOS 6. Unplug it and connect the right one.", None
    try:
        answer = run("id -u", timeout=20)
    except ramdisk.LockedOut:
        return ("iOS 6 was installed from another project folder, and only its key opens it.\n"
                "Press Control-C and copy the folder inputs/ssh from there into this one.\n"
                "If you have already built a new version here, build it again after that\n"
                "(option 1)."), None
    except ValueError:
        return "Wait until iOS 6 has started.", None
    if answer.returncode == WRONG_PASSWORD:
        return "The password for root on the iPhone isn't alpine anymore. Change it back.", None
    if not _read(run, f"{PREFERENCES}/com.apple.purplebuddy.plist").get("SetupDone"):
        return "Finish the setup on the iPhone first.", None
    return None, facts

def _wait_until_ready(kit, run, log):
    told = None
    while True:
        step, facts = _missing(kit, run)
        if not step:
            return facts
        if step != told:
            log(f"\n{step}\nThe script goes on by itself then.")
            told = step
        time.sleep(3)

def _ask_apn(ask, log, now):
    """Returns the new APN, or None if nothing should change."""
    log("\nSome carriers, mostly resellers, need their own APN for mobile data. It's on\n"
        "their website. Without one, iOS uses what Apple knows about the carrier.")
    while True:
        answer = ask(f"APN (Return {f'keeps {now}, - removes it' if now else 'for none'}): ")
        if not answer:
            return None
        if answer == "-":
            return "" if now else None
        if APN.fullmatch(answer):
            return answer
        log("An APN only has letters, digits, dots and hyphens.")

def _save_apn(run, settings, apn):
    settings = {**settings, "apn": apn}
    path = f"{PREFERENCES}/{SETTINGS}.plist"
    with tempfile.TemporaryFile() as stream:
        stream.write(plistlib.dumps(settings, fmt=plistlib.FMT_BINARY))
        stream.seek(0)
        result = run(f"umask 077 && cat > {path}.new && chown 501:501 {path}.new && mv {path}.new {path}", stdin=stream)
    if result.returncode or _read(run, path) != settings:
        raise ValueError("the APN could not be saved on the iPhone, nothing was switched")

def _shut_down(run, log):
    # sync alone leaves the changes in the storage's own memory, and forcing the phone off would lose them.
    try:
        run(f"[ ! -x {POWEROFF} ] || {POWEROFF} save; sync; /sbin/halt", timeout=30)
    except (ValueError, OSError):
        pass  # the connection ends together with iOS
    for _ in range(60):
        if not device._normal_iphones(device._usb_devices()):
            return
        time.sleep(1)
    log("iOS has ended, but the iPhone didn't switch itself off. Enter DFU mode anyway,\n"
        "the buttons still work.")

def switch(cache, ask, can_start, offline=False, log=print, key=None):
    """Asks what to turn on or off and does it. Returns whether the iPhone was shut down to be started again.

    can_start says for a phone's ECID whether this folder is able to start it."""
    kit = ramdisk.prepare_kit(cache, offline=offline, log=log)
    with jailbreak.shell(kit, SSH, key) as run:
        facts = _wait_until_ready(kit, run, log)
        if run(f"[ -x {SWITCH} ]").returncode:
            raise ValueError("this iOS 6 was built without cellular. Build it again with cellular (option 1) and "
                             "install it (option 2). That erases the iPhone")
        before = [_switch(run, state) for state in ("status", "data-status")]
        settings = _read(run, f"{PREFERENCES}/{SETTINGS}.plist")
        log(f"\nCellular is {'on' if before[0] else 'off'}, mobile data is {'on' if before[1] else 'off'}.")
        if not _read(run, f"/private/var/{phone_files.TICKET}").get("kPostponementTicket"):
            log("WARNING: this iPhone has no modem ticket, and without it there is no network.\n"
                "Only iOS 15 has it: save this phone's files (option 4) and install again.")
        log("")
        for number, (text, _) in enumerate(CHOICES, 1):
            log(f"  {number}) {text}")
        answer = ask(f"Choose 1-{len(CHOICES)} (Return changes nothing): ")
        if answer not in map(str, range(1, len(CHOICES) + 1)):
            log("Nothing was changed.")
            return False
        apn = _ask_apn(ask, log, settings.get("apn")) if answer == "1" else None
        if apn is not None:
            _save_apn(run, settings, apn)
        for action in CHOICES[int(answer) - 1][1]:
            _switch(run, action)
        log("\nDone. It counts from the next start of the iPhone.")
        if not can_start(facts["UniqueChipID"]):
            log("This folder doesn't have the files that start your iPhone. Use the project\n"
                "folder that you installed iOS 6 with, or move its folder inputs in here.")
            return False
        if ask("Shut it down and start it again now? You need DFU mode for that. [y/N]: ").lower() not in ("y", "yes"):
            return False
        log("Shutting down...")
        _shut_down(run, log)
    return True
