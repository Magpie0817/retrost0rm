"""What messages, mail and web pages may hand to iOS 6's old decoders. They have faults that were published years ago, and
often nobody has to tap anything. These are changes to iOS 6.1.4's library cache (dyld_shared_cache_armv7s, 10B350): file
offset, old bytes, new bytes. The address is the offset + 0x30000000, the code is old_decoders.S."""
import subprocess

# Pictures are chosen by their content, not by their name, in one place for every program. JPEG, PNG and GIF stay.
PICTURES = (
    (0x1DBE010, "90f80090", "00207047"),  # TIFF and fax
    (0x1F082E8, "017819bb", "00207047"),  # ICO
    (0x1DD08A0, "90b50178", "00207047"),  # BMP
    (0x1DD20DC, "f0b503af", "00207047"),  # XBM
    (0x1E5F214, "02784178", "00207047"),  # camera raw
    (0x1E14A3C, "b0b50d46", "00207047"),  # PDF as a picture. Opening a PDF is something else and stays.
    (0x1E1EAE8, "41780129", "00207047"),  # TGA
    (0x1F03294, "02780021", "00207047"),  # JPEG 2000
    (0x1F07480, "0178c1b9", "00207047"),  # CUR
    # If nobody knows a file above 100 KB, RawCamera.bundle is loaded with 25 more decoders.
    (0x1DBACD6, "40f07380", "00f073b8"),
)

# The size check read a GIF's width and height as signed numbers.
GIF_SIZE = (
    (0x1DC9D40, "b4f90020", "b4f80020"),
    (0x1DC9D48, "b4f90210", "b4f80210"),
    (0x1DC9D78, "b4f90020", "b4f80020"),
    (0x1DC9D82, "b4f90230", "b4f80230"),
)

# A message with broken markup went through a libtidy from 2006. Now it's shown up to the broken place.
MARKUP = ((0x4F9BBD4, "f0b503af", "00207047"),)

# Mail's buffer didn't look at the results of ftruncate, open and mmap, nor at its own size.
MAIL = (
    (0x520ACD0, "00" * 70,
     "2069b04282f00e8402f07cbb80b52af0f4ea00b980bd00de29691aeb0b0208d2914206d3601c012806d904eb0a0501f034bf8a4588bf8a46c5f808a0601c08bf686001f04bbf"),
    (0x520D3D0, "00f09080", "3df47eac"),
    (0x520D476, "27f028ef", "fdf731fc"),
    (0x520D4D4, "4df6", "00de"),
    (0x520CB66, "04eb0a05", "fef7bfb8"),
)

# No document type inside an XML document, so no entities and no default attributes of its own.
XML = ((0x9185B4E, "3ed1", "3ee0"),)

# For some texts CoreText keeps -1 as the number of glyphs. Every program that showed one stopped, the home screen with a
# notification too.
TEXT = ((0x1802C94, "0146002000291cbf4869806d704700bf", "18b14069806d20eae070704700bf00bf"),)

# Signed data. The keychain's own service reads answers about certificates with this, and those come over plain HTTP.
SIGNED_DATA = (
    (0x2EAF920, "216b2046616389b1006978b18269182a03d806fa02f22a42f6d190f84f202ab9a26b406b0a44824200f23c84",
     "216b61632046006980b1826906fa02f22a42f8d190f84f2042b994f84f20a36b406b41eac2721a448242dcd8"),
    (0x2EAFBEA, "0e9917e0", "00f0ebba"),
)

# A server's SSL 3 answer is refused. iOS 6 offers it with every connection.
SSL3 = ((0x2E96602, "0ed0", "00bf"),)

# A received video or pass is opened by a tap, not for its preview or its notification.
PREVIEWS = (
    (0x3EF8CD0, "f0b503af", "00207047"),  # video in the conversation
    (0x000E4C6, "d2d0", "d2e7"),          # video in a notification
    (0x3F365A4, "80b549f6", "c0f71ebf"),  # pass: title, subtitle and icon of an ordinary file
    (0x3F365CC, "80b549f6", "c0f75cbf"),
    (0x3F365F4, "f0b5adf1", "c0f798bf"),
)

# iOS 6's own WebKit shows mails and the web pages inside apps.
OLD_WEBKIT = (
    (0x74C6100, "f0b503af", "00207047"),  # fonts from the web
    (0x77A7790, "f0b50446", "00207047"),  # PDF as a picture
    (0x7A5B23C, "f0b503af", "704700bf"),  # PDF in a frame
    (0x7A5A05C, "f0b503af", "00207047"),  # scripts in a PDF
)

CHANGES = PICTURES + GIF_SIZE + MARKUP + MAIL + XML + TEXT + SIGNED_DATA + SSL3 + PREVIEWS + OLD_WEBKIT

def patch_cache(path, changes=CHANGES):
    with path.open("r+b") as stream:
        for offset, old, _ in changes:
            stream.seek(offset)
            if stream.read(len(old) // 2).hex() != old:
                raise ValueError(f"unexpected bytes in {path} at {offset:#x}")
        for offset, _, new in changes:
            stream.seek(offset)
            stream.write(bytes.fromhex(new))

def convert_icons(stage):
    """The preview of a Numbers document has two TIFF icons of its own."""
    for path in (stage / "System/Library/PrivateFrameworks/iWorkImport.framework").glob("sl-icon_*.tif*"):
        subprocess.run(["sips", "-s", "format", "png", str(path), "--out", str(path)], check=True, stdout=subprocess.DEVNULL)
