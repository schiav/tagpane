#!/bin/bash
# Maintainer tool (not part of verify.sh): renders the Mac app icon from design/icons/icon-mac.svg
# (same artwork as icon_mac() in design/build_prototipo.py) with headless Chrome, builds an .iconset
# and converts it with iconutil into Resources/AppIcon.icns. Commit the .icns; package_app.sh embeds it.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$CHROME" ]] || { echo "Chrome not found at $CHROME" >&2; exit 1; }
SVG="$ROOT/design/icons/icon-mac.svg"
OUT="$ROOT/Resources/AppIcon.icns"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
SET="$TMP/AppIcon.iconset"
mkdir -p "$SET"

render() { # <pixels> <out png>; transparent background keeps the rounded corners
  printf '%s\n' '<!doctype html><meta charset="utf-8">' \
    "<style>html,body{margin:0;background:transparent}img{display:block;width:${1}px;height:${1}px}</style>" \
    "<img src=\"file://$SVG\">" > "$TMP/i.html"
  "$CHROME" --headless=new --hide-scrollbars --disable-gpu --default-background-color=00000000 \
    --force-device-scale-factor=1 --window-size="$1,$1" --screenshot="$2" "file://$TMP/i.html" >/dev/null 2>&1
}

for s in 16 32 128 256 512; do
  render "$s" "$SET/icon_${s}x${s}.png"
  render "$((s * 2))" "$SET/icon_${s}x${s}@2x.png"
done
iconutil --convert icns --output "$OUT" "$SET"
ls -l "$OUT"
