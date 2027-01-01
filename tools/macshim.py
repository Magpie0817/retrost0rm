#!/usr/bin/env python3
"""Windows stand-ins for the macOS Mach-O tools the retrost0rm build calls.

    python macshim.py codesign ...      ad-hoc signing, --remove-signature, -d entitlements, --verify
    python macshim.py lipo ...          -archs, -thin <arch> -output <file>
    python macshim.py otool -L ...      list linked libraries
    python macshim.py install_name_tool -change/-id ...
    python macshim.py sips ...          -s format png (Pillow)
    python macshim.py shims <dir>       write .cmd wrappers pointing at this interpreter

The ad-hoc signature follows the layout of Apple's own 32/64-bit iOS images (CodeDirectory
version 0x20100, SHA-1, 4 KiB pages, empty requirements blob, optional entitlements blob and
the empty wrapper blob).  HFS+ ... not this file; see winplat.py for the disk side.
"""

from __future__ import annotations

import hashlib
import os
import struct
import subprocess
import sys

# ----------------------------------------------------------------------------------------------------
# Mach-O basics

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF
MH_MAGIC = 0xFEEDFACE
MH_MAGIC_64 = 0xFEEDFACF

LC_SEGMENT = 0x1
LC_SYMTAB = 0x2
LC_LOAD_DYLIB = 0xC
LC_ID_DYLIB = 0xD
LC_SEGMENT_64 = 0x19
LC_CODE_SIGNATURE = 0x1D
LC_LAZY_LOAD_DYLIB = 0x20
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_REEXPORT_DYLIB = 0x8000001F
LC_LOAD_UPWARD_DYLIB = 0x80000023

DYLIB_CMDS = (LC_LOAD_DYLIB, LC_ID_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB,
              LC_REEXPORT_DYLIB, LC_LOAD_UPWARD_DYLIB)
DYLIB_LOAD_CMDS = (LC_LOAD_DYLIB, LC_LAZY_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB,
                   LC_LOAD_UPWARD_DYLIB)

CSMAGIC_EMBEDDED_SIGNATURE = 0xFADE0CC0
CSMAGIC_CODEDIRECTORY = 0xFADE0C02
CSMAGIC_REQUIREMENTS = 0xFADE0C01
CSMAGIC_EMBEDDED_ENTITLEMENTS = 0xFADE7171
CSMAGIC_BLOBWRAPPER = 0xFADE0B01

CSSLOT_CODEDIRECTORY = 0
CSSLOT_REQUIREMENTS = 2
CSSLOT_ENTITLEMENTS = 5
CSSLOT_SIGNATURESLOT = 0x10000

CPU_ARCH_ABI64 = 0x01000000


class MachOError(Exception):
    pass


def fat_arches(data):
    """Return [(cputype, cpusubtype, offset, size, align)] for a fat binary, or None."""
    if len(data) < 8:
        return None
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic not in (FAT_MAGIC, FAT_MAGIC_64):
        return None
    n = struct.unpack_from(">I", data, 4)[0]
    if n == 0 or n > 32:
        return None
    out = []
    if magic == FAT_MAGIC:
        if len(data) < 8 + 20 * n:
            return None
        for i in range(n):
            ct, cst, off, size, align = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            out.append((ct, cst, off, size, align))
    else:
        if len(data) < 8 + 32 * n:
            return None
        for i in range(n):
            ct, cst, off, size, align, _res = struct.unpack_from(">iiQQII", data, 8 + 32 * i)
            out.append((ct, cst, off, size, align))
    return out


def thin_header(data):
    """Return (hdr_size, ncmds, sizeofcmds, is64) or None."""
    if len(data) < 28:
        return None
    magic = struct.unpack_from("<I", data, 0)[0]
    if magic == MH_MAGIC:
        return 28, struct.unpack_from("<I", data, 16)[0], struct.unpack_from("<I", data, 20)[0], False
    if magic == MH_MAGIC_64:
        return 32, struct.unpack_from("<I", data, 16)[0], struct.unpack_from("<I", data, 20)[0], True
    return None


def iter_lcs(data, hdr, ncmds, sizeofcmds):
    off = hdr
    for _ in range(ncmds):
        if off + 8 > hdr + sizeofcmds:
            raise MachOError("load command overruns sizeofcmds")
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmdsize < 8:
            raise MachOError("bad load command size")
        yield off, cmd, cmdsize
        off += cmdsize


