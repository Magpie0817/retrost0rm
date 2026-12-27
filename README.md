# retrora1n

**iOS 6.1.4 on the iPhone 7.** This guide takes you from a stock iPhone 7 to a working iOS 6, step by step. The script builds everything on your own Mac from Apple's original files, installs it and starts it.

This is a fork of [epf78tv/retrora1n](https://github.com/epf78tv/retrora1n), which brought [Skeuse](https://github.com/KiwiOnGit/Skeuse) from the iPhone SE to the iPhone 7. The fork adds cellular, more Wi-Fi networks, the Home button click, saving the phone's activation files, and tweaks for today's services.

> [!WARNING]
> **Work in progress.** This is a first version of the guide, and [some parts](#what-works) don't work or haven't been tested yet. Step 1 has never run on a real phone in its current form. Unless you want to help testing, wait for the first release.
>
> Installing **erases the phone**. And iOS 6 only starts with help from your Mac: after every restart you have to [boot it](#4-boot) again.

**Contents:** [What works](#what-works) · [What you need](#what-you-need) · [1. Save your activation files](#1-save-your-activation-files) · [2. Build](#2-build) · [3. Install](#3-install) · [4. Boot](#4-boot) · [5. Set up](#5-set-up) · [6. Cellular](#6-cellular-experimental) · [Everyday use](#everyday-use) · [Problems](#problems) · [Back to iOS 15](#back-to-ios-15)

## What works
Tested on an iPhone 7 A1660 (`iPhone9,1`), unless it says otherwise.

| | |
|---|---|
| ✅ Wi-Fi | WPA, WPA2 and WPA2/WPA3 mixed. Networks that only allow WPA3 can't be joined. |
| ✅ Home button click | Three strengths, like on iOS 10. |
| ✅ App Store | Works without extra tweaks. |
| 🧪 Signal and carrier name | Works on `iPhone9,1`. Not tested on `iPhone9,3`. |
| 🧪 SMS and mobile data | Work with Skeuse on the iPhone SE. Not tested here yet. |
| ❌ Calls | Being worked on. Many carriers have shut down 2G and 3G, so calls need VoLTE, and that is still off. |
| ❌ Siri | Being worked on. It stops because the phone's activation certificate is missing. Step 1 saves it, but Siri with it hasn't been tested yet. |
| ❌ Bluetooth headphones | [Reported](https://github.com/epf78tv/retrora1n/issues/9) to disconnect right after connecting. |

## What you need
- **An iPhone 7**, not the Plus. Look at **Settings > General > About > Model Number** and tap it to see the number with the A. A1660, A1779 and A1780 are `iPhone9,1` (Qualcomm modem), A1778 is `iPhone9,3` (Intel modem).
- **Its original screen.** With some replacement screens, touch [doesn't work](https://github.com/epf78tv/retrora1n/issues/3).
- **It must be your own phone, and it has to activate normally on iOS 15.** This project doesn't remove Activation Lock or a carrier lock.
- **A Mac** with 20 GB of free space and [Python](https://www.python.org/downloads/) 3.10 or newer. Apple's command line tools are installed automatically if they are missing.
- **A Lightning cable.**
- **A backup of your data.** Everything on the phone is erased, and iOS 6 can't use a backup from a newer iOS.

Download the project with the green **Code** button above > **Download ZIP**, and unpack it to a place where it can stay. You need this folder every time you start the phone. Then double-click **retrora1n.command** to open the menu.

### DFU mode
Several steps ask for DFU mode. Connect the phone to the Mac, then:

1. Hold **Power** and **Volume Down** together for 8 seconds.
2. Let go of Power, but keep holding Volume Down for about 5 more seconds.

The screen stays black. If the Apple logo or a cable shows up, try again. The script notices by itself when it worked.

## 1. Save your activation files
**Do this before you install.** Siri and cellular need two files that Apple makes for your phone when it is activated: an activation certificate and a modem ticket. iOS 6 can't get them on its own, and installing erases them. Without them iOS 6 still runs, but Siri and cellular can't.

> [!IMPORTANT]
> **Everybody has to save their own files.** They are made for one single phone, so files from someone else are useless on yours. They also identify your phone, so never upload or share them.

The phone has to run iOS 15 for this step. If it already has iOS 6, [go back to iOS 15](#back-to-ios-15) first.

1. Update the phone to the newest iOS 15, or restore it in Finder.
2. Put in your SIM card and set the phone up as usual, with Wi-Fi. **Skip the passcode and Touch ID.** You don't need an Apple ID, choose **Set Up Later** when it asks for one.
3. Check that the carrier name and signal show up, and that a call or mobile data works.
4. If the phone has a passcode, turn it off in **Settings > Touch ID & Passcode**.
5. Press **4** in the menu and put the phone in [DFU mode](#dfu-mode).
6. The script lists what it found. The *activation certificate* and the *modem ticket* have to say **found**. The phone's data is only read, and it restarts into iOS 15 afterwards.
7. Copy the folder `inputs/phone` to a safe place, for example a USB stick. Each phone has its own folder in there.

Installing puts the files back by itself, always on the phone they came from.

## 2. Build
Press **1**. The first time, the script downloads Apple's firmware (iOS 6.1.4 for the iPhone 5 and iOS 10.2.1 for the iPhone 7) and the tools it needs. Then it asks two questions:

- **Tweaks for today's services?** Installs a few [Cydia tweaks](#tweaks), so they work from the first start.
- **Cellular?** Only say yes if you saved your files in step 1. It stays off until you [turn it on](#6-cellular-experimental).

If you have the firmware files already, put them into `inputs/ipsw` before you build:
- `iPhone5,1_6.1.4_10B350_Restore.ipsw`
- `iPhone_7_10.2.1_14D27_Restore.ipsw`

To build again with other answers, delete the file in the `out` folder first.

## 3. Install
Press **2** and type `ERASE` to confirm.

The script asks for [DFU mode](#dfu-mode) **twice**: once to install iOS 6, and once more to prepare the storage and put your saved files back. Installing often needs several tries on this chip. That is normal, just enter DFU mode again when the script asks for it.

## 4. Boot
Press **3** and put the phone in [DFU mode](#dfu-mode) again. If the first try fails, the script asks you to repeat it. After a while iOS 6 appears.

You need this step after every restart, and also when the battery ran empty. Until then the phone shows the recovery screen or stays black. Nothing is lost.

## 5. Set up
Go through the iOS 6 setup and join your Wi-Fi. For networks that only allow WPA3, switch the router to WPA2/WPA3 mixed mode.

The phone can be reached over SSH with the well-known password `alpine`. Change it if you use Wi-Fi networks you don't control: log in as `root` and run `passwd` and `passwd mobile`.

### Tweaks
If you said yes while building, these are installed already. You can update and remove them in Cydia.

- **Veteris:** a store with old app versions. Get YouTube and other apps there.
- **TubeReplacer:** makes the old YouTube app work.
- **GoogleFix:** Google in Safari.
- **iCloudMailFix:** iCloud Mail and Notes. You have to add the mail account by hand, see **Settings > iCloud Mail Fix > Instructions**.
- **Retranslate, PinterestFix, FixMyFriends:** for the Google Translate, Pinterest and Find My Friends apps.

To add them later, use the Cydia sources `https://repo.victorlobe.me/` and `https://cydia.preloading.dev/`. Don't add tweaks that repair the App Store, Maps, Weather, Stocks or secure connections. That is built in already, and a second fix can break it.

## 6. Cellular (experimental)
This needs an IPSW built with cellular, and the files from step 1. Finish the iOS 6 setup first.

1. Look up the phone's IP address in **Settings > Wi-Fi**, behind the blue arrow next to your network.
2. Open Terminal on your Mac and log in, with your phone's address instead of `PHONE-IP`. The password is `alpine`, unless you changed it:
   ```sh
   ssh -o HostKeyAlgorithms=+ssh-rsa root@PHONE-IP
   ```
3. Turn cellular on:
   ```sh
   /usr/libexec/skeuse-cellular enable
   ```
   For mobile data, also run `/usr/libexec/skeuse-cellular data-enable`. Your carrier may charge for it.
4. Turn the phone off with the slider and [boot](#4-boot) it again.

`/usr/libexec/skeuse-cellular disable` turns everything off at the next boot.

**APN:** some carriers, mostly resellers, need their own. Set it in **Settings > General > Cellular > Cellular Data Network**. It applies within a few seconds once mobile data is on. Leave the field empty to go back to your carrier's.

## Everyday use
- **Restarting:** turn the phone off with the slider, enter DFU mode and press **3**. Don't force it off if you can avoid it, because that can damage files, most of all right after installing something.
- **Home button:** choose how strong the click feels in **Settings > General > Home Button**.
- **More options** are in **Settings > Skeuse**.
- **Keep the project folder.** `inputs` holds the files that start *your* phone, and your activation files. Without it you have to install again. To use a newer version of this project, move `inputs` into the new folder.

## Problems
- **The phone doesn't enter DFU mode:** use another cable or another port, and connect it directly instead of through a hub or display. Timing matters, so just try again.
- **It hangs while installing or booting:** a part of the process fails often on this chip. The script notices it and asks for DFU mode again. Several tries are normal.
- **"no activation certificate" or "no modem ticket":** the phone wasn't fully activated. Start iOS 15, check that the SIM works, wait a few minutes and save again.
- **"could not open the phone's storage":** the phone needs iOS 15 without a passcode.
- **An app or tweak crashes the home screen:** remove it in Cydia. Install tweaks one at a time, so you know which one it was.
- **Something else:** open an [issue](https://github.com/channelramble/retrora1n/issues) with your model number and what the script said last. The logs are in `inputs/ipsw`. Remove serial numbers and other long numbers before you post them.

## Back to iOS 15
Connect the phone, put it in [DFU mode](#dfu-mode), open Finder, select the phone and click **Restore**. That installs the newest iOS 15 and erases iOS 6. Your saved activation files stay on the Mac.

## Sharing
Please share this page, and not your finished build. The file in `out` contains Apple's software, and `inputs` holds your phone's own files. Everybody can build it for themselves in the steps above.

## Command line
The menu runs `build.py`, which you can also use directly:

```sh
python3 build.py save                        # step 1: save the phone's activation files (iOS 15)
python3 build.py build --tweaks --cellular   # step 2: both options can be left out
python3 build.py check                       # check a finished build
python3 build.py install                     # step 3
python3 build.py boot                        # step 4
python3 build.py fix-var                     # write the data partition and the saved files again
```

`python3 build.py fetch --tweaks` downloads everything beforehand, and `--offline` builds without a connection afterwards.

## Plans
- Calls over VoLTE
- Siri with the phone's own activation certificate
- A dark mode that keeps the look of iOS 6
- Turning cellular on without Terminal
- Linux

## Credits
Thanks to everyone who made this project possible!

- **[epf78tv](https://github.com/epf78tv/retrora1n)** (retrora1n, the port to the iPhone 7)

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

## License
[GPL-2.0](LICENSE), like Skeuse and retrora1n. Not affiliated with Apple.

## AI usage
The original project and this fork are made with the help of AI. What has been tested on a real phone is listed under [What works](#what-works).
