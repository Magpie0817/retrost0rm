"""A small CalDAV server for the Reminders app of iOS 6. The app that starts it (bridge.m) reads and
writes the reminders: one JSON line per question on standard output, one line per answer on standard input."""
import base64
import hashlib
import hmac
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from pathlib import Path
import plistlib
import re
import socket
import ssl
import sys
import threading
import time
from urllib.parse import quote, unquote
import uuid
from xml.etree import ElementTree as ET
from xml.sax.saxutils import escape

import ical

DAV, CAL, CS, ICAL = "DAV:", "urn:ietf:params:xml:ns:caldav", "http://calendarserver.org/ns/", "http://apple.com/ns/ical/"
PREFIX = {DAV: "D", CAL: "C", CS: "S", ICAL: "I"}
LIMIT = 4 << 20
KEEP_DONE = 30 * 86400   # completed reminders older than this stay off the phone
PAIRING = 15 * 60

class Refused(Exception):
    def __init__(self, status, reason=None):
        self.status, self.reason = status, reason

class Reminders:
    """The Mac's reminders, through the app that started this server."""
    def __init__(self, questions, answers):
        self.questions, self.answers, self.lock = questions, answers, threading.Lock()

    def __call__(self, action, **details):
        with self.lock:
            self.questions.write(json.dumps(dict(details, do=action)) + "\n")
            self.questions.flush()
            line = self.answers.readline()
        if not line:
            os._exit(0)      # the app is gone
        answer = json.loads(line)
        if answer.get("error"):
            raise Refused(answer.get("status", 500), answer["error"])
        return answer

class Library:
    """Lists and reminders under the names the phone uses for them."""
    def __init__(self, ask, folder):
        self.ask, self.folder, self.lock = ask, Path(folder), threading.RLock()
        self.path = self.folder / "names.json"
        try:
            names = json.loads(self.path.read_text())
        except (OSError, ValueError):
            names = {}
        self.names = names.get("reminders", {})     # reminder -> [file name, UID] for those made on the phone
        self.list_names = names.get("lists", {})    # list -> name, the same

    def remember(self):
        temporary = self.path.with_suffix(".new")
        temporary.write_text(json.dumps({"reminders": self.names, "lists": self.list_names}))
        temporary.replace(self.path)

    def journal(self, what, item, change=None):
        """The state before every change from the phone, in case something has to be put back."""
        path = self.folder / "before-changes.jsonl"
        if path.exists() and path.stat().st_size > 8 << 20:
            path.replace(path.with_suffix(".old"))
        with open(path, "a") as out:
            out.write(json.dumps({"time": time.strftime("%F %T"), "what": what, "before": item, "change": change}) + "\n")

    def lists(self):
        lists = self.ask("lists")["lists"]
        if not lists:      # right after a login. An empty answer would clear the phone.
            raise Refused(503, "The lists aren't there yet")
        return [dict(l, name=self.list_names.get(l["id"], l["id"])) for l in lists]

    def list(self, name):
        return next((l for l in self.lists() if l["name"] == name), None) or self.missing()

    @staticmethod
    def missing():
        raise Refused(404)

    def items(self, entry):
        oldest, found = time.time() - KEEP_DONE, {}
        for item in self.ask("items", list=entry["id"])["items"]:
            if item.get("completed") is not None and item["completed"] < oldest:
                continue
            name, uid = self.names.get(item["id"]) or (item["id"] + ".ics", item["id"])
            data = ical.write(item, uid)
            found[name] = {"item": item, "uid": uid, "data": data, "etag": '"%s"' % hashlib.sha1(data).hexdigest()}
        return found

    @staticmethod
    def tag(entry, items):
        state = json.dumps([entry["title"], entry.get("color"), sorted((n, i["etag"]) for n, i in items.items())])
        return hashlib.sha1(state.encode()).hexdigest()

    def put(self, key, name, text, match, new_only):
        with self.lock:
            entry = self.list(key)
            if entry.get("fixed"):
                raise Refused(403, "This list can't be changed")
            try:
                uid, item = ical.read(text)
            except (ValueError, KeyError, IndexError) as error:
                raise Refused(415, f"Unreadable reminder: {error}")
            old = self.items(entry).get(name)
            if old and new_only or match and (not old or match != old["etag"]):
                raise Refused(412)
            if old:
                changed = ical.changes(old["item"], item)
                if changed:
                    self.journal("change", old["item"], changed)
                    self.ask("save", id=old["item"]["id"], list=entry["id"], set=changed)
                return 204
            made = self.ask("save", list=entry["id"], set={k: v for k, v in item.items() if v})["id"]
            self.names[made] = [name, uid or made]
            self.remember()
            return 201

    def delete(self, key, name, match):
        with self.lock:
            entry = self.list(key)
            old = self.items(entry).get(name) or self.missing()
            if entry.get("fixed"):
                raise Refused(403)
            if match and match != old["etag"]:
                raise Refused(412)
            self.journal("delete", old["item"])
            self.ask("delete", id=old["item"]["id"])
            if self.names.pop(old["item"]["id"], None):
                self.remember()

    def delete_list(self, key):
        with self.lock:
            entry = self.list(key)
            if entry.get("fixed") or self.ask("items", list=entry["id"])["items"]:
                raise Refused(403, "Only empty lists can be deleted from the phone")
            self.journal("delete list", entry)
            self.ask("delete-list", id=entry["id"])

    def make_list(self, key, details):
        with self.lock:
            if any(l["name"] == key for l in self.lists()):
                raise Refused(405)
            self.list_names[self.ask("save-list", set=dict({"title": "New List"}, **details))["id"]] = key
            self.remember()