def arch_name(cputype, cpusubtype):
    sub = cpusubtype & 0x00FFFFFF
    if cputype == 12:  # ARM
        return {6: "armv6", 9: "armv7", 10: "armv7f", 11: "armv7s", 12: "armv7k", 14: "armv6m", 15: "armv7m"}.get(sub, f"arm{sub}")
    if cputype == 0x0100000C:
        return {0: "arm64", 1: "arm64v8", 2: "arm64e"}.get(sub, f"arm64_{sub}")
    if cputype == 7:
        return "i386"
    if cputype == 0x01000007:
        return "x86_64"
    return f"cpu{cputype}_{sub}"


def arch_from_name(name):
    table = {
        "armv6": (12, 6), "armv7": (12, 9), "armv7f": (12, 10), "armv7s": (12, 11), "armv7k": (12, 12),
        "arm64": (0x0100000C, 0), "arm64v8": (0x0100000C, 1), "arm64e": (0x0100000C, 2),
        "i386": (7, 3), "x86_64": (0x01000007, 3),
    }
    if name not in table:
        raise MachOError(f"unknown architecture: {name}")
    return table[name]


def first_data_offset(data, hdr, ncmds, sizeofcmds):
    """Smallest positive file offset of any section/segment content."""
    best = None
    for off, cmd, cmdsize in iter_lcs(data, hdr, ncmds, sizeofcmds):
        if cmd == LC_SEGMENT:
            if cmdsize < 56:
                continue
            fileoff = struct.unpack_from("<I", data, off + 32)[0]
            nsects = struct.unpack_from("<I", data, off + 48)[0]
            if fileoff:
                best = fileoff if best is None else min(best, fileoff)
            s = off + 56
            for _ in range(nsects):
                if s + 68 > off + cmdsize:
                    break
                so = struct.unpack_from("<I", data, s + 40)[0]
                if so:
                    best = so if best is None else min(best, so)
                s += 68
        elif cmd == LC_SEGMENT_64:
            if cmdsize < 72:
                continue
            fileoff = struct.unpack_from("<Q", data, off + 40)[0]
            nsects = struct.unpack_from("<I", data, off + 64)[0]
            if fileoff:
                best = fileoff if best is None else min(best, fileoff)
            s = off + 72
            for _ in range(nsects):
                if s + 80 > off + cmdsize:
                    break
                so = struct.unpack_from("<I", data, s + 48)[0]
                if so:
                    best = so if best is None else min(best, so)
                s += 80
    return best if best is not None else hdr + sizeofcmds + 16


# ----------------------------------------------------------------------------------------------------
# Code signature parsing

def find_code_signature(data):
    """Return (cmd_off, cmdsize, dataoff, datasize) or None."""
    h = thin_header(data)
    if not h:
        return None
    hdr, ncmds, sizeofcmds, _is64 = h
    for off, cmd, cmdsize in iter_lcs(data, hdr, ncmds, sizeofcmds):
        if cmd == LC_CODE_SIGNATURE and cmdsize >= 16:
            dataoff, datasize = struct.unpack_from("<II", data, off + 8)
            return off, cmdsize, dataoff, datasize
    return None


def parse_superblob(data, dataoff, datasize):
    """Return dict slot -> bytes (the whole blob)."""
    if dataoff + 8 > len(data):
        raise MachOError("signature outside the file")
    magic, length, count = struct.unpack_from(">III", data, dataoff)
    if magic != CSMAGIC_EMBEDDED_SIGNATURE:
        raise MachOError("bad embedded signature magic")
    blobs = {}
    for i in range(count):
        typ, off = struct.unpack_from(">II", data, dataoff + 12 + 8 * i)
        if dataoff + off + 8 > len(data):
            continue
        blen = struct.unpack_from(">I", data, dataoff + off + 4)[0]
        blobs[typ] = bytes(data[dataoff + off:dataoff + off + blen])
    return blobs


