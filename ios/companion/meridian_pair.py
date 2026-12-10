#!/usr/bin/env python3
"""
Meridian one-time pairing (macOS / Windows / Linux).

Run it once with the iPhone/iPad plugged in (the pair-iphone-* launchers do this
for you). It:
  1. finds the device and makes sure it trusts this computer,
  2. reads this computer's pairing record for it (the same record Finder /
     Apple Devices / iTunes use),
  3. turns on developer-service connections over the network interface and
     checks Developer Mode,
  4. sends the pairing file straight to Meridian on the phone (scan the QR code)
     and also saves a copy next to this script.

After that the Meridian app changes location on its own, through LocalDevVPN,
with no computer. The pairing file is a credential for this device: anyone who
has it (and can reach the phone) gets developer access. Keep it private.
"""

from __future__ import annotations

import json
import os
import platform
import plistlib
import secrets
import socket
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Optional

REQUIRED = ["DeviceCertificate", "HostPrivateKey", "HostCertificate", "RootPrivateKey",
            "RootCertificate", "SystemBUID", "HostID", "WiFiMACAddress"]
HERE = Path(__file__).resolve().parent


def say(msg: str = "") -> None:
    print(msg, flush=True)


def pmd(*args: str, timeout: float = 60) -> tuple[int, str]:
    try:
        p = subprocess.run([sys.executable, "-m", "pymobiledevice3", *args],
                           capture_output=True, text=True, timeout=timeout)
        return p.returncode, (p.stdout or "") + (p.stderr or "")
    except subprocess.TimeoutExpired:
        return 124, "timed out"


def pmd_json(*args: str) -> Any:
    rc, out = pmd(*args)
    if rc != 0:
        return None
    start = min([i for i in (out.find("["), out.find("{")) if i >= 0], default=-1)
    if start < 0:
        return None
    try:
        return json.loads(out[start:])
    except ValueError:
        return None


def pause(msg: str = "Press Enter to continue...") -> None:
    try:
        input(msg)
    except EOFError:
        pass


# ---------------------------------------------------------------- device

def pick_device() -> dict:
    while True:
        devs = pmd_json("usbmux", "list") or []
        usb = [d for d in devs if str(d.get("ConnectionType", "USB")).upper() == "USB"] or devs
        if usb:
            break
        say("No iPhone/iPad found over USB. Plug it in with a cable and unlock it.")
        pause("Press Enter to look again (Ctrl+C to quit)...")
    if len(usb) == 1:
        return usb[0]
    for i, d in enumerate(usb, 1):
        say(f"  {i}) {d.get('DeviceName', '?')}  iOS {d.get('ProductVersion', '?')}  {udid_of(d)}")
    while True:
        try:
            n = int(input("Which device? ")) - 1
            if 0 <= n < len(usb):
                return usb[n]
        except (ValueError, EOFError):
            pass


def udid_of(d: dict) -> str:
    return d.get("UniqueDeviceID") or d.get("Identifier") or d.get("SerialNumber") or ""


def version_tuple(v: str) -> tuple[int, ...]:
    out = []
    for part in (v or "0").split("."):
        try:
            out.append(int(part))
        except ValueError:
            break
    return tuple(out) or (0,)


# ---------------------------------------------------------------- pairing record

def record_paths(udid: str) -> list[Path]:
    homes = {Path.home()}
    if os.environ.get("SUDO_USER"):
        homes.add(Path("~" + os.environ["SUDO_USER"]).expanduser())
    paths: list[Path] = []
    system = platform.system()
    if system == "Darwin":
        paths.append(Path("/var/db/lockdown") / f"{udid}.plist")
    elif system == "Windows":
        base = os.environ.get("ALLUSERSPROFILE", r"C:\ProgramData")
        paths.append(Path(base) / "Apple" / "Lockdown" / f"{udid}.plist")
    else:
        paths.append(Path("/var/lib/lockdown") / f"{udid}.plist")
    for h in homes:
        paths.append(h / ".pymobiledevice3" / f"{udid}.plist")
    return paths


def load_record(udid: str) -> tuple[Optional[dict], Optional[Path], list[str]]:
    problems = []
    for p in record_paths(udid):
        try:
            with open(p, "rb") as f:
                rec = plistlib.load(f)
        except FileNotFoundError:
            continue
        except PermissionError:
            problems.append(f"{p}: permission denied (run the launcher, it asks for admin rights)")
            continue
        except Exception as e:
            problems.append(f"{p}: {e}")
            continue
        if isinstance(rec, dict) and "HostPrivateKey" in rec:
            return rec, p, problems
        problems.append(f"{p}: incomplete record")
    return None, None, problems


