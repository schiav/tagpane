#!/bin/bash
# Teste do Scripts/package_app.sh (I1 da R-A). Roda SEMPRE numa cópia do repo (mktemp -d);
# o repo real, .local/vendor não são tocados.
# Casos (todos devem FALHAR com rc != 0 e mensagem em stderr):
#   A) zip auditado ausente
#   B) zip adulterado (SHA-256 diferente)
#   C) binário do WebRTC.framework do artefato adulterado
#   D) Package.resolved com outro revision no pin webrtc (falha antes do swift build)
#   E-I) R-B: REQUIRE_IDENTITY (B4), identidade ausente/ambígua (B1), CODESIGN_KEYCHAIN inválido (B3)
#   J) R-B B1: --sign usa o SHA-1 resolvido (checagem estática)
#   K) P12: hardened runtime: flag runtime, entitlements exatos, DYLD_INSERT_LIBRARIES ignorado
# Uso: Scripts/tests/test-package-app.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/pkgapp-test.XXXXXX")"
trap 'chmod -R u+w "$WORK" 2>/dev/null; rm -rf "$WORK"' EXIT

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }

# Cópia por clone APFS (cp -c) do repo inteiro, incl. .build e .local (sem tocar o original).
fresh_copy() { # fresh_copy <nome>
  local d="$WORK/$1 copy"
  cp -Rc "$REAL" "$d" 2>/dev/null || cp -R "$REAL" "$d"
  chmod -R u+w "$d"
  echo "$d"
}

expect_fail() { # expect_fail <descrição> <dir> <trecho esperado em stderr>
  local desc="$1" dir="$2" pattern="$3" err rc
  err="$WORK/err.txt"
  ( cd "$dir" && Scripts/package_app.sh >"$WORK/out.txt" 2>"$err" ); rc=$?
  if [[ $rc -eq 0 ]]; then bad "$desc (rc=0, devia falhar)"; return; fi
  if grep -q -- "$pattern" "$err"; then ok "$desc (rc=$rc)"; else bad "$desc (rc=$rc, stderr sem '$pattern': $(tail -3 "$err"))"; fi
}

# A) zip ausente
D=$(fresh_copy A); rm -f "$D/.local/vendor/WebRTC-M158.xcframework.zip"
expect_fail "A: zip ausente" "$D" "zip auditado"

# B) zip adulterado (arquivo novo com outro conteúdo)
D=$(fresh_copy B); rm -f "$D/.local/vendor/WebRTC-M158.xcframework.zip"
echo junk >"$D/.local/vendor/WebRTC-M158.xcframework.zip"
expect_fail "B: zip adulterado" "$D" "SHA-256"

# C) binário do artefato adulterado (1 byte)
D=$(fresh_copy C)
BIN=$(find "$D/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework/macos-x86_64_arm64/WebRTC.framework/Versions/A" -maxdepth 1 -name WebRTC -type f | head -1)
if [[ -z "$BIN" ]]; then bad "C: binário do artefato não encontrado"; else
  cp "$BIN" "$BIN.tmp" && printf '\xff' | dd of="$BIN.tmp" bs=1 seek=4096 conv=notrunc 2>/dev/null && mv "$BIN.tmp" "$BIN"
  expect_fail "C: binário do artefato adulterado" "$D" "difere do zip auditado"
fi

# D) Package.resolved com revision diferente no pin webrtc, mas contendo o commit auditado em outro campo
D=$(fresh_copy D)
python3 -c '
import json, sys
p = sys.argv[1]
j = json.load(open(p))
pin = next(x for x in j["pins"] if x.get("identity") == "webrtc")   # S06 acrescentou outros pins
good = pin["state"]["revision"]
pin["state"]["revision"] = "0" * 40
pin["state"]["version"] = good  # o commit auditado aparece, mas não no campo revision
json.dump(j, open(p, "w"))
' "$D/Package.resolved"
expect_fail "D: revision do pin diferente (substring não basta)" "$D" "revision do pin webrtc"

# --- R-B (B3, B4, B1): a seleção da identidade roda ANTES do swift build, então falha rápido. ---
# `security` falso (variável SECURITY) que lista só o que FAKE_IDENTITIES manda.
mkdir -p "$WORK/fakebin"
printf '%s\n' '#!/bin/bash' \
  'if [[ "$1" == find-identity ]]; then printf "%s\n" "Policy: Code Signing" "$FAKE_IDENTITIES" "     0 identities found"; fi' \
  'exit 0' > "$WORK/fakebin/security"