def signature_info(data):
    """Return dict(identifier=..., entitlements=bytes|None) for a thin Mach-O, or None if unsigned."""
    sig = find_code_signature(data)
    if not sig:
        return None
    _cmd_off, _csz, dataoff, datasize = sig
    try:
        blobs = parse_superblob(data, dataoff, datasize)
    except MachOError:
        return {"identifier": None, "entitlements": None, "broken": True}
    ident = None
    cd = blobs.get(CSSLOT_CODEDIRECTORY)
    if cd and len(cd) >= 44:
        ident_off = struct.unpack_from(">I", cd, 20)[0]
        if 0 < ident_off < len(cd):
            end = cd.find(b"\0", ident_off)
            if end > 0:
                ident = cd[ident_off:end].decode("utf-8", "replace")
    ent = None
    eb = blobs.get(CSSLOT_ENTITLEMENTS)
    if eb and len(eb) >= 8:
        ent = eb[8:]
    return {"identifier": ident, "entitlements": ent}


# ----------------------------------------------------------------------------------------------------
# codesign

def strip_signature(data):
    """Remove LC_CODE_SIGNATURE and the signature bytes; returns a new bytearray."""
    data = bytearray(data)
    sig = find_code_signature(data)
    if not sig:
        return data
    cmd_off, cmdsize, dataoff, datasize = sig
    hdr, ncmds, sizeofcmds, _is64 = thin_header(data)
    lc_end = hdr + sizeofcmds
    # remove the load command and close the gap
    data[cmd_off:lc_end - cmdsize] = data[cmd_off + cmdsize:lc_end]
    data[lc_end - cmdsize:lc_end] = b"\0" * cmdsize
    struct.pack_into("<I", data, 16, ncmds - 1)
    struct.pack_into("<I", data, 20, sizeofcmds - cmdsize)
    # drop the signature if it sits at the end of the file
    if dataoff <= len(data) and dataoff + datasize == len(data) and dataoff >= hdr + sizeofcmds - cmdsize:
        del data[dataoff:]
    return data


def _make_codedirectory(identifier, code_limit, ent_blob):
    ncode = (code_limit + 4095) // 4096
    hashes = bytearray()
    # code page hashes are filled in by the caller through _finish_codedirectory
    ident = identifier.encode("utf-8") + b"\0"
    nspec = 5 if ent_blob else 2
    hash_off = 48 + len(ident) + nspec * 20
    return ident, ncode, nspec, hash_off


