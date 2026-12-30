#!/usr/bin/env python3
import hashlib
import io
import os
from pathlib import Path
import plistlib
import struct
import subprocess
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
DATA = "private/var/db/skeuse-d10-camera"
CACHE = "System/Library/Caches/com.apple.dyld/dyld_shared_cache_armv7s"
AUDIO = "Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin/VirtualAudio"
TUNINGS = "Library/Audio/Tunings/N69/VAD/N41_"
SPEECH = TUNINGS + "bottom_mic_voice_recognition.austrip"
SPEAKER = [TUNINGS + f"speaker_{use}.austrip" for use in ("general", "movie", "latenight_general", "latenight_movie")]
MEDIA = "System/Library/LaunchDaemons/com.apple.mediaserverd.plist"
ISP = "System/Library/PrivateFrameworks/H9ISPServices.framework"
CELLULAR = "3eab5301c236746bc9133e3cb09e585810954635681755fdbd15ad6ed28e4a49"
CAMERA_CACHES = {
    "cbb954323dc25e4dc5394b034578dcd0305f4af486f98651a076f67d4a80b717":
        "b4fbd7c41df98c5c23bac8da447fe9e3180aab8f90bf89a53c46bf26eafc4dee",
    # build --cellular
    CELLULAR:
        "92eeb7873f380181e4997d17129d9274c6cea1105c1a6d46280d4b79e80ac674",
}
RESOURCES = {
    "Info.plist": "cf477adf6b6b6feac0c173bfb36fb85c83a55255aef3e03e3a50ab3ba9866c8b",
    "_CodeSignature/CodeResources": "3c727b0f043e463c0227db49cef54c5567715986d08a46c98923c9bb73585e5a",
    "adc-dionysus.bin.gz": "cb32e5c5a8259057e8fd51514a59a1a93c2d1583f5137a90ad93271593f49605",
    "adc-thaos.bin.gz": "3e0bfdad8493d542b242191e6464589edf5a6aeb8ea18a94145efe918a9f6a52",
}

def checked(path, digest):
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != digest:
        raise ValueError(f"hash mismatch: {path}")
    return data

def audio_plugin(path):
    data = bytearray(checked(path, "6753595c1d0049610bf29ac83a37e70ae0f2e59fc49db99ef6c300563b68fefc"))
    for offset, value in (
        (0x20D3D9, b"D10"),
        (0x1802C6, bytes.fromhex("18e0")),
        (0x18032E, bytes.fromhex("18e0")),
        (0x180D98, bytes.fromhex("24e100bf")),
        (0x180F50, bytes.fromhex("48e000bf")),
        (0x1810D6, bytes.fromhex("00f063b8")),
        (0x1811CA, bytes.fromhex("0121")),
        (0x1811D0, bytes.fromhex("e5f6faf8")),
        # Calls: iOS 6 gets no codec details from CommCenter and falls back to 8000 Hz, but the modem's
        # audio link runs at 16000 Hz. Earpiece, then loudspeaker.
        (0x15DCB6, bytes.fromhex("cf")),
        (0x1C8916, bytes.fromhex("cf")),
        # Calls on the loudspeaker: iOS 6 would play at 16000 Hz on a device that only runs at 48000 Hz, and
        # take the microphone from "Voice". Here they go the way of the earpiece, and Earpiece.c plays them
        # loudly. The handler's local copy of the output port gets "prec" for "pspk", in the space of the
        # code for "pspk" that is never reached then. The rest: "Codec" for the microphone however many
        # openings it has, and no loudspeaker reference, which that device doesn't have either.
        (0x18B12C, bytes.fromhex("00f0acfb")),
        (0x18B888, bytes.fromhex("47f26b0cc7f2730c624504bf46f26352c7f272020d920f917047")),
        (0x18B34A, bytes.fromhex("00bf")),
        (0x18C50E, bytes.fromhex("00f088b8")),
        # Recording without playback (Voice Memos, Siri): the "Codec" device, not "Voice", which has no
        # input sources on this phone, and without the iPhone 5's audio path setup.
        (0x184520, bytes.fromhex("2e")),
        (0x1846F4, bytes.fromhex("00bf00bf")),
        # Speech recognition: no two-microphone beam, it is tuned to where the iPhone 5 has its microphones.
        (0x0756D8, bytes.fromhex("01207047")),
    ):
        data[offset:offset + len(value)] = value
    return data

