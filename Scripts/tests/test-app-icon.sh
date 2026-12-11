#!/bin/bash
# P47: the app icon. Checks that Resources/AppIcon.icns is a valid icns with every size at the right
# pixel dimensions and real (non-empty, rounded-corner) artwork, that the SVG source still matches the
# approved prototype colours, and that package_app.sh embeds it and names it in Info.plist.
# Offline; reads the repo only (temp dir for the unpacked iconset).
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/appicon-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }

ICNS="$ROOT/Resources/AppIcon.icns"
SVG="$ROOT/design/icons/icon-mac.svg"

[[ -f "$ICNS" ]] && ok "AppIcon.icns exists" || bad "AppIcon.icns missing"

if iconutil --convert iconset --output "$WORK/AppIcon.iconset" "$ICNS" 2>/dev/null; then
  ok "icns unpacks with iconutil"
  for s in 16 32 128 256 512; do
    for scale in 1 2; do
      name="icon_${s}x${s}"; px=$s
      [[ $scale -eq 2 ]] && { name="${name}@2x"; px=$((s * 2)); }
      f="$WORK/AppIcon.iconset/$name.png"
      if [[ -f "$f" ]] && [[ "$(sips -g pixelWidth -g pixelHeight "$f" | awk '/pixel/{printf "%s ", $2}')" == "$px $px " ]]; then
        ok "$name.png is ${px}x${px}"
      else
        bad "$name.png missing or wrong size"
      fi
    done
  done
  # Artwork: transparent corner (rounded tile) and a non-transparent centre.
  python3 - "$WORK/AppIcon.iconset/icon_512x512@2x.png" <<'PY' && ok "1024 px: transparent corner, opaque centre" || bad "1024 px pixel check"
import struct, sys, zlib
d = open(sys.argv[1], "rb").read()
assert d[:8] == b"\x89PNG\r\n\x1a\n"
pos, idat, w, h, ct = 8, b"", 0, 0, 0
while pos < len(d):
    n, t = struct.unpack(">I4s", d[pos:pos + 8])
    body = d[pos + 8:pos + 8 + n]
    if t == b"IHDR": w, h, bd, ct = struct.unpack(">IIBB", body[:10])
    if t == b"IDAT": idat += body
    pos += 12 + n
assert ct == 6 and w == 1024, (ct, w)
raw = zlib.decompress(idat); stride = w * 4; rows = []; prev = bytearray(stride); i = 0
for _ in range(h):
    f = raw[i]; line = bytearray(raw[i + 1:i + 1 + stride]); i += 1 + stride
    for x in range(stride):
        a = line[x - 4] if x >= 4 else 0; b = prev[x]; c = prev[x - 4] if x >= 4 else 0
        if f == 1: line[x] = (line[x] + a) & 255
        elif f == 2: line[x] = (line[x] + b) & 255
        elif f == 3: line[x] = (line[x] + (a + b) // 2) & 255
        elif f == 4:
            p = a + b - c; pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
            line[x] = (line[x] + (a if pa <= pb and pa <= pc else b if pb <= pc else c)) & 255
    rows.append(line); prev = line
alpha = lambda x, y: rows[y][x * 4 + 3]
assert alpha(2, 2) == 0, "corner should be transparent"
assert alpha(512, 512) == 255, "centre should be opaque"
PY
else
  bad "icns does not unpack"
fi

for c in '#EFE6D2' '#C2410C' '#1E1A14' '#141210'; do
  grep -qi -- "$c" "$SVG" && ok "SVG uses $c" || bad "SVG lacks $c"
done
grep -q 'icon_mac' "$ROOT/design/build_prototipo.py" && ok "prototype still defines icon_mac" || bad "icon_mac gone from prototype"

grep -q 'Resources/AppIcon.icns' "$ROOT/Scripts/package_app.sh" && ok "package_app.sh embeds AppIcon.icns" || bad "package_app.sh does not embed it"
grep -q '<key>CFBundleIconFile</key><string>AppIcon</string>' "$ROOT/Scripts/package_app.sh" && ok "Info.plist names AppIcon" || bad "Info.plist lacks CFBundleIconFile"

echo "test-app-icon: $PASS ok, $FAIL failed"
[[ $FAIL -eq 0 ]]
