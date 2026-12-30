#!/usr/bin/env python3
import argparse
from contextlib import contextmanager
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
from zipfile import BadZipFile

TOOLS = Path(__file__).resolve().parent / "tools"
sys.path.insert(0, str(TOOLS))
import cellular_switch
import device
import extras
import firmware
import guide
import hardware as board
import image
import jailbreak
import kernel
import phone_files
import ramdisk
import sources
import tweaks

STOCK_HASH = "b1f0a0b7f96ec5639db532409bbd481a6afff32b23d6c2c9de818ced99debbb4"
DEFAULT_OUTPUT = Path("out/D10-unsigned.ipsw")

@contextmanager
def mounted(dmg, *, owners):
    mount = Path(tempfile.mkdtemp(prefix="d10-mount-"))
    try:
        subprocess.run(["hdiutil", "attach", "-readonly", "-nobrowse",
                        "-owners", "on" if owners else "off",
                        "-mountpoint", mount, dmg], check=True)
        try:
            yield mount
        finally:
            if subprocess.run(["hdiutil", "detach", mount]).returncode != 0:
                subprocess.run(["hdiutil", "detach", "-force", mount])
    finally:
        if not mount.is_mount():
            mount.rmdir()

def volumes(inputs, stock, donor, output, release, ipsw, cellular, chosen, packages):
    with mounted(stock, owners=True) as original, mounted(donor, owners=False) as hardware:
        board.configure(inputs, original, hardware, release, ipsw, cellular, chosen, packages)
        subprocess.run([
            sys.executable, "-B", TOOLS / "build_flash_image.py",
            "--stock-mount", original, "--staging", inputs / "stage_d10",
            "--owners", inputs / "owners_d10.json", "--d10-donor", hardware,
            "--out", output,
        ], check=True)

def build(cache, offline, output, cellular=False, chosen=frozenset(extras.KEYS)):
    if sys.platform != "darwin" or sys.version_info < (3, 10):
        raise ValueError("macOS with Python 3.10+ required")
    for tool in ("xcrun", "codesign", "hdiutil"):
        if not shutil.which(tool):
            raise ValueError(f"missing tool: {tool}")
    if output.exists() or output.is_symlink():
        raise FileExistsError(f"already exists: {output}")
    if output.is_relative_to(cache.resolve()):
        raise ValueError("output path cannot be inside cache dir")
    output.parent.mkdir(parents=True, exist_ok=True)
    if shutil.disk_usage(output.parent).free < 20 * 1024**3:
        raise ValueError("need at least 20 GiB free")
    packages = tweaks.fetch(cache, offline, extras.packages(chosen))
    ipsw, member = firmware.D10.obtain(cache, offline)
    with tempfile.TemporaryDirectory(dir=output.parent) as folder:
        work = Path(folder)
        release, metadata = sources.prepare(cache, offline, work / "dependencies")
        stock = work / "stock.dmg"
        sources.stock_image(*firmware.IOS6.obtain(cache, offline), metadata, stock)
        with stock.open("rb") as src:
            if firmware.digest(src).hex() != STOCK_HASH:
                raise ValueError("unexpected iOS 6 rootfs image")
        donor = work / "donor.dmg"
        sources.unpack(ipsw, member, donor)
        volumes(work, stock, donor, work / "volumes", release, ipsw, cellular, chosen, packages)
        system = work / "system.dmg"
        image.build_os_dmg(work, system, work / "volumes")
        print("Patching D10 kernelcache...", flush=True)
        patched = kernel.build(ipsw)
        candidate = work / "unsigned.ipsw"
        firmware.package(ipsw, member, system, patched, candidate)
        with candidate.open("rb") as src:
            checksum = firmware.digest(src).hex()
        os.link(candidate, output)
        print(f"Built {output}\nSHA-256: {checksum}")
        if tweaks.skipped:
            missing = extras.titles(tweaks.skipped) or tweaks.skipped
            print(f"WARNING: this build is without {', '.join(missing)}. The reason is further up.")

