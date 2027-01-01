import hashlib
import plistlib
from zipfile import ZipFile

try:
    from . import im4p, kernel_patch
except ImportError:
    import im4p, kernel_patch

STOCK_KERNEL_NAME = "kernelcache.release.d10"
STOCK_KERNEL_NAMES = ("kernelcache.release.d10", "kernelcache.release.d101")
PATCHED_KERNEL_NAME = "kernelcache.skeuse.d10"
STOCK_KERNEL = "67fda10a823dcc4b45c360218badf0f3ae0454b42cb9badc1d120a6a7dba1240"
PATCHED_KERNEL = "0942ec6c50fdbd48ddf5bd365f2ebaadd3ca4a57ff1ce86906cd9dd393ae9847"
STOCK_RAW = "a61a1d84cb0ef3673a8966ca811a52ff3d5666aac2672149d36572e7cc36a0ab"
PATCHED_RAW = "31c52a7d302472c895469044c998c3a5455b1ab5627a54a9d59e115606d18dd6"
FOURCC = b"krnl"
DESCRIPTION = b"KernelCacheBuilder-1162.30.1"

def _sha256(data):
    return hashlib.sha256(data).hexdigest()

def extract_stock(ipsw):
    with ZipFile(ipsw) as archive:
        manifest = plistlib.loads(archive.read("BuildManifest.plist"))
        paths = {
            bi["Manifest"]["KernelCache"]["Info"]["Path"]
            for bi in manifest["BuildIdentities"]
            if bi["Info"]["DeviceClass"] == "d10ap"
        }
        if paths != {STOCK_KERNEL_NAME}:
            raise ValueError(f"unexpected D10 kernelcache in donor: {paths}")
        data = archive.read(STOCK_KERNEL_NAME)
    if _sha256(data) != STOCK_KERNEL:
        raise ValueError("stock kernelcache SHA-256 mismatch")
    parsed = im4p.parse(data)
    if parsed.fourcc != FOURCC or parsed.description != DESCRIPTION:
        raise ValueError("unexpected stock kernelcache IM4P")
    raw = parsed.decompress()
    if len(raw) != parsed.uncompressed_size or _sha256(raw) != STOCK_RAW:
        raise ValueError("stock kernel payload mismatch")
    return parsed, raw

def build(ipsw):
    parsed, stock_raw = extract_stock(ipsw)
    k = kernel_patch.K(stock_raw)
    kernel_patch.apply_d10(k)
    patched_raw = k.full_bytes()
    if len(patched_raw) != parsed.uncompressed_size or _sha256(patched_raw) != PATCHED_RAW:
        raise ValueError("patched kernel SHA-256 mismatch")
    result = parsed.build(im4p.compress(patched_raw))
    if _sha256(result) != PATCHED_KERNEL:
        # Apple's libcompression encodes the iBoot LZFSE variant; the portable lzfse encoder used
        # off macOS emits an equivalent stream that is not byte-identical, so verify the payload.
        again = im4p.parse(result)
        if again.decompress() != patched_raw:
            raise ValueError("rebuilt kernelcache IM4P SHA-256 mismatch")
    return result
