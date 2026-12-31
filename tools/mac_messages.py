"""Reads the history of this Mac's Messages app and writes a copy of it that iOS 6 can take over.

Both keep their messages in an SQLite database, but iOS 6's is a much older one. What it can't show stays behind: reactions,
stickers, messages of apps, and lines like "Anna left the conversation". The Mac's own file is only read."""
import mimetypes
from pathlib import Path
import re
import sqlite3
import struct
import time

FOLDER = Path("~/Library/Messages").expanduser()
EPOCH = 978307200  # Apple counts the seconds from 2001
FILE = "\ufffc"  # stands for a file in the text of a message
LONGEST = 20000  # characters. iOS 6 lays out the whole text of a message at once
GROUP, PERSON = 43, 45  # Apple's numbers for the two kinds of conversations
JUNK = 2  # in chat.is_filtered. 1 is only an unknown sender
REACTIONS = 1000  # from here on, associated_message_type is a sticker or a reaction
FILTERED = re.compile(r"\((?:smsfp|smsft\w*|filtered)\)$")  # what macOS appends to numbers that its filter has sorted out
KINDS = {"image": "picture", "video": "video", "audio": "audio"}
NOTES = {"picture": "[Photo]", "gif": "[Photo]", "video": "[Video]", "audio": "[Audio message]"}  # for a file that isn't copied
OTHER_TYPES = {".heic": "image/heic", ".heif": "image/heif", ".webp": "image/webp", ".avif": "image/avif", ".jxl": "image/jxl",
               ".caf": "audio/x-caf", ".amr": "audio/amr", ".m4a": "audio/mp4", ".mov": "video/quicktime", ".vcf": "text/vcard"}

COPY = """
CREATE TABLE people (id INTEGER PRIMARY KEY, name TEXT, service TEXT, country TEXT, original TEXT, UNIQUE (name, service));
CREATE TABLE talks (id INTEGER PRIMARY KEY, guid TEXT UNIQUE, style INTEGER, name TEXT, service TEXT, room TEXT);
CREATE TABLE members (talk INTEGER, person INTEGER, PRIMARY KEY (talk, person));
CREATE TABLE messages (id INTEGER PRIMARY KEY, talk INTEGER, person INTEGER, guid TEXT UNIQUE, text TEXT, body BLOB, subject TEXT,
                       service TEXT, date INTEGER, date_read INTEGER, date_delivered INTEGER, from_me INTEGER, read INTEGER);
CREATE TABLE files (id INTEGER PRIMARY KEY, guid TEXT UNIQUE, date INTEGER, from_me INTEGER, path TEXT, uti TEXT, mime TEXT,
                    source TEXT, kind TEXT, name TEXT, size INTEGER, sent TEXT);
CREATE TABLE parts (message INTEGER, position INTEGER, file INTEGER, PRIMARY KEY (message, position));
CREATE TABLE made (now INTEGER);
"""

class NoAccess(ValueError):
    """macOS doesn't let this program read the messages."""

class _Archive:
    """Writes a text with attributes like Apple's NSArchiver, which is what iOS 6 reads. Every word, class and object
    gets a number when it comes for the first time. After that there is only the number."""

    def __init__(self):
        self.data = bytearray(b"\x04\x0bstreamtyped\x81\xe8\x03")
        self.words, self.objects = {}, {}

    def number(self, value):
        if -110 <= value < 128:
            self.data += struct.pack("<b", value)
        elif -0x8000 <= value < 0x8000:
            self.data += b"\x81" + struct.pack("<h", value)
        else:
            self.data += b"\x82" + struct.pack("<i", value)

    def _known(self, table, key):
        if key in table:
            self.number(table[key] - 110)
            return True
        table[key] = len(table)
        self.data += b"\x84"
        return False

    def word(self, text):
        if not self._known(self.words, text):
            self.number(len(text))
            self.data += text.encode()

    def begin(self, key, *classes):
        """Starts an object and returns True, or refers to the one that is there already and returns False."""
        self.word("@")
        if self._known(self.objects, key):
            return False
        for name, version in classes:
            if self._known(self.objects, (name,)):
                return True
            self.word(name)
            self.number(version)
        self.data += b"\x85"  # nothing above the last class
        return True

    def end(self):
        self.data += b"\x86"

    def string(self, text, key=None):
        if self.begin(key or object(), ("NSString", 1), ("NSObject", 0)):
            self.word("+")
            data = text.encode()
            self.number(len(data))
            self.data += data
            self.end()

    def integer(self, value):
        self.begin(object(), ("NSNumber", 0), ("NSValue", 0), ("NSObject", 0))
        self.word("*")
        if not self._known(self.objects, "type of integers"):
            self.word("i")
        self.word("i")
        self.number(value)
        self.end()