def check(path):
    kind = firmware.check_archive(path)
    if kind == "patched":
        print("D10AP/D101AP / 14D27 — IPSW OK (patched kernel + rootfs).")
    else:
        print("D10AP/D101AP / 14D27 — stock unpatched kernel (cannot install/boot).")
    return kind

def ask(question):
    try:
        return input(question).strip()
    except EOFError:
        return ""

def save(cache, saves, offline=False, without_key=False, log=print):
    if not without_key:
        try:
            jailbreak.save(cache, saves, offline, log)
            return
        except jailbreak.Failed:
            log("\nThe jailbreak didn't work. The activation certificate and the modem ticket can\n"
                "also be saved without it, but not the device key.")
            if ask("Save the other two now? [y/N]: ").lower() not in ("y", "yes"):
                raise
            device.renew_dfu(log)
    ramdisk.save(cache, saves, offline, log)

def confirm_erase(archive):
    print()
    print("WARNING: ERASES ALL DATA on the connected iPhone 7 (iPhone9,1 / iPhone9,3).")
    print(f"IPSW: {archive}")
    if ask("Type ERASE to continue (Enter cancels): ") != "ERASE":
        raise ValueError("cancelled")

def file_chooser(saves, log):
    """Gives a function that loads the saved files of the phone in DFU mode.

    It asks before going on without them, and then only accepts this one phone."""
    chosen = {}

    def choose(ecid):
        if not chosen:
            files, gaps = phone_files.load(saves, ecid)
            if not any(path == phone_files.IDENTITY_TARGET for path, *_ in files):
                log("This phone's device key isn't saved. Push notifications and iMessage can't work without it,\n"
                    "and only stock iOS 15 has it.")
            if gaps:
                log(f"\nThis phone's files in {saves}:")
                for part, use in phone_files.NEEDED.items():
                    log(f"  {part}: " + (f"{gaps[part]}, {use} won't work without it" if part in gaps else "found"))
                log("Only stock iOS 15 has them, see the README.")
                if ask("Continue without? [y/N]: ").lower() not in ("y", "yes"):
                    raise ValueError("cancelled, nothing on the phone was changed. "
                                     "To restart it, hold Power + Volume Down for about 10 seconds")
            chosen[ecid] = files
        if ecid not in chosen:
            raise ValueError("this is a different phone than before, nothing on it was changed")
        return chosen[ecid]
    return choose

def install(cache, archive, saves, offline=False, log=print):
    archive = Path(archive)
    if not archive.is_file():
        raise FileNotFoundError(f"IPSW not found: {archive}")
    if firmware.check_archive(archive) != "patched":
        raise ValueError("stock kernel IPSW; build the patched IPSW first")
    if not any(path.is_dir() for path in saves.glob("*")):
        log("No saved phone files yet. Siri and cellular need them, and only stock iOS 15 has them.\n"
            "Save them first: option 4 in the menu, or python3 build.py save")
    confirm_erase(archive)
    sources.ensure_runtime(cache, offline)
    ramdisk.prepare_kit(cache, offline, log)
    choose = file_chooser(saves, log)
    files = device.restore(cache, archive, log=log, offline=offline, check=choose)
    try:
        ramdisk.rebuild_var(cache, archive, choose, offline=offline, log=log)
    except (Exception, KeyboardInterrupt):
        log("\niOS 6 is installed, but its storage isn't ready yet. Install again, or only repeat this part with:\n"
            f"  python3 build.py fix-var {shlex.quote(str(archive))}")
        raise
    log("Done. Enter DFU and run boot.")
    return files

def fix_var(cache, archive, saves, offline=False, log=print):
    archive = Path(archive)
    if not archive.is_file():
        raise FileNotFoundError(f"IPSW not found: {archive}")
    confirm_erase(archive)
    ramdisk.rebuild_var(cache, archive, file_chooser(saves, log), offline=offline, log=log)
    log("Done. Enter DFU and run boot.")

