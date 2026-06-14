#!/usr/bin/env bash
#
# Install the cloud-built Zoojoy.ipa onto the USB-connected iPhone.
#
#   ./scripts/install-to-iphone.sh [path-to.ipa]
#
# With no argument it looks for ./Zoojoy.ipa, and — if the GitHub CLI
# (gh) is installed and authenticated — downloads the newest build
# artifact from the iOS workflow automatically.
#
# Requires: libimobiledevice's ideviceinstaller + idevice_id (already
# present on this machine, v1.2.0). The iPhone must be plugged in,
# unlocked, and "Trust This Computer" accepted.
set -euo pipefail

IPA="${1:-Zoojoy.ipa}"

if [[ ! -f "$IPA" ]] && command -v gh >/dev/null 2>&1; then
  echo "→ ./Zoojoy.ipa not found — pulling the latest Zoojoy-ipa artifact from GitHub Actions…"
  tmp="$(mktemp -d)"
  if gh run download --name Zoojoy-ipa --dir "$tmp" 2>/dev/null; then
    found="$(find "$tmp" -name '*.ipa' | head -n1 || true)"
    [[ -n "$found" ]] && IPA="$found"
  fi
fi

if [[ ! -f "$IPA" ]]; then
  echo "✗ No .ipa found."
  echo "  Download Zoojoy-ipa from the Actions run, unzip it, and either"
  echo "  place Zoojoy.ipa next to this repo or pass its path:"
  echo "      ./scripts/install-to-iphone.sh ~/Downloads/Zoojoy.ipa"
  exit 1
fi

udid="$(idevice_id -l | head -n1 || true)"
if [[ -z "$udid" ]]; then
  echo "✗ No iPhone detected over USB."
  echo "  Plug it in, unlock the screen, and tap 'Trust This Computer'."
  exit 1
fi

echo "→ Installing $IPA onto device $udid …"
ideviceinstaller -u "$udid" install "$IPA"

echo
echo "✓ Installed."
echo "  First launch only: on the iPhone open"
echo "      Settings → General → VPN & Device Management"
echo "  and trust the 'Apple Development' developer certificate."
echo "  Then tap the Zoojoy icon to launch."
