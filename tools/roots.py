"""Adds the roots in usr/share/skeuse/cacert.pem and Apple's own current ones to iOS 6's trust list."""
import ctypes
import hashlib
from pathlib import Path
import re
import sqlite3
import ssl

STORE = "private/var/Keychains/TrustStore.sqlite3"
APPLE = Path(__file__).with_name("apple_roots.pem")
CERT = re.compile(r"-----BEGIN CERTIFICATE-----.*?-----END CERTIFICATE-----", re.S)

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
