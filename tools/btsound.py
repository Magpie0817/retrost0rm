"""AirPods went silent for good after a pause or between two songs, and dropped the connection for calls after ten seconds.
Both faults are in iOS 6's Bluetooth server (usr/sbin/BTServer, MobileBluetooth-85.10.1). Dane Bentley found them
(ios6-airpods-fix), KiwiOnGit repaired them for Skeuse with a library. Here the program itself is changed, the code is btsound.S.
Sign the file again afterwards."""
import btguard

# File offset, old bytes, new bytes. The address is the offset + 0x1000.
CHANGES = (
    # In a function nobody calls.
    (0x010918,
     "f0b503af2de9000d8ab0d0f8fc2000f1c005049028460591069257f06bfa4ff0000b044607aeda4607e03046b3f02cfa0bf1010b04340af1"
     "010a069882455ed2228808a8294657f06df92188284657f0d9f90328eed13046b3f0f2f9204601210022e2f057fc80463046b3f029fab8f1"
     "000fdad0fbf712fdfef700fc01210546bbf0a2fa03281adb28684bf293420321c0f211027a4486684bf6671340f2a320c0f2",
     "4eb53df132ef41f29665c0f223057d44029bdb0108bf4ff48063d5e90026c5e90001801a61eb0601000a40ea0160d5e9022642f29f418842"
     "0ed940f2712140f2261cb0fbf1f606fb110000fb0cf0b0fbf1f006fb0c001618206810b900260120206030463344c5e90203040a4ebd10b5"
     "0446ddf013fe90b9217b03290fd162890e2a0cd36168096844f62b12c4f65002914204d1204602a10122ddf0fffd10bd0d00"),
    # Every sound packet carries a time. It only moved on with each packet, so after a pause all of them were late. It also
    # counted milliseconds instead of samples.
    (0x010AEA, "20684fea1024", "fff715ff00bf"),
    # AirPods don't end their battery message with a line end. The server waited for it and never answered.
    (0x114980, "d9f718fe", "fcf601f8"),
)

def repair(path):
    btguard.change(path, CHANGES)
