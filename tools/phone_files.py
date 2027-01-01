import io
import os
from pathlib import Path
import plistlib
import shutil
import ssl
import subprocess
import sys
import tarfile
import tempfile
import textwrap
import time

# iOS only has these after a real activation, and they only work on the phone they came from.
CERTIFICATE = "mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
TICKET = "wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
PARTS = {
    "activation certificate": CERTIFICATE,
    "modem ticket": TICKET,
    "FairPlay folder": "mobile/Library/FairPlay",
    "FairPlay files in Media": "mobile/Media/iTunes_Control/iTunes/IC-Info.*",
    "activation record": "containers/Data/System/*/Library/activation_records/*",
    "activation settings": "containers/Data/System/*/Library/internal/data_ark.plist",
    "lockdown settings": "root/Library/Lockdown/data_ark.plist",
    "lockdown keys": "root/Library/Lockdown/device_*_key.pem",
}
# The phone's own device certificate and key, for push notifications and iMessage. iOS 15 keeps them in its keychain,
# so they aren't among the parts above, and only jailbreak.py gets them. tools/identity moves the file into iOS 6's
# keychain at the first start.
KEY = "device key"
IDENTITY = "identity.plist"
IDENTITY_TARGET = "root/Library/Skeuse/identity.plist"
# What iOS 6 can't do without them.
NEEDED = {"activation certificate": "Siri", "modem ticket": "cellular", KEY: "push notifications and iMessage"}
NOT_FOUND = 44
AGAIN = ("Start iOS 15, make sure it has no passcode and the SIM card works, "
         "and wait a few minutes before you save again")
KEY_AGAIN = "Restart the phone, check that it's activated, and save again"
OLD_KEY = textwrap.fill("WARNING: the device key wasn't saved this time, so the one from your earlier save stays. If the "
                        f"phone was erased after that, it's outdated. {KEY_AGAIN} with the jailbreak (option 4).", 79)

# Same steps as the kit's mount_filesystems, but the system and data volumes are opened read-only.
OPEN = """
ro() { /sbin/mount_apfs -o rdonly $1 $2 || /sbin/mount_apfs -o ro $1 $2; }
mkdir -p /mnt1 /mnt2 /mnt6 /mnt7
for disk in /dev/disk0s1s[1-9]; do
    case "$(/System/Library/Filesystems/apfs.fs/apfs.util -p $disk 2>/dev/null)" in
        Preboot) ro $disk /mnt6 ;;
        xART) /sbin/mount_apfs $disk /mnt7 && /usr/libexec/seputil --gigalocker-init ;;
    esac
done
ro /dev/disk0s1s1 /mnt1
sep=/mnt1
[ -e /mnt6/active ] && sep=/mnt6/$(cat /mnt6/active)
/usr/libexec/seputil --load $sep/usr/standalone/firmware/sep-firmware.img4
ro /dev/disk0s1s2 /mnt2
mount | grep /mnt2
"""

def folder(saves, ecid):
    return Path(saves) / f"{ecid:016X}"

def ticket(save):
    path = save / TICKET
    if not path.is_file():
        return None
    data = path.read_bytes()
    try:
        return plistlib.loads(data).get("kPostponementTicket")
    except Exception:  # which one depends on the damage
        raise ValueError("damaged") from None

def certificate(save):
    path = save / CERTIFICATE
    return path.read_bytes() if path.is_file() else None

def _openssl_exe():
    if sys.platform != "win32":
        return "/usr/bin/openssl"
    found = shutil.which("openssl")
    if found:
        return found
    git = shutil.which("git")
    if git:
        root = Path(os.path.realpath(git))
        for _ in range(3):
            root = root.parent
            for rel in ("usr/bin/openssl.exe", "mingw64/bin/openssl.exe", "bin/openssl.exe"):
                candidate = root / rel
                if candidate.is_file():
                    return str(candidate)
    for base in (r"C:\Program Files\Git", r"D:\Program Files\Git"):
        candidate = Path(base) / "usr/bin/openssl.exe"
        if candidate.is_file():
            return str(candidate)
    raise ValueError("openssl was not found (needed to check the saved device key)")

def valid_until(pair):
    """Checks that the device key and its certificate belong together and returns when the certificate runs out."""
    openssl_exe = _openssl_exe()
    def openssl(kind, data, what):
        result = subprocess.run([openssl_exe, kind, "-inform", "DER", "-noout", what],
                                input=data, capture_output=True)
        return result.stdout.decode("ascii", "replace").strip() if result.returncode == 0 else ""
    try:
        pair = plistlib.loads(pair)
        key, certificate = pair["key"], pair["certificate"]
    except Exception:  # which one depends on the damage
        raise ValueError("damaged") from None
    modulus = openssl("rsa", key, "-modulus")
    if not modulus or modulus != openssl("x509", certificate, "-modulus"):
        raise ValueError("doesn't belong to its certificate")
    end = ssl.cert_time_to_seconds(openssl("x509", certificate, "-enddate").partition("=")[2])
    if end < time.time():
        raise ValueError("its certificate has run out")
    return time.strftime("%B %Y", time.gmtime(end))

