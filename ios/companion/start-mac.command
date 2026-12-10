#!/bin/bash
# Meridian Companion launcher for macOS. Double-click (first time: right-click > Open).
# Installs everything into ./.venv, starts the device tunnel (needs your Mac password)
# and then the Companion. Close this window (or press Ctrl+C) to stop both.

cd "$(dirname "$0")" || exit 1
clear
echo "=============================================="
echo "   Meridian Companion  (macOS)"
echo "=============================================="
echo

# 1) Python
PY=""
for c in python3.13 python3.12 python3.11 python3.10 python3; do
  p=$(command -v "$c" 2>/dev/null) || continue
  if "$p" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>/dev/null; then PY="$p"; break; fi
done
if [ -z "$PY" ]; then
  echo "Python 3.9 or newer is needed. Opening python.org..."
  open "https://www.python.org/downloads/macos/"
  echo "Install it, then double-click this file again."
  read -r -p "Press Enter to close."
  exit 1
fi
echo "Python: $PY"

# 2) Private environment + packages (only re-installs when requirements.txt changes)
VPY=".venv/bin/python"
if [ ! -x "$VPY" ]; then
  echo "Creating environment..."
  "$PY" -m venv .venv || { echo "Could not create the environment."; read -r -p "Press Enter to close."; exit 1; }
fi
STAMP=".venv/.meridian-req"
if [ ! -f "$STAMP" ] || ! cmp -s requirements.txt "$STAMP"; then
  echo "Installing packages (first run takes a minute)..."
  "$VPY" -m pip install --upgrade pip -q
  if ! "$VPY" -m pip install --only-binary=cryptography -r requirements.txt; then
    echo
    echo "Package install failed. On older macOS versions run this once, then try again:"
    echo '  /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"'
    echo "  brew install openssl@3 pkgconf"
    echo "  $(pwd)/$VPY -m pip install -r requirements.txt"
    read -r -p "Press Enter to close."
    exit 1
  fi
  cp requirements.txt "$STAMP"
fi

# One-time pairing for the on-device mode (pair-iphone-mac.command)
if [ "${1:-}" = "--pair" ]; then
  echo
  echo "Plug in your iPhone/iPad with a cable and unlock it."
  echo "Your Mac password is needed to read the pairing record (typing is invisible):"
  sudo "$VPY" meridian_pair.py
  echo
  read -r -p "Done. Press Enter to close."
  exit 0
fi

# 3) Device tunnel (root is required by Apple's tunnel interface)
tunnel_up() { curl -s -m 2 http://127.0.0.1:49151/ >/dev/null 2>&1; }
STARTED_TUNNEL=0
cleanup() {
  if [ "$STARTED_TUNNEL" = 1 ]; then
    echo; echo "Stopping device tunnel..."
    sudo pkill -f "pymobiledevice3 remote tunneld" 2>/dev/null
  fi
}
trap cleanup EXIT INT TERM

echo
echo "Plug in your iPhone/iPad with a cable, unlock it and tap Trust if asked."
echo "Developer Mode must be on: Settings > Privacy & Security > Developer Mode."
echo
if tunnel_up; then
  echo "Device tunnel already running."
else
  echo "Starting the device tunnel. Enter your Mac password (typing is invisible):"
  sudo -v || { echo "Password needed to start the tunnel."; read -r -p "Press Enter to close."; exit 1; }
  sudo "$VPY" -m pymobiledevice3 remote tunneld > tunneld.log 2>&1 &
  STARTED_TUNNEL=1
  for _ in $(seq 1 30); do tunnel_up && break; sleep 1; done
  if tunnel_up; then echo "Device tunnel running."; else
    echo "Tunnel did not start. Last lines of tunneld.log:"; tail -n 15 tunneld.log
    read -r -p "Press Enter to close."; exit 1
  fi
fi

# 4) Companion
echo
"$VPY" meridian_companion.py "$@"
read -r -p "Companion stopped. Press Enter to close."
