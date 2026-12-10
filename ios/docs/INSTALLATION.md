# Installation

Meridian uses a private developer service, so it can't ship through the App Store. These are the legitimate ways to install it.

## A. Install the iOS app

| Method | Who | Validity | Notes |
|---|---|---|---|
| **Xcode, free Apple ID** | Anyone with a Mac | 7 days, then reinstall | Small limit on active sideloaded apps per device. Easiest way to start |
| **Xcode / ad-hoc, paid Apple Developer Program** ($99/yr) | Developers | 1 year | Register device UDIDs. Best for daily use |
| **SideStore / AltStore (classic)** with an `.ipa` | Mac/PC users, free Apple ID | 7 days, auto-refresh | SideStore refreshes on-device using a pairing file and LocalDevVPN. AltStore needs AltServer on your computer |
| **Sideloadly** | Windows/macOS | 7 days with free ID | Signs with your Apple ID |
| **EU alternative marketplace / web distribution** (e.g. AltStore PAL) | EU users, iOS 17.4+ | Per marketplace | Apps still need Apple notarization. An app driving private developer services is unlikely to pass review. Don't count on this route |
| **Enterprise certificates** | — | — | Only for in-house employee apps. Using them for public distribution breaks Apple's terms. Not an option |

### Build steps (Xcode)
1. `brew install xcodegen` → `cd Meridian && xcodegen generate`
2. Open `Meridian.xcodeproj`, select the **Meridian** target › Signing & Capabilities, and pick your Team (a free Apple ID works).
3. Connect the iPhone/iPad, select it as the run destination, and press Run.
4. On the device: Settings › General › VPN & Device Management › trust your developer certificate.
5. Settings › Privacy & Security › **Developer Mode** › On › restart › confirm.

To make an `.ipa` for SideStore/AltStore/Sideloadly: Product › Archive › Distribute App › Custom › Development (or Ad Hoc). Or build unsigned and let the sideloading tool sign it.

## B. Companion backend (recommended)

On a Mac, Windows or Linux computer on the same Wi-Fi as the iPhone:

```bash
cd companion
python3 -m pip install -r requirements.txt
# Terminal 1 (admin rights: it creates a network tunnel to the device)
sudo pymobiledevice3 remote tunneld        # Windows: run an Administrator terminal, no sudo
# Terminal 2
python3 meridian_companion.py
```

1. Connect the iPhone by USB the first time, unlock it, and tap **Trust**.
2. The companion mounts the Developer Disk Image automatically. It also prints a **pairing link + QR code**. Scan the QR code with the iPhone Camera and Meridian opens already paired.
3. In Meridian › Settings, tap **Connect / test**. The checklist should show Developer Mode ✓ and DDI ✓.
4. After the first pairing, Wi-Fi works as long as the device is on the same network. Keep the companion running while you simulate.

Useful flags: `--udid <UDID>` (several devices attached), `--rotate-token` (revoke old pairings), `--dry-run` (test the app without a device), `--start-tunneld` (start the tunnel daemon in the same process, as root).

**Security:** the companion listens on your LAN and requires the bearer token from the pairing link. Run it only on trusted networks. Use `--host 127.0.0.1` together with a USB-only setup if you want no LAN exposure.

## C. On-device backend (advanced, no computer after setup)

See `ON_DEVICE_BACKEND.md`. In short:

1. Install **LocalDevVPN** from the App Store. It's a loopback VPN, so traffic stays on the phone.
2. Create a **pairing file** once on a computer with `idevice_pair` (iOS 18–26: RPPairing file) or `pymobiledevice3 lockdown pair`. Transfer it to the phone and import it in Meridian › Settings.
3. Build Meridian with the `MERIDIAN_IDEVICE` flag and the shim library linked.
4. Connect LocalDevVPN, then tap Connect in Meridian.

## Troubleshooting
- **"tunneld not reachable"**: start `pymobiledevice3 remote tunneld` with admin rights.
- **"No device tunnel"**: unlock the phone, check Developer Mode is on, and re-trust the computer (Settings › General › Transfer or Reset › Reset Location & Privacy resets trust).
- **Stuck at an old location**: Dashboard › Force reset. Otherwise toggle Location Services, or restart the device.
- **After an iOS update**: update pymobiledevice3 (`pip install -U pymobiledevice3`). New iOS releases often need a new version.
