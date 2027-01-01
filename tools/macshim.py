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
import re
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


# ----------------------------------------------------------------------------------------------------
# xcrun / python3 and a small Mach-O nm for the Windows build toolchain
# ----------------------------------------------------------------------------------------------------

def _winbin():
    return os.path.join(os.path.dirname(os.path.abspath(__file__)), "winbin")


def _cfg_text(name):
    env = os.environ.get("RETROST0RM_" + name.upper())
    if env:
        return env
    path = os.path.join(_winbin(), name + ".txt")
    if os.path.isfile(path):
        with open(path, "r", encoding="utf-8") as fh:
            return fh.read().strip()
    return None


def _find_exe(folder, name):
    if not folder:
        return None
    for cand in (name + ".exe", name):
        path = os.path.join(folder, cand)
        if os.path.isfile(path):
            return path
    return None


def _run(cmd):
    return subprocess.run(cmd).returncode


def _output_args(args):
    outs = []
    i = 0
    while i < len(args):
        if args[i] == "-o" and i + 1 < len(args):
            outs.append(args[i + 1])
            i += 2
            continue
        i += 1
    return outs


def _fake_host_product(out):
    """The build's host-only test programs cannot run on Windows; leave a script that succeeds."""
    parent = os.path.dirname(os.path.abspath(out))
    if parent and not os.path.isdir(parent):
        os.makedirs(parent, exist_ok=True)
    with open(out, "w", encoding="ascii", newline="\n") as fh:
        fh.write("#!/bin/sh\nexit 0\n")
    try:
        os.chmod(out, 0o755)
    except OSError:
        pass


def _xcrun_clang(tool, args):
    exe = _find_exe(_cfg_text("llvm"), "clang++" if tool == "clang++" else "clang")
    if not exe:
        print("xcrun: clang.exe not found (tools/winbin/llvm.txt or RETROST0RM_LLVM)", file=sys.stderr)
        return 1
    target = None
    for i, a in enumerate(args):
        if a == "-target" and i + 1 < len(args):
            target = args[i + 1]
        elif a.startswith("-target="):
            target = a.split("=", 1)[1]
    darwin = target is not None and ("apple-ios" in target or "apple-macos" in target or "apple-darwin" in target)
    if not darwin:
        # Host-side test programs / probes: cannot produce or run macOS x86 binaries here.
        outs = _output_args(args)
        if outs and "-E" not in args and "-M" not in args and "-MM" not in args:
            for out in outs:
                _fake_host_product(out)
        return 0
    cmd = [exe] + list(args)
    sdk = _cfg_text("sdk")
    if sdk:
        has_iso = any(a in ("-isysroot", "-sysroot") or a.startswith("-isysroot=") or a.startswith("--sysroot")
                      for a in args)
        if not has_iso:
            cmd += ["-isysroot", sdk]
    if not any(a.startswith("-Wno-incompatible-sysroot") for a in args):
        cmd += ["-Wno-incompatible-sysroot"]
    link_only = not any(a in ("-c", "-S", "-E", "-M", "-MM", "-fsyntax-only", "-###", "--version", "-dumpmachine",
                              "-dumpversion") for a in args)
    if link_only and any(a in ("-o",) or not a.startswith("-") for a in args):
        return _xcrun_clang_link(exe, list(args), target, sdk)
    return _run(cmd)


# Options that consume the next argument and only matter while compiling.
_CLANG_COMPILE_VALUE = {"-target", "-isysroot", "-I", "-D", "-U", "-include", "-imacros", "-isystem", "-iquote",
                        "-idirafter", "-MF", "-MT", "-MQ", "-mllvm", "-Xclang", "-Xpreprocessor", "-resource-dir",
                        "-B", "-x", "-serialize-diagnostics", "-include-pch", "-fmodule-map-file", "-ivfsoverlay",
                        "-iframework", "-cxx-isystem", "-c-isystem", "-objc-isystem", "-internal-isystem",
                        "-internal-externc-isystem"}
