#!/usr/bin/env python3
"""
Meridian Companion - holds Apple's developer location-simulation session for an
iPhone/iPad and exposes a small authenticated HTTP API to the Meridian iOS app.

Mechanism (iOS 17+):
  usbmux/Wi-Fi pairing -> trusted tunnel (pymobiledevice3 tunneld)
  -> RemoteServiceDiscovery -> DVT instruments
  -> com.apple.instruments.server.services.LocationSimulation  (what Xcode uses)

The DVT session is kept open for as long as a location is simulated. Behaviour
when that session drops differs between iOS releases, so the companion never
relies on it: it keeps the session alive and reconnects if it fails.

Requirements:
  pip install -r requirements.txt   (pymobiledevice3; qrcode is optional)
  Developer Mode on the device, the device trusted/paired with this computer,
  and in another terminal:  sudo pymobiledevice3 remote tunneld
  (or start this script with --start-tunneld as administrator/root)

Usage:
  python3 meridian_companion.py                 # serve on 0.0.0.0:8765
  python3 meridian_companion.py --dry-run       # no device; for testing the app/API
"""
from __future__ import annotations

import argparse
import asyncio
import inspect
import json
import logging
import os
import secrets
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.request
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Optional
from urllib.parse import parse_qs, urlparse

LOG = logging.getLogger("meridian")
STATE_DIR = Path(os.environ.get("MERIDIAN_HOME", Path.home() / ".meridian"))
STATE_FILE = STATE_DIR / "companion.json"
TUNNELD_URL = os.environ.get("MERIDIAN_TUNNELD", "http://127.0.0.1:49151")


# --------------------------------------------------------------------------- state

class Store:
    """Persists the token and the last simulated coordinate per device, so a
    restarted companion still knows (and can clear) what the device shows."""

    def __init__(self, path: Path = STATE_FILE):
        self.path = path
        self.lock = threading.Lock()
        try:
            self.data = json.loads(path.read_text())
        except (OSError, ValueError):
            self.data = {}
        if not self.data.get("token"):
            self.data["token"] = secrets.token_urlsafe(24)
            self._save()

    @property
    def token(self) -> str:
        return self.data["token"]

    def simulated(self, udid: str) -> Optional[list[float]]:
        return self.data.get("simulated", {}).get(udid)

    def set_simulated(self, udid: str, coord: Optional[list[float]]) -> None:
        with self.lock:
            sims = self.data.setdefault("simulated", {})
            if coord is None:
                sims.pop(udid, None)
            else:
                sims[udid] = coord
            self._save()

    # computer (browser) location and saved places, used by Meridian Desktop
    def desktop(self) -> dict:
        return self.data.get("desktop") or {"enabled": False}

    def set_desktop(self, d: dict) -> None:
        with self.lock:
            self.data["desktop"] = d
            self._save()

    def places(self) -> list:
        return self.data.get("places", [])

    def set_places(self, places: list) -> None:
        with self.lock:
            self.data["places"] = places[:200]
            self._save()

    def _save(self) -> None:
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(self.data, indent=2))
        os.chmod(tmp, 0o600)
        tmp.replace(self.path)


# --------------------------------------------------------------------------- engines

class EngineError(RuntimeError):
    pass


