# retrora1n

Build, install, and tethered-boot iOS 6.1.4 (10B350) on **iPhone 7 (`iPhone9,1` / `D10AP` and `iPhone9,3` / `D101AP`)**.

Forked from [Skeuse](https://github.com/KiwiOnGit/Skeuse).

I made the necessary patches and adaptations to get it running on the iPhone 7. (Using AI.)

> **Warning:** Installing erases all data on the phone. Every reboot requires a tethered boot from DFU.

## Requirements
- iPhone 7 (`iPhone9,1` / `D10AP` or `iPhone9,3` / `D101AP`)
- macOS with Xcode Command Line Tools (`xcrun`, `codesign`, `hdiutil`)
- Python 3.10+
- 20 GiB free disk space

The script will automatically download the IPSWs for you, although if you already have them or prefer to download them elsewhere, copy them to this path:

- `iPhone_7_10.2.1_14D27_Restore.ipsw — iPhone 7 (iPhone9,1 / iPhone9,3), iOS 10.2.1 (14D27)`
- `iPhone5,1_6.1.4_10B350_Restore.ipsw — iPhone 5 (iPhone5,1), iOS 6.1.4 (10B350)`

- ./inputs/ipsw

## Roadmap
- Linux support will be added eventually
- Cellular is experimental (see [Cellular](#cellular-experimental)). VoLTE isn't supported yet.

## Home button
Pick the click strength (1, 2 or 3) in **Settings > General > Home Button**, like on iOS 10. It changes right away, and 2 is the default.

## Wi-Fi
WPA, WPA2 and WPA2/WPA3 mixed networks work. Networks that only allow WPA3 can't be joined, so switch your router to WPA2/WPA3 mixed mode for those.

## Usage
Download using the green "Code" button in the repo to download the code zip and extract it.

Double-click **retrora1n.command**:
- Press **1** to build and verify the custom IPSW.
- Press **4** while the phone is still on iOS 15 to [save its own files](#saving-the-phones-files). Siri and cellular need them.
- Press **2** to install (put the phone in DFU when prompted).
- Press **3** to boot after installation and every time the phone reboots.

## Saving the phone's files
Siri needs the phone's own activation certificate and cellular needs its modem ticket. The phone only has them after a real activation, and installing erases them. So save them first:

1. Set the phone up on stock iOS 15 with your SIM, check that cellular works, and turn the passcode off.
2. Press **4** (or run `python3 build.py save`) and put the phone in DFU when prompted. Its data is only read, and it restarts into iOS 15 afterwards.

The files are kept in `inputs/phone`, with one folder per phone, and an earlier save is never overwritten. Installing puts them back on the same phone. Keep them private and make a backup, they only work on the phone they came from.
## Tweaks
Before building, the script asks if it should preinstall tweaks that make iOS 6 work with today's services, so they work from the first boot. Without the script, use `python3 build.py build --tweaks`. An IPSW you already built isn't changed, delete it from `out` to build a new one.

- **Veteris:** a store with old app versions.
- **TubeReplacer:** fixes the YouTube app, with sign-in.
- **Retranslate:** fixes the Google Translate app.
- **PinterestFix:** fixes the Pinterest app.
- **FixMyFriends:** fixes the Find My Friends app.
- **GoogleFix:** fixes Google in Safari.
- **iCloudMailFix:** fixes iCloud Mail and Notes. The mail account has to be added by hand, the steps are in **Settings > iCloud Mail Fix > Instructions**.

The apps themselves aren't included. Get YouTube and other old versions from Veteris.

You can update and remove the tweaks in Cydia, their sources are added too. If one can't be downloaded, the build goes on without it and you can install it in Cydia later.

## Cellular (experimental)
This runs the iOS 10 CommCenter with Skeuse's shim, like Skeuse does on the iPhone SE. There it gives signal, carrier name, SMS and LTE/3G data. It is off by default.

- **iPhone9,1 (Qualcomm modem):** tested on an A1660. It registers on LTE with signal and carrier name, even with the modem firmware that restoring installs. SMS, data and calls are still being tested.
- **iPhone9,3 (Intel modem):** not tested yet.

The modem needs the activation ticket from your own phone, so [save its files](#saving-the-phones-files) **before** installing. Then:

1. Build with `python3 build.py build --cellular`, install, boot and finish Setup as usual. Installing puts the ticket back.
2. Run `iproxy 2222 22` (from libimobiledevice) in one Terminal window. In another, get a shell with `ssh -o HostKeyAlgorithms=+ssh-rsa -p 2222 root@localhost` and run `/usr/libexec/skeuse-cellular enable`.
3. Turn the phone off with the slider and boot tethered again. Forcing it off right after changing system files can damage them.

For mobile data, run `skeuse-cellular data-enable` and boot again. Your carrier may charge for it. `skeuse-cellular disable` turns everything off at the next boot. The log is `/var/tmp/cc10.out`.

Some carriers, mostly resellers, need their own APN. Set it in **Settings > General > Cellular > Cellular Data Network**, with a username and password if your carrier gave you one. It applies within a few seconds once mobile data is enabled, and an empty APN goes back to your carrier's.

## Siri
Siri **hasn't been confirmed working yet**. Proven on an A1660 so far:

- Apple's Siri server still answers iOS 6. The sign-in stops on the phone, because its activation certificate is missing.
- iOS 10's sign-in helper (`absd`) runs on the phone and answers iOS 6's Siri. The DRM service behind it looks for exactly that certificate.

Installing puts the certificate back if you [saved the phone's files](#saving-the-phones-files). Signing in with it still has to be tested.

## Credits
Thanks to everyone who made this project possible!

### Skeuse contributors
- KiwiOnGit
- erhoof
- nickshanks347
- TJDownchurch

### Tools
- turdus_merula team (turdusra1n)
- checkra1n team and downstream contributors (pongoOS)
- LukeZGD (Legacy iOS Kit)
- libimobiledevice (irecovery)
- axi0mX (checkm8)
- Jay “Saurik” Freeman (Cydia, and Substrate)

### Skeuse Extras
- Victor Lobe (Veteris)
- Karen “akemi” (AppSync Unified)

### Tweaks
- Victor Lobe (Veteris, iCloudMailFix, GoogleFix, FixMyFriends, PinterestFix)
- Preloading (TubeReplacer, Retranslate)
- SpaceSaver2000-1 (Retranslate)

## AI usage disclosure:
Project is made with AI, although it is very stable, i verified and tested extensively.
If you're not okay with this, don't use this project.
(Side note: I hate AI projects that have overcomplications, this is simple and not spaghetti code, so if anyone wants to fork or contribute to it, it's clean code.)
