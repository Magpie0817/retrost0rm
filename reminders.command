#!/bin/bash
# iCloud Reminders on iOS 6: sets up a small program on this Mac that shares them with the iPhone.
set -euo pipefail
cd "$(dirname "$0")"

id=org.retrora1n.reminders
app="$HOME/Applications/Reminders for iOS 6.app"
data="$HOME/Library/Application Support/Reminders for iOS 6"
agent="$HOME/Library/LaunchAgents/$id.plist"
src=tools/reminders
port=8643
setup_port=8642
domain="gui/$(id -u)"

stop() {
    launchctl bootout "$domain/$id" 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        launchctl print "$domain/$id" >/dev/null 2>&1 || return 0
        sleep .5
    done
}

if [ -e "$agent" ]; then
    echo "Reminders for iOS 6 is set up on this Mac."
    echo "  1) Connect an iPhone, or update"
    echo "  2) Remove it from this Mac"
    read -r -p "Your choice (Enter cancels): " choice || choice=
    case $choice in
        1) ;;
        2)
            stop
            rm -f "$agent"
            rm -rf "$app"
            rm -f "$data"/{key,certificate,authority}.pem "$data"/{settings,names}.json "$data"/{code,status}
            echo "Removed. On the iPhone, also remove the profile: Settings > General > Profile."
            echo "The record of changes made by the iPhone is still in:"
            echo "  $data"
            exit 0
            ;;
        *) exit 0 ;;
    esac
fi

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
    echo "ERROR: This needs macOS 14 or newer." >&2
    exit 1
fi
if ! xcode-select -p >/dev/null 2>&1; then
    echo "ERROR: Run xcode-select --install first, then start this again." >&2
    exit 1
fi

echo "Building..."
umask 077
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
new="$work/new.app"
mkdir -p "$new/Contents/MacOS" "$new/Contents/Resources" "$HOME/Applications" "$HOME/Library/LaunchAgents" "$data"
cp "$src/Info.plist" "$new/Contents/"
cp "$src/server.py" "$src/ical.py" "$new/Contents/Resources/"
xcrun clang -fobjc-arc -O2 -Wall -mmacosx-version-min=14.0 "$src/bridge.m" -o "$new/Contents/MacOS/reminders" \
    -framework AppKit -framework EventKit -framework CoreLocation
codesign -f -s - "$new" 2>/dev/null

stop
rm -rf "$app"
mv "$new" "$app"

name="$(scutil --get LocalHostName).local"
/usr/bin/python3 - "$data/settings.json" "$name" "$port" "$setup_port" <<'PYTHON'
import json, secrets, sys, uuid
path, host, port, setup_port = sys.argv[1:]
try:
    with open(path) as file:
        settings = json.load(file)
except (OSError, ValueError):
    settings = {"id": str(uuid.uuid4()), "user": "reminders", "password": secrets.token_urlsafe(24)}
settings.update(host=host, port=int(port), setup_port=int(setup_port))
with open(path, "w") as file:
    json.dump(settings, file, indent=1)
PYTHON
if ! openssl x509 -in "$data/certificate.pem" -noout -text 2>/dev/null | grep -qF "DNS:$name"; then
    bash "$src/certificate.sh" "$data" "$name"
fi

code=$(/usr/bin/python3 -c 'import secrets; print("%06d" % secrets.randbelow(10 ** 6))')
rm -f "$data/status"
printf %s "$code" > "$data/code"
/usr/bin/python3 - "$agent" "$id" "$app/Contents/MacOS/reminders" "$data/log.txt" <<'PYTHON'
import plistlib, sys
path, label, program, log = sys.argv[1:]
with open(path, "wb") as file:
    plistlib.dump({"Label": label, "ProgramArguments": [program], "RunAtLoad": True, "KeepAlive": True,
                   "LimitLoadToSessionType": "Aqua", "AssociatedBundleIdentifiers": [label],
                   "StandardErrorPath": log}, file)
PYTHON
chmod 644 "$agent"
launchctl bootstrap "$domain" "$agent"

echo
echo "If this Mac asks about access to your reminders, allow it."
until [ -s "$data/status" ]; do
    sleep 1
done
if [ "$(cat "$data/status")" != allowed ]; then
    echo "This Mac doesn't allow access yet. Turn on Reminders for iOS 6 in"
    echo "System Settings > Privacy & Security > Reminders, then start this again."
    exit 1
fi
echo
echo "On the iPhone, in the same Wi-Fi network:"
echo "  1. Open this page in Safari:  http://$name:$setup_port"
echo "  2. Type this code:            $code"
echo "  3. Tap Install."
echo
echo "The code works for 15 minutes. Leave this Mac on, the iPhone syncs whenever it can reach it."