def sign_bytes(path_or_bytes, identifier=None, entitlements=None, preserve_identifier=False,
               preserve_entitlements=False):
    if isinstance(path_or_bytes, (bytes, bytearray)):
        data = bytearray(path_or_bytes)
    else:
        with open(path_or_bytes, "rb") as fh:
            data = bytearray(fh.read())
    if fat_arches(data):
        raise MachOError("signing fat binaries is not supported; thin the binary first")
    h = thin_header(data)
    if not h:
        raise MachOError("not a Mach-O file")
    hdr, ncmds, sizeofcmds, _is64 = h
    info = signature_info(data) if find_code_signature(data) else None
    if identifier is None:
        if preserve_identifier and info and info.get("identifier"):
            identifier = info["identifier"]
        else:
            identifier = os.path.basename(str(path_or_bytes)) if not isinstance(path_or_bytes, (bytes, bytearray)) else "a.out"
    if entitlements is None and preserve_entitlements and info:
        entitlements = info.get("entitlements")
    if isinstance(entitlements, bytearray):
        entitlements = bytes(entitlements)
    data = strip_signature(data)
    while len(data) % 16:
        data.append(0)
    code_limit = len(data)
    # blob sizes are known before hashing, so the load command can be written first
    req_blob = struct.pack(">III", CSMAGIC_REQUIREMENTS, 12, 0)
    ent_blob = b""
    if entitlements:
        ent_blob = struct.pack(">II", CSMAGIC_EMBEDDED_ENTITLEMENTS, 8 + len(entitlements)) + entitlements
    wrapper = struct.pack(">II", CSMAGIC_BLOBWRAPPER, 8)
    ident, ncode, nspec, hash_off = _make_codedirectory(identifier, code_limit, ent_blob)
    cd_len = hash_off + ncode * 20
    part_types = [CSSLOT_CODEDIRECTORY, CSSLOT_REQUIREMENTS]
    if ent_blob:
        part_types.append(CSSLOT_ENTITLEMENTS)
    part_types.append(CSSLOT_SIGNATURESLOT)
    total_len = 12 + 8 * len(part_types) + cd_len + len(req_blob) + len(ent_blob) + len(wrapper)
    h = thin_header(data)
    hdr, ncmds, sizeofcmds, _is64 = h
    lc_end = hdr + sizeofcmds
    data_start = first_data_offset(data, hdr, ncmds, sizeofcmds)
    if lc_end + 16 > data_start:
        raise MachOError(f"no room for LC_CODE_SIGNATURE in load commands ({lc_end + 16} > {data_start})")
    struct.pack_into("<I", data, 16, ncmds + 1)
    struct.pack_into("<I", data, 20, sizeofcmds + 16)
    data[lc_end:lc_end + 16] = struct.pack("<IIII", LC_CODE_SIGNATURE, 16, code_limit, total_len)
    # page hashes cover the final code including the new load command
    pages = bytearray()
    view = memoryview(data)
    for off in range(0, code_limit, 4096):
        pages += hashlib.sha1(view[off:off + 4096]).digest()
    view.release()
    del view
    cd = struct.pack(">9I", CSMAGIC_CODEDIRECTORY, cd_len, 0x20100, 0x2, hash_off, 48, nspec, ncode, code_limit)
    cd += struct.pack(">4B", 20, 1, 0, 12)  # SHA-1, 4 KiB pages
    cd += struct.pack(">II", 0, 0)          # spare2, scatterOffset
    slots = bytearray()
    for k in range(nspec, 0, -1):
        if k == 2:
            slots += hashlib.sha1(req_blob).digest()
        elif k == 5 and ent_blob:
            slots += hashlib.sha1(ent_blob).digest()
        else:
            slots += b"\0" * 20
    cd = cd + ident + bytes(slots) + bytes(pages)
    if len(cd) != cd_len:
        raise MachOError(f"CodeDirectory length mismatch: {len(cd)} != {cd_len}")
    parts = [(CSSLOT_CODEDIRECTORY, cd), (CSSLOT_REQUIREMENTS, req_blob)]
    if ent_blob:
        parts.append((CSSLOT_ENTITLEMENTS, ent_blob))
    parts.append((CSSLOT_SIGNATURESLOT, wrapper))
    out = bytearray(struct.pack(">III", CSMAGIC_EMBEDDED_SIGNATURE, total_len, len(parts)))
    off = 12 + 8 * len(parts)
    for typ, blob in parts:
        out += struct.pack(">II", typ, off)
        off += len(blob)
    for _typ, blob in parts:
        out += blob
    if len(out) != total_len:
        raise MachOError(f"signature length mismatch: {len(out)} != {total_len}")
    data += out
    return bytes(data)


def _split_sign_targets(args):
    """Parse the subset of codesign arguments the build uses."""
    opts = {
        "actions": set(), "force": False, "identity": None, "identifier": None,
        "entitlements": None, "preserve": set(), "paths": [], "verify": False,
        "display": False, "verbose": False,
    }
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-f" or a == "--force":
            opts["force"] = True
        elif a in ("-s", "--sign"):
            i += 1
            opts["identity"] = args[i] if i < len(args) else None
        elif a.startswith("-s") and len(a) > 2:
            opts["identity"] = a[2:]
            opts["actions"].add("sign")
        elif a == "--identifier":
            i += 1
            opts["identifier"] = args[i] if i < len(args) else None
        elif a.startswith("--identifier="):
            opts["identifier"] = a.split("=", 1)[1]
        elif a == "--entitlements":
            i += 1
            opts["entitlements"] = args[i] if i < len(args) else None
        elif a.startswith("--entitlements="):
            opts["entitlements"] = a.split("=", 1)[1]
        elif a.startswith("--preserve-metadata="):
            opts["preserve"].update(x for x in a.split("=", 1)[1].split(",") if x)
        elif a == "--remove-signature":
            opts["actions"].add("remove")
        elif a in ("-d", "--display"):
            opts["actions"].add("display")
        elif a in ("--verify", "-v", "--verbose"):
            if a == "--verify":
                opts["actions"].add("verify")
            opts["verbose"] = True
        elif a in ("--strict", "-vv", "-vvv", "--deep", "--display=hash", "--display=all"):
            pass
        elif a.startswith("-"):
            # unknown flag; ignore quietly
            pass
        else:
            opts["paths"].append(a)
        i += 1
    if "sign" not in opts["actions"] and opts["identity"] is not None:
        opts["actions"].add("sign")
    return opts


