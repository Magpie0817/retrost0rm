"""Closes iOS 6's Bluetooth server (usr/sbin/BTServer, MobileBluetooth-85.10.1) to strangers nearby.
The code is btguard.S. Sign the file again afterwards, its rights stay the same."""

# Which services start on a phone the server doesn't know: 8 remote control, 0x10 sound, 0x20 keyboards, 0x400 unused.
# Calls over headsets and cars would be 1, their contacts 2, the hotspot 0x100. Left out are 0x80 accessories with
# their own app, 0x200 messages in cars and 0x800 games, which let anybody open a network channel without pairing.
SERVICES = 0x438

# File offset, old bytes, new bytes. The address is the offset + 0x1000.
STRANGERS = (
    # A connection request is only accepted from a device with a link key, or while a session asks to be connectable.
    (0x0D3AEC, "13f010fc", "00f004fb"),
    # Read Encryption Key Size is in the command table without a reader for its answer. Read Link Quality has the same.
    (0x156E26, "09", "06"),
    # Both checks, in a function nobody calls.
    (0x0D40F8,
     "f0b504464bf69e50c0f207000d46784403af0068d0f8b0106720002949d001f0effe58b146f2b870c0f208007844006800684069002818bf"
     "002500e00025204613f0eaf8b0bb2046022113f07ff90646d6b146f28a702146c0f208002a46784400680068b0610820",
     "20b588b06946bcf73ffc054625b94ef7b7f8a2f7bffd054608b025b12046bde8204013f0f9b8bde82040fff781bd07b558b9012a09d10a46"
     "06a10131912010f027fa10b1019900f005f8bde8074009f0d5bc00bf39b108b9072a04d201f110000521fff79bb87047"),
    # Hearing aids' protocol (LEAP, CVE-2017-14315) is never opened, also if a later change turns its service on.
    (0x05224E, "b1f0adfa", "002000bf"),
    (0x05227E, "b1f061fd", "002000bf"),
    # Three messages a stranger can send that go wrong before any pairing. Data for no channel in particular is dropped,
    # nobody listens there and an empty place in the list was called.
    (0x0FDDB6, "2bd3", "2be0"),
    # A refused configuration is answered on the link it came from, not on the one noted for a channel that has none.
    (0x102C88, "836a", "079b"),
    # The low energy pairing table ends at message 0x0b, 0x0c was let through to the table behind it.
    (0x11122C, "0c28", "0b28"),
    # No pairing without the Settings page: docked accessories (PIN 0000, comparison) and stored PINs.
    (0x0895CA, "4bd1", "4be0"),
    (0x0896B8, "2cd1", "2ce0"),
    (0x089A80, "44d1", "44e0"),
)

# A link that turns on encryption with a key below 7 bytes is cut, also if the chip reports an error instead of the size.
# The chip has to know the command: the iPhone 7's does (bit 0x10 in byte 20 of its list), one without it would lose every
# encrypted device.
KEY_SIZE = (0x11FAAA, "bef723f8", "b4f73cfb")

# Bluetooth stays off until somebody turns it on in Settings. iOS 6 takes a missing choice for "on".
OFF_AT_FIRST = (0x08C1B6, "0125", "0025")

def protect(path, services=SERVICES, off_at_first=True, key_size=True):
    changes = [*STRANGERS, (0x14D398, "b80e0000", services.to_bytes(4, "little").hex())]
    if key_size:
        changes.append(KEY_SIZE)
    if off_at_first:
        changes.append(OFF_AT_FIRST)
    change(path, changes)

def change(path, changes):
    data = bytearray(path.read_bytes())
    for offset, old, new in changes:
        end = offset + len(old) // 2
        if data[offset:end].hex() != old:
            raise ValueError(f"unexpected bytes in {path} at {offset:#x}")
        data[offset:end] = bytes.fromhex(new)
    path.write_bytes(data)
