"""start_guard.py : makes START_FLUSH and START_GUARD in device.py from start_guard.S. "check" only compares the two."""
import base64
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zlib

HERE = Path(__file__).resolve().parent

def assemble(source=HERE / "start_guard.S"):
    """The code as bytes, and where start_flush is in it."""
    with tempfile.TemporaryDirectory(prefix="retrora1n-") as folder:
        out = Path(folder) / "start_guard.o"
        subprocess.run(["xcrun", "clang", "-target", "arm64-apple-ios10", "-isysroot", "/", "-c", str(source), "-o", str(out)], check=True)
        data = out.read_bytes()
    code, names, at = None, {}, 32
    for _ in range(struct.unpack_from("<I", data, 16)[0]):
        cmd, size = struct.unpack_from("<II", data, at)
        if cmd == 0x19 and struct.unpack_from("<I", data, at + 64)[0]:
            length, offset, _, _, relocations = struct.unpack_from("<QIIII", data, at + 72 + 40)
            if relocations:
                raise ValueError("start_guard.S must not refer to anything outside")
            code = data[offset:offset + length]
        if cmd == 2:
            symbols, count, strings, _ = struct.unpack_from("<4I", data, at + 8)
            for i in range(count):
                name, _, _, _, value = struct.unpack_from("<IBBHQ", data, symbols + 16 * i)
                names[data[strings + name:data.index(b"\0", strings + name)].decode()] = value
        at += size
    return code, names["_start_flush"]

if __name__ == "__main__":
    made, flush = assemble()
    if sys.argv[1:] == ["check"]:
        sys.path.insert(0, str(HERE))
        import device
        same = (device.START_GUARD, device.START_FLUSH) == (made, flush)
        print("start_guard: same as the source" if same else "start_guard: DIFFERS from the source, run tools/start_guard.py")
        sys.exit(not same)
    text = base64.b64encode(zlib.compress(made, 9)).decode()
    print(f"START_FLUSH = {flush:#x}\nSTART_GUARD = zlib.decompress(base64.b64decode(")
    print("\n".join(f'    "{text[i:i + 140]}"' for i in range(0, len(text), 140)) + "\n))")