class Pmd3Engine:
    """Drives DVT LocationSimulation through pymobiledevice3's Python API.

    pymobiledevice3 has moved some APIs from sync to async across releases; every
    call goes through _call(), which awaits coroutines on a private event loop.
    """

    def __init__(self) -> None:
        try:
            from pymobiledevice3.remote.remote_service_discovery import RemoteServiceDiscoveryService
            from pymobiledevice3.services.dvt.dvt_secure_socket_proxy import DvtSecureSocketProxyService
            from pymobiledevice3.services.dvt.instruments.location_simulation import LocationSimulation
        except ImportError as e:  # pragma: no cover - depends on the host install
            raise SystemExit(
                f"pymobiledevice3 is not importable ({e}).\n"
                "Install it with:  python3 -m pip install -r requirements.txt"
            )
        self._RSD = RemoteServiceDiscoveryService
        self._DVT = DvtSecureSocketProxyService
        self._LocSim = LocationSimulation
        self._loop = asyncio.new_event_loop()
        self._lock = threading.RLock()
        self._sessions: dict[str, dict[str, Any]] = {}

    # -- helpers
    def _call(self, value: Any) -> Any:
        if inspect.isawaitable(value):
            return self._loop.run_until_complete(value)
        return value

    @staticmethod
    def tunnels() -> dict[str, list[dict]]:
        """tunneld's HTTP API: {udid: [{"tunnel-address":…, "tunnel-port":…, "interface":…}, …]}"""
        try:
            with urllib.request.urlopen(TUNNELD_URL + "/", timeout=3) as r:
                return json.loads(r.read().decode())
        except Exception as e:
            raise EngineError(
                f"tunneld not reachable at {TUNNELD_URL} ({e}). "
                "Run: sudo pymobiledevice3 remote tunneld"
            )

    def _pick_udid(self, udid: Optional[str]) -> tuple[str, dict]:
        t = self.tunnels()
        if not t:
            raise EngineError("No device tunnel. Is the device connected, unlocked, trusted, and in Developer Mode?")
        if udid:
            if udid not in t:
                raise EngineError(f"Device {udid} has no tunnel. Known: {', '.join(t)}")
            return udid, t[udid][0]
        if len(t) > 1:
            raise EngineError(f"Several devices attached; set the UDID in the app. Known: {', '.join(t)}")
        u = next(iter(t))
        return u, t[u][0]

    def _session(self, udid: Optional[str]) -> tuple[str, dict]:
        with self._lock:
            u, tun = self._pick_udid(udid)
            s = self._sessions.get(u)
            if s:
                return u, s
            rsd = self._RSD((tun["tunnel-address"], int(tun["tunnel-port"])))
            self._call(rsd.connect())
            dvt = self._DVT(lockdown=rsd)
            if hasattr(dvt, "perform_handshake"):
                self._call(dvt.perform_handshake())
            elif hasattr(dvt, "__aenter__"):
                self._call(dvt.__aenter__())
            else:
                dvt.__enter__()
            s = {"rsd": rsd, "dvt": dvt, "loc": self._LocSim(dvt), "since": time.time()}
            self._sessions[u] = s
            LOG.info("DVT session open for %s via [%s]:%s", u, tun["tunnel-address"], tun["tunnel-port"])
            return u, s

    def _drop(self, udid: str) -> None:
        s = self._sessions.pop(udid, None)
        if not s:
            return
        for key in ("dvt", "rsd"):
            try:
                closer = getattr(s[key], "close", None)
                if closer:
                    self._call(closer())
            except Exception:
                pass

    def _with_retry(self, udid: Optional[str], fn) -> str:
        with self._lock:
            for attempt in (1, 2):
                u = udid or ""
                try:
                    u, s = self._session(udid)
                    self._call(fn(s["loc"]))
                    return u
                except EngineError:
                    raise
                except Exception as e:
                    LOG.warning("DVT call failed (attempt %d): %s", attempt, e)
                    if u:
                        self._drop(u)
                    if attempt == 2:
                        raise EngineError(f"Location simulation failed: {e}")
            raise AssertionError("unreachable")

    # -- API
    def set(self, udid: Optional[str], lat: float, lon: float) -> str:
        return self._with_retry(udid, lambda loc: loc.set(lat, lon))

    def clear(self, udid: Optional[str]) -> str:
        u = self._with_retry(udid, lambda loc: loc.clear())
        with self._lock:
            self._drop(u)  # no simulation -> no reason to hold the session
        return u

    def device_info(self, udid: Optional[str]) -> dict:
        info: dict[str, Any] = {}
        try:
            u, _ = self._pick_udid(udid)
            info["udid"] = u
            info["tunnel"] = "up"
        except EngineError as e:
            info["tunnel"] = "down"
            info["error"] = str(e)
            return info
        devices = run_json(["usbmux", "list"]) or []
        for d in devices if isinstance(devices, list) else []:
            if d.get("Identifier") == info["udid"] or d.get("UniqueDeviceID") == info["udid"]:
                info["device_name"] = d.get("DeviceName")
                info["ios_version"] = d.get("ProductVersion")
                break
        dm = run_text(["amfi", "developer-mode-status", "--udid", info["udid"]])
        if dm is not None:
            info["developer_mode"] = dm.strip().lower().startswith("true")
        # A working tunnel + DVT handshake implies the personalized DDI is mounted.
        info["ddi_mounted"] = info["udid"] in self._sessions or None
        return info

    def mount_ddi(self, udid: Optional[str]) -> None:
        args = ["mounter", "auto-mount"] + (["--udid", udid] if udid else [])
        if run_text(args, timeout=120) is None:
            LOG.warning("DDI auto-mount did not report success; continuing")


