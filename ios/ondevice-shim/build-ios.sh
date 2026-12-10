#!/bin/bash
# Builds the on-device tunnel library for iPhone/iPad and switches the Xcode
# project to use it. Run once on your Mac (needs internet the first time):
#
#   cd ondevice-shim && ./build-ios.sh && cd .. && xcodegen generate
#
set -euo pipefail
cd "$(dirname "$0")"

if ! command -v cargo >/dev/null; then
  echo "Installing Rust (rustup)..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  source "$HOME/.cargo/env"
fi
rustup target add aarch64-apple-ios

export IPHONEOS_DEPLOYMENT_TARGET=17.0
cargo build --release --target aarch64-apple-ios

VENDOR=../Meridian/Backends/OnDevice/vendor
mkdir -p "$VENDOR"
cp target/aarch64-apple-ios/release/libmeridian_ondevice.a "$VENDOR/"

# Optional include picked up by Meridian/Config/OnDevice.xcconfig
cat > ../Meridian/Config/OnDevice.local.xcconfig <<'EOF'
SWIFT_ACTIVE_COMPILATION_CONDITIONS = $(inherited) MERIDIAN_IDEVICE
LIBRARY_SEARCH_PATHS = $(inherited) $(SRCROOT)/Meridian/Backends/OnDevice/vendor
OTHER_LDFLAGS = $(inherited) -lmeridian_ondevice -framework Security -framework SystemConfiguration
EOF

echo
echo "Built $VENDOR/libmeridian_ondevice.a"
echo "Now run:  cd .. && xcodegen generate  and build Meridian in Xcode."
