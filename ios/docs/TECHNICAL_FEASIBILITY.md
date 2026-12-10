# Technical feasibility: changing the location iOS reports

*Researched December 2026, covering iOS 17 through iOS 26.x. Apple changes this area often, so re-check it after every major iOS release.*

## 1. Two different things called "changing location"

| | **In-app location** | **System-reported location** |
|---|---|---|
| What changes | Coordinates this app draws or uses internally | The coordinate iOS location services (CoreLocation) give to **every** app |
| Seen by Snapchat, Bump etc.? | No. Each app is sandboxed and asks CoreLocation itself | Yes, at the raw-data level |
| Can a normal App Store app do it? | Yes, trivially | **No.** There is no public API or entitlement |
| Meridian does | No (the brief rules it out) | **Yes**, via Apple's developer location-simulation service |

A third-party iOS app runs in a sandbox. It can't hook other processes, can't inject into `locationd`, and has no public API to set the system location. `CLLocationManager` only *reads*. Developers have asked Apple on its forums whether an App Store app can simulate the system location for other apps on-device. No supported API or entitlement exists for that.

## 2. The mechanism that actually works (no jailbreak)

Xcode's "Simulate Location" for a physical device uses a **developer service on the iPhone itself**:

- **iOS ≤ 16:** lockdown service `com.apple.dt.simulatelocation`, available after mounting the Developer Disk Image (DDI).
- **iOS 17+:** Apple removed that legacy service. Developer services are now reached over a **trusted tunnel** (RemoteServiceDiscovery, RSD). Location simulation is the DVT instruments channel `LocationSimulation`. It needs:
  1. **Developer Mode** on (Settings › Privacy & Security). This also needs a restart.
  2. A **pairing record** between the device and a host (the "Trust This Computer" pairing).
  3. The **personalized DDI** mounted. It is signed per device by Apple's TSS and unmounted on reboot.
  4. A **tunnel** to the device's RSD endpoint (`pymobiledevice3 remote tunneld`, Xcode's CoreDevice, or idevice's software tunnel).

While it's active, iOS location services report the simulated coordinate system-wide, so every app reading CoreLocation gets it. This is how all current "no-jailbreak" location changers work: open-source ones like GeoPort and iFakeLocation 2.x (which hands iOS 17/18/26 off to pymobiledevice3), and the commercial desktop tools. Meridian uses the same Apple service, not a workaround of its own.

### Transports Meridian supports

| Backend | How it reaches the developer service | Needs a computer | Status in this project |
|---|---|---|---|
| **Companion** (default) | Python service on Mac, Windows or Linux uses pymobiledevice3: tunneld → RSD → DVT `LocationSimulation`. The iPhone app sends commands over Wi-Fi | Yes, while simulating | **Complete.** HTTP layer and engine tested against stubs. Needs testing on a real device |
| **On-device tunnel** | App connects to its *own* device's developer services through a loopback VPN (LocalDevVPN, `10.7.0.1`) with a pairing file, using the `idevice` Rust library | Only once, to create the pairing file | **Integration scaffold.** Swift side and C ABI complete. The Rust glue must be checked against a pinned idevice version |

The on-device route is proven in practice. StikDebug is built on idevice and ships location simulation over RPPairing in recent releases. Locus is an MIT app that teleports location through idevice's FFI and LocalDevVPN. Both need a sideloaded app, a pairing file and LocalDevVPN.

## 3. Things that do NOT change GPS

- **VPN:** changes the network route and your apparent IP address only. LocalDevVPN is used purely as a loopback *transport* to the device's own services. The location change comes from the DVT service, not from the VPN.
- **Configuration / MDM profiles:** no profile payload sets GPS coordinates. MDM can query location only in Lost Mode on supervised devices. It can't set it.
- **Region, time zone or language:** these don't affect CoreLocation coordinates.
- **External GPS accessories (MFi):** a real route to other coordinates at the hardware level, but it needs certified hardware. CoreLocation also marks these fixes with `sourceInformation.isProducedByAccessory`.
- **Jailbreak tweaks:** they work by hooking `locationd`, but there's no public jailbreak for current iOS releases. Out of scope.
- **TrollStore and private `CLSimulationManager`:** only available on old iOS versions. Out of scope.

## 4. iOS APIs and limits that affect third-party apps

- **CoreLocation is the single source.** `CLLocationManager`, `CLLocationUpdate.liveUpdates()`, MapKit's user location and `CLMonitor` region events all read from `locationd`. A DVT simulation feeds that source, so apps get the simulated coordinate as raw data.
- **`CLLocation.sourceInformation`** (iOS 15+) exposes `isSimulatedBySoftware` and `isProducedByAccessory`. Apple suggests apps can reject locations flagged as simulated. Several developers report on Apple's forums that the flag stays `false` for DVT simulation started by third-party desktop tools, even though it's `true` under Xcode debugging. Meridian shows the flag but never relies on it, because Apple could change this behaviour at any time.
- **Cross-checks an app or its server can run:** IP geolocation, carrier and cell metadata, nearby Wi-Fi BSSIDs, time zone, "impossible travel" speed between fixes, accelerometer and step data vs. movement, and whether Developer Mode is on. Meridian changes none of these except the GPS coordinate.
- **Precise vs. approximate:** if the user gave an app "Approximate Location" only, that app gets a fuzzed position (simulated or not).
- **Server-side state:** apps like Snapchat and Bump publish your position to friends from their servers. What *you* see and what *others* see can differ, and can lag.
- **Persistence:** simulation lasts until it's cleared. A reboot ends it because the DDI unmounts. If a session drops mid-simulation, the device may keep the last coordinate. Recovery: run Clear again, toggle Location Services, or reboot.

## 5. Snapchat, Bump, Locator: what can and can't be claimed

**What's established:** with a verified DVT simulation, the CoreLocation feed these apps read carries the simulated coordinate.

**Not established in this research:** whether each app *accepts* and *publishes* it. That depends on app-specific checks that aren't documented and change over time. Snap's terms prohibit falsifying location, and user reports describe temporary locks and then bans for repeat offenders. Meridian therefore marks every third-party app **Unverified** until you record an observation in the Verification Lab (see `COMPATIBILITY_TESTING.md`).

"Locator" is ambiguous (several App Store apps share the name). Record the exact app name and version when you test.

## 6. Risks and responsibilities

- Developer Mode lowers some device protections. Keep a passcode and don't install untrusted developer-signed apps.
- A pairing file grants developer-level access to the device. Treat it like a password. Meridian stores it with complete file protection.
- Faking location can break apps' terms of service and lead to account loss. Deceiving people who rely on location sharing (family, partners, employers) can cause real harm.
- Apple can close or change this path in any iOS release, as it did with the iOS 17 move to RSD and the iOS 26.4 move to RPPairing.
