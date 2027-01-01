#!/usr/bin/env python3
"""Windows stand-in for the macOS tools that retrost0rm's build needs.

Right now this module replaces `hdiutil attach` for the HFS+/HFSX disk images of a build:

    with winplat.mounted(dmg, owners=True) as mount:
        ...

The image is a UDIF (koly trailer) or a raw HFS+ volume.  The volume is unpacked into a temporary
directory (files, directories and symbolic links) and a metadata sidecar is written next to it,
because Windows has no uid/gid in its file system.  `lookup()` answers lstat-style questions from
that sidecar; `build_flash_image.py` uses it when it runs on Windows.

HFS+ compression (decmpfs) is decoded: type 3 (zlib inline in the attribute) and type 4 (zlib in
the resource fork).  HFS+ hard links of the 10.5+ kind (iNode files) are followed.

Written from scratch for this project (GPL-2.0, like the rest of the fork).
"""

from __future__ import annotations

import bisect
import bz2
import json
import os
import plistlib
import shutil
import stat
import struct
import sys
import tempfile
import time
import zlib
from collections import OrderedDict
from contextlib import contextmanager
from pathlib import Path

SECTOR = 512

# UDIF chunk types
CHUNK_ZERO = 0x00000000
CHUNK_RAW = 0x00000001
CHUNK_IGNORE = 0x00000002
CHUNK_ADC = 0x80000004
CHUNK_ZLIB = 0x80000005
CHUNK_BZIP2 = 0x80000006
CHUNK_LZFSE = 0x80000007
CHUNK_COMMENT = 0x7FFFFFFE
CHUNK_TERMINATOR = 0xFFFFFFFF

PRIVATE_DIRS = ("\x00\x00\x00\x00HFS+ Private Data", ".HFS+ Private Directory Data\r")


# --------------------------------------------------------------------------------------------------
# UDIF (koly trailer)

class _Chunk:
    __slots__ = ("start", "length", "comp_off", "comp_len", "kind")

    def __init__(self, start, length, comp_off, comp_len, kind):
        self.start = start          # byte offset inside the partition
        self.length = length        # decompressed byte length
        self.comp_off = comp_off    # absolute offset of the payload in the image file
        self.comp_len = comp_len    # payload length (0 for zero chunks)
        self.kind = kind


