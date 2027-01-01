"""Copies the history of this Mac's Messages app to iOS 6, over the cable, and removes it from there again.

iOS 6 can't get it from iCloud: Messages in iCloud needs iOS 11.4. So mac_messages.py reads it from the Mac, and with iOS 6's
own SQLite the scripts in the folder messages add it to the iPhone's messages. The phone keeps working during that."""
from concurrent.futures import ThreadPoolExecutor
import contextlib
try:
    import fcntl
except ImportError:  # Windows
    fcntl = None
import os
from pathlib import Path
import re
import shlex
import subprocess
import tarfile
import tempfile
import time

try:
    from . import cellular_switch, jailbreak, mac_messages, ramdisk
except ImportError:
    import cellular_switch, jailbreak, mac_messages, ramdisk

SOURCES = Path(__file__).resolve().parent / "messages"
PHONE = "/private/var/mobile/Library/SMS"
# On the iPhone. What has arrived there is still used after an interruption. iOS 6 empties /private/var/tmp when it starts.
HERE = "/private/var/mobile/Library/skeuse-messages"
MARK = f"{HERE}/changing"  # is there as long as a change isn't complete
KEPT = f"{HERE}/before.db"
MOST = 150 * 10 ** 6  # bytes. With more than 200 MB, iOS 6 says that there is no more space for messages
SPARE = 2 * 10 ** 6  # kilobytes that stay free on the iPhone
LARGEST = 100 * 10 ** 6  # bytes of a file that is sent as it is
# iOS 6 makes the index for searching messages anew when its list of changes is missing. It orders that itself in the same way.
CHANGES = "/private/var/mobile/Library/Spotlight/com.apple.MobileSMS/updates.SMSSearch.spotlight"
INDEXER = "/System/Library/PrivateFrameworks/Search.framework/AppIndexer com.apple.MobileSMS SMSSearch"
# Large pictures of the animated ones that somebody has looked at. iOS 6 makes them anew, too.
PREVIEWS = "/private/var/mobile/Library/Caches/com.apple.MobileSMS/ExtendedPreviews"
ACCOUNTS = "/private/var/mobile/Library/Preferences/com.apple.imservice.iMessage.plist"
BATCH, BATCH_SIZE = 100, 300 * 10 ** 6  # files that are converted and sent together, and the bytes that they have on the Mac
RANGES = (("Everything", None), ("The last year", 365), ("The last 30 days", 30))
FULL_ACCESS = "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"
NO_ACCESS = """
macOS doesn't let the Terminal read your messages yet. In the settings that open
now (Privacy & Security > Full Disk Access), turn on Terminal. Let macOS quit it
if it asks, and then start this again. When the messages are copied, you can
turn that off again."""
NO_ACCOUNT = """
There is no iMessage account on the iPhone yet. Without one, iOS 6 hides
iMessage conversations. It's best to turn on iMessage first, in Settings >
Messages on the iPhone, and then to start this again."""
NO_SPACE = """
iOS 6 can't hold more messages. To get the newest ones, first remove the copied
ones (2), and then copy again."""
# What convert makes of a kind of file: the ending, Apple's name for the type, and the one that everybody uses.
MADE = {
    "picture": ("jpg", "public.jpeg", "image/jpeg"),
    "gif": ("gif", "com.compuserve.gif", "image/gif"),
    "video": ("mov", "com.apple.quicktime-movie", "video/quicktime"),
    "audio": ("m4a", "com.apple.m4a-audio", "audio/x-m4a"),
}
AS_IT_IS = "same"  # the ending on the way for all others

