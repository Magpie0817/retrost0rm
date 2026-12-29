"""The extra apps and features: what there is, and the questions about it."""
from dataclasses import dataclass
import os
import select
import sys

@dataclass(frozen=True)
class Extra:
    key: str
    title: str
    about: str
    packages: tuple = ()  # from tweaks.py

EXTRAS = (
    Extra("browser", "Modern Safari", "today's websites in Safari, with the engine of WebKit6", ("com.aronsz26.webkit6",)),
    Extra("dark", "Dark mode", "with a switch for each app"),
    Extra("swipe", "Swipe to go back", "from the left edge of the screen"),
    Extra("brightness", "Brightness slider", "in the app switcher, instead of the volume"),
    Extra("veteris", "Veteris", "a store with old app versions",
          ("com.victorlobe.veterishelper", "com.victorlobe.veteris")),
    Extra("mail", "iCloudMailFix", "iCloud Mail and Notes, setup steps in Settings", ("com.victorlobe.icloudmailfix",)),
    Extra("youtube", "TubeReplacer", "makes the old YouTube app work", ("dev.preloading.tubereplacer",)),
    Extra("google", "GoogleFix", "Google in Safari's old engine", ("com.victorlobe.googlefix",)),
    Extra("translate", "Retranslate", "makes the Google Translate app work", ("dev.preloading.retranslate",)),
    Extra("friends", "FixMyFriends", "makes the Find My Friends app work", ("com.victorlobe.fixmyfriends",)),
    Extra("pinterest", "PinterestFix", "makes the Pinterest app work", ("com.victorlobe.pinterestfix",)),
)
KEYS = tuple(extra.key for extra in EXTRAS)

def parse(text):
    """The keys in "all", "none" or "dark,swipe"."""
    if text in ("all", "none"):
        return frozenset(KEYS if text == "all" else ())
    chosen = [key.strip() for key in text.split(",")]
    unknown = [key for key in chosen if key not in KEYS]
    if unknown:
        raise ValueError(f"no such extra: {', '.join(unknown) or text!r}. There are: {', '.join(KEYS)}")
    return frozenset(chosen)

def text(chosen):
    return "all" if len(chosen) == len(KEYS) else ",".join(key for key in KEYS if key in chosen) or "none"

def packages(chosen):
    return [name for extra in EXTRAS if extra.key in chosen for name in extra.packages]

class Checklist:
    """What the list looks like and what the keys do, without a terminal."""

    def __init__(self):
        self.chosen = set(KEYS)
        self.at = 0
        self.done = None  # True: take them, False: cancelled

    def press(self, key):
        if key in ("up", "k"):
            self.at = (self.at - 1) % len(EXTRAS)
        elif key in ("down", "j", "\t"):
            self.at = (self.at + 1) % len(EXTRAS)
        elif key == " ":
            self.chosen ^= {EXTRAS[self.at].key}
        elif key in ("a", "A"):
            self.chosen = set() if len(self.chosen) == len(KEYS) else set(KEYS)
        elif key in ("\r", "\n"):
            self.done = True
        elif key in ("esc", "q", "Q", "\x03", "\x04", ""):
            self.done = False

    def lines(self, width):
        title = max(len(extra.title) for extra in EXTRAS)
        rows = ["Up/Down: move   Space: on or off   A: all or none   Return: done   Esc: cancel"]
        for index, extra in enumerate(EXTRAS):
            mark = "x" if extra.key in self.chosen else " "
            rows.append(f"{'>' if index == self.at else ' '} [{mark}] {extra.title:<{title}}  {extra.about}")
        return [row[:max(width - 1, 1)] for row in rows]

def read_key(fd):
    key = os.read(fd, 1).decode("latin-1")
    if key != "\x1b" or not select.select([fd], [], [], .05)[0]:
        return "esc" if key == "\x1b" else key
    rest = os.read(fd, 8).decode("latin-1")
    return {"[A": "up", "OA": "up", "[B": "down", "OB": "down"}.get(rest, "other")

def customize(out):
    """The list in the Terminal. None if it was cancelled."""
    import termios
    import tty
    fd = sys.stdin.fileno()
    before = termios.tcgetattr(fd)
    page, shown = Checklist(), 0
    try:
        tty.setraw(fd)
        out.write("\x1b[?25l")
        while page.done is None:
            rows = page.lines(os.get_terminal_size(fd).columns or 80)
            out.write((f"\x1b[{shown}A" if shown else "") + "".join(f"\r\x1b[K{row}\r\n" for row in rows) + "\x1b[J")
            out.flush()
            shown = len(rows)
            page.press(read_key(fd))
    finally:
        out.write("\x1b[?25h")
        out.flush()
        termios.tcsetattr(fd, termios.TCSADRAIN, before)
    return frozenset(page.chosen) if page.done else None

def read_line():
    """One line and not more, because the script that started this reads on from there."""
    return sys.stdin.buffer.raw.readline().decode(errors="replace")

def customize_plainly(out):
    """The same without a real terminal: one question after the other."""
    chosen = set(KEYS)
    for extra in EXTRAS:
        out.write(f"  {extra.title}: {extra.about}? [Y/n]: ")
        out.flush()
        answer = read_line()
        if not answer:
            return None
        if answer.strip().lower().startswith("n"):
            chosen.discard(extra.key)
    return frozenset(chosen)

def ask(out):
    out.write("Do you want to install the extra apps and features?\n")
    for extra in EXTRAS:
        out.write(f"  - {extra.title}: {extra.about}\n")
    while True:
        out.write("  1) Yes, all of them\n  2) No\n  3) Customize\nChoose 1-3 [1]: ")
        out.flush()
        answer = read_line()
        if not answer:
            return None
        answer = answer.strip().lower()
        if answer in ("", "1", "y", "yes"):
            return frozenset(KEYS)
        if answer in ("2", "n", "no"):
            return frozenset()
        if answer in ("3", "c", "customize"):
            return (customize if sys.stdin.isatty() else customize_plainly)(out)

if __name__ == "__main__":
    # retrora1n.command reads the answer from the output, so the questions go to the other one.
    try:
        picked = ask(sys.stderr)
    except KeyboardInterrupt:
        picked = None
    if picked is None:
        sys.exit("cancelled")
    print(text(picked))
