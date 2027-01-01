"""The roots that iOS 6 trusts: adds current ones and Apple's own, and drops those that newer systems no longer trust."""
import hashlib
from pathlib import Path
import re
import sqlite3
import ssl
import struct
import sys

STORE = "private/var/Keychains/TrustStore.sqlite3"
APPLE = Path(__file__).with_name("apple_roots.pem")
CERT = re.compile(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", re.S)

# iOS 6's own list in usr/libexec/securityd: length, address, next root of the same name. Length 0 switches one off.
# These (number: length) are still valid, but neither Mozilla nor macOS 27 trusts them any more. Eleven have 1024-bit keys.
BUILT_IN = 0x4A04C
RETIRED = {9: 1642, 18: 936, 19: 1448, 20: 1002, 21: 1514, 33: 1054, 34: 1053, 35: 1054, 36: 1054, 39: 1460,
    40: 839, 41: 774, 42: 775, 43: 774, 44: 774, 48: 1091, 49: 1095, 52: 955, 57: 884, 60: 668, 61: 1259, 70: 933,
    71: 1124, 75: 896, 93: 1524, 94: 881, 103: 1002, 104: 577, 105: 576, 106: 576, 107: 576, 108: 576, 109: 576,
    119: 1467, 120: 1697, 121: 1217, 122: 1225, 126: 897, 143: 1477, 144: 1473, 145: 953, 150: 1507, 151: 1309,
    153: 1060, 154: 652, 156: 997, 158: 960, 159: 956, 165: 1430, 166: 904, 178: 1239}
# Apple's servers still use these: Apple Root CA, AAA Certificate Services (push), DigiCert Global Root CA and
# DigiCert High Assurance EV Root CA. Most of them are only in this list.
NEEDED = {24, 47, 53, 54}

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
    if sys.platform != "darwin":
        # Same normalization as Apple's createNormalizedX501Name() (Security, SecCertificate.c):
        # PrintableString values are upper-cased and runs of blanks become one space; everything
        # else is copied as it is.
        return _subject_der(der)
    import ctypes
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


def _tlv(data, offset):
    """Tag (one byte), offset of the content, offset behind the TLV."""
    tag = data[offset]
    first = data[offset + 1]
    if first < 0x80:
        return tag, offset + 2, offset + 2 + first
    count = first & 0x7F
    return tag, offset + 2 + count, offset + 2 + count + int.from_bytes(data[offset + 2:offset + 2 + count], "big")


def _children(data, start, end):
    result, offset = [], start
    while offset < end:
        tag, content, stop = _tlv(data, offset)
        result.append((tag, offset, content, stop))
        offset = stop
    return result


def _length(size):
    if size < 0x80:
        return bytes([size])
    encoded = size.to_bytes((size.bit_length() + 7) // 8, "big")
    return bytes([0x80 | len(encoded)]) + encoded


def _item(tag, content):
    return bytes([tag]) + _length(len(content)) + content


def _printable(value):
    """RFC 5280 name comparison for PrintableString: no case, single spaces, no outer blanks."""
    result, blank = bytearray(), False
    for byte in value:
        if byte in (0x20, 0x09):
            if blank:
                continue
            if result:
                result.append(0x20)
            blank = True
        else:
            blank = False
            if 0x61 <= byte <= 0x7A:
                byte -= 0x20
            result.append(byte)
    if blank and result:
        result.pop()
    return bytes(result)


def _subject_der(der):
    tag, start, stop = _tlv(der, 0)
    if tag != 0x30:
        raise ValueError("Unreadable root certificate")
    tag, start, stop = _tlv(der, start)
    if tag != 0x30:
        raise ValueError("Unreadable root certificate")
    fields = _children(der, start, stop)
    first = 1 if fields and fields[0][0] == 0xA0 else 0  # [0] version, serial, signature, issuer, validity, subject
    if len(fields) < first + 5 or fields[first + 4][0] != 0x30:
        raise ValueError("Unreadable root certificate")
    _, _, start, stop = fields[first + 4]
    name = bytearray()
    for tag, _, rdns, rend in _children(der, start, stop):
        if tag != 0x31:
            raise ValueError("Unreadable root certificate")
        rdn = bytearray()
        for tag, _, pairs, pend in _children(der, rdns, rend):
            if tag != 0x30:
                raise ValueError("Unreadable root certificate")
            pair = _children(der, pairs, pend)
            if len(pair) != 2 or pair[0][0] != 0x06:
                raise ValueError("Unreadable root certificate")
            type_oid = der[pair[0][1]:pair[0][3]]
            value_tag, value_offset, value_start, value_stop = pair[1]
            value = der[value_offset:value_stop]
            if value_tag == 0x13:  # PrintableString
                value = _item(0x13, _printable(der[value_start:value_stop]))
            rdn += _item(0x30, type_oid + value)
        name += _item(0x31, bytes(rdn))
    return bytes(name)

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

def drop_retired(data):
    if NEEDED & RETIRED.keys():
        raise ValueError("a root that Apple's servers still use would be switched off")
    data = bytearray(data)
    for number, size in RETIRED.items():
        entry = BUILT_IN + 12 * number
        if struct.unpack_from("<I", data, entry)[0] != size:
            raise ValueError(f"unexpected root {number} in securityd")
        data[entry:entry + 4] = bytes(4)
    return bytes(data)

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