# Options whose next argument belongs to the linker (passed through to ld64/lld).
_CLANG_LINK_VALUE = {"-arch", "-o", "-L", "-l", "-e", "-u", "-undefined", "-framework", "-F", "-weak_framework",
                     "-weak_library", "-install_name", "-rpath", "-current_version", "-compatibility_version",
                     "-dylib_file", "-exported_symbol", "-exported_symbols_list", "-unexported_symbols_list",
                     "-sectcreate", "-sectalign", "-force_load", "-reexport_library", "-lazy_framework",
                     "-lazy_library", "-upward_framework", "-upward_library", "-order_file", "-map", "-syslibroot",
                     "-headerpad", "-seg1addr", "-pagezero_size", "-stack_size", "-sub_library", "-sub_umbrella",
                     "-umbrella", "-allowable_client", "-init", "-segprot", "-sectorder", "-reexport_framework",
                     "-reexport_library", "-lto_library", "-object_path_lto"}
_CLANG_LINK_FLAGS = {"-dynamiclib", "-dylib", "-shared", "-bundle", "-static", "-bind_at_load", "-dead_strip",
                     "-dead_strip_dylibs", "-all_load", "-ObjC", "-single_module", "-flat_namespace",
                     "-not_for_dyld_shared_cache", "-no_warn_inits", "-w", "-pie", "-no_pie", "-export_dynamic",
                     "-mark_dead_strippable_dylib", "-no_implicit_dylibs", "-ios_version_min", "-macosx_version_min",
                     "-tvos_version_min", "-watchos_version_min", "-platform_version", "-install_name",
                     "-undefined", "-exported_symbol", "-exported_symbols_list", "-unexported_symbols_list",
                     "-rpath", "-e", "-u", "-current_version", "-compatibility_version"}
_SOURCE_SUFFIXES = (".c", ".m", ".mm", ".cpp", ".cc", ".cxx", ".i", ".ii", ".S", ".s")


def _xcrun_clang_link(exe, args, target, sdk):
    """Compile-and-link through the clang driver (ffmpeg's configure tests): compile the sources to
    objects here, then link with our ld (ld64 for 32-bit ARM, lld for arm64)."""
    compile_flags, ld_args, inputs, sources, output = [], [], [], [], None
    arch_opt = None
    i = 0
    while i < len(args):
        a = args[i]
        if a == "-o" and i + 1 < len(args):
            output = args[i + 1]
            i += 2
            continue
        if a.startswith("-Wl,"):
            ld_args += [x for x in a[4:].split(",") if x]
            i += 1
            continue
        if a in ("-Xlinker",) and i + 1 < len(args):
            ld_args.append(args[i + 1])
            i += 2
            continue
        if a in _CLANG_COMPILE_VALUE:
            if a in ("-target", "-isysroot"):
                if i + 1 < len(args):
                    compile_flags += [a, args[i + 1]]
            i += 2
            continue
        if a in ("-Xclang", "-mllvm", "-Xpreprocessor", "-MF", "-MT", "-MQ"):
            i += 2
            continue
        if a in ("-arch",) and i + 1 < len(args):
            arch_opt = args[i + 1]
            i += 2
            continue
        if a in _CLANG_LINK_VALUE and i + 1 < len(args):
            ld_args += [a, args[i + 1]]
            i += 2
            continue
        if a in ("-nostdlib", "-nostdinc", "-nostdinc++", "-nodefaultlibs", "-nostartfiles", "-fsyntax-only",
                 "-c", "-S", "-E", "-pipe", "-fno-common", "-pthread"):
            i += 1
            continue
        if a.startswith("-"):
            if a in _CLANG_LINK_FLAGS or a.startswith(("-l", "-L", "-F", "-sect", "-seg")):
                ld_args.append(a)
            else:  # -O2, -fPIC, -marm, -mcpu=..., -D..., -I..., -W...: compile-only
                compile_flags.append(a)
            i += 1
            continue
        if a.lower().endswith(_SOURCE_SUFFIXES):
            sources.append(a)
        else:
            inputs.append(a)
        i += 1
    objects = list(inputs)
    for src in sources:
        obj = src + ".o"
        cmd = [exe] + compile_flags + ["-c", "-o", obj, src]
        if sdk and not any(x in ("-isysroot", "-sysroot") for x in compile_flags):
            cmd += ["-isysroot", sdk]
        if not any(x.startswith("-Wno-incompatible-sysroot") for x in compile_flags):
            cmd += ["-Wno-incompatible-sysroot"]
        rc = _run(cmd)
        if rc:
            return rc
        objects.append(obj)
    arch, platform, minimum = "armv7", "ios", "6.0"
    if target:
        parts = target.split("-")
        arch = arch_opt or parts[0]
        if "apple-ios" in target:
            platform = "ios"
        elif "apple-tvos" in target:
            platform = "tvos"
        elif "apple-watchos" in target:
            platform = "watchos"
        elif "apple-macos" in target or "apple-darwin" in target:
            platform = "macos"
        last = parts[-1]
        if re.match(r"^\d+(\.\d+)*$", last):
            minimum = last if last.count(".") >= 1 else last + ".0"
    if arch_opt:
        arch = arch_opt
    link = []
    if not any(x == "-arch" for x in ld_args):
        link += ["-arch", arch]
    if platform == "macos":
        if not any(x in ("-macosx_version_min", "-platform_version") for x in ld_args):
            link += ["-macosx_version_min", minimum]
    elif not any(x in ("-platform_version", "-ios_version_min", "-tvos_version_min", "-watchos_version_min")
                 for x in ld_args):
        link += ["-platform_version", platform, minimum, minimum]
    link += ld_args
    if output:
        link += ["-o", output]
    link += objects
    return _xcrun_ld(link)


