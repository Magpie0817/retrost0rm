"""Two repairs for the engine in WebKit6 1.1.3. Its Brotli 1.2.0 has CVE-2026-111497: a web page or a font could write into Safari's
memory. WebKit6's next version may have Brotli 1.2.1, then these go. And without the permission for compiled code, as in the Wi-Fi
login window, it crashed on this kernel. The code is webkit6_fix.S. File offset, old bytes, new bytes."""
import hashlib
import subprocess
import tempfile
from pathlib import Path

ENGINE = "b11849535abafd288136184d12d4e3ec85085b559d9f320d655305923dcc858c"
CHANGES = (
    (0x14a0dc0, "c046c046c046c046", "8169016100f0f2b9"),
    (0x14a0f62, "c0f02381", "fff42daf"),
    (0x14a11e6, "38bf7047", "c1f0b480"),
    (0x14a13b6, "c0f02381", "fff403ad"),
    (0x14a1644, "38bf7047", "c7f06c85"),
    (0x14a181e, "c0f02181", "fff4cfaa"),
    (0x14a1ade, "38bf7047", "c0f03884"),
    (0x14a2352, "c046c046c046c046c046", "d0f810c0c0f814c07047"),
    (0x14a9120, "c046c046c046c046c046c046", "a44609204ff0000ef6f736bc"),
    (0x2585f48, "22d1", "00bf"),
)

def repair(engine):
    if hashlib.sha256(engine).hexdigest() != ENGINE:
        raise ValueError("unexpected WebKit6Safari.dylib")
    engine = bytearray(engine)
    for offset, old, new in CHANGES:
        if engine[offset:offset + len(old) // 2].hex() != old:
            raise ValueError(f"unexpected bytes at {offset:#x}")
        engine[offset:offset + len(new) // 2] = bytes.fromhex(new)
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "WebKit6Safari.dylib"
        path.write_bytes(engine)
        subprocess.run(["codesign", "-f", "-s", "-", "--identifier", path.name, str(path)], check=True, capture_output=True)
        return path.read_bytes()