class CliEngine:
    """Drives location simulation through pymobiledevice3's public CLI:

        pymobiledevice3 developer dvt simulate-location set --tunnel UDID -- LAT LON
        pymobiledevice3 developer dvt simulate-location clear --tunnel UDID

    The CLI is pymobiledevice3's stable interface; its internal Python modules get
    renamed between major versions (that broke the API engine on 11.x).
    On iOS 17+ the simulated location lasts as long as the DVT connection, and
    recent pymobiledevice3 keeps `set` running to hold it, so the process is kept
    alive here and terminated on the next set/clear. If `set` exits on its own with
    success, the location was applied and persists without a holder.
    """

    HOLD_CHECK_SECONDS = 6.0

    def __init__(self) -> None:
        self._lock = threading.RLock()
        self._holders: dict[str, subprocess.Popen] = {}
        if run_text(["version"], timeout=30) is None and run_text(["--help"], timeout=30) is None:
            raise SystemExit(
                "pymobiledevice3 is not runnable.\n"
                "Install it with:  python3 -m pip install -r requirements.txt"
            )

    tunnels = staticmethod(Pmd3Engine.tunnels)
    _pick_udid = Pmd3Engine._pick_udid

    def _stop_holder(self, udid: str) -> None:
        p = self._holders.pop(udid, None)
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()

    def set(self, udid: Optional[str], lat: float, lon: float) -> str:
        with self._lock:
            u, _ = self._pick_udid(udid)
            self._stop_holder(u)
            args = pmd3_cmd() + ["developer", "dvt", "simulate-location", "set",
                                 "--tunnel", u, "--", f"{lat:.7f}", f"{lon:.7f}"]
            LOG.info("running: %s", " ".join(args))
            p = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                 stderr=subprocess.STDOUT, text=True)
            try:
                out, _ = p.communicate(timeout=self.HOLD_CHECK_SECONDS)
            except subprocess.TimeoutExpired:
                # still running = holding the DVT connection = location applied
                self._holders[u] = p
                threading.Thread(target=self._drain, args=(u, p), daemon=True).start()
                return u
            if p.returncode != 0:
                tail = "\n".join((out or "").strip().splitlines()[-6:])
                raise EngineError(f"simulate-location set failed (exit {p.returncode}):\n{tail}")
            return u

    @staticmethod
    def _drain(udid: str, p: subprocess.Popen) -> None:
        for line in p.stdout or []:
            LOG.debug("[%s] %s", udid, line.rstrip())
        LOG.info("location holder for %s exited (code %s)", udid, p.wait())

    def clear(self, udid: Optional[str]) -> str:
        with self._lock:
            u, _ = self._pick_udid(udid)
            self._stop_holder(u)
            out = run_text(["developer", "dvt", "simulate-location", "clear", "--tunnel", u], timeout=30)
            if out is None:
                LOG.warning("simulate-location clear did not report success (holder already stopped)")
            return u

    def device_info(self, udid: Optional[str]) -> dict:
        info = Pmd3Engine.device_info(self, udid)  # type: ignore[arg-type]
        info["ddi_mounted"] = None
        return info

    _sessions: dict = {}
    mount_ddi = Pmd3Engine.mount_ddi

    def shutdown(self) -> None:
        for u in list(self._holders):
            self._stop_holder(u)