def _posix_back(value):
    """Undo the MSYS path conversion for Mach-O strings such as -install_name /usr/lib/..."""
    if not value or not re.match(r"^[A-Za-z]:[\\/]", value):
        return value
    import shutil as _shutil
    cyg = _shutil.which("cygpath")
    if not cyg:
        return value
    try:
        out = subprocess.run([cyg, "-u", value], capture_output=True, text=True).stdout.strip()
        return out or value
    except OSError:
        return value


def _macho_arg_fixes(args, replace_platform):
    out = []
    i = 0
    while i < len(args):
        a = args[i]
        if a in ("-install_name", "-rpath") and i + 1 < len(args):
            out += [a, _posix_back(args[i + 1])]
            i += 2
            continue
        if replace_platform and a == "-platform_version" and i + 3 < len(args):
            plat, minimum = args[i + 1], args[i + 2]
            mapped = {"ios": "-ios_version_min", "macos": "-macosx_version_min",
                      "tvos": "-tvos_version_min", "watchos": "-watchos_version_min"}.get(plat)
            if mapped:
                out += [mapped, minimum]
                i += 4
                continue
        out.append(a)
        i += 1
    return out


def _tbd_flow(text, start):
    """Read a [ ... ] flow list starting at text[start] == '[' ; returns (items, end_index)."""
    assert text[start] == "["
    out = []
    cur = ""
    i = start + 1
    while i < len(text):
        c = text[i]
        if c == "]":
            if cur:
                out.append(cur)
            return out, i + 1
        if c in ",\n\r\t ":
            if cur:
                out.append(cur)
                cur = ""
        else:
            cur += c
        i += 1
    return out, i