def _read_entitlements_file(path):
    if path == "-":
        return sys.stdin.buffer.read()
    with open(path, "rb") as fh:
        return fh.read()


def cmd_codesign(args):
    opts = _split_sign_targets(args)
    paths = opts["paths"]
    if not paths:
        print("codesign: no path given", file=sys.stderr)
        return 1
    actions = opts["actions"]
    rc = 0
    if "display" in actions:
        for path in paths:
            with open(path, "rb") as fh:
                data = fh.read()
            info = signature_info(data)
            if not info:
                print(f"{path}: code object is not signed at all", file=sys.stderr)
                rc = 1
                continue
            if info.get("entitlements") and "entitlements" in " ".join(args):
                sys.stdout.buffer.write(info["entitlements"])
                if not info["entitlements"].endswith(b"\n"):
                    sys.stdout.buffer.write(b"\n")
                sys.stdout.buffer.flush()
            else:
                # plain -d: print a short description like codesign does
                sys.stdout.write(f"Executable={path}\nIdentifier={info.get('identifier')}\n")
        return rc
    if "verify" in actions:
        for path in paths:
            with open(path, "rb") as fh:
                data = fh.read()
            sig = find_code_signature(data)
            ok = False
            if sig:
                try:
                    blobs = parse_superblob(data, sig[2], sig[3])
                    ok = CSSLOT_CODEDIRECTORY in blobs
                except MachOError:
                    ok = False
            if ok:
                print(f"{path}: valid on disk", file=sys.stderr)
            else:
                print(f"{path}: code object is not signed at all", file=sys.stderr)
                rc = 1
        return rc
    if "remove" in actions:
        for path in paths:
            with open(path, "rb") as fh:
                data = fh.read()
            out = strip_signature(data)
            with open(path, "wb") as fh:
                fh.write(out)
        return 0
    if "sign" in actions:
        if opts["identity"] not in (None, "-"):
            print(f"codesign: only ad-hoc signing (-s -) is supported, got {opts['identity']!r}", file=sys.stderr)
            return 1
        for path in paths:
            ent = None
            if opts["entitlements"] is not None:
                ent = _read_entitlements_file(opts["entitlements"])
            out = sign_bytes(
                path,
                identifier=opts["identifier"],
                entitlements=ent,
                preserve_identifier=("identifier" in opts["preserve"]) or opts["identifier"] is None,
                preserve_entitlements=(ent is None) and ("entitlements" in opts["preserve"]),
            )
            with open(path, "wb") as fh:
                fh.write(out)
        return 0
    print("codesign: nothing to do", file=sys.stderr)
    return 1


# ----------------------------------------------------------------------------------------------------
# lipo / otool / install_name_tool

def cmd_lipo(args):
    if not args:
        return 1
    src = args[0]
    with open(src, "rb") as fh:
        data = fh.read()
    arches = fat_arches(data)
    if "-archs" in args:
        if arches:
            print(" ".join(arch_name(a[0], a[1]) for a in arches))
        else:
            h = thin_header(data)
            if not h:
                return 1
            ct, cst = struct.unpack_from("<ii", data, 4)
            print(arch_name(ct, cst))
        return 0
    if "-thin" in args:
        want = args[args.index("-thin") + 1]
        out = None
        if "-output" in args:
            out = args[args.index("-output") + 1]
        ct, cst = arch_from_name(want)
        if arches:
            for act, acst, off, size, _align in arches:
                if act == ct and (acst & 0x00FFFFFF) == (cst & 0x00FFFFFF):
                    payload = data[off:off + size]
                    break
            else:
                print(f"lipo: {src} does not contain architecture {want}", file=sys.stderr)
                return 1
        else:
            h = thin_header(data)
            if not h:
                return 1
            tct, tcst = struct.unpack_from("<ii", data, 4)
            if tct != ct or (tcst & 0x00FFFFFF) != (cst & 0x00FFFFFF):
                print(f"lipo: {src} does not contain architecture {want}", file=sys.stderr)
                return 1
            payload = data
        if out:
            with open(out, "wb") as fh:
                fh.write(payload)
        else:
            sys.stdout.buffer.write(payload)
        return 0
    print("lipo: unsupported arguments", file=sys.stderr)
    return 1