class DryRunEngine:
    """No device. Lets you develop/test the iOS app UI and the HTTP contract."""

    def set(self, udid, lat, lon):
        LOG.info("[dry-run] set %s %.6f,%.6f", udid or "-", lat, lon)
        return udid or "DRY-RUN-UDID"

    def clear(self, udid):
        LOG.info("[dry-run] clear %s", udid or "-")
        return udid or "DRY-RUN-UDID"

    def device_info(self, udid):
        return {"udid": udid or "DRY-RUN-UDID", "device_name": "Dry-run iPhone", "ios_version": "26.1",
                "developer_mode": True, "ddi_mounted": True, "tunnel": "dry-run"}

    def mount_ddi(self, udid):
        pass


# --------------------------------------------------------------------------- CLI helpers

def pmd3_cmd() -> list[str]:
    # Always the pymobiledevice3 installed for *this* interpreter (the launcher's venv),
    # never a different copy that happens to be on PATH.
    return [sys.executable, "-m", "pymobiledevice3"]


def run_text(args: list[str], timeout: float = 20) -> Optional[str]:
    try:
        p = subprocess.run(pmd3_cmd() + args, capture_output=True, text=True, timeout=timeout)
        return p.stdout if p.returncode == 0 else None
    except (OSError, subprocess.TimeoutExpired):
        return None


def run_json(args: list[str]) -> Any:
    out = run_text(args)
    if not out:
        return None
    try:
        return json.loads(out)
    except ValueError:
        return None


# --------------------------------------------------------------------------- HTTP

