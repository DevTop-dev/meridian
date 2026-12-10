# On-device mode (no computer after a one-time pairing)

## How it works

1. **Once, on any Mac or Windows PC:** `companion/pair-iphone-mac.command` or
   `companion/pair-iphone-windows.bat` (calls `meridian_pair.py`). With the iPhone
   plugged in, it:
   - makes sure the iPhone trusts the computer (Trust prompt),
   - reads that computer's lockdown pairing record for the iPhone
     (`/var/db/lockdown/<UDID>.plist` on macOS, `%ProgramData%\Apple\Lockdown\<UDID>.plist`
     on Windows, `~/.pymobiledevice3/<UDID>.plist` as fallback),
   - turns on network connections for lockdownd, checks Developer Mode and mounts the DDI,
   - shows a QR code: `meridian://import-pairing?url=http://<pc>:<port>/p/<token>`.
     Meridian downloads the file once (the link dies after one download) and
     also a copy is saved next to the script (AirDrop / Files fallback).
2. **On the iPhone, from then on:** LocalDevVPN (App Store) routes `10.7.0.1` back
   into the phone. Meridian's Rust shim (`ondevice-shim/`, on the MIT `idevice`
   crate) connects to the phone's own lockdownd at 10.7.0.1 with the pairing file,
   opens CoreDeviceProxy → software TCP tunnel → RSD → DVT LocationSimulation, the
   same service Xcode uses.
3. **After a restart** iOS unmounts the Developer Disk Image. Meridian keeps a copy
   (downloaded once from github.com/doronz88/DeveloperDiskImage, ~20 MB) and mounts
   it again via `mrd_mount_ddi` (Apple signs each mount online → needs internet).
4. **Staying on:** the simulation lives as long as Meridian's connection. The shim
   re-sends the coordinate every 4 s and Meridian keeps itself alive with background
   location updates while a location is active. If iOS kills the app, the phone
   returns to its real location; opening Meridian re-applies it.

## Build (on a Mac)

```bash
cd ondevice-shim && ./build-ios.sh     # installs Rust if needed, builds libmeridian_ondevice.a
cd .. && xcodegen generate             # picks up Meridian/Config/OnDevice.local.xcconfig
open Meridian.xcodeproj                # Run on the iPhone
```

Without `build-ios.sh` the app still builds; the on-device backend then reports
"not built in" and the Companion backend works as before.

## Status and limits (honest)

- `ondevice-shim/src/glue.rs` was written against idevice **0.1.68**'s published API
  (call order taken from idevice's own `tools/src/location_simulation.rs`). It has
  **not been compiled or run on a device yet**. Compile errors, if any, are confined
  to that file; the C ABI and Swift side do not change.
- The Swift code has not been compiled in this environment either.
- iOS **17.4 – 26.3**. iOS 26.4+ replaced this pairing path with RPPairing; not
  supported on-device yet (the Companion still works).
- Re-pair after "Reset Location & Privacy", erasing the phone, or if the computer's
  pairing is removed.
- The pairing file is a device credential. It never leaves the phone after import
  (stored with complete file protection).
- References that use the same approach: StikDebug (AGPL-3.0), Locus (MIT).
