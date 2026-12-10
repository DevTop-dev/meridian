#!/usr/bin/env python3
"""
Meridian Desktop: the double-click app for macOS and Windows (no terminal).

First start: a small window sets everything up (private Python environment and
packages, about a minute). Then the Meridian window opens with the map. The
developer tunnel to the iPhone needs admin rights: macOS shows its normal
password dialog, Windows asks once through UAC when the app starts.

What it controls:
  * iPhone / iPad: the location iOS reports to all apps (Apple's developer
    location-simulation service, over cable or Wi-Fi).
  * This computer: the location websites see in Chrome, through the Meridian
    Chrome extension. macOS and Windows have no supported way to override the
    system location for native apps, so Meridian does not claim to.
"""

from __future__ import annotations

import base64
import hashlib
import os
import platform
import plistlib
import shlex
import shutil
import subprocess
import sys
import threading
import time
import urllib.request
import webbrowser
from pathlib import Path

HERE = Path(__file__).resolve().parent
SYSTEM = platform.system()
WIN = SYSTEM == "Windows"
MAC = SYSTEM == "Darwin"
PORT = 8765
UI_URL = f"http://127.0.0.1:{PORT}/ui"
NO_WINDOW = 0x08000000 if WIN else 0  # CREATE_NO_WINDOW


def data_dir() -> Path:
    if MAC:
        d = Path.home() / "Library" / "Application Support" / "Meridian"
    elif WIN:
        d = Path(os.environ.get("LOCALAPPDATA", Path.home())) / "Meridian"
    else:
        d = Path.home() / ".local" / "share" / "meridian"
    d.mkdir(parents=True, exist_ok=True)
    return d


DATA = data_dir()
VENV = DATA / "venv"
VPY_CONSOLE = VENV / ("Scripts/python.exe" if WIN else "bin/python")
VPY_GUI = VENV / ("Scripts/pythonw.exe" if WIN else "bin/python")
LOG = DATA / "desktop.log"
APP_DIR = DATA / "app"
APP_FILES = ["meridian_desktop.py", "meridian_companion.py", "meridian_pair.py",
             "meridian_ui.html", "meridian_parser.js"]
# kept in code (not only requirements.txt) so setup never depends on reading the bundle
REQUIREMENTS = ["pymobiledevice3>=4.14", "qrcode>=7.4"]

# pythonw (Windows) and .app launches have no console: keep a log instead.
if sys.stdout is None or not sys.stdout.isatty():
    try:
        f = open(LOG, "a", buffering=1, encoding="utf-8")
        sys.stdout = sys.stderr = f
    except OSError:
        pass


def log(msg: str) -> None:
    print(time.strftime("%H:%M:%S"), msg, flush=True)


def run(args: list, **kw) -> subprocess.CompletedProcess:
    return subprocess.run(args, capture_output=True, text=True, creationflags=NO_WINDOW, **kw)


def in_venv() -> bool:
    try:
        return Path(sys.prefix).resolve() == VENV.resolve()
    except OSError:
        return False


def requirements_hash() -> str:
    return hashlib.sha256("\n".join(REQUIREMENTS).encode()).hexdigest()


def relocate_mac() -> None:
    """macOS runs apps opened from Downloads from a randomized read-only copy
    ("App Translocation") that helper processes can't always read. Copy Meridian's
    files to Application Support once and run from there."""
    if HERE.resolve() == APP_DIR.resolve():
        return
    APP_DIR.mkdir(parents=True, exist_ok=True)
    for name in APP_FILES:
        src, dst = HERE / name, APP_DIR / name
        data = src.read_bytes()  # this process can read its own bundle
        if not dst.exists() or dst.read_bytes() != data:
            dst.write_bytes(data)
    os.execv(sys.executable, [sys.executable, str(APP_DIR / "meridian_desktop.py")])


def setup_done() -> bool:
    stamp = VENV / ".meridian-req"
    return VPY_GUI.exists() and stamp.exists() and stamp.read_text().strip() == requirements_hash()


# =========================================================== stage 0: elevation (Windows)

def is_admin_windows() -> bool:
    try:
        import ctypes
        return bool(ctypes.windll.shell32.IsUserAnAdmin())
    except Exception:
        return False


def relaunch_elevated_windows() -> None:
    import ctypes
    exe = sys.executable.replace("python.exe", "pythonw.exe")
    ctypes.windll.shell32.ShellExecuteW(None, "runas", exe, f'"{Path(__file__).resolve()}"', str(HERE), 1)


# =========================================================== stage 1: setup window