class Partition:
    """Chunked random-access reader for one blkx entry of an UDIF image."""

    def __init__(self, f, data_fork_off, blkx, cache_bytes=96 << 20):
        self.f = f
        self.cache_bytes = cache_bytes
        self.cache = OrderedDict()
        self.cache_used = 0
        table = blkx["Data"]
        if table[:4] != b"mish":
            raise ValueError("bad blkx table")
        self.sector_start = struct.unpack_from(">Q", table, 8)[0]
        self.sector_count = struct.unpack_from(">Q", table, 16)[0]
        self.size = self.sector_count * SECTOR
        count = struct.unpack_from(">I", table, 200)[0]
        if len(table) < 204 + 40 * count:
            raise ValueError("truncated blkx table")
        chunks = []
        pos = 0
        for i in range(count):
            typ, _res, sec, nsec, coff, clen = struct.unpack_from(">IIQQQQ", table, 204 + 40 * i)
            if typ == CHUNK_TERMINATOR:
                break
            if typ == CHUNK_COMMENT:
                continue
            nbytes = nsec * SECTOR
            if sec * SECTOR != pos:
                raise ValueError(f"blkx hole at chunk {i}: {sec * SECTOR:#x} != {pos:#x}")
            chunks.append(_Chunk(pos, nbytes, data_fork_off + coff, clen, typ))
            pos += nbytes
        if pos != self.size:
            raise ValueError(f"blkx does not cover the partition: {pos:#x} != {self.size:#x}")
        self.chunks = chunks
        self.starts = [c.start for c in chunks]

    def _decompress(self, idx):
        data = self.cache.get(idx)
        if data is not None:
            self.cache.move_to_end(idx)
            return data
        c = self.chunks[idx]
        if c.kind in (CHUNK_ZERO, CHUNK_IGNORE):
            return None  # handled by caller
        self.f.seek(c.comp_off)
        raw = self.f.read(c.comp_len)
        if len(raw) != c.comp_len:
            raise ValueError(f"short read for chunk {idx}")
        if c.kind == CHUNK_RAW:
            if len(raw) != c.length:
                raise ValueError(f"raw chunk {idx} has {len(raw)} bytes, expected {c.length}")
            out = raw
        elif c.kind == CHUNK_ZLIB:
            dec = zlib.decompressobj()
            out = dec.decompress(raw, c.length + 1)
            if len(out) != c.length or not dec.eof:
                raise ValueError(f"bad zlib chunk {idx}")
        elif c.kind == CHUNK_BZIP2:
            out = bz2.decompress(raw)
            if len(out) != c.length:
                raise ValueError(f"bad bzip2 chunk {idx}")
        else:
            raise ValueError(f"unsupported UDIF chunk type {c.kind:#x} at {c.start:#x}")
        while self.cache_used + len(out) > self.cache_bytes and self.cache:
            _, old = self.cache.popitem(last=False)
            self.cache_used -= len(old)
        if len(out) <= self.cache_bytes:
            self.cache[idx] = out
            self.cache_used += len(out)
        return out

    def read(self, off, size):
        if off < 0 or size < 0 or off + size > self.size:
            raise ValueError(f"read outside image: {off:#x}+{size:#x} (size {self.size:#x})")
        out = bytearray()
        while size > 0:
            idx = bisect.bisect_right(self.starts, off) - 1
            if idx < 0:
                raise ValueError("offset before first chunk")
            c = self.chunks[idx]
            if off >= c.start + c.length:
                raise ValueError(f"gap after chunk {idx}")
            delta = off - c.start
            take = min(size, c.length - delta)
            if c.kind in (CHUNK_ZERO, CHUNK_IGNORE) or c.comp_len == 0:
                out += b"\0" * take
            else:
                data = self._decompress(idx)
                out += data[delta:delta + take]
            off += take
            size -= take
        return bytes(out)


class Image:
    """A UDIF disk image; picks the HFS+/HFSX partition (or a raw HFS+ volume)."""

    def __init__(self, path):
        self.path = Path(path)
        self.f = open(self.path, "rb")
        self.partition = None
        self.name = "raw"
        size = self.path.stat().st_size
        try:
            self._open_udif(size)
        except Exception:
            self.f.close()
            raise

    def _open_udif(self, size):
        if size < 512:
            raise ValueError("image too small")
        self.f.seek(size - 512)
        koly = self.f.read(512)
        if koly[:4] != b"koly":
            raise ValueError("not a UDIF image (no koly trailer)")
        version = struct.unpack_from(">I", koly, 4)[0]
        if version != 4:
            raise ValueError(f"unsupported UDIF version {version}")
        data_fork_off, _data_fork_len = struct.unpack_from(">QQ", koly, 24)
        xml_off, xml_len = struct.unpack_from(">QQ", koly, 216)
        if xml_off + xml_len > size:
            raise ValueError("XML plist outside the image")
        self.f.seek(xml_off)
        plist = plistlib.loads(self.f.read(xml_len))
        blkx = plist.get("resource-fork", {}).get("blkx", [])
        if not blkx:
            raise ValueError("image has no blkx tables")
        ordered = sorted(blkx, key=lambda e: 0 if "hfs" in str(e.get("Name", "")).lower() else 1)
        errors = []
        for entry in ordered:
            try:
                part = Partition(self.f, data_fork_off, entry)
            except Exception as exc:  # malformed table, try the next one
                errors.append(f"{entry.get('Name')}: {exc}")
                continue
            if self._looks_like_hfs(part):
                self.partition = part
                self.name = entry.get("Name", "")
                return
            errors.append(f"{entry.get('Name')}: no HFS+ volume header")
        raise ValueError("no HFS+/HFSX partition found: " + "; ".join(errors))

    @staticmethod
    def _looks_like_hfs(part):
        if part.size < 2048:
            return False
        try:
            head = part.read(1024, 2)
        except Exception:
            return False
        return head in (b"H+", b"HX")

    def read(self, off, size):
        return self.partition.read(off, size)

    @property
    def size(self):
        return self.partition.size

    def close(self):
        self.f.close()

    def __enter__(self):
        return self

    def __exit__(self, *exc):
        self.close()


