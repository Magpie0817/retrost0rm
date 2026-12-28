"""Reminders as iOS 6 wants them (iCalendar VTODO), and back."""
from datetime import date, datetime, timedelta, timezone
import re
from zoneinfo import ZoneInfo

FREQUENCIES = ("DAILY", "WEEKLY", "MONTHLY", "YEARLY")
WEEKDAYS = ("SU", "MO", "TU", "WE", "TH", "FR", "SA")
LISTS = (("days", "BYDAY"), ("monthdays", "BYMONTHDAY"), ("months", "BYMONTH"), ("weeks", "BYWEEKNO"),
         ("yeardays", "BYYEARDAY"), ("positions", "BYSETPOS"))
NEVER = "19760401T005545Z"  # Apple's trigger for alarms that wait for a place

def escape(text):
    text = text.replace("\r\n", "\n").replace("\r", "\n")
    return text.replace("\\", "\\\\").replace(";", "\\;").replace(",", "\\,").replace("\n", "\\n")

def unescape(text):
    return re.sub(r"\\(.)", lambda m: "\n" if m.group(1) in "nN" else m.group(1), text, flags=re.S)

def fold(line):
    parts, part, size = [], "", 0
    for char in line:
        width = len(char.encode())
        if size + width > 73:
            parts.append(part)
            part, size = "", 0
        part += char
        size += width
    return "\r\n ".join(parts + [part])

def utc(seconds):
    return (datetime(1970, 1, 1) + timedelta(seconds=round(seconds))).strftime("%Y%m%dT%H%M%SZ")

def seconds(stamp):
    return int((datetime.strptime(stamp, "%Y%m%dT%H%M%SZ") - datetime(1970, 1, 1)).total_seconds())

def zone(name):
    try:
        return ZoneInfo(name)
    except Exception:
        return None