def speech_tuning(path):
    """The iPhone 5 amplifies speech in its audio chip. Here that is up to the tuning's equalizer: 24 dB."""
    strip = plistlib.loads(path.read_bytes())
    preset = strip["strips"][0]["effects"][0]["aupreset"]
    data = bytearray(preset["data"])
    if struct.unpack_from(">If", data, 12) != (0, 0.0):
        raise ValueError(f"unexpected tuning: {path}")
    struct.pack_into(">f", data, 16, 24.0)
    preset["data"] = bytes(data)
    return plistlib.dumps(strip)

def speaker_tuning(path):
    """Without the iPhone 5's loudness booster. It turns quiet sound up by as much as 18 dB and is late to turn it down
    again: here the first moment after every pause came out up to 11 dB too loud, so Siri's voice crackled."""
    strip = plistlib.loads(path.read_bytes())
    boosters = [effect for effect in strip["strips"][0]["effects"] if effect["unit"]["subtype"] == 0x62636C69]  # "bcli"
    if len(boosters) != 1:
        raise ValueError(f"unexpected tuning: {path}")
    boosters[0]["bypass"] = 1
    return plistlib.dumps(strip)

def camera_cache(path):
    data = bytearray(path.read_bytes())
    original = hashlib.sha256(data).hexdigest()
    patched = CAMERA_CACHES.get(original)
    if not patched:
        raise ValueError(f"hash mismatch: {path}")
    data[0x3E9AA40] = ord("9")
    data[0x3E9AAAD] = ord("D")
    # Celestial: how bright the lamp may get depends on how warm the phone is. Nothing in iOS 6 can tell on this model, and then
    # the limit stayed at zero: no light for videos, no flashlight apps.
    data[0x3E16886:0x3E16888] = bytes.fromhex("00bf")
    # Celestial: pictures an app switched off and on again within a tenth of a second never came back, for example those for a
    # second panorama. The addition is restart.S, in place of stub helpers nobody uses.
    data[0x3E94EFC:0x3E94F20] = bytes.fromhex("10b5307a68b140f2901496f8c10040b196f8c00028b941f28830fff7c8ef641ef3d110bd")
    data[0x3E2D478:0x3E2D47E] = bytes.fromhex("67f040fd3046")
    if original == CELLULAR:
        data[0xB5908C] = 3  # AudioToolbox: connect the modem's call audio on this board too
    if hashlib.sha256(data).hexdigest() != patched:
        raise ValueError("private cache hash mismatch")
    return data

def media_job(data):
    job = plistlib.loads(data)
    if (job.get("Label") != "com.apple.mediaserverd" or job.get("UserName") != "mobile"
            or job.get("ProgramArguments") != ["/usr/sbin/mediaserverd"] or "Program" in job):
        raise ValueError("unexpected mediaserverd plist")
    job["ProgramArguments"].insert(0, f"/{DATA}/start")
    job.setdefault("EnvironmentVariables", {}).update(
        DYLD_SHARED_CACHE_DIR=f"/{DATA}", DYLD_SHARED_REGION="private")
    return plistlib.dumps(job, fmt=plistlib.FMT_BINARY)

def add(archive, name, data, mode=0o644, owner=0):
    item = tarfile.TarInfo(name)
    item.size, item.mode = len(data), mode
    item.uid = item.gid = owner
    archive.addfile(item, io.BytesIO(data))

