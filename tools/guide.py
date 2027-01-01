"""What the script explains to its user. The help shows all of it, saving shows its part, and each text is only here.

Every line has to fit a terminal with 80 columns."""
from textwrap import indent

try:
    from . import device
except ImportError:
    import device

FILES = """\
activation certificate   for Siri
modem ticket             for calls and mobile data
device key               for push notifications and iMessage (push
                         connects with it, iMessage isn't tested yet)"""

BEFORE = """\
1. iOS 15 is set up, or at least activated, with your SIM card in.
2. No passcode:   Settings > Touch ID & Passcode > Turn Passcode Off
3. Find My off:   Settings > your name > Find My > Find My iPhone
4. It's plugged into this Mac and unlocked, and you tapped Trust."""

JAILBREAK = """\
iOS 15 keeps the device key where only the running system can read it. So
the script starts iOS 15 once with the jailbreak palera1n. It only lives in
memory: Apple's system isn't changed, your data stays, and the next restart
ends it. If an app called palera1n shows up on the phone, leave it alone."""

KEEP = """\
Copy that folder to another drive, and keep it private: whoever has it can
pretend to be your iPhone. The files work on no other phone. Every time you
install iOS 6, they go back on the phone by themselves.

If you ever set up iOS 15 again, save again before you install: the device
key is a new one then. It also runs out three years after the activation,
and only iOS 15 can get a new one."""

DFU = device.dfu_instructions() + """
The screen stays black. If the Apple logo shows up, try again. The script
notices by itself when it worked. Keep a MacBook open and unlocked, and
click Allow if it asks about a new accessory."""

REPLUG = "unplug the cable at the Mac and plug it back in"

def _part(title, *texts):
    return f"{title}\n" + "\n\n".join(indent(text, "   ") for text in texts)

def before_saving():
    return "\n\n".join((
        "This saves what Apple made for this iPhone when it was activated:", indent(FILES, "  "),
        JAILBREAK, "On the iPhone, before you start:", indent(BEFORE, "  ")))

def after_saving(folder, complete):
    return f"Saved in {folder}.\n{KEEP}\n\n" + (
        "Next, build and install iOS 6 (options 1 and 2)." if complete else
        "Something is still missing, see the warning above. If you want it, save again\n"
        "before you install: installing erases iOS 15, and only iOS 15 has it. If you\n"
        "can do without it, build and install iOS 6 (options 1 and 2).")

def text():
    return "\n\n".join((
        "retrost0rm: iOS 6.1.4 for the iPhone 7",
        "Installing erases the iPhone, and iOS 6 only starts with help from this Mac.\n"
        "The first time, take the steps in this order: 4, 1, 2, 3, and 5 for cellular.",
        _part("4) Save this phone's files, while it still runs iOS 15",
              "When an iPhone is activated, Apple makes files for this one phone. iOS 6\n"
              "can't get them by itself, and installing erases them:",
              indent(FILES, "  "),
              "On the iPhone, before you start:\n" + indent(BEFORE, "  "),
              "The script says what is still missing, and goes on by itself when it's\n"
              "done. Then it asks for DFU mode, see below.",
              JAILBREAK,
              "The files are in the folder inputs/phone afterwards.\n" + KEEP),
        _part("1) Build and verify the IPSW",
              "Puts iOS 6 together on this Mac, the iPhone isn't needed for it. The\n"
              "script asks which extras you want, and whether you want cellular. To\n"
              "change that later, take this option again, and install again.",
              "If you come from an older version of this project, move its folder inputs\n"
              "in here first, see \"A newer version\" in README.md."),
        _part("2) Install",
              "Erases the iPhone and installs iOS 6. You have to type ERASE first. The\n"
              "script asks for DFU mode twice: to install, and to put your files back."),
        _part("3) Just Boot",
              "Starts iOS 6 and asks for DFU mode, too. You need this after every\n"
              "restart, and when the battery was empty."),
        _part("5) Cellular on or off",
              "Calls, texts and mobile data are off until you turn them on here. They\n"
              "need a build with cellular (option 1) and the modem ticket (option 4).",
              "Finish the setup of iOS 6 first, and connect the iPhone while it's running.\n"
              "The script asks what to turn on, and for the APN if your carrier has its\n"
              "own. It counts from the next start, and the script offers to do that."),
        _part("6) Copy this Mac's messages to the iPhone (optional)",
              "iOS 6 can't load older messages from iCloud. If the app Messages on this Mac\n"
              "has them, this copies them to the iPhone, with pictures if you want. Nothing\n"
              "is copied unless you start it, here or with a double-click on the file\n"
              "messages.command.",
              "Finish the setup of iOS 6 first, open the app Messages there once, and\n"
              "connect the iPhone. The Terminal may only read your messages if you turn it\n"
              "on under Full Disk Access in the Mac's settings, the script opens them.",
              "You can repeat it, only what is new gets copied then. But messages that you\n"
              "have deleted on the iPhone come back, too. The same step also removes the\n"
              "copied messages again."),
        _part("DFU mode", DFU),
        _part("Signing in with your Apple ID on iOS 6",
              "Sign in with your Apple ID and your password, and tap Allow on your other\n"
              "device. iOS 6 then shows a box for the six-digit code.",
              "If there's no box and iOS 6 says that the password is wrong, type the code\n"
              "directly after the password, without a space. With the code 123456, that\n"
              "looks like this:",
              "  password123456"),
        _part("When it stops",
              "Several tries are normal on the iPhone 7, and a failed start loses nothing.\n"
              "The script notices most problems and asks for DFU mode again.",
              f"- \"Checkmate!\" and nothing moves for 10 seconds:\n  {REPLUG}, once.\n"
              "- The iPhone shows \"pongoOS>\": it just waits for the Mac. Leave the\n"
              "  phone and the cable alone, the script goes on by itself.\n"
              "- The iPhone stays at \"Booting\" for more than a minute:\n"
              "  this start hangs. Enter DFU mode again.\n"
              f"- The screen is black, but the script still waits for DFU:\n  {REPLUG}.\n"
              "- It keeps failing: try another cable (USB-A is best) and another port,\n"
              "  and restart the Mac.\n"
              "- The window was closed or the Mac went off while installing: take option 2\n"
              "  again, even if the script already said that part 1 is done.\n"
              "- iOS 6 is on the iPhone already, but its files were never saved: if you\n"
              "  need them, restore the iPhone in Finder. That erases it and brings iOS 15\n"
              "  back for option 4. Quit the menu before that, because a step that still\n"
              "  waits takes the iPhone as soon as it's in DFU mode."),
        "README.md in this folder explains everything in more detail."))