def _dylib_cmds(data, hdr, ncmds, sizeofcmds):
    out = []
    for off, cmd, cmdsize in iter_lcs(data, hdr, ncmds, sizeofcmds):
        if cmd in DYLIB_CMDS and cmdsize >= 24:
            name_off, _ts, cur, compat = struct.unpack_from("<IIII", data, off + 8)
            if name_off < cmdsize:
                name = data[off + name_off:off + cmdsize].split(b"\0", 1)[0].decode("utf-8", "replace")
                out.append((off, cmd, cmdsize, name, compat, cur))
    return out


def cmd_otool(args):
    paths = [a for a in args if not a.startswith("-")]
    if not paths:
        return 1
    for path in paths:
        with open(path, "rb") as fh:
            data = fh.read()
        if fat_arches(data):
            print(f"{path}: (fat file, only thin binaries are supported)", file=sys.stderr)
            return 1
        h = thin_header(data)
        if not h:
            print(f"{path}: not a Mach-O file", file=sys.stderr)
            return 1
        hdr, ncmds, sizeofcmds, _is64 = h
        print(f"{path}:")
        for _off, _cmd, _csz, name, compat, cur in _dylib_cmds(data, hdr, ncmds, sizeofcmds):
            cv = f"{compat >> 16}.{(compat >> 8) & 0xFF}.{compat & 0xFF}"
            cur_v = f"{cur >> 16}.{(cur >> 8) & 0xFF}.{cur & 0xFF}"
            print(f"\t{name} (compatibility version {cv}, current version {cur_v})")
    return 0


def cmd_install_name_tool(args):
    ops = []
    path = None
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-change":
            ops.append(("change", args[i + 1], args[i + 2]))
            i += 3
            continue
        if a == "-id":
            ops.append(("id", args[i + 1]))
            i += 2
            continue
        if a.startswith("-"):
            print(f"install_name_tool: unsupported option {a}", file=sys.stderr)
            return 1
        path = a
        i += 1
    if path is None or not ops:
        return 1
    with open(path, "rb") as fh:
        data = bytearray(fh.read())
    if fat_arches(data):
        print("install_name_tool: fat binaries not supported", file=sys.stderr)
        return 1
    h = thin_header(data)
    if not h:
        return 1
    hdr, ncmds, sizeofcmds, _is64 = h
    lc_start, lc_end = hdr, hdr + sizeofcmds
    lc = bytearray(data[lc_start:lc_end])
    changed = False
    for op in ops:
        kind = op[0]
        cmds = _dylib_cmds(data, hdr, ncmds, sizeofcmds)
        if kind == "change":
            old, new = op[1], op[2]
            for off, cmd, cmdsize, name, _compat, _cur in cmds:
                if name != old:
                    continue
                rel = off - lc_start
                need = 24 + len(new.encode()) + 1
                if need <= cmdsize:
                    # rewrite in place
                    lc[rel + 8:rel + 12] = struct.pack("<I", 24)
                    s = new.encode() + b"\0"
                    lc[rel + 24:rel + cmdsize] = s + b"\0" * (cmdsize - 24 - len(s))
                else:
                    grow = (need - cmdsize + 7) & ~7
                    new_cmd = bytearray(cmdsize + grow)
                    new_cmd[:cmdsize] = lc[rel:rel + cmdsize]
                    struct.pack_into("<I", new_cmd, 0, cmd)
                    struct.pack_into("<I", new_cmd, 4, cmdsize + grow)
                    struct.pack_into("<I", new_cmd, 8, 24)
                    s = new.encode() + b"\0"
                    new_cmd[24:24 + len(s)] = s
                    new_cmd[24 + len(s):] = b"\0" * (len(new_cmd) - 24 - len(s))
                    lc[rel:rel + cmdsize] = new_cmd
                    # update the original data image so _dylib_cmds stays valid for later ops
                    data[lc_start:lc_end] = lc
                    sizeofcmds += grow
                    struct.pack_into("<I", data, 20, sizeofcmds)
                    lc_end = lc_start + sizeofcmds
                changed = True
        elif kind == "id":
            new = op[1]
            for off, cmd, cmdsize, name, _compat, _cur in _dylib_cmds(data, hdr, ncmds, sizeofcmds):
                if cmd != LC_ID_DYLIB:
                    continue
                rel = off - lc_start
                need = 24 + len(new.encode()) + 1
                if need <= cmdsize:
                    lc[rel + 8:rel + 12] = struct.pack("<I", 24)
                    s = new.encode() + b"\0"
                    lc[rel + 24:rel + cmdsize] = s + b"\0" * (cmdsize - 24 - len(s))
                    changed = True
    if not changed:
        return 0
    new_lc_end = lc_start + len(lc)
    data_start = first_data_offset(data, hdr, ncmds, struct.unpack_from("<I", data, 20)[0])
    if new_lc_end > data_start:
        print("install_name_tool: no room to grow load commands", file=sys.stderr)
        return 1
    data[lc_start:new_lc_end] = lc
    # zero any bytes now unused between new end and old end of load command area
    struct.pack_into("<I", data, 20, len(lc))
    with open(path, "wb") as fh:
        fh.write(data)
    return 0