def boot(cache, offline=False, log=print):
    sources.ensure_runtime(cache, offline)
    return device.boot(cache, log=log, offline=offline)

def cellular(cache, offline=False, log=print):
    if cellular_switch.switch(cache, ask, offline, log):
        boot(cache, offline, log)

def fetch(cache, offline=False, chosen=frozenset(extras.KEYS)):
    for source in (firmware.IOS6, firmware.D10):
        source.obtain(cache, offline)
    with tempfile.TemporaryDirectory() as folder:
        sources.prepare(cache, offline, Path(folder) / "dependencies")
    sources.ensure_runtime(cache, offline)
    device.prepare_turdus(cache, offline)
    ramdisk.prepare_kit(cache, offline, print)
    jailbreak.prepare(cache, offline)
    tweaks.fetch(cache, offline, extras.packages(chosen))
    print("Cache ready.")

def extra_keys(text):
    try:
        return extras.parse(text)
    except ValueError as error:
        raise argparse.ArgumentTypeError(error) from None

def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("action", choices=("help", "fetch", "build", "check", "save", "install", "fix-var", "boot",
                                           "cellular"),
                        help="help explains every step")
    parser.add_argument("archive", nargs="?", type=Path)
    parser.add_argument("--inputs", type=Path, default=Path("inputs"))
    parser.add_argument("--cache", type=Path)
    parser.add_argument("--offline", action="store_true")
    parser.add_argument("--out", type=Path, default=DEFAULT_OUTPUT)
    parser.add_argument("--cellular", action="store_true", help="build with experimental cellular support")
    parser.add_argument("--without-key", action="store_true",
                        help="save without the jailbreak, the device key can't be saved then")
    parser.add_argument("--extras", type=extra_keys, metavar="LIST",
                        help=f"extra apps and features: all (default), none, or a list of {', '.join(extras.KEYS)}")
    args = parser.parse_args(argv)
    if args.action == "boot" and args.archive:
        parser.error("boot does not take an archive path")
    if args.cellular and args.action != "build":
        parser.error("--cellular is only for build")
    if args.without_key and args.action != "save":
        parser.error("--without-key is only for save")
    if args.extras is not None and args.action not in ("fetch", "build"):
        parser.error("--extras is only for fetch and build")
    if args.action in ("help", "fetch", "build", "save", "cellular") and args.archive:
        parser.error("archive path is only for check, install, or fix-var")
    if args.action in ("install", "fix-var") and args.archive is None and args.out == DEFAULT_OUTPUT:
        if any(p.is_file() and p.suffix.lower() == ".ipsw" and p != DEFAULT_OUTPUT
               for p in DEFAULT_OUTPUT.parent.glob("*")):
            parser.error("multiple IPSWs in out/; pass the archive path explicitly")
    archive = args.archive or args.out
    cache = (args.cache or args.inputs.resolve() / "ipsw").resolve()
    saves = args.inputs.resolve() / "phone"
    chosen = extras.parse("all") if args.extras is None else args.extras
    os.umask(0o077)
    if args.action == "help":
        print(guide.text())
    elif args.action == "check":
        check(archive)
    elif args.action == "fetch":
        fetch(cache, args.offline, chosen)
    elif args.action == "build":
        build(cache, args.offline, args.out.absolute(), args.cellular, chosen)
    elif args.action == "install":
        install(cache, archive.absolute(), saves, args.offline)
    elif args.action == "fix-var":
        fix_var(cache, archive.absolute(), saves, args.offline)
    elif args.action == "save":
        save(cache, saves, args.offline, args.without_key)
    elif args.action == "cellular":
        cellular(cache, args.offline)
    else:
        boot(cache, args.offline)

if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, RuntimeError, ImportError, tarfile.TarError,
            BadZipFile, subprocess.SubprocessError) as error:
        sys.exit(f"error: {error}")
    except KeyboardInterrupt:
        sys.exit("\ninterrupted.")
