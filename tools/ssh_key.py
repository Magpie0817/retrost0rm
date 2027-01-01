"""The way into iOS 6 over the cable. With the release, everybody gets in who knows its password, alpine: a cable is enough
to read the whole phone. Here only the key in inputs/ssh opens it, and no password makes a program root anymore."""
import os
import shutil
import subprocess

SSH_KEYGEN = "/usr/bin/ssh-keygen" if os.name != "nt" else (shutil.which("ssh-keygen") or r"C:\Windows\System32\OpenSSH\ssh-keygen.exe")

KEYS = "private/etc/ssh/authorized_keys"
PASSWORDS = "private/etc/master.passwd"

def public(key):
    """The half for the phone. The first build makes the pair; a phone only opens with the one it was installed with."""
    if not key.exists():
        key.parent.mkdir(parents=True, exist_ok=True)
        key.parent.chmod(0o700)
        subprocess.run([SSH_KEYGEN, "-q", "-t", "ed25519", "-N", "", "-C", "iPhone with iOS 6", "-f", str(key)], check=True)
    key.chmod(0o600)  # ssh refuses a key that others could read, for example one from a backup
    result = subprocess.run([SSH_KEYGEN, "-y", "-P", "", "-f", str(key)], capture_output=True, text=True)
    if result.returncode or not result.stdout.startswith("ssh-ed25519 "):
        raise ValueError(f"the key for the iPhone can't be read: {key}")
    return result.stdout

def lock(stage, key):
    (stage / KEYS).write_text(key)
    (stage / KEYS).chmod(0o644)
    path, users = stage / PASSWORDS, []
    lines = path.read_text().splitlines()
    for number, line in enumerate(lines):
        fields = line.split(":")
        if fields[0] in ("root", "mobile") and len(fields) == 10:
            lines[number] = ":".join([fields[0], "*", *fields[2:]])
            users.append(fields[0])
    if sorted(users) != ["mobile", "root"]:
        raise ValueError(f"unexpected users in {path}")
    path.write_text("\n".join(lines) + "\n")