def ensure_record(udid: str) -> dict:
    rec, path, problems = load_record(udid)
    tries = 0
    while rec is None:
        tries += 1
        if tries > 3:
            for p in problems:
                say("  " + p)
            raise SystemExit("Couldn't get a pairing record for this device.")
        say("\nThe iPhone needs to trust this computer.")
        say("Unlock it now. If it asks 'Trust This Computer?', tap Trust and enter the passcode.")
        rc, out = pmd("lockdown", "pair", "--udid", udid, timeout=120)
        if rc != 0:
            say("  (pairing said: " + out.strip().splitlines()[-1][:200] + ")" if out.strip() else "")
            pause("Tap Trust on the iPhone, then press Enter...")
        rec, path, problems = load_record(udid)
    say(f"Pairing record found ({path}).")
    return rec


# ---------------------------------------------------------------- device prep

def prepare_device(udid: str, rec: dict) -> list[str]:
    """Returns notes for the user (empty when everything is ready)."""
    notes: list[str] = []
    info = pmd_json("lockdown", "info", "--udid", udid) or {}
    if "WiFiMACAddress" not in rec and info.get("WiFiAddress"):
        rec["WiFiMACAddress"] = info["WiFiAddress"]

    # Lets lockdownd accept the paired host over a network interface (LocalDevVPN).
    for args in (["lockdown", "wifi-connections", "--state", "on"], ["lockdown", "wifi-connections", "on"]):
        rc, _ = pmd(*args, "--udid", udid)
        if rc == 0:
            say("Network connections for developer services: on")
            break
    else:
        say("Note: couldn't switch on network connections automatically (usually fine).")

    rc, out = pmd("amfi", "developer-mode-status", "--udid", udid)
    if rc == 0 and out.strip().lower().startswith("true"):
        say("Developer Mode: on")
    else:
        pmd("amfi", "reveal-developer-mode", "--udid", udid)
        notes.append("Developer Mode is off. On the iPhone: Settings > Privacy & Security > Developer Mode > On, then restart and confirm 'Turn On'.")
        say("\nDeveloper Mode is OFF. On the iPhone: Settings > Privacy & Security > Developer Mode > On,")
        say("then restart it and confirm 'Turn On'. You can do this after the pairing file is sent.")

    rc, _ = pmd("mounter", "auto-mount", "--udid", udid, timeout=180)
    if rc == 0:
        say("Developer Disk Image: mounted (Meridian re-mounts it itself after restarts)")
    return notes


# ---------------------------------------------------------------- delivery

def lan_ip() -> str:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