def setup_and_relaunch() -> None:
    """Runs on the system Python: creates the private environment, then starts
    the app again inside it."""
    try:
        import tkinter as tk
        from tkinter import ttk
    except Exception:
        tk = None

    result = {"ok": False, "error": ""}

    def work(say):
        try:
            if not VPY_CONSOLE.exists():
                say("Creating Meridian's private environment…")
                r = run([sys.executable, "-m", "venv", str(VENV)])
                if r.returncode != 0:
                    raise RuntimeError("Could not create the environment:\n" + r.stderr[-800:])
            say("Updating the installer…")
            run([str(VPY_CONSOLE), "-m", "pip", "install", "--upgrade", "pip", "-q"])
            say("Installing iPhone support (first start only, about a minute)…")
            r = run([str(VPY_CONSOLE), "-m", "pip", "install", "--only-binary=cryptography", *REQUIREMENTS])
            if r.returncode != 0:
                hint = ("\n\nOn older macOS run in Terminal once:\n  brew install openssl@3 pkgconf" if MAC else "")
                raise RuntimeError("Package installation failed:\n" + (r.stdout + r.stderr)[-1200:] + hint)
            # the essentials are in: mark setup done before the optional extra
            (VENV / ".meridian-req").write_text(requirements_hash())
            say("Installing the app window (optional, max 2 minutes)…")
            try:
                # prebuilt packages only and a time limit: never compile, never hang setup.
                # Without it Meridian opens in an app-style Chrome/Edge window instead.
                run([str(VPY_CONSOLE), "-m", "pip", "install", "--only-binary=:all:", "pywebview>=5"], timeout=120)
            except subprocess.TimeoutExpired:
                log("pywebview install timed out; using a browser app window")
            result["ok"] = True
        except Exception as e:
            result["error"] = str(e)
            log(f"setup failed: {e}")

    def launch():
        subprocess.Popen([str(VPY_GUI), str(Path(__file__).resolve())], cwd=str(HERE),
                         creationflags=NO_WINDOW, close_fds=True)

    if tk is None:  # no Tk: set up silently
        work(log)
        if result["ok"]:
            launch()
        return

    root = tk.Tk()
    root.title("Meridian")
    root.geometry("460x200")
    root.resizable(False, False)
    root.configure(bg="#0d0d12")
    tk.Label(root, text="📍 Meridian", fg="#f5f5f7", bg="#0d0d12", font=("Helvetica", 18, "bold")).pack(pady=(22, 6))
    msg = tk.Label(root, text="Getting ready…", fg="#9b9ba7", bg="#0d0d12", wraplength=420, justify="center")
    msg.pack(pady=4)
    bar = ttk.Progressbar(root, mode="indeterminate", length=360)
    bar.pack(pady=12)
    bar.start(12)

    def say(t):
        log(t)
        root.after(0, lambda: msg.config(text=t))

    def done_check():
        if t.is_alive():
            root.after(300, done_check)
            return
        bar.stop()
        if result["ok"]:
            launch()
            root.after(400, root.destroy)
        else:
            bar.pack_forget()
            msg.config(text="Setup didn't finish.", fg="#f87171")
            txt = tk.Text(root, height=6, bg="#14141b", fg="#f5f5f7", relief="flat", wrap="word")
            txt.insert("1.0", result["error"])
            txt.pack(fill="both", expand=True, padx=14, pady=(0, 12))
            root.geometry("560x360")

    t = threading.Thread(target=work, args=(say,), daemon=True)
    t.start()
    root.after(300, done_check)
    root.mainloop()


# =========================================================== stage 2: the app

def tunnel_up() -> bool:
    try:
        with urllib.request.urlopen("http://127.0.0.1:49151/", timeout=2):
            return True
    except Exception:
        return False


def applescript_quote(s: str) -> str:
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def mac_admin(shell_cmd: str, prompt: str) -> subprocess.CompletedProcess:
    script = (f"do shell script {applescript_quote(shell_cmd)} with prompt {applescript_quote(prompt)} "
              "with administrator privileges")
    return run(["osascript", "-e", script])


class Tunnel:
    """Apple's developer tunnel to the iPhone (pymobiledevice3 tunneld). Needs admin."""

    def __init__(self):
        self.proc = None
        self.started_mac = False
        self.error = ""

    def start(self) -> None:
        if tunnel_up():
            return
        tlog = DATA / "tunneld.log"
        if MAC:
            # runs as root; the watchdog ends the tunnel when Meridian quits (no second password prompt)
            cmd = (f"( {shlex.quote(str(VPY_CONSOLE))} -m pymobiledevice3 remote tunneld & T=$!; "
                   f"while kill -0 {os.getpid()} 2>/dev/null; do sleep 3; done; kill $T ) "
                   f"> {shlex.quote(str(tlog))} 2>&1 &")
            r = mac_admin(cmd, "Meridian needs your password to open the developer connection to your iPhone.")
            if r.returncode != 0:
                self.error = "The password was not entered, so Meridian can't reach the iPhone. Restart Meridian to try again."
                return
            self.started_mac = True
        else:
            f = open(tlog, "w")
            self.proc = subprocess.Popen([str(VPY_GUI), "-m", "pymobiledevice3", "remote", "tunneld"],
                                         stdout=f, stderr=subprocess.STDOUT, creationflags=NO_WINDOW)
        for _ in range(30):
            if tunnel_up():
                return
            time.sleep(1)
        self.error = "The developer tunnel didn't start. See " + str(tlog)

    def stop(self) -> None:
        if self.proc and self.proc.poll() is None:
            self.proc.terminate()


def windows_driver_missing() -> bool:
    r = run(["sc", "query", "state=", "all"])
    return "apple mobile device" not in (r.stdout or "").lower()