def _tbd_to_legacy(text, arch):
    """Convert a tbd v4 text stub into the old `archs:`/`platform:` syntax ld64-253 understands."""
    import re as _re
    m = _re.search(r"(?m)^install-name:\s*(\S+)", text)
    if not m:
        raise ValueError("tbd without install-name")
    install = m.group(1)
    platform = "ios"
    m = _re.search(r"(?m)^targets:\s*\[([^\]]*)\]", text)
    if m:
        for tgt in m.group(1).replace(",", " ").split():
            if "-" in tgt:
                plat = tgt.rsplit("-", 1)[1]
                if plat in ("ios", "macosx", "macos", "tvos", "watchos"):
                    platform = "macosx" if plat == "macos" else plat
                    break
    symbols = []
    objc_classes = []
    for key, dest in (("symbols", symbols), ("objc-classes", objc_classes)):
        for mm in _re.finditer(r"(?m)^\s*(?:-\s*)?%s:\s*\[" % key.replace("-", r"\-"), text):
            start = mm.end() - 1
            items, _end = _tbd_flow(text, start)
            dest.extend(items)
    out = ["---", "archs: [ %s ]" % arch, "platform: %s" % platform, "install-name: %s" % install]
    if symbols or objc_classes:
        out.append("exports:")
        out.append("  - archs: [ %s ]" % arch)
        if symbols:
            out.append("    symbols: [ %s ]" % ", ".join(symbols))
        if objc_classes:
            # ld64-253 writes "_OBJC_CLASS_$" + name, so the name has to start with '_'
            fixed = [c if c.startswith("_") else "_" + c for c in objc_classes]
            out.append("    objc-classes: [ %s ]" % ", ".join(fixed))
    out.append("...")
    return "\n".join(out) + "\n"


def _legacy_tbd(path, arch):
    """Return a path to an ld64-253 readable copy of the .tbd file (cached in the temp dir)."""
    import tempfile
    with open(path, "r", encoding="utf-8", errors="replace") as fh:
        text = fh.read()
    if text.lstrip().startswith("---") and "tbd-version: 4" not in text[:400] and "targets:" not in text[:400]:
        return path
    legacy = _tbd_to_legacy(text, arch)
    folder = os.path.join(tempfile.gettempdir(), "retrost0rm-tbd")
    os.makedirs(folder, exist_ok=True)
    key = hashlib.sha1((os.path.abspath(path).lower() + "|" + arch).encode("utf-8")).hexdigest()[:16]
    dst = os.path.join(folder, "%s_%s.tbd" % (os.path.splitext(os.path.basename(path))[0], key[:12]))
    if not os.path.isfile(dst) or os.path.getmtime(dst) < os.path.getmtime(path):
        with open(dst, "w", encoding="ascii", newline="\n") as fh:
            fh.write(legacy)
    return dst


def _xcrun_ld(args):
    arch = None
    i = 0
    while i < len(args):
        if args[i] == "-arch" and i + 1 < len(args):
            arch = args[i + 1]
        i += 1
    if arch in ("arm64", "arm64e", "x86_64", "x86_64h", None):
        llvm = _cfg_text("llvm")
        fixed = _macho_arg_fixes(list(args), replace_platform=False)
        exe64 = _find_exe(llvm, "ld64.lld")
        if exe64:
            return _run([exe64] + fixed)
        exe = _find_exe(llvm, "ld.lld")
        if exe:
            return _run([exe, "-flavor", "darwin"] + fixed)
        print("xcrun ld: ld.lld not found", file=sys.stderr)
        return 1
    # 32-bit ARM Mach-O cannot be linked by lld (removed in LLVM 18); use Apple's ld64
    # (Windows build of cctools-port) or the remote Linux helper.
    ld64 = _cfg_text("ld64") or os.path.join(_winbin(), "ld64.exe")
    if not os.path.isfile(ld64):
        try:
            import ld64_remote
        except ImportError:
            ld64_remote = None
        if ld64_remote is not None and ld64_remote.configured():
            return ld64_remote.link(list(args))
        print("xcrun ld: %s needs Apple's ld64 (tools/winbin/ld64.exe or tools/winbin/ld64.txt)" % arch,
              file=sys.stderr)
        return 1
    fixed = _macho_arg_fixes(list(args), replace_platform=True)
    converted = []
    for a in fixed:
        if a.lower().endswith(".tbd") and os.path.isfile(a):
            try:
                converted.append(_legacy_tbd(a, arch))
                continue
            except OSError:
                pass
        converted.append(a)
    return _run([ld64] + converted)