def tag(space, name):
    return "{%s}%s" % (space, name)

def short(name):
    space, _, local = name[1:].partition("}")
    return f"{PREFIX[space]}:{local}" if space in PREFIX else None

def href(path):
    return f"<D:href>{escape(quote(path))}</D:href>"

def color(text):
    return text + "FF" if re.fullmatch(r"#[0-9A-Fa-f]{6}", text or "") else "#1BADF8FF"

class Handler(BaseHTTPRequestHandler):
    protocol_version, server_version, sys_version = "HTTP/1.1", "Reminders", ""
    timeout = 120
    library = settings = None

    def log_message(self, form, *values):
        pass

    def setup(self):
        if self.settings.get("tls"):
            self.request.settimeout(20)
            self.request.do_handshake()      # in this thread, so that nobody can hold up the others
        super().setup()

    def handle(self):
        try:
            super().handle()
        except (OSError, ssl.SSLError):
            pass

    # Answers
    def reply(self, status, body=b"", kind="text/xml; charset=utf-8", **headers):
        if isinstance(body, str):
            body = body.encode()
        self.send_response(status)
        self.send_header("DAV", "1, 3, calendar-access")
        for name, value in headers.items():
            self.send_header(name.replace("_", "-"), value)
        if body:
            self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def multistatus(self, answers):
        spaces = " ".join(f'xmlns:{p}="{s}"' for s, p in PREFIX.items())
        self.reply(207, f'<?xml version="1.0" encoding="utf-8"?>\n<D:multistatus {spaces}>' + "".join(answers)
                   + "</D:multistatus>")

    @staticmethod
    def answer(path, values, wanted):
        """One resource with the properties it has and the ones it doesn't."""
        known, unknown = "", ""
        for name in wanted or [n for n in values if not n.endswith("}calendar-data")]:
            value, label = values.get(name), short(name)
            if value is not None:
                known += f"<{label}>{value}</{label}>" if value else f"<{label}/>"
            elif label:
                unknown += f"<{label}/>"
            else:
                space, _, local = name[1:].partition("}")
                unknown += f"<X:{local} xmlns:X={json.dumps(escape(space))}/>"
        text = f"<D:response>{href(path)}"
        if known or not unknown:
            text += f"<D:propstat><D:prop>{known}</D:prop><D:status>HTTP/1.1 200 OK</D:status></D:propstat>"
        if unknown:
            text += f"<D:propstat><D:prop>{unknown}</D:prop><D:status>HTTP/1.1 404 Not Found</D:status></D:propstat>"
        return text + "</D:response>"

    # What there is
    def common(self):
        return {tag(DAV, "current-user-principal"): href("/principal/"), tag(DAV, "principal-URL"): href("/principal/"),
                tag(DAV, "owner"): href("/principal/"), tag(DAV, "resourcetype"): "<D:collection/>",
                tag(DAV, "principal-collection-set"): href("/"),
                tag(DAV, "current-user-privilege-set"): "".join(
                    f"<D:privilege><D:{p}/></D:privilege>" for p in
                    ("read", "write", "write-content", "write-properties", "bind", "unbind",
                     "read-current-user-privilege-set"))}

    def principal(self):
        return dict(self.common(), **{
            tag(DAV, "resourcetype"): "<D:collection/><D:principal/>", tag(DAV, "displayname"): "Reminders",
            tag(CAL, "calendar-home-set"): href("/lists/"),
            tag(CAL, "calendar-user-address-set"): href("/principal/"),
            tag(DAV, "supported-report-set"): ""})

    def home(self):
        return dict(self.common(), **{
            tag(DAV, "displayname"): "Reminders",
            tag(CAL, "supported-calendar-component-sets"):
                '<C:supported-calendar-component-set><C:comp name="VTODO"/></C:supported-calendar-component-set>'})

    def collection(self, entry, number, items=None):
        items = self.library.items(entry) if items is None else items
        rights = ("read", "read-current-user-privilege-set") if entry.get("fixed") else None
        values = dict(self.common(), **{
            tag(DAV, "resourcetype"): "<D:collection/><C:calendar/>", tag(DAV, "displayname"): escape(entry["title"]),
            tag(CS, "getctag"): self.library.tag(entry, items), tag(ICAL, "calendar-color"): color(entry.get("color")),
            tag(ICAL, "calendar-order"): str(number),
            tag(CAL, "supported-calendar-component-set"): '<C:comp name="VTODO"/>',
            tag(DAV, "supported-report-set"): "".join(
                f"<D:supported-report><D:report><C:{r}/></D:report></D:supported-report>"
                for r in ("calendar-query", "calendar-multiget"))})
        if rights:
            values[tag(DAV, "current-user-privilege-set")] = "".join(
                f"<D:privilege><D:{r}/></D:privilege>" for r in rights)
        return values

    @staticmethod
    def file(found):
        return {tag(DAV, "getetag"): escape(found["etag"]), tag(DAV, "resourcetype"): "",
                tag(DAV, "getcontenttype"): "text/calendar; charset=utf-8; component=vtodo",
                tag(DAV, "getcontentlength"): str(len(found["data"])),
                tag(CAL, "calendar-data"): escape(found["data"].decode())}

    # Questions
    def body(self):
        if self.headers.get("Transfer-Encoding", "").lower() == "chunked":
            data = b""
            while True:
                size = int(self.rfile.readline(64).split(b";")[0], 16)
                if size + len(data) > LIMIT:
                    raise Refused(413)
                if not size:
                    while self.rfile.readline(1024).strip():
                        pass
                    return data
                data += self.rfile.read(size)
                self.rfile.readline(8)
        size = int(self.headers.get("Content-Length") or 0)
        if not 0 <= size <= LIMIT:
            raise Refused(413)
        return self.rfile.read(size)

    @staticmethod
    def xml(data):
        if not data.strip():
            return None
        if b"<!DOCTYPE" in data or b"<!ENTITY" in data:
            raise Refused(400)
        try:
            return ET.fromstring(data)
        except ET.ParseError:
            raise Refused(400)

    def allowed(self):
        kind, _, value = self.headers.get("Authorization", "").partition(" ")
        try:
            given = base64.b64decode(value) if kind.lower() == "basic" else b""
        except ValueError:
            given = b""
        if hmac.compare_digest(given, f"{self.settings['user']}:{self.settings['password']}".encode()):
            return True
        if given:
            time.sleep(1)
        self.reply(401, WWW_Authenticate='Basic realm="Reminders"')
        return False

    def run(self, method):
        self.data = b""
        try:
            self.data = self.body()
            if self.allowed():
                parts = [unquote(p) for p in self.path.split("?")[0].split("/") if p]
                method(parts)
        except Refused as error:
            self.reply(error.status, error.reason or "", "text/plain; charset=utf-8")
        except (OSError, ssl.SSLError):
            raise
        except Exception as error:
            print(f"{self.command}: {type(error).__name__}: {error}", file=sys.stderr, flush=True)
            self.reply(500)

    def find(self, parts):
        """Lists as (list, None), reminders as (list, file name)."""
        if len(parts) not in (2, 3) or parts[0] != "lists":
            raise Refused(404)
        return parts[1], parts[2] if len(parts) == 3 else None

    def do_OPTIONS(self):
        self.run(lambda parts: self.reply(200, Allow="OPTIONS, GET, HEAD, PUT, DELETE, PROPFIND, PROPPATCH, REPORT, MKCALENDAR"))

    def do_PROPFIND(self):
        self.run(self.propfind)

    def propfind(self, parts):
        request, deep = self.xml(self.data), self.headers.get("Depth", "0") != "0"
        asked = request.find(tag(DAV, "prop")) if request is not None else None
        wanted = [e.tag for e in asked] if asked is not None else None
        if parts == [".well-known", "caldav"]:
            return self.reply(301, Location="/")
        if not parts or parts[0] in ("principal", "principals"):
            values = self.principal() if parts else dict(self.common())
            return self.multistatus([self.answer("/principal/" if parts else "/", values, wanted)])
        if parts == ["lists"]:
            answers = [self.answer("/lists/", self.home(), wanted)]
            if deep:
                answers += [self.answer(f"/lists/{l['name']}/", self.collection(l, n), wanted)
                            for n, l in enumerate(self.library.lists(), 1)]
            return self.multistatus(answers)
        key, name = self.find(parts)
        entry = self.library.list(key)
        items = self.library.items(entry)
        if name:
            found = items.get(name) or self.library.missing()
            return self.multistatus([self.answer(f"/lists/{key}/{name}", self.file(found), wanted)])
        answers = [self.answer(f"/lists/{key}/", self.collection(entry, 1, items), wanted)]
        if deep:
            answers += [self.answer(f"/lists/{key}/{n}", self.file(i), wanted) for n, i in items.items()]
        self.multistatus(answers)

    def do_REPORT(self):
        self.run(self.report)

    def report(self, parts):
        request = self.xml(self.data)
        if request is None:
            raise Refused(400)
        asked = request.find(tag(DAV, "prop"))
        wanted = [e.tag for e in asked] if asked is not None else [tag(DAV, "getetag")]
        if request.tag not in (tag(CAL, "calendar-query"), tag(CAL, "calendar-multiget")):
            raise Refused(403, "Not a report this server knows")
        key, name = self.find(parts)
        items = self.library.items(self.library.list(key))
        if request.tag == tag(CAL, "calendar-query"):
            kinds = [f.get("name") for f in request.iter(tag(CAL, "comp-filter"))]
            if "VTODO" not in kinds and set(kinds) - {"VCALENDAR"}:
                items = {}
            return self.multistatus([self.answer(f"/lists/{key}/{n}", self.file(i), wanted) for n, i in items.items()])
        answers = []
        for element in request.findall(tag(DAV, "href")):
            path = unquote((element.text or "").strip())
            found = items.get(path.rsplit("/", 1)[-1])
            answers.append(self.answer(path, self.file(found), wanted) if found else
                           f"<D:response>{href(path)}<D:status>HTTP/1.1 404 Not Found</D:status></D:response>")
        self.multistatus(answers)

    def do_GET(self):
        self.run(self.get)

    do_HEAD = do_GET

    def get(self, parts):
        key, name = self.find(parts)
        entry = self.library.list(key)
        if not name:
            raise Refused(403)
        found = self.library.items(entry).get(name) or self.library.missing()
        self.reply(200, found["data"], "text/calendar; charset=utf-8", ETag=found["etag"])

    def do_PUT(self):
        self.run(self.put)

    def put(self, parts):
        key, name = self.find(parts)
        if not name or not name.endswith(".ics") or len(name) > 200:
            raise Refused(403)
        # Without an ETag in the answer, the phone reads the reminder back as the Mac keeps it.
        self.reply(self.library.put(key, name, self.data.decode("utf-8", "replace"),
                                    self.headers.get("If-Match"), self.headers.get("If-None-Match") == "*"))

    def do_DELETE(self):
        self.run(self.delete)

    def delete(self, parts):
        key, name = self.find(parts)
        if name:
            self.library.delete(key, name, self.headers.get("If-Match"))
        else:
            self.library.delete_list(key)
        self.reply(204)

    def properties(self):
        request = self.xml(self.data)
        values = {e.tag: (e.text or "").strip() for prop in request.iter(tag(DAV, "prop")) for e in prop} \
            if request is not None else {}
        details = {}
        if values.get(tag(DAV, "displayname")):
            details["title"] = values[tag(DAV, "displayname")]
        if re.match(r"#[0-9A-Fa-f]{6}", values.get(tag(ICAL, "calendar-color"), "")):
            details["color"] = values[tag(ICAL, "calendar-color")][:7]
        return values, details

    def do_MKCALENDAR(self):
        self.run(self.make_list)

    def make_list(self, parts):
        key, name = self.find(parts)
        if name:
            raise Refused(403)
        self.library.make_list(key, self.properties()[1])
        self.reply(201)

    do_MKCOL = do_MKCALENDAR

    def do_PROPPATCH(self):
        self.run(self.change_list)

    def change_list(self, parts):
        values, details = self.properties()
        if parts and parts[0] == "lists" and len(parts) == 2:
            entry = self.library.list(parts[1])
            changed = {k: v for k, v in details.items() if v.lower() != (entry.get(k) or "").lower()}
            if changed and entry.get("fixed"):
                raise Refused(403)
            if changed:
                self.library.journal("change list", entry, changed)
                self.library.ask("save-list", id=entry["id"], set=changed)
        self.multistatus([self.answer("/" + "/".join(parts) + "/", dict.fromkeys(values, ""), list(values))])