chmod +x "$WORK/fakebin/security"
export SECURITY="$WORK/fakebin/security"

# E) B4: REQUIRE_IDENTITY=1 sem a identidade padrão falha (sem ad-hoc silencioso)
D=$(fresh_copy E); rm -r "$D/Tagpane.app"
FAKE_IDENTITIES="" REQUIRE_IDENTITY=1 expect_fail "E: REQUIRE_IDENTITY=1 sem a identidade" "$D" "REQUIRE_IDENTITY"
[[ ! -d "$D/Tagpane.app" ]] \
  && ok "E: falhou antes de montar o .app (sem swift build)" || bad "E: montou o .app apesar da falha"

# F) B4: REQUIRE_IDENTITY=1 não combina com ad-hoc explícito
D=$(fresh_copy F)
REQUIRE_IDENTITY=1 SIGNING_MODE=adhoc FAKE_IDENTITIES="" expect_fail "F: REQUIRE_IDENTITY=1 com SIGNING_MODE=adhoc" "$D" "REQUIRE_IDENTITY"

# G) B1: APP_IDENTITY explícita e ausente falha cedo (antes só o codesign reclamava, no fim)
D=$(fresh_copy G)
APP_IDENTITY="Nao Existe" FAKE_IDENTITIES="" expect_fail "G: APP_IDENTITY ausente do chaveiro" "$D" "não encontrada"

# H) B1: dois certificados com o mesmo CN => ambiguidade, pede o SHA-1
D=$(fresh_copy H)
DUP='  1) B97A99FCAFA83AC810CA1F401951B619DB2A5630 "iPadMiniMonitor Dev (local)" (CSSMERR_TP_NOT_TRUSTED)
  2) 1111111111111111111111111111111111111111 "iPadMiniMonitor Dev (local)" (CSSMERR_TP_NOT_TRUSTED)'
FAKE_IDENTITIES="$DUP" expect_fail "H: CN duplicado é ambíguo" "$D" "ambígu"

# I) B3: CODESIGN_KEYCHAIN relativo ou inexistente
D=$(fresh_copy I)
CODESIGN_KEYCHAIN="relativo.keychain-db" FAKE_IDENTITIES="" expect_fail "I: CODESIGN_KEYCHAIN relativo" "$D" "keychain"
CODESIGN_KEYCHAIN="$WORK/nao-existe.keychain-db" FAKE_IDENTITIES="" expect_fail "I: CODESIGN_KEYCHAIN inexistente" "$D" "keychain"

# J) B1 (estático): o codesign assina pelo hash resolvido, nunca pelo CN
if grep -nE -- '--sign +"\$APP_IDENTITY"' "$REAL/Scripts/package_app.sh" >/dev/null; then bad "J: --sign usa APP_IDENTITY (nome)"; else ok "J: nenhum --sign usa o nome"; fi
grep -q -- '--sign "\$SIGN_ID"' "$REAL/Scripts/package_app.sh" && ok "J: --sign usa SIGN_ID (SHA-1 ou ad-hoc)" || bad "J: --sign \$SIGN_ID ausente"

# K) P12 (plan 3.8): package a real ad-hoc app inside a temp copy and inspect it. Nothing is shown on
# screen: the binary only runs with --version, which exits before NSApplication starts.
D=$(fresh_copy K)
if ! ( umask 002; cd "$D" && SIGNING_MODE=adhoc Scripts/package_app.sh >"$WORK/k-out.txt" 2>"$WORK/k-err.txt" ); then
  bad "K: package_app.sh failed: $(tail -3 "$WORK/k-err.txt")"