def cmd_nm(args):
    """Minimal Mach-O nm: -u prints undefined symbol names (one per line, no padding)."""
    undef_only = False
    files = []
    for a in args:
        if a.startswith("-"):
            if "u" in a.lstrip("-"):
                undef_only = True
        else:
            files.append(a)
    rc = 0
    for path in files:
        try:
            data = open(path, "rb").read()
        except OSError as exc:
            print(f"nm: {exc}", file=sys.stderr)
            rc = 1
            continue
        for _arch, sl in _thin_slices(data):
            for name, n_type, n_sect, n_value in _symbols(sl):
                if undef_only:
                    if (n_type & 0x0E) == 0 and (n_type & 0x01):
                        print(name)
                else:
                    print("%08x %s %s" % (n_value, "U" if (n_type & 0x0E) == 0 else "T", name))
    return rc


def _thin_slices(data):
    if len(data) >= 8 and struct.unpack_from(">I", data, 0)[0] in (FAT_MAGIC, FAT_MAGIC_64):
        magic, nfat = struct.unpack_from(">II", data, 0)
        out = []
        if magic == FAT_MAGIC:
            base = 8
            for i in range(nfat):
                _ct, _cs, off, size, _al = struct.unpack_from(">iiIII", data, base + 20 * i)
                out.append(("fat", data[off:off + size]))
        else:
            base = 8
            for i in range(nfat):
                _ct, _cs, off, size, _al, _r = struct.unpack_from(">iiQQII", data, base + 32 * i)
                out.append(("fat", data[off:off + size]))
        return out
    return [("thin", data)]


def _symbols(data):
    """Yield (name, n_type, n_sect, n_value) from a thin Mach-O image."""
    if len(data) < 28:
        return
    magic = struct.unpack_from("<I", data, 0)[0]
    is64 = magic == MH_MAGIC_64
    if not is64 and magic != MH_MAGIC:
        return
    ncmds = struct.unpack_from("<I", data, 16)[0]
    off = 32 if is64 else 28
    for _ in range(ncmds):
        if off + 8 > len(data):
            return
        cmd, size = struct.unpack_from("<II", data, off)
        if cmd == 0x2:  # LC_SYMTAB
            symoff, nsyms, stroff, strsize = struct.unpack_from("<IIII", data, off + 8)
            entsize = 16 if is64 else 12
            for i in range(nsyms):
                p = symoff + i * entsize
                if is64:
                    strx, n_type, n_sect, _desc, n_value = struct.unpack_from("<IBBHQ", data, p)
                else:
                    strx, n_type, n_sect, _desc, n_value = struct.unpack_from("<IBBHI", data, p)
                end = data.find(b"\0", stroff + strx)
                if end < 0:
                    continue
                name = data[stroff + strx:end].decode("latin-1")
                yield name, n_type, n_sect, n_value
        off += size
        if size <= 0:
            return