def offset(delta):
    minutes = int(delta.total_seconds() // 60)
    return f"{'-' if minutes < 0 else '+'}{abs(minutes) // 60:02d}{abs(minutes) % 60:02d}"

def timezone_block(name, around):
    """The changes of a time zone from the year before to ten years after a reminder."""
    place = zone(name)
    lines = ["BEGIN:VTIMEZONE", f"TZID:{name}"]
    step, moment = timedelta(days=1), datetime(around - 1, 1, 1, tzinfo=timezone.utc)
    before = moment.astimezone(place).utcoffset()
    changes = [(datetime(around - 1, 1, 1), before, before, False, moment.astimezone(place).tzname())]
    while moment.year < around + 10:
        after = (moment + step).astimezone(place).utcoffset()
        if after != before:
            low, high = moment, moment + step
            while high - low > timedelta(minutes=1):
                middle = low + (high - low) / 2
                low, high = (middle, high) if middle.astimezone(place).utcoffset() == before else (low, middle)
            high = high.replace(second=0, microsecond=0)
            local = high.astimezone(place)
            changes.append(((high + before).replace(tzinfo=None), before, after, bool(local.dst()), local.tzname()))
        before, moment = after, moment + step
    for start, old, new, summer, label in changes:
        kind = "DAYLIGHT" if summer else "STANDARD"
        lines += [f"BEGIN:{kind}", f"DTSTART:{start:%Y%m%dT%H%M%S}", f"TZOFFSETFROM:{offset(old)}",
                  f"TZOFFSETTO:{offset(new)}", f"TZNAME:{label}", f"END:{kind}"]
    return lines + ["END:VTIMEZONE"]

def when(name, value):
    if not value.get("time"):
        return f"{name};VALUE=DATE:{value['date']}"
    stamp = f"{value['date']}T{value['time']}"
    if value.get("tz") in ("UTC", "GMT"):
        return f"{name}:{stamp}Z"
    return f"{name};TZID={value['tz']}:{stamp}" if value.get("tz") else f"{name}:{stamp}"

def rule_text(rule):
    parts = ["FREQ=" + FREQUENCIES[rule["frequency"]], f"INTERVAL={rule.get('interval', 1)}"]
    if rule.get("until"):
        parts.append("UNTIL=" + utc(rule["until"]))
    elif rule.get("count"):
        parts.append(f"COUNT={rule['count']}")
    for key, name in LISTS:
        values = rule.get(key)
        if values:
            if key == "days":
                values = [(str(week) if week else "") + WEEKDAYS[day - 1] for day, week in values]
            parts.append(name + "=" + ",".join(map(str, values)))
    return ";".join(parts)

def rule_parts(text):
    fields = dict(part.split("=", 1) for part in text.split(";") if "=" in part)
    rule = {"frequency": FREQUENCIES.index(fields["FREQ"]), "interval": int(fields.get("INTERVAL", 1))}
    if "UNTIL" in fields:
        until = fields["UNTIL"]
        rule["until"] = seconds(until if until.endswith("Z") else until[:8] + "T235959Z")
    elif "COUNT" in fields:
        rule["count"] = int(fields["COUNT"])
    for key, name in LISTS:
        if fields.get(name):
            values = fields[name].split(",")
            rule[key] = [[WEEKDAYS.index(v[-2:]) + 1, int(v[:-2] or 0)] for v in values] if key == "days" \
                else [int(v) for v in values]
    return rule

def write(item, uid):
    due = item.get("due")
    lines = ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//retrora1n//Reminders//EN", "CALSCALE:GREGORIAN"]
    if due and due.get("time") and due.get("tz") and due["tz"] not in ("UTC", "GMT"):
        if zone(due["tz"]):
            lines += timezone_block(due["tz"], int(due["date"][:4]))
        else:
            due = dict(due, tz=None)
    modified = utc(item.get("modified") or 0)
    lines += ["BEGIN:VTODO", "UID:" + uid, "DTSTAMP:" + modified, "LAST-MODIFIED:" + modified,
              "CREATED:" + utc(item.get("created") or 0), "SEQUENCE:0", "SUMMARY:" + escape(item.get("title") or "")]
    if item.get("notes"):
        lines.append("DESCRIPTION:" + escape(item["notes"]))
    if item.get("url"):
        lines.append("URL;VALUE=URI:" + item["url"].replace("\n", ""))
    if item.get("priority"):
        lines.append(f"PRIORITY:{item['priority']}")
    if due:
        lines.append(when("DUE", due))
        if item.get("rule"):
            lines += [when("DTSTART", due), "RRULE:" + rule_text(item["rule"])]
    if item.get("completed") is not None:
        lines += ["STATUS:COMPLETED", "COMPLETED:" + utc(item["completed"]), "PERCENT-COMPLETE:100"]
    else:
        lines.append("STATUS:NEEDS-ACTION")
    for number, alarm in enumerate(item.get("alarms") or []):
        name = f"{uid}-{number}"
        lines += ["BEGIN:VALARM", "X-WR-ALARMUID:" + name, "UID:" + name, "ACTION:DISPLAY", "DESCRIPTION:Reminder"]
        if "at" in alarm:
            lines.append("TRIGGER;VALUE=DATE-TIME:" + utc(alarm["at"]))
        elif "offset" in alarm:
            amount = int(alarm["offset"])
            lines.append(f"TRIGGER{';RELATED=END' if due and not item.get('rule') else ''}:"
                         f"{'-' if amount < 0 else ''}PT{abs(amount)}S")
        else:
            title = re.sub(r'[";:,\r\n]', " ", alarm.get("title") or "")
            lines += ["TRIGGER;VALUE=DATE-TIME:" + NEVER,
                      "X-APPLE-PROXIMITY:" + ("DEPART" if alarm["proximity"] == "leave" else "ARRIVE"),
                      f"X-APPLE-STRUCTURED-LOCATION;VALUE=URI;X-APPLE-RADIUS={alarm.get('radius') or 100:g};"
                      f"X-TITLE=\"{title}\":geo:{alarm['lat']:.6f},{alarm['lon']:.6f}"]
        lines.append("END:VALARM")
    lines += ["END:VTODO", "END:VCALENDAR", ""]
    return "\r\n".join(map(fold, lines)).encode()

def parse(text):
    """The parts of a calendar file as nested lists: (name, [(property, parameters, value)], [parts])"""
    lines = re.sub(r"\r?\n[ \t]", "", text).splitlines()
    root = ("", [], [])
    stack = [root]
    for line in lines:
        found = re.match(r'([A-Za-z0-9-]+)((?:;[^=:;]+=(?:"[^"]*"|[^":;]*))*):(.*)$', line, re.S)
        if not found:
            continue
        name, value = found.group(1).upper(), found.group(3)
        if name == "BEGIN":
            part = (value.strip().upper(), [], [])
            stack[-1][2].append(part)
            stack.append(part)
        elif name == "END":
            if len(stack) > 1:
                stack.pop()
        else:
            options = {k.upper(): v.strip('"') for k, v in
                       re.findall(r';([^=:;]+)=("[^"]*"|[^":;]*)', found.group(2))}
            stack[-1][1].append((name, options, value))
    return root

def moment(options, value, places):
    if "T" not in value:
        return {"date": value[:8], "time": None, "tz": None}
    name = "UTC" if value.endswith("Z") else options.get("TZID")
    if name and not zone(name):  # a name of its own: the block says which real one it stands for
        name = next((v for n, _, v in places.get(name, ()) if n == "X-LIC-LOCATION"), None)
    return {"date": value[:8], "time": value[9:15], "tz": name}

def duration(text):
    found = re.match(r"([+-]?)P(?:(\d+)W)?(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?$", text)
    if not found:
        return None
    weeks, days, hours, minutes, rest = (int(v or 0) for v in found.groups()[1:])
    total = ((weeks * 7 + days) * 24 + hours) * 3600 + minutes * 60 + rest
    return -total if found.group(1) == "-" else total

def read(text):
    """Returns the UID and the fields of the first reminder in a calendar file."""
    file = next((p for p in parse(text)[2] if p[0] == "VCALENDAR"), None)
    todo = next((p for p in file[2] if p[0] == "VTODO"), None) if file else None
    if not todo:
        raise ValueError("no reminder in the file")
    places = {next((v for n, _, v in p[1] if n == "TZID"), ""): p[1] for p in file[2] if p[0] == "VTIMEZONE"}
    values = {}
    for name, options, value in todo[1]:
        values.setdefault(name, (options, value))
    plain = lambda name: unescape(values[name][1]) if name in values else None
    item = {"title": plain("SUMMARY") or "", "notes": plain("DESCRIPTION") or None,
            "priority": int(values["PRIORITY"][1]) if "PRIORITY" in values else 0, "due": None, "rule": None,
            "completed": None, "alarms": []}
    if "URL" in values:
        item["url"] = values["URL"][1]
    if "DUE" in values:
        item["due"] = moment(*values["DUE"], places)
    elif "RRULE" in values and "DTSTART" in values:
        item["due"] = moment(*values["DTSTART"], places)
    if "RRULE" in values:
        item["rule"] = rule_parts(values["RRULE"][1])
    if "COMPLETED" in values:
        item["completed"] = seconds(values["COMPLETED"][1])
    elif values.get("STATUS", (0, ""))[1] == "COMPLETED":
        item["completed"] = int(datetime.now(timezone.utc).timestamp())
    for part in todo[2]:
        if part[0] != "VALARM":
            continue
        fields = {n: (o, v) for n, o, v in part[1]}
        options, trigger = fields.get("TRIGGER", ({}, ""))
        if "X-APPLE-PROXIMITY" in fields and "X-APPLE-STRUCTURED-LOCATION" in fields:
            details, place = fields["X-APPLE-STRUCTURED-LOCATION"]
            spot = re.match(r"geo:(-?[\d.]+),(-?[\d.]+)", place)
            if spot:
                item["alarms"].append({
                    "lat": float(spot.group(1)), "lon": float(spot.group(2)),
                    "radius": float(details.get("X-APPLE-RADIUS") or 100), "title": details.get("X-TITLE") or "",
                    "proximity": "leave" if fields["X-APPLE-PROXIMITY"][1] == "DEPART" else "enter"})
        elif re.match(r"\d{8}T\d{6}Z$", trigger):
            item["alarms"].append({"at": seconds(trigger)})
        elif duration(trigger) is not None:
            item["alarms"].append({"offset": duration(trigger)})
    return values.get("UID", (0, ""))[1], item

def changes(old, new):
    """What the phone really changed, compared with what it got. The rest stays untouched,
    and so does everything iOS 6 doesn't know."""
    old = read(write(old, "0").decode())[1]
    alarms = lambda item: sorted(repr(sorted((k, round(v, 4) if isinstance(v, float) else v)
                                             for k, v in alarm.items())) for alarm in item["alarms"])
    rule = lambda item: rule_text(item["rule"]) if item["rule"] else None
    changed = {key: new[key] for key in ("title", "notes", "priority", "due", "completed") if new[key] != old[key]}
    if new.get("url", old.get("url")) != old.get("url"):
        changed["url"] = new["url"]
    if rule(new) != rule(old):
        changed["rule"] = new["rule"]
    if alarms(new) != alarms(old):
        changed["alarms"] = new["alarms"]
    return changed
