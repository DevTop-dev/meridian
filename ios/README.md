# Meridian: system-level location simulation for iPhone & iPad

Meridian sets the location **iOS itself reports to every app**. It doesn't draw a fake pin inside its own UI. It drives Apple's developer location-simulation service (the DVT `LocationSimulation` channel Xcode uses), then reads CoreLocation back to **verify** that the change is system-wide.

> Read `docs/TECHNICAL_FEASIBILITY.md` first. It explains what iOS allows, why no App Store app can do this, and what can and can't be claimed about apps like Snapchat, Bump and Locator.

## Features
- **Interactive world map** (MapKit, standard and satellite) with tap-to-select, Apple place search and address search.
- **Exact coordinates:** paste decimal, DMS, degrees-decimal-minutes, Google/Apple Maps links or `geo:` URIs.
- **Teleport** with distance and realistic travel-time readout.
- **Route mode:** continuous movement along waypoints at walk, run, cycle or drive speed, with background keep-alive.
- **Dashboard:** active simulation, live CoreLocation readout (accuracy, `sourceInformation` flags), backend health, Developer Mode and DDI status, and a full activity log.
- **Verification:** after every change, Meridian checks that CoreLocation reports the target within 30 m.
- **Verification Lab:** a structured protocol and results matrix for third-party apps. Every app starts **Unverified**. Results export to CSV.
- **Saved places**, re-apply from history, force reset.
- iPhone and iPad (iOS 17+), light and dark mode, Dynamic Type, VoiceOver labels.

## Architecture
```
Meridian/                SwiftUI app (iOS 17+)
  App/                   entry point, pairing deep link (meridian://pair)
  Core/                  CoordinateParser, Geo (haversine, great-circle interpolation)
  Models/                SwiftData: SavedPlace, LocationEvent, CompatibilityRecord
  Services/              LocationController (state), SystemLocationProbe (CoreLocation),
                         RoutePlayer, PlaceSearch
  Backends/              LocationBackend protocol
    CompanionBackend     HTTP → companion on Mac/PC  (complete)
    OnDevice/            C ABI + Swift backend → Rust shim → idevice (scaffold)
  Views/                 Map, Dashboard, Places, Lab, Settings
companion/               Python service: pymobiledevice3 tunneld → RSD → DVT
ondevice-shim/           Rust staticlib implementing meridian_ondevice.h
MeridianTests/           parser, geo, route and pairing tests
docs/                    feasibility, installation, on-device backend, compatibility testing
```

## Quick start
1. `xcodegen generate`, open the project, set your Team, run on the device (`docs/INSTALLATION.md`).
2. Turn on Developer Mode on the device.
3. On your computer: `sudo pymobiledevice3 remote tunneld`, then `python3 companion/meridian_companion.py`.
4. Scan the pairing QR code with the iPhone Camera, tap **Connect / test** in Meridian, choose a place, and tap **Set Location**.
5. Check the Dashboard says **"iOS reports this location"** before you test any app.

## What was verified and what wasn't
| Item | Status |
|---|---|
| Companion HTTP API (auth, set, clear, validation, state persistence) | Tested here in dry-run mode |
| Companion pymobiledevice3 engine (session reuse, retry after a dropped session, multi-device errors) | Tested here against API stubs. **Needs a real-device run** |
| Coordinate parser logic | Checked here against all test vectors (Python port). Swift unit tests included |
| Swift app | Written for Xcode 16/26 and iOS 17+. **Not compiled in this environment** (no Swift toolchain). Expect small fixes on first build |
| On-device Rust glue | Scaffold. Must be checked against a pinned idevice version |
| Snapchat / Bump / Locator accepting the simulated location | **Not verified.** Use the Verification Lab |

## Responsible use
Using a simulated location can break apps' terms of service and lead to account loss. Misleading people who rely on your shared location can hurt them. Meridian is built for development, testing, privacy and research. Use it on devices you own.
