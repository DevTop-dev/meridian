Meridian Desktop
================

A normal app for your Mac or Windows PC (no terminal). From one window with a
map you can change:

  * iPhone / iPad  - the location iOS reports to ALL apps (Apple's developer
                     location simulation, over cable or the same Wi-Fi).
  * This computer  - the location websites see in Chrome / Edge / Brave, via the
                     Meridian Chrome extension (it follows the app automatically).
                     Honest limit: macOS and Windows have no supported way to
                     override the system location for native apps, so Meridian
                     does not change it for those.

Before you start (iPhone)
- iOS 17 or later, connected with a cable, unlocked, "Trust" tapped.
- Developer Mode on: Settings > Privacy & Security > Developer Mode (restart).

macOS
1. Install Python 3 from python.org if you don't have it (the app tells you).
2. Double-click  Meridian.app  (you can drag it to Applications first).
   First time macOS blocks it because it isn't from the App Store:
   right-click Meridian.app > Open > Open
   (or System Settings > Privacy & Security > "Open Anyway").
3. First start sets itself up (about a minute), then asks for your Mac password.
   That opens the developer connection to the iPhone.

Windows
1. Install Python 3 from python.org (tick "Add python.exe to PATH") and the free
   "Apple Devices" app from the Microsoft Store (or iTunes).
2. Double-click  Meridian.vbs  and allow administrator rights.
3. First start sets itself up (about a minute). Allow Python in the Windows
   Firewall prompt (Private networks) if you want to use the iPhone app too.

Using it
- Search a place, paste coordinates / a Google Maps link, or click the map.
- Pick the targets (iPhone, This computer) and press "Set location".
- "Back to real location" undoes it. Saved places are in the sidebar.
- The iPhone keeps the changed location while Meridian Desktop is open.
- Computer: install the Meridian extension; it picks up changes within 30 s
  (instantly when you open its popup). Untick "Follow Meridian Desktop" in the
  extension to control it by hand instead.

iPhone without a computer afterwards (on-device mode)
In the app open "Use the iPhone without a computer" with the iPhone plugged in,
press "Start one-time pairing", then scan the QR code with the iPhone.
Install LocalDevVPN (App Store) on the iPhone, turn it on, and in Meridian
choose Settings > On-device tunnel > Connect. Needs iOS 17.4 - 26.3.
Keep the pairing file private: it gives developer access to that iPhone.

Advanced (terminal)
start-mac.command / start-windows.bat run the same companion in a terminal;
pair-iphone-mac.command / pair-iphone-windows.bat do the one-time pairing.

Logs and settings: ~/Library/Application Support/Meridian (macOS),
%LOCALAPPDATA%\Meridian (Windows). Close the window to quit.
