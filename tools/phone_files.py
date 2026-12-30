import io
from pathlib import Path
import plistlib
import shutil
import tarfile
import tempfile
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
IDENTITY = "identity.plist"
IDENTITY_TARGET = "root/Library/Skeuse/identity.plist"
# What iOS 6 can't do without them.
NEEDED = {"activation certificate": "Siri", "modem ticket": "cellular"}
NOT_FOUND = 44
AGAIN = ("Start iOS 15, make sure it has no passcode and the SIM card works, "
         "and wait a few minutes before you save again")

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
        raise ValueError("damaged modem ticket") from None

def certificate(save):
    path = save / CERTIFICATE
    return path.read_bytes() if path.is_file() else None

def missing(save):
    """The needed parts that are not in this save, and why."""
    gaps = {}
    for part, read in (("activation certificate", certificate), ("modem ticket", ticket)):
        try:
            if not read(save):
                gaps[part] = "not found"
        except ValueError:
            gaps[part] = "damaged"
    return gaps

def unpack(data, target):
    count = 0
    with tarfile.open(fileobj=io.BytesIO(data)) as archive:
        for member in archive:
            if not member.isfile():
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
    # Without the variable, the tar on iOS 15 adds a file like ._IC-Info.sisv for what iOS notes about a file.
    command = f'[ -e "$1" ] || exit {NOT_FOUND}; COPYFILE_DISABLE=1 tar -cf - "$@"'
    for part, path in PARTS.items():
        for _ in range(3):  # a running iOS can change a file while it's read
            result = run(f"cd {root} && set -- {path}; {command}")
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
        raise ValueError(f"could not get the {' and the '.join(gaps)}, nothing was saved. {AGAIN}")
    if target.exists():
        for part in gaps.keys() - missing(target).keys():
            path = copy / PARTS[part]
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(target / PARTS[part], path)
            log(f"  {part}: taken from this phone's earlier save")
        if (target / IDENTITY).is_file() and not (copy / IDENTITY).is_file():
            keep_identity(copy, (target / IDENTITY).read_bytes())
            log("  device key: taken from this phone's earlier save")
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
    if (save / IDENTITY).is_file():
        files.append((IDENTITY_TARGET, 0, 0o600, (save / IDENTITY).read_bytes()))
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