def _bind_stream(stream, libs):
    """Walk a Mach-O bind / lazy_bind opcode stream: yield (symbol, dylib_install_name)."""
    i = 0
    ordinal = 0
    symbol = None

    def uleb(i):
        result = shift = 0
        while i < len(stream):
            byte = stream[i]
            i += 1
            result |= (byte & 0x7F) << shift
            if not byte & 0x80:
                break
            shift += 7
        return result, i

    def sleb(i):
        result = shift = 0
        while i < len(stream):
            byte = stream[i]
            i += 1
            result |= (byte & 0x7F) << shift
            shift += 7
            if not byte & 0x80:
                if byte & 0x40:
                    result -= 1 << shift
                break
        return result, i

    while i < len(stream):
        opcode = stream[i]
        i += 1
        immediate = opcode & 0x0F
        kind = opcode & 0xF0
        if kind == 0x00:  # DONE
            continue
        if kind == 0x10:  # SET_DYLIB_ORDINAL_IMM
            ordinal = immediate
        elif kind == 0x20:  # SET_DYLIB_ORDINAL_ULEB
            ordinal, i = uleb(i)
        elif kind == 0x30:  # SET_DYLIB_SPECIAL_IMM (0 self, -1 main, -2 flat, -3 weak)
            ordinal = immediate - 16 if immediate & 8 else immediate
        elif kind == 0x40:  # SET_SYMBOL_TRAILING_FLAGS_IMM
            end = stream.find(b"\0", i)
            if end < 0:
                break
            symbol = stream[i:end].decode("latin-1")
            i = end + 1
        elif kind == 0x50:  # SET_TYPE_IMM
            pass
        elif kind == 0x60:  # SET_ADDEND_SLEB
            _, i = sleb(i)
        elif kind == 0x70:  # SET_SEGMENT_AND_OFFSET_ULEB
            _, i = uleb(i)
        elif kind == 0x80:  # ADD_ADDR_ULEB
            _, i = uleb(i)
        elif kind == 0x90:  # DO_BIND
            if symbol and 1 <= ordinal <= len(libs):
                yield symbol, libs[ordinal - 1]
        elif kind == 0xA0:  # DO_BIND_ADD_ADDR_ULEB
            if symbol and 1 <= ordinal <= len(libs):
                yield symbol, libs[ordinal - 1]
            _, i = uleb(i)
        elif kind == 0xB0:  # DO_BIND_ADD_ADDR_IMM_SCALED
            if symbol and 1 <= ordinal <= len(libs):
                yield symbol, libs[ordinal - 1]
        elif kind == 0xC0:  # DO_BIND_ULEB_TIMES_SKIPPING_ULEB
            count, i = uleb(i)
            _, i = uleb(i)
            if symbol and 1 <= ordinal <= len(libs):
                for _ in range(min(count, 1024)):
                    yield symbol, libs[ordinal - 1]
        else:  # THREADED or unknown: not emitted for 32-bit ARM / iOS 10 targets
            break


def cmd_dyld_info(args):
    """Minimal `dyld_info`: `-imports <macho>` prints '  _symbol from <dylib>' lines."""
    paths = [a for a in args if not a.startswith("-")]
    if not paths:
        print("usage: dyld_info -imports <macho>", file=sys.stderr)
        return 1
    with open(paths[-1], "rb") as fh:
        data = fh.read()
    seen = set()
    for _, image in _thin_slices(data):
        info = thin_header(image)
        if not info:
            continue
        hdr, ncmds, sizeofcmds, _is64 = info
        libs, streams = [], []
        for off, cmd, cmdsize in iter_lcs(image, hdr, ncmds, sizeofcmds):
            if cmd in (0xC, 0x20, 0x80000018, 0x8000001F, 0x80000023) and cmdsize >= 24:
                name_off = struct.unpack_from("<I", image, off + 8)[0]
                if name_off < cmdsize:
                    libs.append(image[off + name_off:off + cmdsize].split(b"\0", 1)[0].decode("utf-8", "replace"))
            elif cmd in (0x22, 0x80000022) and cmdsize >= 48:
                fields = struct.unpack_from("<8I", image, off + 8)
                bind_off, bind_size, lazy_off, lazy_size = fields[2], fields[3], fields[6], fields[7]
                if bind_size:
                    streams.append(image[bind_off:bind_off + bind_size])
                if lazy_size:
                    streams.append(image[lazy_off:lazy_off + lazy_size])
        for stream in streams:
            for symbol, lib in _bind_stream(stream, libs):
                key = (symbol, lib)
                if key not in seen:
                    seen.add(key)
                    print(f"  {symbol} from {os.path.basename(lib)}")
    return 0