class Setup(BaseHTTPRequestHandler):
    """The page that sets up the phone. It only works for a few minutes, with the code the Mac shows."""
    protocol_version, server_version, sys_version = "HTTP/1.1", "Reminders", ""
    timeout = 30
    settings = None
    lock, tries = threading.Lock(), 0
    PAGE = ('<!DOCTYPE html><html><head><meta name="viewport" content="width=device-width"><title>Reminders</title>'
            '<style>body{font:17px Helvetica;margin:0;background:#c5ccd4;color:#222;text-align:center}h1{font-size:20px;'
            'margin:0;padding:12px;color:#fff;background:-webkit-linear-gradient(#b0bccd,#6d84a2);text-shadow:0 -1px #0006}'
            'form,p{margin:24px 20px}input{font:22px Helvetica;padding:10px;width:80%%;text-align:center;margin:8px 0;'
            '-webkit-box-sizing:border-box}</style></head><body><h1>Reminders</h1>%s</body></html>')

    def log_message(self, form, *values):
        pass

    def reply(self, status, body, kind="text/html; charset=utf-8", name=None):
        self.send_response(status)
        self.send_header("Content-Type", kind)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("Connection", "close")
        if name:
            self.send_header("Content-Disposition", f'attachment; filename="{name}"')
        self.end_headers()
        self.wfile.write(body)
        self.close_connection = True

    def page(self, status, text):
        self.reply(status, (self.PAGE % text).encode())

    def form(self, note=""):
        self.page(200, f'<p>{note or "Type the code your Mac shows."}</p><form method="post" action="/">'
                       '<input name="code" type="tel" autocomplete="off" maxlength="8">'
                       '<input type="submit" value="Continue"></form>')

    def open(self):
        return self.settings["code"] and time.time() < self.settings["until"] and Setup.tries < 10

    def do_GET(self):
        if self.open():
            self.form()
        else:
            self.page(403, "<p>Open Reminders for iOS 6 on your Mac again to get a new code.</p>")

    def do_POST(self):
        size = min(int(self.headers.get("Content-Length") or 0), 200)
        given = re.sub(rb"\D", b"", self.rfile.read(size))
        with self.lock:
            time.sleep(.3)
            if not self.open():
                return self.do_GET()
            if not hmac.compare_digest(given, self.settings["code"].encode()):
                Setup.tries += 1
                return self.form("That code isn't right. Try again.")
        self.reply(200, profile(self.settings), "application/x-apple-aspen-config", "Reminders.mobileconfig")