def hardware_files(archive, tmp, donor, stage):
    from . import bluetooth
    for name, content, mode in bluetooth.files(stage, donor, tmp / "radio"):
        add(archive, name, content, mode)

    root = donor / "Library/Audio/Tunings/D10/ButtonHaptics"
    for variant in (1, 2, 3):
        for click in ("SingleClick", "SecondClick"):
            for style in ("Normal", "Soft"):
                for channel in ("Haptic", "Audio"):
                    name = f"Variant{variant}.{click}.{style}/Down-{channel}.wav"
                    wav = (root / name).read_bytes()
                    if wav[:4] != b"RIFF" or wav[8:12] != b"WAVE" or len(wav) > 8192:
                        raise ValueError(f"bad waveform: {name}")
                    add(archive, f"{DATA}/ButtonHaptics/{name}", wav)
    # The player in Haptic.c has the names. Each wave has a header of 44 bytes.
    for shape in ("Micro", "Mini", "Full"):
        for tone in (80, 100, 125, 150, 200, 230, 270, 300):
            name = f"{shape}Tap_{tone:03d}Hz_Maggie_Ct_48kSPS.wav"
            wav = (donor / "Library/Audio/Tunings/D10/Haptics" / name).read_bytes()
            if wav[:4] != b"RIFF" or wav[36:40] != b"data" or len(wav) > 8192:
                raise ValueError(f"bad waveform: {name}")
            add(archive, f"{DATA}/Haptics/{name}", wav)
    folder = "Library/MobileSubstrate/DynamicLibraries"
    for source, lib in (("haptics", "SkeuseHaptics"), ("siri", "SkeuseSiri")):
        source = HERE.parents[1] / source
        subprocess.run(["bash", str(source / "build.sh")], cwd=tmp, check=True)
        add(archive, f"{folder}/{lib}.dylib", (tmp / f"{lib}.dylib").read_bytes(), 0o755)
        add(archive, f"{folder}/{lib}.plist", (source / f"{lib}.plist").read_bytes())
    add(archive, "usr/libexec/skeuse-heartbeat", (tmp / "heartbeat").read_bytes(), 0o755)
    add(archive, "usr/libexec/skeuse-watch-ui", (HERE / "watch-ui").read_bytes(), 0o755)
    add(archive, "usr/libexec/skeuse-recover-ui", (HERE / "recover-ui").read_bytes(), 0o755)
    add(archive, "usr/libexec/skeuse-sleepwatch", (tmp / "sleepwatch").read_bytes(), 0o755)
    for plist in ("com.skeuse.sleepwatch.plist", "com.skeuse.uihealth.plist", "com.skeuse.homebtn.plist"):
        add(archive, f"System/Library/LaunchDaemons/{plist}", (HERE / plist).read_bytes())
    add(archive, "usr/libexec/skeuse_homebtn", (tmp / "skeuse_homebtn").read_bytes(), 0o755)
    lib = "libSkeuSECompat.dylib"
    subprocess.run(["bash", str(HERE.parents[1] / "compat" / "build_compat.sh"), str((tmp / lib).resolve())], check=True)
    add(archive, f"usr/lib/{lib}", (tmp / lib).read_bytes(), 0o755)

def build(stage, donor, output):
    for root, version in ((stage, "10B350"), (donor, "14D27")):
        info = plistlib.loads((root / "System/Library/CoreServices/SystemVersion.plist").read_bytes())
        if info.get("ProductBuildVersion") != version:
            raise ValueError(f"expected {version} at {root}")
    if not (stage / "System/Library/CoreServices/SpringBoard.app/D10AP.plist").is_file():
        raise ValueError("D10 staging incomplete")
    original = checked(stage / MEDIA, "b594508cdce8f5d4eb0d27cc468ed303c975659587bdaa75f50cd741673adc29")
    resources = {name: checked(donor / ISP / name, digest) for name, digest in RESOURCES.items()}
    with tempfile.TemporaryDirectory(dir=output.parent) as directory:
        tmp = Path(directory)
        (tmp / "VirtualAudio").write_bytes(audio_plugin(stage / AUDIO))
        subprocess.run(["bash", str(HERE / "build.sh")], cwd=tmp,
                       env=dict(os.environ, PYTHON=sys.executable), check=True)
        with tarfile.open(tmp / "overlay.tar", "w") as archive:
            for name, data in resources.items():
                add(archive, f"{ISP}/{name}", data)
            add(archive, f"{DATA}/{Path(CACHE).name}", camera_cache(stage / CACHE))
            add(archive, f"{DATA}/speaker.state", bytes(16384), 0o600, 501)
            for binary in ("h9stream", "Level", "start"):
                add(archive, f"{DATA}/{binary}", (tmp / binary).read_bytes(), 0o755)
            add(archive, "usr/lib/libSkeuseSpeaker.dylib", (tmp / "Gain").read_bytes(), 0o755)
            add(archive, "usr/lib/libSkeuseFairPlay.dylib", (tmp / "FairPlay").read_bytes(), 0o755)
            add(archive, AUDIO, (tmp / "VirtualAudio").read_bytes(), 0o755)
            add(archive, SPEECH, speech_tuning(stage / SPEECH))
            for name in SPEAKER:
                add(archive, name, speaker_tuning(stage / name))
            plugin = "HDISP.mediacapture"
            add(archive, f"System/Library/MediaCapture/{plugin}", (tmp / plugin).read_bytes(), 0o755)
            add(archive, "Library/LaunchDaemons/com.skeuse.speakerlevel.plist", (HERE / "level.plist").read_bytes())
            add(archive, f"{DATA}/mediaserverd.before-d10", original)
            add(archive, MEDIA, media_job(original))
            hardware_files(archive, tmp, donor, stage)
        output.hardlink_to(tmp / "overlay.tar")