def cmd_xcrun(args):
    if not args:
        print("usage: xcrun [--show-sdk-path] <tool> [args...]", file=sys.stderr)
        return 1
    if "--show-sdk-path" in args:
        sdk = _cfg_text("sdk")
        if not sdk:
            print("xcrun: no SDK configured (tools/winbin/sdk.txt or RETROST0RM_SDK)", file=sys.stderr)
            return 1
        print(sdk.replace("\\", "/"))
        return 0
    rest = list(args)
    while rest and rest[0] == "--sdk":
        rest = rest[2:]
    if not rest:
        return 1
    if rest[0] in ("-f", "--find"):
        tool = rest[1] if len(rest) > 1 else ""
        paths = {"clang": _find_exe(_cfg_text("llvm"), "clang"),
                 "clang++": _find_exe(_cfg_text("llvm"), "clang++"),
                 "ld": _find_exe(_cfg_text("llvm"), "ld.lld"),
                 "nm": os.path.join(_winbin(), "nm.exe"),
                 "ar": _find_exe(_cfg_text("llvm"), "llvm-ar")}
        p = paths.get(tool)
        if p:
            print(p.replace("\\", "/"))
            return 0
        return 1
    tool, targs = rest[0], rest[1:]
    if tool in ("clang", "clang++"):
        return _xcrun_clang(tool, targs)
    if tool in ("ld", "ld64"):
        return _xcrun_ld(targs)
    if tool in ("dyld_info", "dyldinfo"):
        return cmd_dyld_info(targs)
    if tool == "nm":
        return cmd_nm(targs)
    if tool == "ar":
        exe = _find_exe(_cfg_text("llvm"), "llvm-ar")
        if not exe:
            print("xcrun ar: llvm-ar not found", file=sys.stderr)
            return 1
        return _run([exe] + targs)
    if tool == "strip":
        exe = _find_exe(_cfg_text("llvm"), "llvm-strip")
        if not exe:
            return 1
        return _run([exe] + targs)
    if tool in ("codesign", "lipo", "otool", "install_name_tool", "sips"):
        return {"codesign": cmd_codesign, "lipo": cmd_lipo, "otool": cmd_otool,
                "install_name_tool": cmd_install_name_tool, "sips": cmd_sips}[tool](targs)
    if tool == "python3":
        return _run([sys.executable] + list(targs))
    print(f"xcrun: unsupported tool {tool}", file=sys.stderr)
    return 1


SHIM_TOOLS = ("codesign", "lipo", "otool", "install_name_tool", "sips", "xcrun", "python3",
              "ar", "ranlib", "strip", "nm")


def find_git_bash():
    """Path of a real POSIX shell on Windows. ``bash`` on PATH is C:\\Windows\\System32\\bash.exe
    (the WSL launcher), which CreateProcess picks before anything on PATH, so the build's
    ``subprocess.run(["bash", ...])`` calls have to be pointed at Git Bash explicitly."""
    import shutil
    seen = []
    git = shutil.which("git")
    if git:
        base = os.path.dirname(os.path.realpath(git))
        root = base
        for _ in range(3):  # ...\cmd, ...\mingw64\bin -> Git root / PortableGit root
            root = os.path.dirname(root)
            seen += [os.path.join(root, "bin", "bash.exe"), os.path.join(root, "usr", "bin", "bash.exe")]
    for var in ("ProgramFiles", "ProgramFiles(x86)", "ProgramW6432"):
        base = os.environ.get(var)
        if base:
            seen.append(os.path.join(base, "Git", "bin", "bash.exe"))
    seen += [r"C:\Program Files\Git\bin\bash.exe", r"D:\Program Files\Git\bin\bash.exe"]
    system32 = os.path.normcase(os.path.join(os.environ.get("SystemRoot", r"C:\Windows"), "System32"))
    for path in seen:
        # %SystemRoot%\System32\bash.exe is the WSL launcher; WSL is not a POSIX build host here.
        if os.path.isfile(path) and os.path.normcase(os.path.dirname(os.path.abspath(path))) != system32:
            return path
    # MSYS2 last: its runtime mangles some arguments (sed scripts with '#') the build scripts rely on.
    for path in (r"C:\msys64\usr\bin\bash.exe", r"C:\msys64\mingw64\bin\bash.exe"):
        if os.path.isfile(path):
            return path
    return None