# --------------------------------------------------------------------------------------------------
# HFS+ / HFSX reader

class Fork:
    __slots__ = ("logical_size", "clump_size", "total_blocks", "extents")

    def __init__(self, raw):
        self.logical_size, self.clump_size, self.total_blocks = struct.unpack_from(">QII", raw, 0)
        self.extents = []
        for i in range(8):
            start, count = struct.unpack_from(">II", raw, 16 + 8 * i)
            if count:
                self.extents.append((start, count))


class Entry:
    __slots__ = ("cnid", "parent", "name", "kind", "mode", "uid", "gid", "nlink", "size", "fork",
                 "rfork", "flags", "special")

    def __init__(self, cnid, parent, name, kind, mode, uid, gid, nlink, size, fork, rfork, flags, special):
        self.cnid, self.parent, self.name, self.kind = cnid, parent, name, kind
        self.mode, self.uid, self.gid = mode, uid, gid
        self.nlink, self.size, self.fork, self.rfork = nlink, size, fork, rfork
        self.flags, self.special = flags, special


def _u16(buf, off):
    return struct.unpack_from(">H", buf, off)[0]


def _u32(buf, off):
    return struct.unpack_from(">I", buf, off)[0]


class BTree:
    """Minimal read-only HFS+ B-tree (catalog, extents overflow, attributes)."""

    def __init__(self, reader, size):
        head = reader.read(0, 0x1000 if size >= 0x1000 else size)
        if len(head) < 64:
            raise ValueError("B-tree too small")
        self.node_size = _u16(head, 32)
        if self.node_size < 512 or self.node_size > 32768 or (self.node_size & (self.node_size - 1)):
            raise ValueError(f"bad B-tree node size {self.node_size}")
        self.first_leaf = _u32(head, 24)
        self.total_nodes = _u32(head, 36)
        self.root = _u32(head, 16)
        self.leaf_records = _u32(head, 20)
        self.reader = reader

    def _node(self, index):
        data = self.reader.read(index * self.node_size, self.node_size)
        if len(data) != self.node_size:
            raise ValueError("short B-tree node")
        return data

    @staticmethod
    def _records(node, node_size):
        f_link, _b_link, kind = struct.unpack_from(">IIb", node, 0)
        count = _u16(node, 10)
        if count == 0:
            return f_link, kind, []
        table = node_size - 2 * (count + 1)
        if table < 14:
            raise ValueError("B-tree node offset table out of range")
        offs = struct.unpack_from(f">{count + 1}H", node, table)
        # The offset table is stored backwards: offs[0] is the free space offset (end of the last
        # record), offs[count] is the offset of the first record.
        if not (14 <= offs[0] <= table):
            raise ValueError("bad B-tree free space offset")
        recs = []
        for i in range(count):
            start = offs[count - i]
            end = offs[count - i - 1]
            if not (14 <= start <= end <= table):
                raise ValueError("bad B-tree record bounds")
            recs.append(node[start:end])
        return f_link, kind, recs

    def leaf_nodes(self):
        node = self.first_leaf
        seen = 0
        while node:
            data = self._node(node)
            f_link, kind, recs = self._records(data, self.node_size)
            if kind != -1:
                raise ValueError(f"expected leaf node at {node}, got kind {kind}")
            yield node, recs
            node = f_link
            seen += 1
            if seen > self.total_nodes + 1:
                raise ValueError("B-tree leaf chain loops")


