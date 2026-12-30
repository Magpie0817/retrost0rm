"""Turns cellular on iOS 6 on or off, over the cable. The switch on the phone, skeuse-cellular, does the work."""
import plistlib
import re
import tempfile
import time

try:
    from . import jailbreak, phone_files, ramdisk
except ImportError:
    import jailbreak, phone_files, ramdisk

SSH = 22
SWITCH = "/usr/libexec/skeuse-cellular"
PREFERENCES = "/private/var/mobile/Library/Preferences"
SETTINGS = "com.skeuse.enhancements"  # of the page Cellular Data Network in Settings, see cellular.py
APN = re.compile(r"[A-Za-z0-9._-]{1,100}")
CHOICES = (
    ("Calls, texts and mobile data. Your carrier may charge for the data.", ("enable", "data-enable")),
    ("Calls and texts only", ("enable", "data-disable")),
    ("Everything off", ("disable",)),
)

def _settings(run, name):
    """A settings file from the phone, an empty one if there is none yet."""
    result = run(f"cd {PREFERENCES} && {{ [ -e {name}.plist ] || exit {phone_files.NOT_FOUND}; }} && cat {name}.plist")
    if result.returncode == phone_files.NOT_FOUND:
        return {}
    settings = jailbreak._plist(result.stdout)
    if result.returncode or not settings:
        raise ValueError(f"could not read the iPhone's settings {name}")
    return settings

def _switch(run, action):
    result = run(f"{SWITCH} {action}")
    said = result.stdout.decode("ascii", "replace").strip()
    if result.returncode or said not in ("enabled", "disabled"):
        reason = result.stderr.decode("utf-8", "replace").strip() or said or f"error {result.returncode}"
        raise ValueError(f"the iPhone could not switch cellular ({ramdisk.IDENTIFIER.sub('<id>', reason)})")
    return said == "enabled"

def _missing(run):
    """What has to be done first, in words for the phone's owner."""
    try:
        if run("id -u", timeout=20).stdout.strip() != b"0":
            return "Connect the iPhone to this Mac. iOS 6 has to be running (option 3)."
    except ValueError:
        return "Connect the iPhone to this Mac. iOS 6 has to be running (option 3)."
    if not _settings(run, "com.apple.purplebuddy").get("SetupDone"):
        return "Finish the setup on the iPhone first."
    return None

def _wait_until_ready(run, log):
    told = None
    while step := _missing(run):
        if step != told:
            log(f"\n{step}\nThe script goes on by itself then.")
            told = step
        time.sleep(3)

def _ask_apn(run, ask, log):
    settings = _settings(run, SETTINGS)
    now = settings.get("apn")
    log("\nSome carriers, mostly resellers, need their own APN for mobile data. It's on\n"
        "their website. Without one, iOS uses what Apple knows about the carrier.")
    while True:
        answer = ask(f"APN (Return {f'keeps {now}, - removes it' if now else 'for none'}): ")
        if not answer or answer == "-" and not now:
            return
        if answer == "-" or APN.fullmatch(answer):
            break
        log("An APN only has letters, digits, dots and hyphens.")
    settings["apn"] = "" if answer == "-" else answer
    path = f"{PREFERENCES}/{SETTINGS}.plist"
    with tempfile.TemporaryFile() as stream:
        stream.write(plistlib.dumps(settings, fmt=plistlib.FMT_BINARY))
        stream.seek(0)
        result = run(f"umask 077 && cat > {path}.new && chown 501:501 {path}.new && mv {path}.new {path}", stdin=stream)
    if result.returncode or _settings(run, SETTINGS) != settings:
        raise ValueError("the APN could not be saved on the iPhone")

def switch(cache, ask, offline=False, log=print):
    """Asks what to turn on or off and does it. Returns whether the iPhone was shut down to be started again."""
    kit = ramdisk.prepare_kit(cache, offline=offline, log=log)
    with jailbreak.shell(kit, SSH) as run:
        _wait_until_ready(run, log)
        if run(f"[ -x {SWITCH} ]").returncode:
            raise ValueError("this iOS 6 was built without cellular. Build it again with cellular and install it "
                             "(options 1 and 2). That erases the iPhone")
        before = [_switch(run, state) for state in ("status", "data-status")]
        log(f"\nCellular is {'on' if before[0] else 'off'}, mobile data is {'on' if before[1] else 'off'}.")
        if run(f"[ -s /private/var/{phone_files.TICKET} ]").returncode:
            log("WARNING: this iPhone has no modem ticket, and without it there is no network.\n"
                "Only iOS 15 has it: save this phone's files (option 4) and install again.")
        log("")
        for number, (text, _) in enumerate(CHOICES, 1):
            log(f"  {number}) {text}")
        answer = ask(f"Choose 1-{len(CHOICES)} (Return changes nothing): ")
        if answer not in map(str, range(1, len(CHOICES) + 1)):
            log("Nothing was changed.")
            return False
        for action in CHOICES[int(answer) - 1][1]:
            _switch(run, action)
        if answer == "1":
            _ask_apn(run, ask, log)
        log("\nDone. It counts from the next start of the iPhone.")
        if ask("Shut it down and start it again now? You need DFU mode for that. [y/N]: ").lower() not in ("y", "yes"):
            return False
        run("sync; /sbin/halt", timeout=30)
    return True