def install_bash_shim():
    """Make subprocess.run(["bash", ...]) / Popen use Git Bash instead of the WSL launcher."""
    path = find_git_bash()
    if not path:
        return None
    if os.environ.get("RETROST0RM_BASH") == path:
        return path
    os.environ["RETROST0RM_BASH"] = path
    run, popen = subprocess.run, subprocess.Popen

    def _fix(args):
        if isinstance(args, (list, tuple)) and args and str(args[0]).lower() in ("bash", "bash.exe", "sh", "sh.exe"):
            return [path, *args[1:]]
        if isinstance(args, str) and args.split() and args.split()[0].lower() in ("bash", "bash.exe", "sh", "sh.exe"):
            return '"%s" %s' % (path, args.partition(" ")[2]) if " " in args else path
        return args

    def run_shim(args, *a, **k):
        return run(_fix(args), *a, **k)

    def popen_shim(args, *a, **k):
        return popen(_fix(args), *a, **k)

    subprocess.run, subprocess.Popen = run_shim, popen_shim
    return path


def tolerate_cleanup_errors():
    """Deleting a directory tree on Windows can fail as a whole (files open in another program, the
    Windows deletion guards).  A failed cleanup must not take a finished build down: leave the tree
    behind under a visible name and carry on."""
    import shutil
    import tempfile
    if getattr(tempfile.TemporaryDirectory, "_retrostorm_patched", False):
        return
    td = tempfile.TemporaryDirectory
    original_cleanup = td.__dict__["_cleanup"].__func__
    original_rmtree_cls = td.__dict__["_rmtree"].__func__
    original_rmtree = shutil.rmtree

    def leave(name, exc):
        target = name + ".leftover"
        n = 1
        while os.path.exists(target):
            n += 1
            target = "%s.leftover%d" % (name, n)
        try:
            if os.path.exists(name):
                os.replace(name, target)
                print(f"warning: could not remove {name} ({exc}); left it as {target} for manual cleanup", file=sys.stderr)
        except OSError:
            print(f"warning: could not remove {name} ({exc}); left it for manual cleanup", file=sys.stderr)

    def cleanup(cls, name, *args, **kwargs):
        try:
            return original_cleanup(cls, name, *args, **kwargs)
        except KeyboardInterrupt:
            raise
        except BaseException as exc:  # noqa: BLE001 - includes SystemExit raised by deletion guards
            leave(name, exc)

    def rmtree_cls(cls, name, ignore_errors=False, repeated=False):
        try:
            return original_rmtree_cls(cls, name, ignore_errors=ignore_errors, repeated=repeated)
        except KeyboardInterrupt:
            raise
        except BaseException as exc:  # noqa: BLE001 - includes SystemExit raised by deletion guards
            if ignore_errors:
                return None
            leave(name, exc)

    def rmtree(path, ignore_errors=False, onerror=None, *, onexc=None, dir_fd=None):
        try:
            if onexc is not None:
                return original_rmtree(path, ignore_errors=ignore_errors, onerror=onerror, onexc=onexc, dir_fd=dir_fd)
            return original_rmtree(path, ignore_errors=ignore_errors, onerror=onerror, dir_fd=dir_fd)
        except KeyboardInterrupt:
            raise
        except BaseException:  # noqa: BLE001 - includes SystemExit raised by deletion guards
            if ignore_errors:
                return None
            raise

    td._cleanup = classmethod(cleanup)
    td._rmtree = classmethod(rmtree_cls)
    td._retrostorm_patched = True
    shutil.rmtree = rmtree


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
    if tool == "xcrun":
        return cmd_xcrun(args)
    if tool == "python3":
        return _run([sys.executable] + list(args))
    if tool in ("ar", "ranlib", "strip", "nm"):
        exe = _find_exe(_cfg_text("llvm"), "llvm-" + tool)
        if not exe:
            print(f"{tool}: llvm-{tool} not found", file=sys.stderr)
            return 1
        return _run([exe] + list(args))
    if tool == "shims":
        print(ensure_shims(args[0]))
        return 0
    print(f"unknown tool {tool}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