class ForkReader:
    def __init__(self, image, extents, size, block_size):
        self.image = image
        self.extents = extents
        self.size = size
        self.bs = block_size
        self._starts = []
        pos = 0
        for _sb, bc in extents:
            self._starts.append(pos)
            pos += bc * self.bs
        self._capacity = pos

    def read(self, off, size):
        if off < 0 or size < 0 or off + size > self.size:
            raise ValueError(f"fork read outside range: {off:#x}+{size:#x} > {self.size:#x}")
        out = bytearray()
        while size > 0:
            idx = bisect.bisect_right(self._starts, off) - 1
            if idx < 0:
                raise ValueError("fork offset before first extent")
            sb, bc = self.extents[idx]
            span = bc * self.bs
            delta = off - self._starts[idx]
            if delta >= span:
                raise ValueError("fork read ran into a hole")
            take = min(size, span - delta)
            out += self.image.read((sb * self.bs) + delta, take)
            off += take
            size -= take
        return bytes(out)


class HfsVolume:
    def __init__(self, image):
        self.image = image
        vh = image.read(1024, 512)
        sig = vh[:2]
        if sig not in (b"H+", b"HX"):
            raise ValueError("no HFS+/HFSX volume header")
        self.case_sensitive = sig == b"HX"
        self.block_size = _u32(vh, 40)
        self.total_blocks = _u32(vh, 44)
        self.free_blocks = _u32(vh, 48)
        self.file_count = _u32(vh, 32)
        self.folder_count = _u32(vh, 36)
        if self.block_size < 512 or self.block_size & (self.block_size - 1):
            raise ValueError(f"bad HFS+ block size {self.block_size}")
        if self.total_blocks * self.block_size > image.size + self.block_size:
            raise ValueError("volume larger than the partition")
        self.allocation = Fork(vh[112:192])
        self.extents_fork = Fork(vh[192:272])
        self.catalog_fork = Fork(vh[272:352])
        self.attributes_fork = Fork(vh[352:432])
        self.startup_fork = Fork(vh[432:512])
        self.extents_reader = self._make_reader(self.extents_fork, 3, 0)
        self.extents_tree = BTree(self.extents_reader, self.extents_fork.logical_size) if self.extents_fork.logical_size else None
        self._overflow_cache = {}
        self.catalog_reader = self._make_reader(self.catalog_fork, 4, 0)
        self.catalog_tree = BTree(self.catalog_reader, self.catalog_fork.logical_size)
        self._decmpfs = None
        self._private_inodes = None

    # -- fork reading -------------------------------------------------------------------------
    def _extent_list(self, fork, cnid, fork_type):
        extents = list(fork.extents)
        covered = sum(c for _, c in extents)
        while covered < fork.total_blocks:
            if self.extents_tree is None:
                raise ValueError(f"fork {cnid}/{fork_type} needs extents overflow but the tree is empty")
            more = self._overflow_lookup(fork_type, cnid, covered)
            if not more:
                raise ValueError(f"fork {cnid}/{fork_type} extents incomplete at block {covered}")
            extents.extend(more)
            covered += sum(c for _, c in more)
        return extents

    def _overflow_lookup(self, fork_type, cnid, start_block):
        cache_key = (fork_type, cnid, start_block)
        if cache_key in self._overflow_cache:
            return self._overflow_cache[cache_key]
        target = (fork_type, cnid, start_block)
        found = []
        for _node, recs in self.extents_tree.leaf_nodes():
            for rec in recs:
                key_len = _u16(rec, 0)
                if key_len != 10:
                    continue
                if (rec[2], _u32(rec, 4), _u32(rec, 8)) == target:
                    data = rec[2 + key_len:]
                    for i in range(8):
                        if len(data) < 8 * (i + 1):
                            break
                        s, c = struct.unpack_from(">II", data, 8 * i)
                        if c:
                            found.append((s, c))
                    self._overflow_cache[cache_key] = found
                    return found
        self._overflow_cache[cache_key] = found
        return found

    def _make_reader(self, fork, cnid, fork_type):
        extents = self._extent_list(fork, cnid, fork_type)
        return ForkReader(self.image, extents, fork.logical_size, self.block_size)

    def reader_for(self, fork, cnid, fork_type=0):
        return self._make_reader(fork, cnid, fork_type)

    # -- catalog ------------------------------------------------------------------------------
    def _catalog_records(self):
        for _node, recs in self.catalog_tree.leaf_nodes():
            for rec in recs:
                if len(rec) < 10:
                    continue
                key_len = _u16(rec, 0)
                body = rec[2:2 + key_len]
                if len(body) < 6:
                    continue
                parent = _u32(body, 0)
                nlen = _u16(body, 4)
                if len(body) < 6 + 2 * nlen:
                    continue
                name = body[6:6 + 2 * nlen].decode("utf-16-be", "surrogatepass")
                data = rec[2 + key_len:]
                yield parent, name, data

    def entries(self):
        for parent, name, data in self._catalog_records():
            if len(data) < 12:
                continue
            rtype = _u16(data, 0)
            if rtype not in (1, 2):
                continue  # thread records
            cnid = _u32(data, 8)
            uid = _u32(data, 32)
            gid = _u32(data, 36)
            mode = _u16(data, 42)
            special = _u32(data, 44)
            flags = _u16(data, 2)
            if rtype == 2:  # kHFSPlusFileRecord
                if len(data) < 168:
                    continue
                fork = Fork(data[88:168])
                rfork = Fork(data[168:248]) if len(data) >= 248 else None
                kind = "l" if stat.S_ISLNK(mode) else "f"
                yield Entry(cnid, parent, name, kind, mode, uid, gid, special, fork.logical_size, fork, rfork, flags, special)
            else:  # kHFSPlusFolderRecord
                yield Entry(cnid, parent, name, "d", mode, uid, gid, 1, 0, None, None, flags, special)

    # -- attributes (decmpfs) -----------------------------------------------------------------
    def decmpfs(self):
        """cnid -> (compression_type, uncompressed_size, inline_payload)"""
        if self._decmpfs is not None:
            return self._decmpfs
        out = {}
        if self.attributes_fork.logical_size:
            reader = self._make_reader(self.attributes_fork, 8, 0)
            tree = BTree(reader, self.attributes_fork.logical_size)
            for _node, recs in tree.leaf_nodes():
                for rec in recs:
                    if len(rec) < 14:
                        continue
                    key_len = _u16(rec, 0)
                    key = rec[2:2 + key_len]
                    if len(key) < 12:
                        continue
                    fid = _u32(key, 2)
                    nlen = _u16(key, 10)
                    if len(key) < 12 + 2 * nlen:
                        continue
                    aname = key[12:12 + 2 * nlen].decode("utf-16-be", "replace")
                    if aname != "com.apple.decmpfs":
                        continue
                    data = rec[2 + key_len:]
                    if len(data) < 16:
                        continue
                    rtype = _u32(data, 0)
                    if rtype != 0x10:  # kHFSPlusAttrInlineData
                        continue
                    asize = _u32(data, 12)
                    blob = data[16:16 + asize]
                    if len(blob) >= 16 and blob[:4] == b"fpmc":
                        ctype = struct.unpack_from("<I", blob, 4)[0]
                        usize = struct.unpack_from("<Q", blob, 8)[0]
                        out[fid] = (ctype, usize, blob[16:])
        self._decmpfs = out
        return out

    @staticmethod
    def _inflate(data, usize):
        """Decompress one or more concatenated zlib streams (HFS+ compression chunks them).

        A chunk that did not compress well is stored as 0xFF followed by its raw bytes; that can
        only be recognised reliably at the end of the data (or as the whole payload).
        """
        out = bytearray()
        rest = data
        while rest:
            if rest[:1] == b"\xff":
                out += rest[1:]
                break
            dec = zlib.decompressobj()
            out += dec.decompress(rest)
            if not dec.eof:
                raise ValueError("truncated zlib stream")
            rest = dec.unused_data
            if len(out) >= usize:
                break
        return bytes(out)

    @staticmethod
    def decompress(cnid, ctype, usize, payload, rsrc_reader):
        if ctype == 3:  # zlib inline, or 0xFF + raw bytes when the attribute holds plain data
            raw = HfsVolume._inflate(payload, usize)
        elif ctype == 4:  # zlib / raw chunks in the resource fork
            body = rsrc_reader.read(0, rsrc_reader.size)
            data_off = struct.unpack_from(">I", body, 0)[0]
            res_len = struct.unpack_from(">I", body, data_off)[0]
            blob = body[data_off + 4:data_off + 4 + res_len]
            # header: u32 chunk_count, u32 header_size, then: len0, off1, len1, off2, len2, ...
            # (the first chunk starts at header_size; each chunk is <= 64 KiB of output)
            chunks, hsize = struct.unpack_from("<II", blob, 0)
            out = bytearray()
            table = struct.unpack_from(f"<{chunks * 2 - 1}I", blob, 8) if chunks else ()
            for i in range(chunks):
                length = table[2 * i]
                start = hsize if i == 0 else table[2 * i - 1]
                piece = blob[start:start + length]
                if piece[:1] == b"\xff":
                    out += piece[1:]
                else:
                    out += zlib.decompress(piece)
            raw = bytes(out)
        else:
            raise ValueError(f"unsupported decmpfs compression type {ctype} (cnid {cnid})")
        if len(raw) != usize:
            raise ValueError(f"decmpfs size mismatch for cnid {cnid}: {len(raw)} != {usize}")
        return raw