class OneTimeLink:
    """Serves the pairing file once on the LAN at an unguessable URL."""

    def __init__(self, data: bytes, filename: str):
        token = secrets.token_urlsafe(18)
        self.done = threading.Event()
        done = self.done

        class H(BaseHTTPRequestHandler):
            def do_GET(self):
                if self.path != f"/p/{token}" or done.is_set():
                    self.send_response(404)
                    self.end_headers()
                    return
                self.send_response(200)
                self.send_header("Content-Type", "application/x-plist")
                self.send_header("Content-Disposition", f'attachment; filename="{filename}"')
                self.send_header("Content-Length", str(len(data)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(data)
                done.set()  # one download only

            def log_message(self, *a):
                pass

        self.httpd = ThreadingHTTPServer(("0.0.0.0", 0), H)
        port = self.httpd.server_address[1]
        threading.Thread(target=self.httpd.serve_forever, daemon=True).start()
        self.link = f"meridian://import-pairing?url=http://{lan_ip()}:{port}/p/{token}"
        # stop serving after the download or after 15 minutes
        threading.Thread(target=self._expire, daemon=True).start()

    def _expire(self) -> None:
        self.done.wait(15 * 60)
        time.sleep(1)
        self.httpd.shutdown()


class PairError(RuntimeError):
    pass


def export_for_app(read_privileged=None, out_dir: Optional[Path] = None) -> dict:
    """Non-interactive version for the desktop app. read_privileged(path) -> dict|None
    may read a root-only pairing record (macOS asks for the admin password)."""
    devs = pmd_json("usbmux", "list") or []
    usb = [d for d in devs if str(d.get("ConnectionType", "USB")).upper() == "USB"] or devs
    if not usb:
        raise PairError("No iPhone/iPad found over USB. Plug it in with a cable and unlock it.")
    dev = usb[0]
    udid = udid_of(dev)
    name = dev.get("DeviceName") or "iPhone"
    ios = dev.get("ProductVersion") or "?"
    notes: list[str] = []
    if version_tuple(ios) < (17, 4):
        notes.append("On-device mode needs iOS 17.4 or later.")
    if version_tuple(ios) >= (26, 4):
        notes.append("iOS 26.4+ uses a newer pairing method that on-device mode doesn't support yet; use the computer mode.")

    def find() -> Optional[dict]:
        rec, _, _ = load_record(udid)
        if rec is None and read_privileged:
            rec = read_privileged(record_paths(udid)[0])
        return rec if isinstance(rec, dict) and "HostPrivateKey" in rec else None

    rec = find()
    if rec is None:
        pmd("lockdown", "pair", "--udid", udid, timeout=120)
        rec = find()
    if rec is None:
        raise PairError("Unlock the iPhone, tap 'Trust' (and enter the passcode), then try again.")

    notes += prepare_device(udid, rec)
    rec["UDID"] = udid
    missing = [k for k in REQUIRED if k not in rec]
    if missing:
        raise PairError("The pairing record is missing: " + ", ".join(missing))
    data = plistlib.dumps(rec, fmt=plistlib.FMT_XML)
    safe = "".join(c for c in name if c.isalnum() or c in " -_").strip() or "iPhone"
    filename = f"Meridian-{safe}.mobiledevicepairing"
    if out_dir:
        try:
            out = out_dir / filename
            out.write_bytes(data)
            os.chmod(out, 0o600)
        except OSError:
            pass
    return {"data": data, "filename": filename, "device": name, "ios": ios, "udid": udid, "notes": notes}


def serve_once(data: bytes, filename: str) -> None:
    link = OneTimeLink(data, filename)
    say("\n" + "=" * 60)
    say(" Scan this with the iPhone Camera (same Wi-Fi). Meridian opens and")
    say(" receives the pairing file. Meridian must already be installed.")
    say("=" * 60 + "\n")
    try:
        import qrcode
        qr = qrcode.QRCode(border=1)
        qr.add_data(link.link)
        qr.print_ascii(invert=True)
    except Exception:
        say("(QR code unavailable)")
    say("\nOr open this link on the iPhone:\n  " + link.link)
    say("\nWaiting for the iPhone... (Ctrl+C to skip; you can AirDrop the saved file instead)")
    try:
        while not link.done.wait(1):
            pass
        time.sleep(1)
        say("\nSent! Meridian has the pairing file.")
    except KeyboardInterrupt:
        say("\nSkipped.")
    finally:
        link.httpd.shutdown()


def main() -> None:
    say("Meridian one-time pairing\n")
    dev = pick_device()
    udid = udid_of(dev)
    name = dev.get("DeviceName") or "iPhone"
    ios = dev.get("ProductVersion") or "?"
    say(f"Device: {name}  (iOS {ios})")
    if version_tuple(ios) < (17, 4):
        say("Warning: the on-device tunnel needs iOS 17.4 or later. Update iOS, or keep using the Companion.")
    if version_tuple(ios) >= (26, 4):
        say("Warning: iOS 26.4+ uses a newer pairing method (RPPairing) that this Meridian build does not")
        say("support on-device yet. The Companion (start-mac / start-windows) still works.")
        pause("Press Enter to continue anyway, or Ctrl+C to stop...")

    rec = ensure_record(udid)
    prepare_device(udid, rec)
    rec["UDID"] = udid
    missing = [k for k in REQUIRED if k not in rec]
    if missing:
        raise SystemExit("The pairing record is missing: " + ", ".join(missing))

    data = plistlib.dumps(rec, fmt=plistlib.FMT_XML)
    safe = "".join(c for c in name if c.isalnum() or c in " -_").strip() or "iPhone"
    filename = f"Meridian-{safe}.mobiledevicepairing"
    out = HERE / filename
    out.write_bytes(data)
    try:
        os.chmod(out, 0o600)
        if os.environ.get("SUDO_UID"):
            os.chown(out, int(os.environ["SUDO_UID"]), int(os.environ.get("SUDO_GID", "0")))
    except (OSError, AttributeError):
        pass
    say(f"Saved a copy: {out}")
    say("Keep it private: it gives developer access to this iPhone.")

    serve_once(data, filename)

    say("\nNext, on the iPhone:")
    say("  1. Install LocalDevVPN from the App Store and turn it on.")
    say("  2. In Meridian: Settings > On-device tunnel > Connect.")
    say("You won't need this computer again (unless you reset the iPhone or update to iOS 26.4+).")


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        say("\nCancelled.")