class Api(BaseHTTPRequestHandler):
    engine: Any = None
    store: Store = None  # type: ignore
    server_version = "MeridianCompanion/1.0"

    def log_message(self, fmt, *args):  # route through logging
        LOG.debug("%s - %s", self.address_string(), fmt % args)

    # -- plumbing
    def _authorized(self) -> bool:
        auth = self.headers.get("Authorization", "")
        return auth.startswith("Bearer ") and secrets.compare_digest(auth[7:], self.store.token)

    def _udid(self) -> Optional[str]:
        q = parse_qs(urlparse(self.path).query)
        return (q.get("udid") or [None])[0] or None

    def _reply(self, code: int, payload: dict) -> None:
        body = json.dumps(payload).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _status_payload(self, udid: Optional[str], error: Optional[str] = None) -> dict:
        info = self.engine.device_info(udid)
        u = info.get("udid") or udid or ""
        err = error or info.get("error")
        return {
            "ok": err is None,
            "error": err,
            "udid": u,
            "device_name": info.get("device_name"),
            "ios_version": info.get("ios_version"),
            "developer_mode": info.get("developer_mode"),
            "ddi_mounted": info.get("ddi_mounted"),
            "tunnel": info.get("tunnel"),
            "simulated": self.store.simulated(u) if u else None,
        }

    def _route(self) -> Optional[str]:
        path = urlparse(self.path).path.rstrip("/")
        if path != "/v1/health" and not self._authorized():
            self._reply(HTTPStatus.UNAUTHORIZED, {"ok": False, "error": "unauthorized"})
            return None
        return path

    # -- local desktop UI (127.0.0.1 only) ------------------------------------
    ui_html: Optional[Path] = None
    pair_link_url: str = ""
    _status_cache: tuple = (0.0, None)
    _pair_job: dict = {}
    notices: list = []

    def _is_local(self) -> bool:
        return self.client_address[0] in ("127.0.0.1", "::1", "::ffff:127.0.0.1")

    def _local_host_ok(self) -> bool:
        # blocks DNS-rebinding: only accept requests addressed to the loopback name/IP
        host = (self.headers.get("Host") or "").rsplit(":", 1)[0].strip("[]").lower()
        return host in ("127.0.0.1", "localhost", "::1")

    def _read_json(self) -> dict:
        n = int(self.headers.get("Content-Length", "0"))
        if n > 65536:
            raise ValueError("body too large")
        return json.loads(self.rfile.read(n) or b"{}")

    def _send(self, code: int, body: bytes, ctype: str) -> None:
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def _phone_status(self, fresh: bool = False) -> dict:
        t, cached = Api._status_cache
        if fresh or cached is None or time.time() - t > 4:
            try:
                cached = self._status_payload(None)
            except Exception as e:
                cached = {"ok": False, "error": str(e)}
            Api._status_cache = (time.time(), cached)
        return cached

    def _handle_local(self, method: str) -> bool:
        """Returns True if the request was a local-UI / browser-sync request."""
        path = urlparse(self.path).path.rstrip("/") or "/"
        if not (path == "/v1/desktop" or path == "/ui" or path.startswith("/ui/")):
            return False
        if not self._is_local() or not self._local_host_ok():
            self._reply(403, {"ok": False, "error": "local only"})
            return True
        if path == "/v1/desktop" and method == "GET":
            # read by the Chrome extension's background worker; no CORS header on
            # purpose, so web pages can't read it
            self._reply(200, self.store.desktop())
            return True
        if path == "/ui/parser.js" and method == "GET":
            f = Path(__file__).resolve().parent / "meridian_parser.js"
            self._send(200, f.read_bytes() if f.exists() else b"", "text/javascript; charset=utf-8")
            return True
        if path == "/ui" and method == "GET":
            html = self.ui_html.read_bytes() if self.ui_html and self.ui_html.exists() else b"UI file missing"
            self._send(200, html, "text/html; charset=utf-8")
            return True
        if method == "POST" and self.headers.get("X-Meridian-UI") != "1":
            # a custom header forces a CORS preflight, which we never answer: blocks CSRF
            self._reply(403, {"ok": False, "error": "missing UI header"})
            return True
        try:
            body = self._read_json() if method == "POST" else {}
            self._reply(200, self._ui_api(path[len("/ui/api/"):] if path.startswith("/ui/api/") else "", method, body))
        except (ValueError, KeyError, TypeError) as e:
            self._reply(400, {"ok": False, "error": f"bad request: {e}"})
        except EngineError as e:
            self._reply(200, {"ok": False, "error": str(e), "state": self._ui_state()})
        return True

    def _ui_state(self, fresh: bool = False) -> dict:
        job = Api._pair_job
        return {
            "ok": True,
            "phone": self._phone_status(fresh),
            "computer": self.store.desktop(),
            "places": self.store.places(),
            "pair_link": Api.pair_link_url,
            "pair_svg": qr_svg(Api.pair_link_url),
            "ondevice": {k: v for k, v in job.items() if k not in ("data", "server")},
            "notices": list(Api.notices),
            "wg_svg": qr_svg(WIREGUARD_CONF),
        }

    def _ui_api(self, name: str, method: str, b: dict) -> dict:
        if name == "state":
            return self._ui_state(fresh=bool(parse_qs(urlparse(self.path).query).get("fresh")))
        if method != "POST":
            raise ValueError("POST required")
        if name == "set":
            lat, lon = float(b["lat"]), float(b["lon"])
            if not (-90 <= lat <= 90 and -180 <= lon <= 180):
                raise ValueError("coordinate out of range")
            label = str(b.get("label") or f"{lat:.6f}, {lon:.6f}")[:120]
            errors = []
            if b.get("computer"):
                self.store.set_desktop({"enabled": True, "lat": lat, "lon": lon, "label": label, "since": time.time()})
            if b.get("phone"):
                try:
                    u = self.engine.set(None, lat, lon)
                    self.store.set_simulated(u, [lat, lon])
                    LOG.info("SET %s -> %.6f, %.6f (desktop)", u, lat, lon)
                except EngineError as e:
                    errors.append(f"iPhone: {e}")
            st = self._ui_state(fresh=True)
            st["ok"] = not errors
            st["error"] = "\n".join(errors) or None
            return st
        if name == "clear":
            errors = []
            if b.get("computer"):
                self.store.set_desktop({"enabled": False})
            if b.get("phone"):
                try:
                    u = self.engine.clear(None)
                    self.store.set_simulated(u, None)
                except EngineError as e:
                    errors.append(f"iPhone: {e}")
            st = self._ui_state(fresh=True)
            st["ok"] = not errors
            st["error"] = "\n".join(errors) or None
            return st
        if name == "places":
            places = self.store.places()
            if b.get("action") == "add":
                p = {"lat": float(b["lat"]), "lon": float(b["lon"]), "label": str(b.get("label", ""))[:120]}
                places = [p] + [x for x in places if not (x["lat"] == p["lat"] and x["lon"] == p["lon"])]
            elif b.get("action") == "remove":
                places = [x for x in places if not (x["lat"] == float(b["lat"]) and x["lon"] == float(b["lon"]))]
            self.store.set_places(places)
            return self._ui_state()
        if name == "ondevice-pair":
            start_ondevice_pairing()
            return self._ui_state()
        raise ValueError(f"unknown action {name}")

    # -- verbs
    def do_GET(self):
        if self._handle_local("GET"):
            return
        path = self._route()
        if path is None:
            return
        if path == "/v1/health":
            return self._reply(200, {"ok": True})
        if path == "/v1/status":
            return self._reply(200, self._status_payload(self._udid()))
        self._reply(404, {"ok": False, "error": "not found"})

    def do_POST(self):
        if self._handle_local("POST"):
            return
        path = self._route()
        if path is None:
            return
        if path != "/v1/location":
            return self._reply(404, {"ok": False, "error": "not found"})
        try:
            n = int(self.headers.get("Content-Length", "0"))
            if n > 4096:
                raise ValueError("body too large")
            body = json.loads(self.rfile.read(n) or b"{}")
            lat, lon = float(body["lat"]), float(body["lon"])
            if not (-90 <= lat <= 90 and -180 <= lon <= 180):
                raise ValueError("coordinate out of range")
        except (ValueError, KeyError, TypeError) as e:
            return self._reply(400, {"ok": False, "error": f"bad request: {e}"})
        try:
            u = self.engine.set(self._udid(), lat, lon)
            self.store.set_simulated(u, [lat, lon])
            LOG.info("SET %s -> %.6f, %.6f", u, lat, lon)
            self._reply(200, self._status_payload(u))
        except EngineError as e:
            self._reply(502, self._status_payload(self._udid(), str(e)))

    def do_DELETE(self):
        path = self._route()
        if path is None:
            return
        if path != "/v1/location":
            return self._reply(404, {"ok": False, "error": "not found"})
        try:
            u = self.engine.clear(self._udid())
            self.store.set_simulated(u, None)
            LOG.info("CLEAR %s", u)
            self._reply(200, self._status_payload(u))
        except EngineError as e:
            self._reply(502, self._status_payload(self._udid(), str(e)))