else
  KAPP="$D/Tagpane.app"; KBIN="$KAPP/Contents/MacOS/Tagpane"
  # K0: P15 bundle identifier
  KID=$(plutil -extract CFBundleIdentifier raw "$KAPP/Contents/Info.plist" 2>&1); [[ "$KID" == "com.schiav.tagpane" ]] && ok "K0: CFBundleIdentifier is com.schiav.tagpane" || bad "K0: wrong CFBundleIdentifier ($KID)"
  # K0a: the system dialogs follow the user's language (en base, pt-BR); see docs/adr/0011
  KREGION=$(plutil -extract CFBundleDevelopmentRegion raw "$KAPP/Contents/Info.plist" 2>&1)
  KLOCS=$(plutil -extract CFBundleLocalizations json -o - "$KAPP/Contents/Info.plist" 2>&1)
  [[ "$KREGION" == "en" && "$KLOCS" == '["en","pt-BR"]' ]] && ok "K0a: CFBundleDevelopmentRegion=en, CFBundleLocalizations=[en, pt-BR]" || bad "K0a: wrong localization keys ($KREGION $KLOCS)"
  # K0b: Sentinel L3 - nothing in the bundle is group/world-writable (built under umask 002 to make this meaningful)
  GW=$(find "$KAPP" ! -type l -perm +022 2>/dev/null | head -3)
  [[ -z "$GW" ]] && ok "K0b: bundle has no group/world-writable entries" || bad "K0b: group/world-writable entries: $GW"
  # K1: runtime flag on the app and on the embedded framework
  codesign -dv "$KAPP" 2>&1 | grep -Eq 'flags=0x[0-9a-f]+\((adhoc,)?runtime\)' && ok "K1: app has the runtime flag (0x10000; 0x10002(adhoc,runtime) when ad-hoc)" || bad "K1: app without runtime flag"
  codesign -dv "$KAPP/Contents/Frameworks/WebRTC.framework" 2>&1 | grep -Eq 'flags=0x[0-9a-f]+\((adhoc,)?runtime\)' && ok "K1: WebRTC.framework has runtime flag" || bad "K1: framework without runtime flag"
  # K2: exact entitlements (only disable-library-validation, set to true)
  codesign -d --entitlements - --xml "$KAPP" 2>/dev/null >"$WORK/ent.plist"
  KEYS=$(plutil -convert json -o - "$WORK/ent.plist" 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(json.dumps(d, sort_keys=True))')
  [[ "$KEYS" == '{"com.apple.security.cs.disable-library-validation": true}' ]] && ok "K2: entitlements are exactly disable-library-validation" || bad "K2: unexpected entitlements: $KEYS"
  grep -q 'allow-dyld-environment-variables' "$WORK/ent.plist" && bad "K2: allow-dyld-environment-variables present" || ok "K2: no allow-dyld-environment-variables"
  # K3: DYLD_INSERT_LIBRARIES with a marker dylib must NOT load under the hardened runtime
  cat >"$WORK/marker.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
__attribute__((constructor)) static void init(void) {
    const char *p = getenv("MARKER_FILE");
    if (p) { FILE *f = fopen(p, "w"); if (f) { fputs("loaded\n", f); fclose(f); } }
}
C
  if clang -dynamiclib -o "$WORK/marker.dylib" "$WORK/marker.c" 2>"$WORK/clang-err.txt" && codesign --force --sign - "$WORK/marker.dylib" 2>/dev/null; then
    # Control: the same app re-signed WITHOUT the runtime flag must load the dylib (proves the probe works).
    CTRL="$WORK/ctrl.app"; cp -R "$KAPP" "$CTRL"
    codesign --force --sign - "$CTRL/Contents/Frameworks/WebRTC.framework" 2>/dev/null
    codesign --force --sign - "$CTRL" 2>/dev/null
    rm -f "$WORK/marker-ctrl" "$WORK/marker-rt"
    MARKER_FILE="$WORK/marker-ctrl" DYLD_INSERT_LIBRARIES="$WORK/marker.dylib" "$CTRL/Contents/MacOS/Tagpane" --version >/dev/null 2>&1
    MARKER_FILE="$WORK/marker-rt" DYLD_INSERT_LIBRARIES="$WORK/marker.dylib" "$KBIN" --version >"$WORK/k3-out.txt" 2>&1; KRC=$?
    [[ -f "$WORK/marker-ctrl" ]] && ok "K3: control (no runtime flag) loads the injected dylib" || bad "K3: control did not load the dylib; probe is inconclusive"
    [[ $KRC -eq 0 ]] && ok "K3: hardened app ran --version (rc=0)" || bad "K3: hardened app --version rc=$KRC: $(tail -2 "$WORK/k3-out.txt")"
    [[ ! -e "$WORK/marker-rt" ]] && ok "K3: DYLD_INSERT_LIBRARIES dylib NOT loaded by the hardened app" || bad "K3: injected dylib was loaded under the hardened runtime"
  else
    bad "K3: could not build the marker dylib: $(cat "$WORK/clang-err.txt")"
  fi
fi

echo "---"; echo "passaram=$PASS falharam=$FAIL"
[[ $FAIL -eq 0 ]]
