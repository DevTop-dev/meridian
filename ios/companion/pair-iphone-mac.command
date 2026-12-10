#!/bin/bash
# One-time pairing for Meridian's on-device mode (no computer needed afterwards).
exec bash "$(dirname "$0")/start-mac.command" --pair