class _Phone:
    """Runs commands on the iPhone as mobile. The messages belong to that user, and root isn't needed for them."""

    def __init__(self, run):
        self.run = run

    def __call__(self, command, **options):
        result = self.run(f"su mobile -c {shlex.quote(command)}", **options)
        if result.returncode:
            reason = result.stderr.decode("utf-8", "replace").strip() or f"error {result.returncode}"
            raise ValueError(f"the iPhone couldn't do its part ({reason})")
        return result.stdout.decode("utf-8", "replace")

    def send(self, path, name):
        """The old file stays as it is, a run whose cable was pulled may still be using it."""
        with path.open("rb") as stream:
            self(f"cat > {HERE}/new.{name} && mv {HERE}/new.{name} {HERE}/{name}", stdin=stream,
                 timeout=120 + path.stat().st_size // 10 ** 6)

    def has(self, path, word=None):
        """Whether this is there, and the word in it if it's a file."""
        return bool(self(f"grep -q -s {word} {path} && echo yes || true" if word else f"[ ! -e {path} ] || echo yes").strip())

    def sql(self, script, copy="-"):
        """Runs one of the scripts, see sql.c. Returns its rows."""
        result = self.run(f"su mobile -c '{HERE}/sql {PHONE}/sms.db {copy} {HERE}/{script}'", timeout=3600)
        rows = [line.split("\t") for line in result.stdout.decode("utf-8", "replace").splitlines()]
        if result.returncode or not rows:
            reason = rows[-1][-1] if rows and rows[-1][0] == "stop" else result.stderr.decode("utf-8", "replace").strip()
            raise ValueError(f"the messages on the iPhone can't be changed ({reason or f'error {result.returncode}'})")
        return rows

def _build(folder):
    result = subprocess.run(["/bin/bash", str(SOURCES / "build.sh")], cwd=folder, capture_output=True)
    if result.returncode:
        raise ValueError(f"the programs for this can't be built:\n{result.stderr.decode('utf-8', 'replace').strip()}")

def _allowed(folder, log):
    """Whether macOS lets us read the messages. If it doesn't, this says what to do."""
    try:
        mac_messages.open_history(folder).close()
    except mac_messages.NoAccess:
        log(NO_ACCESS)
        subprocess.run(["/usr/bin/open", FULL_ACCESS], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return False
    return True

def _prepare(phone, tools):
    """Brings our program to the iPhone. Returns the rows about what is there."""
    phone(f"mkdir -p {HERE}/files && chmod 700 {HERE} && rm -rf {HERE}/new {HERE}/copy.db")
    if not phone.has(f"{PHONE}/sms.db"):
        raise ValueError("open the app Messages on the iPhone once, then start this again")
    for path in (tools / "sql", *SOURCES.glob("*.sql")):
        phone.send(path, path.name)
    phone(f"chmod 700 {HERE}/sql")
    return _checked(phone, phone.sql("look.sql"), "there is a mistake in the iPhone's messages, so nothing was changed now")

def _checked(phone, rows, mistake):
    if ["ok"] not in rows:
        if phone.has(KEPT):
            mistake += f". A copy from before the last change is {KEPT} on the iPhone"
        else:
            _leave(phone)
        raise ValueError(mistake)
    return rows

def _leave(phone):
    """Removes our folder from the iPhone. Files from an interrupted run stay for the next one."""
    phone(f"rmdir {HERE}/files 2>/dev/null && rm -rf {HERE} || true")

def _number(number, one, many):
    return f"{number:,} {one if number == 1 else many}"

def _size(size):
    return f"{size / 10 ** 9:.1f} GB" if size >= 10 ** 9 else f"{max(size / 10 ** 6, 1):.0f} MB"

def _choose(copy, again, hidden, ask, log):
    """Asks how much to copy. Returns the time from when on, and whether the files should come along. None if nothing should."""
    now = int(time.time()) - mac_messages.EPOCH
    starts = [now - days * 86400 if days else 0 for _, days in RANGES]
    counts = [mac_messages.count(copy, start) for start in starts]
    log("\nThis is on the Mac and not yet on the iPhone:")
    for number, ((name, _), (messages, files, size)) in enumerate(zip(RANGES, counts), 1):
        log(f"  {number}) {name}: {_number(messages, 'message', 'messages')}"
            + (f", with {_number(files, 'file', 'files')} ({_size(size)})" if files else ""))
    missing = copy.execute("SELECT COUNT(*) FROM files WHERE source IS NULL AND id IN "
                           "(SELECT file FROM parts JOIN messages ON messages.id = message)").fetchone()[0]
    if missing:
        log(f"{_number(missing, 'more file is', 'more files are')} only in iCloud, not on this Mac.\n"
            "A note like [Photo] will be in its place.")
    if again:
        log("If you deleted copied messages on the iPhone, they come along again.")
    if hidden:
        log(NO_ACCOUNT)
    answer = ask(f"Copy what? Choose 1-{len(RANGES)} (Return copies nothing): ")
    if answer not in map(str, range(1, len(RANGES) + 1)):
        return None
    choice = int(answer) - 1
    with_files = bool(counts[choice][1]) and ask(
        "Pictures, videos and other files, too? They get smaller on the way. [Y/n]: ").lower() not in ("n", "no")
    return starts[choice], with_files

def _path(guid, name):
    """The place of a file in the folder Attachments. iOS 6 spreads them over many folders like this."""
    spot = sum(guid.encode()) & 0xff
    return f"{spot:02x}/{spot & 15:02d}/{guid}/{name}"

def _name(name, ending=None):
    """A file's name without anything that could be more than a name."""
    stem, dot, old = name.rpartition(".")
    if not dot:
        stem, old = old, ""
    clean = [re.sub(r"[\x00-\x1f\x7f/:\\]", "_", part).strip(" .")[:length] for part, length in ((stem, 60), (ending or old, 20))]
    return ".".join(part for part in (clean[0] or "file", clean[1]) if part)

def _note(copy, number, sent):
    """Writes down for iOS 6 where a file is that has arrived under this name."""
    guid, kind, name, uti, mime = copy.execute("SELECT guid, kind, name, uti, mime FROM files WHERE id = ?", (number,)).fetchone()
    ending = None
    if not sent.endswith(f".{AS_IT_IS}"):
        ending, uti, mime = MADE[kind]
    copy.execute("UPDATE files SET sent = ?, path = ?, uti = ?, mime = ? WHERE id = ?",
                 (sent, _path(guid, _name(name, ending)), uti, mime, number))

def _convert(tool, folder, file):
    """Makes one file ready for iOS 6. Returns the name for the way there and the path. None if iOS 6 couldn't open it, or if
    macOS has just removed it."""
    number, guid, kind, source, mime = file
    if kind in MADE:
        target = folder / f"{guid}.{MADE[kind][0]}"
        try:
            made = not subprocess.run([str(tool), kind, source, str(target)], stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                      stderr=subprocess.DEVNULL, timeout=1800).returncode
        except subprocess.TimeoutExpired:
            made = False
        if made:
            return number, target.name, target
        if not mime.startswith("audio/amr"):  # old phones recorded that, and iOS 6 still plays it
            return None
    target = folder / f"{guid}.{AS_IT_IS}"
    try:
        if os.path.getsize(source) > LARGEST or subprocess.run(["/bin/cp", "-c", source, str(target)], capture_output=True).returncode:
            return None
    except OSError:
        return None
    return number, target.name, target

def _batches(files):
    """The files in groups, with their sizes at the end of each one."""
    batch, total = [], 0
    for *file, size in files:
        if batch and (len(batch) == BATCH or total + size > BATCH_SIZE):
            yield batch
            batch, total = [], 0
        batch.append(tuple(file))
        total += size
    if batch:
        yield batch

def _send(phone, files):
    """Sends the files in one go. An interrupted one doesn't count. Returns the kilobytes that are free after that."""
    with tempfile.TemporaryFile() as stream:
        with tarfile.open(fileobj=stream, mode="w", format=tarfile.GNU_FORMAT) as tar:
            for _, name, path in files:
                with path.open("rb") as content:
                    info = tarfile.TarInfo(name)
                    info.size, info.mode = os.fstat(content.fileno()).st_size, 0o600
                    tar.addfile(info, content)
        size = stream.tell()
        stream.seek(0)
        phone(f"cd {HERE} && rm -rf new && mkdir new && tar -xf - -C new && mv new/* files/", stdin=stream, timeout=120 + size // 10 ** 6)
    return _free(phone)

def _free(phone):
    return int(phone(f"df -k {HERE} | tail -n 1").split()[3])

def _files(phone, copy, tools, log):
    """Brings the files to the iPhone, the newest ones first. Returns how many couldn't be converted and how many didn't fit."""
    there = {name.rpartition(".")[0]: name for name in phone(f"ls {HERE}/files").split()}
    files = copy.execute("SELECT id, guid, kind, source, mime, size FROM files WHERE source IS NOT NULL ORDER BY id DESC").fetchall()
    for number, guid, *_ in files:
        if guid in there:
            _note(copy, number, there[guid])
    files = [file for file in files if file[1] not in there]
    done, failed = 0, 0
    if files and _free(phone) <= SPARE:
        return 0, len(files)
    workers = ThreadPoolExecutor(max(1, min(4, (os.cpu_count() or 2) // 2)))
    try:
        for batch in _batches(files):
            log(f"Pictures and other files: {done:,} of {len(files):,}")
            with tempfile.TemporaryDirectory(dir=tools) as folder:
                ready = [file for file in workers.map(lambda file: _convert(tools / "convert", Path(folder), file), batch) if file]
                free = _send(phone, ready) if ready else SPARE + 1
            for number, name, _ in ready:
                _note(copy, number, name)
            done += len(batch)
            failed += len(batch) - len(ready)
            if free <= SPARE:
                break
    finally:
        workers.shutdown(cancel_futures=True)
    return failed, len(files) - done

def _copied(rows):
    return next(int(row[1]) for row in rows if row[0] == "copied")

def _groups(rows):
    """Who is in each group on the iPhone."""
    groups = {}
    for _, guid, person in (row for row in rows if row[0] == "member" and len(row) == 3):
        groups.setdefault(guid, set()).add(person)
    return groups

def _change(phone, run, script, copy="-"):
    """Changes the messages with one of the scripts. Returns how many copied ones there are now. If the cable is pulled in
    the meantime, the script does its work all the same. The mark tells the next run that the rest is missing."""
    phone(f"touch {MARK}; sync")
    rows = _checked(phone, phone.sql(script, copy), "iOS 6 found a mistake in its messages")
    run("killall MobileSMS")  # it has the old list in memory
    phone(f"rm -rf {CHANGES} {PREVIEWS}; nohup {INDEXER} > /dev/null 2>&1 < /dev/null &")
    # What the iPhone has only just written would be lost if it were forced off.
    run(f"[ ! -x {cellular_switch.POWEROFF} ] || {cellular_switch.POWEROFF} save; sync")
    phone(f"rm -rf {HERE}")
    return _copied(rows)

def _copy(run, rows, folder, tools, ask, log):
    phone, before, groups = _Phone(run), _copied(rows), _groups(rows)
    log("\nReading the messages on this Mac...")
    services = {name: service for service, _, name in (guid.partition(";+;") for guid in groups)}
    copy, _ = mac_messages.read(folder, tools / "copy.db", services)
    mac_messages.leave_out(copy, [row[1] for row in rows if row[0] == "message"])
    choice = rest = None
    if mac_messages.count(copy)[0]:
        hidden = mac_messages.has_service(copy, "iMessage") and not phone.has(ACCOUNTS, "LoginAs")
        choice = _choose(copy, before > 0, hidden, ask, log)
    else:
        log("\nEverything that this Mac has is on the iPhone already.")
        # What somebody writes to a group on the iPhone goes to those who are in it there.
        if any(groups.get(guid, people) != people for guid, people in mac_messages.members(copy).items()):
            rest = "But there are other people in some groups now. Changing that..."
    if phone.has(MARK):
        rest = "Completing the last run..."
    if not choice and not rest:
        _leave(phone)
        return False
    since, with_files = choice or (float("inf"), False)
    size = int(phone(f"stat -c %s {PHONE}/sms.db"))
    too_many = mac_messages.shorten(copy, since, MOST - size)
    failed = full = 0
    if with_files:
        failed, full = _files(phone, copy, tools, log)
    mac_messages.finish(copy)
    copy.close()
    log("Adding the messages. Please leave the iPhone alone until that's done..." if choice else rest)
    phone.send(tools / "copy.db", "copy.db")
    added = _change(phone, run, "copy.sql", f"{HERE}/copy.db") - before
    if too_many and not added:
        log(NO_SPACE)
        return True
    log(f"\nDone. {_number(added, 'message is', 'messages are')} on the iPhone now." if choice else "\nDone.")
    if too_many:
        log(f"The oldest {too_many:,} stay on the Mac, iOS 6 can't hold more.")
    if full:
        log(f"{_number(full, 'file stays', 'files stay')} on the Mac, because the iPhone is almost full.")
    if failed:
        log(f"{_number(failed, 'file', 'files')} couldn't be converted for iOS 6.")
    return True

def _remove(run, log):
    log("Removing them. Please leave the iPhone alone until that's done...")
    _change(_Phone(run), run, "remove.sql")
    log("\nDone. The iPhone only has its own messages now.")

@contextlib.contextmanager
def _alone():
    """Two of these at once, in two windows, would take each other's files away on the iPhone."""
    with (Path(tempfile.gettempdir()) / "retrora1n-messages").open("w") as mark:
        try:
            fcntl.flock(mark, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise ValueError("this is already running in another window. Let it finish there, or close that window") from None
        yield

def start(cache, ask, offline=False, log=print, key=None, folder=mac_messages.FOLDER):
    """Asks what to do and does it. Returns whether something was changed on the iPhone."""
    log("  1) Copy this Mac's messages to the iPhone\n"
        "  2) Remove the copied messages from the iPhone again")
    choice = ask("Choose 1-2 (Return changes nothing): ")
    if choice not in ("1", "2"):
        return False
    with _alone(), tempfile.TemporaryDirectory() as scratch:
        tools = Path(scratch)
        if choice == "1" and not _allowed(folder, log):
            return False
        _build(tools)
        kit = ramdisk.prepare_kit(cache, offline=offline, log=log)
        with jailbreak.shell(kit, cellular_switch.SSH, key) as run:
            cellular_switch.wait_until_ready(kit, run, log)
            rows = _prepare(_Phone(run), tools)
            if choice == "1":
                return _copy(run, rows, folder, tools, ask, log)
            if not _copied(rows) and not _Phone(run).has(MARK):
                _Phone(run)(f"rm -rf {HERE}")
                log("\nThere are no copied messages on the iPhone.")
                return False
            _remove(run, log)
    return True
