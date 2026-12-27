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
- Press **2** to install (put the phone in DFU when prompted).
- Press **3** to boot after installation and every time the phone reboots.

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

The modem needs an activation ticket from your own phone, so save it **before** installing:

1. On stock iOS 15, activate the phone with your SIM and check that cellular works. Jailbreak with palera1n, install OpenSSH, and copy this file to your Mac as `exported.plist`:
   `/private/var/wireless/Library/Preferences/com.apple.commcenter.device_specific_nobackup.plist`
2. Build with `python3 build.py build --cellular`, then install, boot and finish Setup as usual.
3. Run `iproxy 2222 22` (from libimobiledevice) in one Terminal window. In another, get a shell with `ssh -o HostKeyAlgorithms=+ssh-rsa -p 2222 root@localhost`. Copy the same file from iOS 6 to your Mac as `phone.plist`, and keep a backup. If it doesn't exist yet, make one with `plutil -create binary1 phone.plist`.
4. Put the ticket into it on the Mac:
   ```sh
   plutil -replace kPostponementTicket -xml "$(plutil -extract kPostponementTicket xml1 -o - exported.plist)" phone.plist
   plutil -replace kPostponementTicketLock -bool NO phone.plist
   ```
5. Copy `phone.plist` back to the same path on the phone. Then, on the phone:
   ```sh
   cd /private/var/wireless/Library/Preferences
   chown _wireless:_wireless com.apple.commcenter.device_specific_nobackup.plist
   chmod 600 com.apple.commcenter.device_specific_nobackup.plist
   launchctl stop com.apple.cfprefsd.xpc.daemon
   /usr/libexec/skeuse-cellular enable
   ```
6. Turn the phone off with the slider and boot tethered again. Forcing it off right after changing system files can damage them.

For mobile data, run `skeuse-cellular data-enable` and boot again. Your carrier may charge for it. `skeuse-cellular disable` turns everything off at the next boot. The log is `/var/tmp/cc10.out`.

Some carriers, mostly resellers, need their own APN. Set it in **Settings > General > Cellular > Cellular Data Network**, with a username and password if your carrier gave you one. It applies within a few seconds once mobile data is enabled, and an empty APN goes back to your carrier's.

Keep the exported files private, they belong to your phone only.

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