# ----------------------------------------------------------------------------------------------------
# sips (only "-s format png <in> --out <out>", the one call in old_decoders.py)

def cmd_sips(args):
    if "-s" not in args or "format" not in args:
        print("sips: unsupported arguments", file=sys.stderr)
        return 1
    fmt = args[args.index("format") + 1].lower()
    src = args[args.index("format") + 2]
    out = src
    if "--out" in args:
        out = args[args.index("--out") + 1]
    if fmt != "png":
        print(f"sips: unsupported format {fmt}", file=sys.stderr)
        return 1
    try:
        from PIL import Image
    except ImportError:
        print("sips: Pillow is required (pip install pillow)", file=sys.stderr)
        return 1
    img = Image.open(src)
    img.load()
    img.save(out, "PNG")
    return 0


# ----------------------------------------------------------------------------------------------------
# shim generation

SHIM_TOOLS = ("codesign", "lipo", "otool", "install_name_tool", "sips")


def ensure_shims(folder, python=None):
    """Install the launcher under every tool name plus python.txt pointing at this interpreter.

    Windows' CreateProcess only looks for .exe files on PATH, so plain .cmd wrappers would not be
    found by the `subprocess.run(["codesign", ...])` calls in the build.
    """
    import shutil
    folder = os.path.abspath(str(folder))
    os.makedirs(folder, exist_ok=True)
    python = python or sys.executable
    here = os.path.dirname(os.path.abspath(__file__))
    with open(os.path.join(folder, "python.txt"), "w", encoding="utf-8", newline="\n") as fh:
        fh.write(python + "\n")
    launcher = os.path.join(here, "macshim_launcher.exe")
    if not os.path.isfile(launcher) and os.path.isfile(os.path.join(here, "launcher.c")):
        gcc = shutil.which("gcc")
        if gcc:
            try:
                subprocess.run([gcc, "-O2", "-municode", "-o", launcher, os.path.join(here, "launcher.c")],
                               check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            except Exception:
                pass
    if os.path.isfile(launcher):
        for tool in SHIM_TOOLS:
            dst = os.path.join(folder, tool + ".exe")
            try:
                shutil.copyfile(launcher, dst)
            except PermissionError:  # in use by a previous run; overwrite on next try
                pass
    else:
        # fallback: .cmd wrappers (only work when invoked through a shell)
        me = os.path.abspath(__file__)
        for tool in SHIM_TOOLS:
            path = os.path.join(folder, tool + ".cmd")
            content = f'@echo off\r\n"{python}" -X utf8 "{me}" {tool} %*\r\n'
            with open(path, "w", encoding="ascii", newline="") as fh:
                fh.write(content)
    return folder


def main(argv):
    if len(argv) < 2:
        print(__doc__, file=sys.stderr)
        return 1
    tool, args = argv[1], argv[2:]
    if tool == "codesign":
        return cmd_codesign(args)
    if tool == "lipo":
        return cmd_lipo(args)
    if tool == "otool":
        return cmd_otool(args)
    if tool == "install_name_tool":
        return cmd_install_name_tool(args)
    if tool == "sips":
        return cmd_sips(args)
    if tool == "shims":
        print(ensure_shims(args[0]))
        return 0
    print(f"unknown tool {tool}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