def mac_read_root_plist(path: Path):
    r = mac_admin(f"base64 -i {shlex.quote(str(path))}",
                  "Meridian needs your password to read this iPhone's pairing record.")
    if r.returncode != 0:
        return None
    try:
        return plistlib.loads(base64.b64decode(r.stdout.strip()))
    except Exception:
        return None


def ui_already_running() -> bool:
    try:
        with urllib.request.urlopen(UI_URL, timeout=2) as r:
            return r.status == 200
    except Exception:
        return False


def find_app_browser() -> list[str] | None:
    cands = []
    if MAC:
        cands = ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
                 "/Applications/Microsoft Edge.app/Contents/MacOS/Microsoft Edge",
                 "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser"]
    elif WIN:
        pf = [os.environ.get(k, "") for k in ("PROGRAMFILES(X86)", "PROGRAMFILES", "LOCALAPPDATA")]
        for base in pf:
            cands += [os.path.join(base, "Microsoft", "Edge", "Application", "msedge.exe"),
                      os.path.join(base, "Google", "Chrome", "Application", "chrome.exe")]
    else:
        cands = [shutil.which(x) or "" for x in ("google-chrome", "chromium", "microsoft-edge")]
    for c in cands:
        if c and os.path.exists(c):
            return [c]
    return None


def open_window() -> None:
    """Blocks until the Meridian window is closed."""
    try:
        import webview  # pywebview: native window (WKWebView on macOS, Edge WebView2 on Windows)
        webview.create_window("Meridian", UI_URL, width=1240, height=820, min_size=(920, 600),
                              background_color="#07070a")
        webview.start(private_mode=False, storage_path=str(DATA / "webview"))
        return
    except Exception as e:
        log(f"native window unavailable ({e}); trying an app-mode browser window")
    br = find_app_browser()
    if br:
        p = subprocess.Popen(br + [f"--app={UI_URL}", f"--user-data-dir={DATA / 'appwindow'}",
                                   "--window-size=1240,820", "--no-first-run"], creationflags=NO_WINDOW)
        p.wait()
        return
    webbrowser.open(UI_URL)
    try:  # keep running until the user quits from this small window
        import tkinter as tk
        root = tk.Tk()
        root.title("Meridian")
        tk.Label(root, text="Meridian is running in your browser.").pack(padx=24, pady=(18, 8))
        tk.Button(root, text="Open again", command=lambda: webbrowser.open(UI_URL)).pack(pady=4)
        tk.Button(root, text="Quit Meridian", command=root.destroy).pack(pady=(4, 18))
        root.mainloop()
    except Exception:
        while True:
            time.sleep(3600)


def run_app() -> None:
    os.chdir(HERE)
    sys.path.insert(0, str(HERE))
    if ui_already_running():  # second launch: just show the window
        open_window()
        return

    os.environ.setdefault("MERIDIAN_HOME", str(DATA))
    import meridian_companion as mc
    mc.STATE_DIR = DATA
    mc.STATE_FILE = DATA / "companion.json"
    import logging
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s", datefmt="%H:%M:%S")

    notices = []
    if WIN and windows_driver_missing():
        notices.append("Install the free 'Apple Devices' app (Microsoft Store) or iTunes so Windows can see the iPhone.")
    if MAC:
        mc.PRIVILEGED_READER = mac_read_root_plist

    store = mc.Store(mc.STATE_FILE)
    try:
        engine = mc.CliEngine()
    except SystemExit as e:
        log(f"engine unavailable: {e}")
        engine = mc.DryRunEngine()
        notices.append("iPhone support is not installed correctly. Delete the Meridian folder in "
                       f"{DATA} and start Meridian again.")
    mc.Api.engine, mc.Api.store = engine, store
    mc.Api.notices = notices
    host = mc.lan_ip()
    mc.configure_ui(host, PORT, store.token, None)
    httpd = mc.ThreadingHTTPServer(("0.0.0.0", PORT), mc.Api)
    threading.Thread(target=httpd.serve_forever, daemon=True).start()
    log(f"Meridian Desktop listening on {PORT}")

    tunnel = Tunnel()

    def bring_up():
        tunnel.start()
        if tunnel.error:
            notices.append(tunnel.error)
        else:
            try:
                engine.mount_ddi(None)
            except Exception:
                pass
    threading.Thread(target=bring_up, daemon=True).start()

    try:
        open_window()
    finally:
        log("window closed, shutting down")
        try:
            if hasattr(engine, "shutdown"):
                engine.shutdown()
        finally:
            httpd.shutdown()
            tunnel.stop()


def main() -> None:
    if MAC:
        try:
            relocate_mac()
        except OSError as e:
            log(f"could not copy the app to {APP_DIR}: {e}; running in place")
    if WIN and not is_admin_windows():
        relaunch_elevated_windows()
        return
    if in_venv() and setup_done():
        run_app()
    elif setup_done():
        subprocess.Popen([str(VPY_GUI), str(Path(__file__).resolve())], cwd=str(HERE),
                         creationflags=NO_WINDOW, close_fds=True)
    else:
        setup_and_relaunch()


if __name__ == "__main__":
    main()