def profile(settings):
    """Adds the account and trusts this Mac's own certificate, nothing else."""
    def part(kind, **values):
        name = f"org.retrora1n.reminders.{kind.rsplit('.', 1)[-1]}"
        return dict({"PayloadType": kind, "PayloadVersion": 1, "PayloadIdentifier": name,
                     "PayloadUUID": str(uuid.uuid5(uuid.UUID(settings["id"]), kind)).upper(),
                     "PayloadDisplayName": "Reminders"}, **values)
    return plistlib.dumps(part(
        "Configuration", PayloadIdentifier="org.retrora1n.reminders", PayloadOrganization="retrora1n",
        PayloadDescription="Connects the Reminders app to the reminders on your Mac.",
        PayloadContent=[
            part("com.apple.security.root", PayloadCertificateFileName="reminders.cer",
                 PayloadContent=ssl.PEM_cert_to_DER_cert(Path(settings["authority"]).read_text())),
            part("com.apple.caldav.account", CalDAVAccountDescription="Reminders", CalDAVHostName=settings["host"],
                 CalDAVPort=settings["port"], CalDAVUseSSL=True, CalDAVUsername=settings["user"],
                 CalDAVPassword=settings["password"],
                 CalDAVPrincipalURL=f"https://{settings['host']}:{settings['port']}/principal/")]))