def identity(save):
    path = save / IDENTITY
    if not path.is_file():
        return None
    pair = path.read_bytes()
    valid_until(pair)
    return pair

def missing(save):
    """The needed parts that are not in this save, and why."""
    gaps = {}
    for part, read in (("activation certificate", certificate), ("modem ticket", ticket), (KEY, identity)):
        try:
            if not read(save):
                gaps[part] = "not found"
        except ValueError as error:
            gaps[part] = str(error)
    return gaps

def warning(part):
    return textwrap.fill(f"WARNING: {NEEDED[part]} won't work on iOS 6 without the {part}. "
                         f"{KEY_AGAIN if part == KEY else AGAIN}.", 78)

def unpack(data, target):
    count = 0
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for member in archive:
            # The tar on iOS 15 adds files like ._IC-Info.sisv for what iOS notes about a file.
            if not member.isfile() or Path(member.name).name.startswith("._"):
                continue
            if member.name.startswith("/") or ".." in Path(member.name).parts:
                raise ValueError("unsafe file name in the copy from the phone")
            path = target / member.name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(archive.extractfile(member).read())
            path.chmod(0o600)
            count += 1
    return count

def fetch(run, target, log, root="/mnt2"):
    """Copy the parts from the phone, whose data is at root, to a new folder.

    Never logs names or contents, they identify the phone."""
    target.mkdir(mode=0o700)
    for part, path in PARTS.items():
        for _ in range(3):  # a running iOS can change a file while it's read
            result = run(f'cd {root} && set -- {path}; [ -e "$1" ] || exit {NOT_FOUND}; tar -cf - "$@"')
            if result.returncode in (0, NOT_FOUND):
                break
        if result.returncode == NOT_FOUND:
            state = "not found"
        elif result.returncode:
            reason = result.stderr.decode("utf-8", "replace").partition("\n")[0].rpartition(": ")[2]
            state = f"could not be read ({reason})"
        else:
            count = unpack(result.stdout, target)
            state = missing(target).get(part, f"found ({count})")
        log(f"  {part}: {state}")

def keep_identity(copy, pair):
    path = copy / IDENTITY
    path.touch(mode=0o600)
    path.write_bytes(pair)

def keep(copy, target, log):
    """Move a new copy to its final place and return what it lacks. An earlier save fills the gaps and is never lost."""
    gaps = missing(copy)
    if gaps.keys() == NEEDED.keys():
        raise ValueError(f"could not get any of the files that iOS 6 needs, nothing was saved. {AGAIN}")
    if target.exists():
        earlier = missing(target)
        for part in gaps:
            if part not in earlier:
                path = {**PARTS, KEY: IDENTITY}[part]
                (copy / path).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(target / path, copy / path)
                log(f"  {part}: taken from this phone's earlier save")
        target.rename(target.with_name(target.name + time.strftime("-until-%Y%m%d-%H%M%S")))
    copy.rename(target)
    return missing(target)

def load(saves, ecid):
    """What iOS 6 needs from this phone's save, as path, owner, mode and contents. Also returns what is missing."""
    save = folder(saves, ecid)
    gaps, files = missing(save), []
    if "activation certificate" not in gaps:
        files.append((CERTIFICATE, 501, 0o644, certificate(save)))
    if "modem ticket" not in gaps:
        settings = {"kPostponementTicket": ticket(save), "kPostponementTicketLock": False}
        files.append((TICKET, 25, 0o600, plistlib.dumps(settings, fmt=plistlib.FMT_BINARY)))
    if KEY not in gaps:
        files.append((IDENTITY_TARGET, 0, 0o600, identity(save)))
    return files, gaps

def put_back(run, files):
    for path, owner, mode, data in files:
        new = path + ".new"
        parents = " ".join(str(parent) for parent in list(Path(path).parents)[-2::-1])
        with tempfile.TemporaryFile() as stream:
            stream.write(data)
            stream.seek(0)
            result = run(
                f"cd /mnt2 && umask 077 && for d in {parents}; do [ -d $d ] || "
                f"{{ mkdir $d && chown {owner}:{owner} $d && chmod 755 $d; }}; done && "
                f"cat > {new} && chown {owner}:{owner} {new} && chmod {mode:o} {new}", stdin=stream)
        if (result.returncode or run(f"cat /mnt2/{new}").stdout != data
                or run(f"mv /mnt2/{new} /mnt2/{path}").returncode):
            run(f"rm -f /mnt2/{new}")
            raise ValueError("this phone's saved files could not be put back")