# --------------------------------------------------------------------------------------------------
# Materialising a volume into a directory + metadata sidecar

META_SUFFIX = ".winplat.json"
_BAD_CHARS = set('<>:"/\\|?*')
_RESERVED = {"CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
             "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"}


def _bad_windows_name(name):
    if not name or name in (".", ".."):
        return "empty/dot"
    if name[-1] in " .":
        return "trailing space/dot"
    if any(ch in _BAD_CHARS or ord(ch) < 32 for ch in name):
        return "forbidden character"
    if name.split(".")[0].upper() in _RESERVED:
        return "reserved device name"
    return None


def _ext(path):
    path = os.path.abspath(str(path))
    if os.name == "nt" and not path.startswith("\\\\?\\"):
        path = "\\\\?\\" + path
    return path


def _meta_path(mount):
    mount = Path(mount)
    return mount.parent / (mount.name + META_SUFFIX)


def _fs_path(root, rel):
    return _ext(os.path.join(root, *rel.split("/"))) if rel else _ext(root)


class ExtractResult:
    def __init__(self):
        self.files = 0
        self.dirs = 0
        self.symlinks = 0
        self.bytes = 0
        self.compressed = 0
        self.hardlinks = 0
        self.problems = []
        self.max_path = 0


def materialize(volume: HfsVolume, target):
    """Unpack the volume tree into `target`; write `target + .winplat.json` metadata."""
    root = str(Path(target).resolve())
    os.makedirs(root, exist_ok=True)
    result = ExtractResult()
    rows = list(volume.entries())
    by_cnid = {r.cnid: r for r in rows}
    private_cnids = {r.cnid for r in rows if r.name in PRIVATE_DIRS and r.parent == 2}
    path_of = {}
    skipped_parents = set(private_cnids)

    def path_for(cnid, depth=0):
        if cnid in path_of:
            return path_of[cnid]
        row = by_cnid.get(cnid)
        if row is None or depth > 256:
            return None
        if row.cnid == 2:
            path_of[cnid] = ""
            return ""
        if row.parent == 2 and row.name in PRIVATE_DIRS:
            path_of[cnid] = None
            skipped_parents.add(cnid)
            return None
        if row.parent in skipped_parents:
            path_of[cnid] = None
            skipped_parents.add(cnid)
            return None
        ppath = path_for(row.parent, depth + 1)
        if ppath is None:
            path_of[cnid] = None
            skipped_parents.add(cnid)
            return None
        path_of[cnid] = (ppath + "/" + row.name) if ppath else row.name
        return path_of[cnid]

    decmpfs = volume.decmpfs()
    # inode files of hard links live in the private data directory: cnid -> Entry
    inode_by_name = {}
    for r in rows:
        if r.parent in private_cnids and r.kind == "f" and r.name.startswith("iNode"):
            inode_by_name[r.name[5:]] = r

    meta = {}
    symlinks = []
    hardlinks = {}
    case_fold = {}
    for row in sorted(rows, key=lambda r: ({"d": 0, "f": 1, "l": 2}[r.kind], r.cnid)):
        rel = path_for(row.cnid)
        if rel is None:
            continue
        bad = _bad_windows_name(row.name)
        if bad:
            result.problems.append(f"bad name {rel!r}: {bad}")
            continue
        low = rel.lower()
        if low in case_fold and case_fold[low] != rel:
            result.problems.append(f"case collision: {rel!r} vs {case_fold[low]!r}")
            continue
        case_fold[low] = rel
        result.max_path = max(result.max_path, len(rel))
        full = _fs_path(root, rel)
        meta[rel] = [row.uid, row.gid, stat.S_IFMT(row.mode) | stat.S_IMODE(row.mode), row.nlink, row.size]
        try:
            if row.kind == "d":
                if not os.path.isdir(full):
                    os.makedirs(full, exist_ok=True)
                result.dirs += 1
            elif row.kind == "l":
                symlinks.append((rel, row))
            else:
                # hard link?  file record with an empty data fork whose `special` field names an inode
                src = row
                if (row.fork.logical_size == 0 and (row.rfork is None or row.rfork.logical_size == 0)
                        and row.special and row.special != 1):
                    cand = inode_by_name.get(str(row.special))
                    if cand is not None:
                        src = cand
                        result.hardlinks += 1
                target_file = full
                if src.cnid != row.cnid and src.cnid in hardlinks:
                    target_file = hardlinks[src.cnid]  # later linked with os.link
                parent_full = os.path.dirname(full)
                if parent_full and not os.path.isdir(parent_full):
                    os.makedirs(parent_full, exist_ok=True)
                dec = decmpfs.get(src.cnid)
                if target_file is None:
                    hardlinks[row.cnid] = full
                    continue
                if dec:
                    ctype, usize, payload = dec
                    rreader = volume.reader_for(src.rfork, src.cnid, 2) if ctype == 4 else None
                    data = volume.decompress(src.cnid, ctype, usize, payload, rreader)
                    with open(full, "wb") as out:
                        out.write(data)
                    result.bytes += len(data)
                    result.compressed += 1
                    meta[rel][4] = len(data)
                else:
                    with open(full, "wb") as out:
                        pos = 0
                        if src.fork.logical_size:
                            reader = volume.reader_for(src.fork, src.cnid, 0)
                            while pos < src.fork.logical_size:
                                chunk = reader.read(pos, min(1 << 20, src.fork.logical_size - pos))
                                out.write(chunk)
                                pos += len(chunk)
                    result.bytes += src.fork.logical_size
                result.files += 1
                if src.cnid != row.cnid:
                    hardlinks[src.cnid] = full  # first materialised link is the base
        except Exception as exc:
            result.problems.append(f"{rel}: {exc}")
    # second pass: hard links (os.link to the first copy)
    for row in rows:
        if row.kind != "f":
            continue
        rel = path_for(row.cnid)
        if rel is None or not row.special or row.special == 1:
            continue
        target = inode_by_name.get(str(row.special))
        if target is None:
            continue
        base = hardlinks.get(target.cnid)
        full = _fs_path(root, rel)
        if base and os.path.exists(base) and not os.path.exists(full):
            try:
                os.makedirs(os.path.dirname(full), exist_ok=True)
                os.link(base, full)
            except OSError as exc:
                result.problems.append(f"hardlink {rel}: {exc}")
    # symlinks: create after all directories and files exist, so the target type is known
    for rel, row in symlinks:
        reader = volume.reader_for(row.fork, row.cnid, 0)
        target_bytes = reader.read(0, row.fork.logical_size) if row.fork.logical_size else b""
        link_target = target_bytes.decode("utf-8", "surrogateescape")
        full = _fs_path(root, rel)
        base = os.path.dirname(rel)
        resolved = os.path.normpath(os.path.join(base, link_target)).replace("\\", "/")
        is_dir = resolved in meta and stat.S_ISDIR(meta[resolved][2])
        try:
            os.symlink(link_target, full, target_is_directory=is_dir)
            result.symlinks += 1
        except OSError as exc:
            try:
                os.unlink(full)
                os.symlink(link_target, full, target_is_directory=is_dir)
                result.symlinks += 1
            except OSError:
                result.problems.append(f"symlink {rel} -> {link_target}: {exc}")
    sidecar = _meta_path(root)
    meta_path = _ext(sidecar)
    tmp = meta_path + ".tmp"
    with open(tmp, "w", encoding="utf-8") as fh:
        json.dump({"version": 1, "case_sensitive": volume.case_sensitive,
                   "block_size": volume.block_size, "entries": meta}, fh, ensure_ascii=False)
    os.replace(tmp, meta_path)
    return result