class Server(ThreadingHTTPServer):
    daemon_threads = True
    address_family = socket.AF_INET6

    def server_bind(self):
        self.socket.setsockopt(socket.IPPROTO_IPV6, socket.IPV6_V6ONLY, 0)
        super().server_bind()

    def handle_error(self, request, address):
        pass

def context(settings):
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    # iOS 6 speaks TLS 1.2, but only with the older kinds of encryption.
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.set_ciphers("ECDHE+AESGCM:ECDHE+AES:AES256-SHA256:AES128-SHA256:AES256-SHA:AES128-SHA")
    tls.load_cert_chain(settings["certificate"], settings["key"])
    return tls

def serve(folder, ask, code=None):
    settings = json.loads((Path(folder) / "settings.json").read_text())
    settings.update({name: str(Path(folder) / f"{name}.pem") for name in ("authority", "certificate", "key")},
                    tls=True, code=code, until=time.time() + PAIRING)
    handler = type("Bound", (Handler,), {"library": Library(ask, folder), "settings": settings})
    server = Server(("::", settings["port"]), handler)
    server.socket = context(settings).wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
    if code:
        pairing = Server(("::", settings["setup_port"]), type("Page", (Setup,), {"settings": settings}))
        threading.Thread(target=pairing.serve_forever, daemon=True).start()
        closing = threading.Timer(PAIRING, lambda: (pairing.shutdown(), pairing.server_close()))
        closing.daemon = True
        closing.start()
    return server

def leave_with(parent):
    while os.getppid() == parent:
        time.sleep(1)
    os._exit(0)

def main():
    threading.Thread(target=leave_with, args=(os.getppid(),), daemon=True).start()
    folder, code = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None
    ask = Reminders(sys.stdout, sys.stdin)
    sys.stdout = sys.stderr
    serve(folder, ask, code).serve_forever()

if __name__ == "__main__":
    main()