def body(parts):
    """The archived object for a message with files. A part is a pair of the text and the name of the file, or None."""
    archive = _Archive()
    archive.begin(object(), ("NSAttributedString", 0), ("NSObject", 0))
    archive.string("".join(text for text, _ in parts))
    for number, (text, file) in enumerate(parts):
        archive.word("iI")
        archive.number(number + 1)
        archive.number(len(text.encode("utf-16-le")) // 2)
        archive.begin(object(), ("NSDictionary", 0), ("NSObject", 0))
        archive.word("i")
        archive.number(2 if file else 1)
        if file:
            archive.string("__kIMFileTransferGUIDAttributeName", "file")
            archive.string(file)
        archive.string("__kIMMessagePartAttributeName", "part")
        archive.integer(number)
        archive.end()
    archive.end()
    return bytes(archive.data)

def body_text(data):
    """The text in such an object of the Mac. It's the first one in there, after the type + and its length."""
    start = data.find(b"\x84\x01+") + 3
    if start < 3 or not data.startswith(b"\x04\x0bstreamtyped"):
        return None
    size, start = data[start], start + 1
    if size in (0x81, 0x82):
        width = 2 if size == 0x81 else 4
        size, start = int.from_bytes(data[start:start + width], "little"), start + width
    text = data[start:start + size]
    return text.decode("utf-8", "replace") if len(text) == size else None

def open_history(folder=FOLDER):
    """Opens the Mac's messages, only for reading and all as they are at this moment."""
    path = folder / "chat.db"
    try:
        with path.open("rb"):
            pass
    except FileNotFoundError:
        raise ValueError("the Messages app on this Mac has no history. Open it and sign in first") from None
    except PermissionError:
        raise NoAccess("macOS doesn't let the Terminal read your messages") from None
    history = sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro", uri=True, isolation_level=None)
    history.text_factory = lambda data: data.decode("utf-8", "replace")
    history.row_factory = sqlite3.Row
    try:
        history.execute("BEGIN")
        history.execute("SELECT ROWID FROM message LIMIT 1").fetchone()
    except sqlite3.Error as error:
        history.close()
        raise ValueError(f"the history of the Messages app can't be read ({error})") from None
    return history

def _columns(history, table, names):
    """These columns for a SELECT. Older and newer versions of macOS don't have all of them."""
    there = {row["name"] for row in history.execute(f"PRAGMA table_info({table})")}
    return ", ".join(f"{table}.{name}" if name in there else f"NULL AS {name}" for name in names)

def _seconds(date):
    """Newer versions of macOS count in billionths of a second."""
    date = date or 0
    return date // 10 ** 9 if abs(date) > 10 ** 11 else date

def _address(name):
    """A number or mail address like iOS 6 writes it, and like it was if that's different."""
    name = FILTERED.sub("", (name or "").strip())
    return name.lower(), name if name != name.lower() else None

def _service(name):
    return "iMessage" if (name or "").lower().startswith("imessage") else "SMS"

def _file_type(name, mime):
    ending = Path(name).suffix.lower()
    return (mime or OTHER_TYPES.get(ending) or mimetypes.guess_type(name)[0] or "application/octet-stream").lower()

class _Reader:
    def __init__(self, history, folder, copy, there):
        self.history, self.folder, self.copy, self.left_out = history, folder, copy, 0
        self.talks, self.people = {}, {}
        self.handles = {row["ROWID"]: row for row in history.execute(
            f"SELECT handle.ROWID, {_columns(history, 'handle', ('id', 'country'))} FROM handle")}
        self.chats = {row["ROWID"]: row for row in history.execute(
            f"SELECT chat.ROWID, {_columns(history, 'chat', ('style', 'chat_identifier', 'is_filtered'))} FROM chat")}
        self.members = {}
        for chat, handle in history.execute("SELECT chat_id, handle_id FROM chat_handle_join ORDER BY ROWID"):
            self.members.setdefault(chat, []).append(handle)
        # A group is one conversation, even if it began with iMessage and goes on without. The last message tells what it is now.
        # But if the iPhone has it already, it stays what it is there, or it would become a second one.
        self.groups = {}
        for chat, service, _ in history.execute(
                "SELECT chat_id, service, MAX(date) AS last FROM message JOIN chat_message_join ON message_id = message.ROWID "
                "GROUP BY chat_id ORDER BY last"):
            name = self.name(chat)
            self.groups[name] = chat, there.get(name) or _service(service)

    def name(self, chat):
        row = self.chats.get(chat)
        return (row["chat_identifier"] or "").strip() if row else None

    def person(self, name, service, country=None):
        """The number of a person in the copy, None for someone that iOS 6 can't show."""
        name, original = _address(name)
        if not name or name.startswith("urn:"):  # a company in Apple's Business Chat
            return None
        if (name, service) not in self.people:
            self.people[name, service] = self.copy.execute(
                "INSERT INTO people (name, service, country, original) VALUES (?, ?, ?, ?)",
                (name, service, (country or "").lower() or None, original)).lastrowid
        return self.people[name, service]

    def sender(self, handle, service):
        row = self.handles.get(handle)
        return self.person(row["id"], service, row["country"]) if row else None

    def talk(self, chat, service):
        """The number of a conversation in the copy and of the person in it, if it's only one."""
        row = self.chats.get(chat)
        if not row or row["is_filtered"] == JUNK:
            return None
        group, newest, name = row["style"] != PERSON, chat, self.name(chat)
        if group:
            newest, service = self.groups[name]
        if (chat, service) in self.talks:
            return self.talks[chat, service]
        handles = self.members.get(newest, [])
        if group:
            members = [self.sender(handle, service) for handle in handles]
        else:
            name = _address(name)[0]
            country = next((self.handles[handle]["country"] for handle in handles if handle in self.handles), None)
            members = [self.person(row["chat_identifier"], service, country)]
        members = list(dict.fromkeys(member for member in members if member))
        found = None
        if name and members:
            guid = f"{service};{'+' if group else '-'};{name}"
            old = self.copy.execute("SELECT id FROM talks WHERE guid = ?", (guid,)).fetchone()
            number = old[0] if old else self.copy.execute(
                "INSERT INTO talks (guid, style, name, service, room) VALUES (?, ?, ?, ?, ?)",
                (guid, GROUP if group else PERSON, name, service, name if group else None)).lastrowid
            self.copy.executemany("INSERT OR IGNORE INTO members VALUES (?, ?)", [(number, member) for member in members])
            found = number, None if group else members[0]
        self.talks[chat, service] = found
        return found

    def files(self):
        """The files of all messages, in their order."""
        names = _columns(self.history, "attachment", (
            "guid", "filename", "mime_type", "uti", "transfer_name", "is_sticker", "hide_attachment", "created_date"))
        files = {}
        for row in self.history.execute(f"SELECT message_id, {names} FROM message_attachment_join "
                                        "JOIN attachment ON attachment.ROWID = attachment_id ORDER BY message_attachment_join.ROWID"):
            files.setdefault(row["message_id"], []).append(row)
        return files

    def file(self, row, date, from_me):
        """The number of a file in the copy, None if it isn't one that people sent on purpose."""
        path = row["filename"] or ""
        name = Path(row["transfer_name"] or path).name or "file"
        if row["is_sticker"] or row["hide_attachment"] or path.endswith(".pluginPayloadAttachment"):
            return None
        guid = re.sub(r"[^A-Za-z0-9_-]", "_", row["guid"])[:80]
        old = self.copy.execute("SELECT id FROM files WHERE guid = ?", (guid,)).fetchone()
        if old:
            return old[0]
        mime = _file_type(name, row["mime_type"])
        kind = "gif" if mime == "image/gif" else KINDS.get(mime.partition("/")[0], "other")
        source = size = None
        inside = path.partition("/Library/Messages/")[2]
        if inside.startswith("Attachments/") and ".." not in Path(inside).parts:
            source = self.folder / inside
            try:
                size = source.stat().st_size if source.is_file() else None
            except OSError:
                pass
        return self.copy.execute(
            "INSERT INTO files (guid, date, from_me, uti, mime, source, kind, name, size) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (guid, date, from_me, row["uti"], mime, str(source) if size else None, kind, name, size)).lastrowid

    def text(self, row, files, date):
        """The text with a mark for each file, and the numbers of those files."""
        archived = row["attributedBody"]
        text = (body_text(archived) if archived else None) or row["text"] or ""
        text = text.replace("\0", "").replace("\ufffd", "")  # the second one stands for the message of an app
        if archived:  # there the order is right
            files = sorted(files, key=lambda file: archived.find(file["guid"].encode()))
        numbers = [self.file(file, date, row["is_from_me"]) for file in files]
        if text.count(FILE) != len(numbers):
            text = FILE * len(numbers) + text.replace(FILE, "")
        pieces = text.split(FILE)
        text = pieces[0] + "".join((FILE if number else "") + piece for number, piece in zip(numbers, pieces[1:]))
        if len(text) > LONGEST:
            text = FILE * text.count(FILE) + text.replace(FILE, "")[:LONGEST] + " [...]"
        return text, [number for number in numbers if number]

    def message(self, row, files):
        """Copies one message. Returns whether iOS 6 can show it."""
        date, from_me = _seconds(row["date"]), int(bool(row["is_from_me"]))
        if row["item_type"] or row["is_system_message"] or row["is_spam"] or (row["associated_message_type"] or 0) >= REACTIONS \
                or date <= 0 or from_me and (row["error"] or row["schedule_type"] and not row["is_sent"]):
            return False
        service = _service(row["service"])
        talk = self.talk(row["chat_id"], service)
        if not talk:
            return False
        number, person = talk
        if not person and not from_me:
            person = self.sender(row["handle_id"], self.groups[self.name(row["chat_id"])][1])
            if not person:
                return False
        text, files = self.text(row, files, date)
        if not text.strip():
            return False
        read = _seconds(row["date_read"])
        added = self.copy.execute(
            "INSERT OR IGNORE INTO messages (talk, person, guid, text, subject, service, date, date_read, date_delivered, from_me, read) "
            "VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)",
            (number, person, row["guid"], text, row["subject"] or None, service, date, read, _seconds(row["date_delivered"]),
             from_me, int(not from_me or read > 0)))
        if added.rowcount == 1:  # not if it's in a second conversation as well
            self.copy.executemany("INSERT INTO parts VALUES (?, ?, ?)",
                                  [(added.lastrowid, position, file) for position, file in enumerate(files)])
        return True

    def run(self):
        files = self.files()
        names = _columns(self.history, "message", (
            "guid", "text", "attributedBody", "subject", "service", "handle_id", "error", "date", "date_read", "date_delivered",
            "is_from_me", "is_sent", "is_system_message", "is_spam", "item_type", "associated_message_type", "schedule_type"))
        for row in self.history.execute(f"SELECT message.ROWID AS number, chat_id, {names} FROM message JOIN chat_message_join "
                                        "ON message_id = message.ROWID ORDER BY message.date, message.ROWID, chat_id"):
            if not self.message(row, files.get(row["number"], [])):
                self.left_out += 1

def read(folder, path, groups=None):
    """Copies everything that iOS 6 can show to a new file. groups are those that the iPhone has already, with their service.
    Returns the open copy and how many entries were left out."""
    history = open_history(folder)
    try:
        copy = sqlite3.connect(path, isolation_level=None)
        copy.executescript("PRAGMA journal_mode = OFF; PRAGMA synchronous = OFF;" + COPY + "BEGIN;")
        copy.execute("INSERT INTO made VALUES (?)", (int(time.time()) - EPOCH,))
        reader = _Reader(history, folder, copy, groups or {})
        reader.run()
        copy.execute("COMMIT")
    except sqlite3.Error as error:
        raise ValueError(f"the history of the Messages app can't be read ({error})") from None
    finally:
        history.close()
    return copy, reader.left_out

def leave_out(copy, guids):
    """Removes the messages that the iPhone has already."""
    copy.executemany("DELETE FROM messages WHERE guid = ?", ((guid,) for guid in guids))

def members(copy):
    """Who is in each group."""
    groups = {}
    for guid, name in copy.execute("SELECT talks.guid, people.name FROM talks JOIN members ON talk = talks.id "
                                   "JOIN people ON people.id = person WHERE style = ?", (GROUP,)):
        groups.setdefault(guid, set()).add(name)
    return groups

def count(copy, since=0):
    """How many messages there are since then, how many files belong to them, and how big these are together."""
    messages = copy.execute("SELECT COUNT(*) FROM messages WHERE date >= ?", (since,)).fetchone()[0]
    files, size = copy.execute(
        "SELECT COUNT(*), IFNULL(SUM(size), 0) FROM files WHERE source IS NOT NULL AND id IN "
        "(SELECT file FROM parts JOIN messages ON messages.id = message WHERE messages.date >= ?)", (since,)).fetchone()
    return messages, files, size

def has_service(copy, service):
    return bool(copy.execute("SELECT 1 FROM messages WHERE service = ? LIMIT 1", (service,)).fetchone())

# About what a message and a file need in the iPhone's database, with its indexes.
SPACE = "(SELECT 420 + LENGTH(CAST(text AS BLOB)) + 1000 * (SELECT COUNT(*) FROM parts WHERE message = messages.id))"

def shorten(copy, since, space):
    """Leaves out what is older, and the oldest messages if there are more than fit into the space. Returns how many didn't fit."""
    copy.execute("DELETE FROM messages WHERE date < ?", (since,))
    first, used = None, 0
    for number, size in copy.execute(f"SELECT id, {SPACE} FROM messages ORDER BY id DESC"):
        used += size
        if used > space:
            first = number
            break
    dropped = copy.execute("DELETE FROM messages WHERE id <= ?", (first,)).rowcount if first else 0
    copy.executescript("""
        DELETE FROM parts WHERE message NOT IN (SELECT id FROM messages);
        DELETE FROM files WHERE id NOT IN (SELECT file FROM parts);""")
    return dropped

def finish(copy):
    """Writes the archived objects for the messages with files. Files without a path stay on the Mac, and a note replaces them."""
    files = {row[0]: row[1:] for row in copy.execute("SELECT id, guid, path, kind, name FROM files")}
    parts = {}
    for message, file in copy.execute("SELECT message, file FROM parts ORDER BY message, position"):
        parts.setdefault(message, []).append(files[file])
    copy.execute("BEGIN")
    for message, there in parts.items():
        text = copy.execute("SELECT text FROM messages WHERE id = ?", (message,)).fetchone()[0]
        pieces, result = text.split(FILE), []
        for piece, file in zip(pieces, [None, *there]):
            if file:
                guid, path, kind, name = file
                note = NOTES.get(kind, f"[File: {name}]")
                if path:
                    result.append((FILE, guid))
                elif result and not result[-1][1]:
                    result[-1] = result[-1][0].rstrip("\n") + "\n" + note, None
                else:
                    result.append((note, None))
                if piece and not path:
                    piece = "\n" + piece.lstrip("\n")
            if piece and result and not result[-1][1]:
                result[-1] = result[-1][0] + piece, None
            elif piece:
                result.append((piece, None))
        text = "".join(part for part, _ in result)
        copy.execute("UPDATE messages SET text = ?, body = ? WHERE id = ?",
                     (text, body(result) if any(file for _, file in result) else None, message))
    copy.execute("DELETE FROM parts WHERE file IN (SELECT id FROM files WHERE path IS NULL)")
    copy.execute("DELETE FROM files WHERE path IS NULL")
    copy.execute("UPDATE files SET source = NULL, name = NULL")
    copy.execute("COMMIT")