@contextmanager
def mounted(dmg, *, owners=False):
    """Extract a disk image into a temp directory and yield the mount path."""
    base = os.environ.get("WINPLAT_TMP")
    if base:
        os.makedirs(base, exist_ok=True)
    mount = Path(tempfile.mkdtemp(prefix="d10-mount-", dir=base))
    try:
        with Image(dmg) as image:
            volume = HfsVolume(image)
            result = materialize(volume, mount)
        if result.problems:
            print(f"winplat: {len(result.problems)} entries of {Path(dmg).name} were skipped:", file=sys.stderr)
            for line in result.problems[:8]:
                print("  " + line, file=sys.stderr)
        yield mount
    finally:
        shutil.rmtree(_ext(mount), ignore_errors=True)
        try:
            os.unlink(_ext(_meta_path(mount)))
        except OSError:
            pass


_META_CACHE = {}


def load_meta(mount):
    key = str(Path(mount).resolve())
    meta = _META_CACHE.get(key)
    if meta is not None:
        return meta
    with open(_ext(_meta_path(key)), "r", encoding="utf-8") as fh:
        payload = json.load(fh)
    meta = payload["entries"]
    _META_CACHE[key] = meta
    return meta


def lookup(mount, rel):
    """lstat-like metadata for `rel` inside an extracted volume, or None."""
    rel = str(rel).replace("\\", "/").strip("/")
    meta = load_meta(mount)
    row = meta.get(rel)
    if row is None:
        return None
    uid, gid, mode, nlink, size = row
    inode = abs(hash(rel)) & 0x7FFFFFFF
    return os.stat_result((mode, inode, 0, nlink, uid, gid, size, 0, 0, 0))