# --------------------------------------------------------------------------- desktop helpers

def qr_svg(text: str) -> str:
    if not text:
        return ""
    try:
        import qrcode
        from qrcode.image.svg import SvgPathImage
        img = qrcode.make(text, image_factory=SvgPathImage, border=1)
        return img.to_string(encoding="unicode")
    except Exception:
        return ""


# Set by meridian_desktop.py on macOS: reads a root-only file after an admin prompt.
PRIVILEGED_READER = None

# Loopback-only WireGuard profile (as published by SideStore): routes 10.7.0.1 back
# into the iPhone, a fallback where LocalDevVPN isn't in the App Store. Wi-Fi only.
WIREGUARD_CONF = """[Interface]
PrivateKey = AIIeeUDvk3NeAFJ9BWCQvPJize/9WZibMnGJ/0rt5k4=
Address = 10.7.0.10/24

[Peer]
PublicKey = kHDoekeYhBvfW9a9UQ+UCmpbG423eejTjcjW+DT+JF0=
AllowedIPs = 10.7.0.1/32
Endpoint = 127.0.0.1:51820
PersistentKeepalive = 25
"""


def start_ondevice_pairing() -> None:
    """Runs the one-time on-device pairing in the background; the UI polls state."""
    job = Api._pair_job
    if job.get("status") == "working":
        return
    job.clear()
    job.update(status="working", message="Pairing… unlock the iPhone and tap Trust if it asks.")

    def run():
        try:
            import meridian_pair as mp
            res = mp.export_for_app(read_privileged=PRIVILEGED_READER, out_dir=STATE_DIR)
            link = mp.OneTimeLink(res["data"], res["filename"])
            job.update(status="ready", device=res["device"], ios=res["ios"], notes=res["notes"],
                       link=link.link, svg=qr_svg(link.link), server=link,
                       message="Scan this QR code with the iPhone camera. Meridian receives the pairing file.")

            def watch():
                if link.done.wait(15 * 60):
                    job.update(status="sent", message="Sent! Meridian on the iPhone has the pairing file. "
                                                      "Turn on LocalDevVPN there, then tap Connect in Meridian.")
                else:
                    job.update(status="expired", message="The pairing link expired. Start again.")
            threading.Thread(target=watch, daemon=True).start()
        except Exception as e:
            job.update(status="error", message=str(e))

    threading.Thread(target=run, daemon=True).start()


