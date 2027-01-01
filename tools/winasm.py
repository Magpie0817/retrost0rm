"""ARM64 assembler front-end used in place of `xcrun clang` on Windows.

kernel_patch.asm() feeds small assembly snippets that use:
  * named labels (`done:`) and numeric local labels (`1:`, `1f`, `1b`)
  * labels sharing a line with an instruction (`1:  mov w0, #0`)
  * `.inst NAME` placeholders bound to Python callbacks (branch/veneer fixups)
  * data directives (`.asciz`, `.ascii`, `.word`, `.p2align`)

Keystone understands everything except numeric local labels and symbolic
`.inst`, so this module rewrites those before assembling and patches the
placeholder words afterwards.
"""

import re
import struct

try:
    from keystone import Ks, KS_ARCH_ARM64, KS_MODE_LITTLE_ENDIAN
    _KS = Ks(KS_ARCH_ARM64, KS_MODE_LITTLE_ENDIAN)
except Exception:  # keystone-engine missing -> caller falls back to clang
    _KS = None

LABEL_RE = re.compile(r"^\s*([A-Za-z_.$][\w.$]*|\d+):")
REF_RE = re.compile(r"(?<![\w$.])(\d+)([fb])(?![\w$])")
SENTINEL_BASE = 0x0000E000


def available():
    return _KS is not None


def _tokenize(src):
    items = []
    for raw in src.splitlines():
        line = raw.split("//")[0].strip()
        if not line:
            continue
        while True:
            m = LABEL_RE.match(line)
            if not m:
                break
            items.append(("label", m.group(1)))
            line = line[m.end():].strip()
        if not line:
            continue
        if line.startswith(".inst "):
            items.append(("inst", line.split(None, 1)[1].strip()))
        elif line.startswith("."):
            items.append(("dir", line))
        else:
            items.append(("insn", line))
    return items


def _resolve_refs(text, index, occurrences, renamed):
    def repl(m):
        name, direction = m.group(1), m.group(2)
        positions = occurrences.get(name)
        if not positions:
            raise ValueError(f"unknown local label {name}{direction}")
        if direction == "f":
            cand = [p for p in positions if p > index]
            if not cand:
                raise ValueError(f"no forward label {name}")
            pos = cand[0]
        else:
            cand = [p for p in positions if p < index]
            if not cand:
                raise ValueError(f"no backward label {name}")
            pos = cand[-1]
        return renamed[pos]

    return REF_RE.sub(repl, text)


def assemble_words(src, base, ext=None):
    """Assemble `src` for address `base`, returning a list of uint32 words."""
    if _KS is None:
        raise RuntimeError("keystone-engine is not installed")
    ext = ext or {}
    items = _tokenize(src)

    occurrences = {}
    for i, (kind, value) in enumerate(items):
        if kind == "label" and value.isdigit():
            occurrences.setdefault(value, []).append(i)
    renamed = {}
    for name, positions in occurrences.items():
        for n, pos in enumerate(positions):
            renamed[pos] = f".Lnum{name}_{n}"

    lines = []
    callbacks = {}   # sentinel word -> callback
    next_id = 0
    for i, (kind, value) in enumerate(items):
        if kind == "label":
            lines.append(renamed.get(i, value) + ":")
        elif kind == "inst":
            if value in ext:
                sentinel = SENTINEL_BASE + next_id
                next_id += 1
                callbacks[sentinel] = ext[value]
                lines.append(f".word 0x{sentinel:08x}")
            elif value.lower().startswith("0x") or value.isdigit():
                lines.append(".word " + value)  # literal .inst 0x........ word
            else:
                lines.append(f".inst {value}")  # let the backend complain like clang would
        elif kind == "dir":
            lines.append(value)
        else:
            lines.append(_resolve_refs(value, i, occurrences, renamed))

    source = "\n".join(lines)
    encoding, _count = _KS.asm(source, addr=base)
    raw = bytes(encoding)
    if len(raw) % 4:
        raw += b"\0" * (4 - len(raw) % 4)
    words = list(struct.unpack(f"<{len(raw) // 4}I", raw))

    for idx, word in enumerate(words):
        cb = callbacks.get(word)
        if cb is not None:
            words[idx] = cb(base + 4 * idx) & 0xFFFFFFFF
    return words