def is_winplat_mount(mount):
    return os.path.exists(_ext(_meta_path(mount)))


# --------------------------------------------------------------------------------------------------
# CLI for testing

def _cli(argv):
    if len(argv) < 3:
        print("usage: winplat.py list <image> | extract <image> <dir>")
        return 1
    cmd, path = argv[1], argv[2]
    if cmd == "list":
        t0 = time.time()
        with Image(path) as image:
            vol = HfsVolume(image)
            print(f"partition: {image.name}")
            print(f"HFS{'X' if vol.case_sensitive else '+'} block={vol.block_size} blocks={vol.total_blocks} "
                  f"size={vol.total_blocks * vol.block_size} files={vol.file_count} dirs={vol.folder_count}")
            counts = {"f": 0, "d": 0, "l": 0}
            names = []
            total = 0
            for rec in vol.entries():
                counts[rec.kind] += 1
                if rec.kind == "f":
                    total += rec.size
                names.append(rec.name)
            print("entries:", counts, "file bytes:", total)
            print("decmpfs:", len(vol.decmpfs()))
            print("elapsed %.2fs" % (time.time() - t0))
    elif cmd == "extract":
        target = Path(argv[3])
        if target.exists():
            shutil.rmtree(_ext(target))
        t0 = time.time()
        with Image(path) as image:
            vol = HfsVolume(image)
            result = materialize(vol, target)
        print(f"files={result.files} dirs={result.dirs} symlinks={result.symlinks} compressed={result.compressed} "
              f"hardlinks={result.hardlinks} bytes={result.bytes} maxpath={result.max_path} "
              f"problems={len(result.problems)} elapsed={time.time() - t0:.1f}s")
        if result.problems:
            prob_path = str(target) + ".problems.txt"
            with open(prob_path, "w", encoding="utf-8") as fh:
                fh.write("\n".join(result.problems) + "\n")
            for p in result.problems[:12]:
                print("  ", p)
            print("  ... full list:", prob_path)
    else:
        print("unknown command")
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(_cli(sys.argv))