# --------------------------------------------------------------------------- main

def lan_ip() -> str:
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        s.connect(("10.255.255.255", 1))  # no packet is sent
        return s.getsockname()[0]
    except OSError:
        return "127.0.0.1"
    finally:
        s.close()


def pairing_url(host: str, port: int, token: str, udid: Optional[str]) -> str:
    return f"meridian://pair?host={host}&port={port}&token={token}" + (f"&udid={udid}" if udid else "")


def configure_ui(host: str, port: int, token: str, udid: Optional[str]) -> None:
    Api.ui_html = Path(__file__).resolve().parent / "meridian_ui.html"
    Api.pair_link_url = pairing_url(host, port, token, udid)


def print_pairing(host: str, port: int, token: str, udid: Optional[str]) -> None:
    url = f"meridian://pair?host={host}&port={port}&token={token}" + (f"&udid={udid}" if udid else "")
    print("\n  Pairing link (scan with the iPhone Camera, or paste in Meridian > Settings):\n")
    print("   ", url, "\n")
    try:
        import qrcode  # optional
        qr = qrcode.QRCode(border=1)
        qr.add_data(url)
        qr.print_ascii(invert=True)
    except ImportError:
        print("  (pip install qrcode to show a QR code here)")
    except Exception as e:  # e.g. a Windows console that can't draw the block characters
        print(f"  (QR code not shown: {e}; use the link above)")
    print()


def main() -> None:
    ap = argparse.ArgumentParser(description="Meridian Companion")
    ap.add_argument("--host", default="0.0.0.0", help="bind address (default all interfaces)")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--udid", help="default device UDID when several are attached")
    ap.add_argument("--advertise-host", help="host/IP to put in the pairing link (default: detected LAN IP)")
    ap.add_argument("--dry-run", action="store_true", help="no device; simulate success")
    ap.add_argument("--start-tunneld", action="store_true", help="spawn 'pymobiledevice3 remote tunneld' (needs root/admin)")
    ap.add_argument("--engine", choices=["cli", "api"], default="cli",
                    help="cli (default): pymobiledevice3 command line; api: its Python API")
    ap.add_argument("--rotate-token", action="store_true", help="generate a new access token")
    ap.add_argument("-v", "--verbose", action="store_true")
    a = ap.parse_args()

    logging.basicConfig(level=logging.DEBUG if a.verbose else logging.INFO,
                        format="%(asctime)s %(levelname)s %(message)s", datefmt="%H:%M:%S")

    store = Store()
    if a.rotate_token:
        store.data["token"] = secrets.token_urlsafe(24)
        store._save()

    tunneld = None
    if a.start_tunneld and not a.dry_run:
        tunneld = subprocess.Popen(pmd3_cmd() + ["remote", "tunneld"])
        time.sleep(3)

    if a.dry_run:
        engine = DryRunEngine()
    elif a.engine == "api":
        engine = Pmd3Engine()
    else:
        engine = CliEngine()
    if not a.dry_run:
        try:
            engine.mount_ddi(a.udid)
        except Exception as e:
            LOG.warning("DDI mount step skipped: %s", e)

    Api.engine, Api.store = engine, store
    if a.udid:
        orig = Api._udid
        Api._udid = lambda self: orig(self) or a.udid  # type: ignore

    httpd = ThreadingHTTPServer((a.host, a.port), Api)
    configure_ui(a.advertise_host or lan_ip(), a.port, store.token, a.udid)
    print_pairing(a.advertise_host or lan_ip(), a.port, store.token, a.udid)
    LOG.info("Listening on %s:%d%s", a.host, a.port, " (dry-run)" if a.dry_run else "")
    try:
        httpd.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        httpd.server_close()
        if hasattr(engine, "shutdown"):
            engine.shutdown()
        if tunneld:
            tunneld.terminate()


if __name__ == "__main__":
    main()
