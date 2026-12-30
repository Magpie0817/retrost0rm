"""Adds the roots in usr/share/skeuse/cacert.pem and Apple's own current ones to what iOS 6 and iOS 10's service trust."""
import ctypes
import hashlib
from pathlib import Path
import re
import sqlite3
import ssl
import struct

STORE = "private/var/Keychains/TrustStore.sqlite3"
APPLE = Path(__file__).with_name("apple_roots.pem")
CERT = re.compile(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", re.S)

# What only Apple may have issued has to end in one of Apple's roots. iOS 10's securityd knows three of them by their
# SHA-256, and three for tests. Its new list goes into the free space behind the load commands. Everything in
# apple_roots.pem counts as Apple's own there, so no other roots may go into that file.
ANCHORS_OFFSET = 0xB4F08
ANCHORS_STOCK = bytes.fromhex(
    "017e11101f2003d5e20300321f000094817e11101f2003d5e2030032e00313aa1a000094e17e11101f2003d5e2030032e00313aa15000094"
    "02008052217f11101f2003d5e00313aa1000009402008052817f11101f2003d5e00313aa0b00009402008052e17f11101f2003d5e00313aa"
    "06000094")
APPLE_ROOT_CA = 0xD7EC8
ANCHOR_LIST = 0x3000
ADD_ANCHOR = 0xB4F90

def subject(der):
    """The name as iOS looks it up: upper case, single spaces, without the outer header."""
    frameworks = "/System/Library/Frameworks/{0}.framework/{0}"
    security = ctypes.CDLL(frameworks.format("Security"))
    core = ctypes.CDLL(frameworks.format("CoreFoundation"))
    pointer, size = ctypes.c_void_p, ctypes.c_long
    for function, result, arguments in (
            (core.CFDataCreate, pointer, [pointer, ctypes.c_char_p, size]),
            (core.CFDataGetBytePtr, pointer, [pointer]),
            (core.CFDataGetLength, size, [pointer]),
            (core.CFRelease, None, [pointer]),
            (security.SecCertificateCreateWithData, pointer, [pointer, pointer]),
            (security.SecCertificateCopyNormalizedSubjectSequence, pointer, [pointer])):
        function.restype, function.argtypes = result, arguments
    data = core.CFDataCreate(None, der, len(der))
    cert = security.SecCertificateCreateWithData(None, data)
    core.CFRelease(data)
    if not cert:
        raise ValueError("Unreadable root certificate")
    name = security.SecCertificateCopyNormalizedSubjectSequence(cert)
    core.CFRelease(cert)
    value = ctypes.string_at(core.CFDataGetBytePtr(name), core.CFDataGetLength(name))
    core.CFRelease(name)
    return value[2 + (value[1] & 0x7f if value[1] & 0x80 else 0):]

def add(stage):
    bundle = (stage / "usr/share/skeuse/cacert.pem").read_text(errors="replace") + APPLE.read_text()
    store = sqlite3.connect(stage / STORE)
    try:
        # Every root has the same settings: trusted for everything.
        (settings,), = store.execute("SELECT DISTINCT tset FROM tsettings")
        before = store.total_changes
        for pem in CERT.findall(bundle):
            der = ssl.PEM_cert_to_DER_cert(pem)
            store.execute("INSERT OR IGNORE INTO tsettings (sha1, subj, tset, data) VALUES (?, ?, ?, ?)",
                          (hashlib.sha1(der).digest(), subject(der), settings, der))
        store.commit()
        return store.total_changes - before
    finally:
        store.close()

def _adr(register, place, target):
    distance = target - place
    return 0x10000000 | (distance & 3) << 29 | (distance >> 2 & 0x7FFFF) << 5 | register

def add_anchors(data):
    """Apple's current roots for iOS 10's securityd, which looks at more than the trust list."""
    data, at = bytearray(data), ANCHORS_OFFSET
    hashes = data[APPLE_ROOT_CA:APPLE_ROOT_CA + 32]
    for pem in CERT.findall(APPLE.read_text()):
        hashes += hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).digest()
    known = [bytes(hashes[i:i + 32]) for i in range(0, len(hashes), 32)]
    if len(set(known)) != len(known):             # securityd ends itself when it gets one twice
        raise ValueError(f"a root is in {APPLE.name} twice, or it is the one securityd already has")
    end = ANCHOR_LIST + len(hashes)
    if any(data[ANCHOR_LIST:end]) or data[at:at + len(ANCHORS_STOCK)] != ANCHORS_STOCK:
        raise ValueError("securityd is not the expected iOS 10.2.1 build")
    code = [
        _adr(20, at, ANCHOR_LIST),
        0x52800022,                                   # mov w2, #1
        0xAA1403E1,                                   # mov x1, x20
        0xAA1303E0,                                   # mov x0, x19
        0x94000000 | (ADD_ANCHOR - (at + 16)) >> 2,   # bl _addAnchor
        0x91008294,                                   # add x20, x20, #32
        _adr(8, at + 24, end),
        0xEB08029F,                                   # cmp x20, x8
        0x54000001 | (-7 & 0x7FFFF) << 5,             # b.ne to the second line
    ]
    words = len(ANCHORS_STOCK) // 4
    code.append(0x14000000 | (words - len(code)))     # b behind the old calls
    code += [0xD503201F] * (words - len(code))
    data[ANCHOR_LIST:end] = hashes
    data[at:at + len(ANCHORS_STOCK)] = struct.pack(f"<{words}I", *code)
    return bytes(data)
