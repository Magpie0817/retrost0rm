import io
from pathlib import Path
import plistlib
import tarfile
import tempfile

# iOS only has these after a real activation, and they only work on the phone they came from.
CERTIFICATE = "mobile/Library/FairPlay/iTunes_Control/iTunes/IC-Info.sisv"
TICKET = "wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist"
PARTS = {
    "activation certificate": CERTIFICATE,
    "modem ticket": TICKET,
    "FairPlay folder": "mobile/Library/FairPlay",
    "activation record": "containers/Data/System/*/Library/activation_records/*",
    "activation settings": "containers/Data/System/*/Library/internal/data_ark.plist",
    "lockdown settings": "root/Library/Lockdown/data_ark.plist",
    "lockdown keys": "root/Library/Lockdown/device_*_key.pem",
}
NOT_FOUND = 44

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
    return plistlib.loads(path.read_bytes()).get("kPostponementTicket") if path.is_file() else None

def certificate(save):
    path = save / CERTIFICATE
    return path.read_bytes() if path.is_file() else None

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

def fetch(run, target, log):
    """Copy the parts from the opened phone to a new folder. Never logs names or contents, they identify the phone."""
    target.mkdir(mode=0o700)
    for part, path in PARTS.items():
        result = run(f'cd /mnt2 && set -- {path}; [ -e "$1" ] || exit {NOT_FOUND}; tar -cf - "$@"')
        if result.returncode == NOT_FOUND:
            log(f"  {part}: not found")
        elif result.returncode:
            reason = result.stderr.decode("utf-8", "replace").partition("\n")[0].rpartition(": ")[2]
            log(f"  {part}: could not be read ({reason})")
        else:
            log(f"  {part}: found ({unpack(result.stdout, target)})")
    missing = [part for part, found in (("activation certificate", certificate(target)),
                                        ("modem ticket", ticket(target))) if not found]
    if missing:
        raise ValueError(f"no {' and no '.join(missing)} on the phone, nothing was saved. "
                         "Activate it on iOS 15 with your SIM, check that cellular works, then save again")

def load(saves, ecid):
    """What iOS 6 needs from this phone's save, as path, owner, mode and contents. None if there is no save."""
    save = folder(saves, ecid)
    if not save.is_dir():
        return None
    if not (certificate(save) and ticket(save)):
        raise ValueError(f"this phone's save in {saves} is incomplete, move it away to continue without it")
    settings = {"kPostponementTicket": ticket(save), "kPostponementTicketLock": False}
    return ((CERTIFICATE, 501, 0o644, certificate(save)),
            (TICKET, 25, 0o600, plistlib.dumps(settings, fmt=plistlib.FMT_BINARY)))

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
            raise ValueError("iOS 6 is installed, but this phone's saved files could not be put back. "
                             "Run 'python3 build.py fix-var' to try again")
