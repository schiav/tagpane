#!/bin/bash
# Maintainer tool (not part of verify.sh): renders the receiver's home-screen icons and launch images
# into Resources/receiver/icons/ from design/icons/icon-ios.svg, using headless Chrome. Commit the PNGs.
# Icons are full-bleed squares (iOS applies the corner mask); launch images are for the iPad mini at 2x.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHROME="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
[[ -x "$CHROME" ]] || { echo "Chrome not found at $CHROME" >&2; exit 1; }
OUT="$ROOT/Resources/receiver/icons"
SVG="$ROOT/design/icons/icon-ios.svg"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$OUT"

render() { # <html> <css width> <css height> <scale> <out>
  "$CHROME" --headless=new --hide-scrollbars --disable-gpu --force-device-scale-factor="$4" \
    --window-size="$2,$3" --screenshot="$5" "file://$1" >/dev/null 2>&1
}

for px in 152 167; do
  printf '%s\n' '<!doctype html><meta charset="utf-8">' \
    "<style>html,body{margin:0;background:#141210}img{display:block;width:${px}px;height:${px}px}</style>" \
    "<img src=\"file://$SVG\">" > "$TMP/icon.html"
  render "$TMP/icon.html" "$px" "$px" 1 "$OUT/apple-touch-icon-$px.png"
done

splash() { # <name> <css width> <css height>
  printf '%s\n' '<!doctype html><meta charset="utf-8"><style>' \
    'html,body{margin:0;width:100%;height:100%;background:#141210;overflow:hidden}' \
    '.c{position:absolute;top:50%;left:0;width:100%;margin-top:-110px;text-align:center}' \
    'img{display:block;margin:0 auto;width:150px;height:150px;border-radius:34px}' \
    '.cap{margin-top:22px;font:14px Menlo,"Courier New",monospace;letter-spacing:1.6px;text-transform:uppercase;color:#A89D88}' \
    "</style><div class=\"c\"><img src=\"file://$SVG\"><div class=\"cap\">Tagpane</div></div>" > "$TMP/splash.html"
  render "$TMP/splash.html" "$2" "$3" 2 "$OUT/$1.png"
}
splash startup-portrait 768 1024
splash startup-landscape 1024 768
ls -l "$OUT"
