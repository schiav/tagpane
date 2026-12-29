#!/usr/bin/env bash
set -euo pipefail

CONF=${1:-release}
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

APP_NAME=${APP_NAME:-Tagpane}
BUNDLE_ID=${BUNDLE_ID:-com.schiav.tagpane}
MACOS_MIN_VERSION=${MACOS_MIN_VERSION:-14.0}
MENU_BAR_APP=${MENU_BAR_APP:-1}
SIGNING_MODE=${SIGNING_MODE:-}
APP_IDENTITY=${APP_IDENTITY:-}

if [[ -f "$ROOT/version.env" ]]; then
  source "$ROOT/version.env"
else
  MARKETING_VERSION=${MARKETING_VERSION:-0.1.0}
  BUILD_NUMBER=${BUILD_NUMBER:-1}
fi

ARCH_LIST=( ${ARCHES:-} )
if [[ ${#ARCH_LIST[@]} -eq 0 ]]; then
  HOST_ARCH=$(uname -m)
  ARCH_LIST=("$HOST_ARCH")
fi

fail() { echo "ERROR: $*" >&2; exit 1; }

# --- Guardas da cadeia de suprimentos do WebRTC (S02/R-A I1): antes de qualquer build. ---
# Condições do Sentinel: commit auditado da tag 159.0.0 e zip com SHA-256 34c3be7f…ffa7.
WEBRTC_PINNED_REV="bd2581ba9b7303ce058fc29bf8b387736991a930"
WEBRTC_ZIP="$ROOT/.local/vendor/WebRTC-M159.xcframework.zip"
WEBRTC_SHA="34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7"

ACTUAL_REV=$(python3 - "$ROOT/Package.resolved" <<'PY' || true
import json, sys
try:
    pins = json.load(open(sys.argv[1])).get("pins", [])
    print(next((p["state"]["revision"] for p in pins if p.get("identity") == "webrtc"), ""))
except Exception:
    print("")
PY
)
if [[ "$ACTUAL_REV" != "$WEBRTC_PINNED_REV" ]]; then
  fail "revision do pin webrtc em Package.resolved ('${ACTUAL_REV:-ausente}') difere do auditado ($WEBRTC_PINNED_REV)"
fi
[[ -f "$WEBRTC_ZIP" ]] || fail "zip auditado do WebRTC ausente: $WEBRTC_ZIP (obtenha o zip da tag 159.0.0 e confira o SHA-256 $WEBRTC_SHA)"
ZIP_SHA=$(shasum -a 256 "$WEBRTC_ZIP" | cut -d' ' -f1)
[[ "$ZIP_SHA" == "$WEBRTC_SHA" ]] || fail "SHA-256 de $WEBRTC_ZIP ($ZIP_SHA) difere do auditado ($WEBRTC_SHA)"

# --- Identidade de assinatura (S04/R12; R-B B1, B3, B4) ---
# Decidida ANTES do build: falha rápido, sem gastar minutos compilando para depois recusar.
# Ordem: SIGNING_MODE=adhoc ou APP_IDENTITY='-' => ad-hoc (pedido explícito, sem aviso de falta);
# APP_IDENTITY definido => usa (nome exato ou SHA-1); senão, a identidade padrão do setup_dev_signing.sh
# se existir no chaveiro; senão, ad-hoc COM AVISO (a permissão de Gravação de Tela não sobrevive a
# rebuilds assim) ou, com REQUIRE_IDENTITY=1, FALHA (B4).
# B1: o codesign assina pelo SHA-1 resolvido com find-identity, nunca pelo nome (CN): dois
# certificados com o mesmo CN em chaveiros diferentes assinariam com o errado.
# CODESIGN_KEYCHAIN (opcional) restringe a busca/assinatura a um chaveiro; exige caminho absoluto
# existente (B3).
source "$ROOT/Scripts/lib/signing_identity.sh"
DEFAULT_IDENTITY="iPadMiniMonitor Dev (local)"
REQUIRE_IDENTITY=${REQUIRE_IDENTITY:-0}
KEYCHAIN_ARGS=()
if [[ -n "${CODESIGN_KEYCHAIN:-}" ]]; then
  validate_keychain_path "$CODESIGN_KEYCHAIN" || exit 1
  KEYCHAIN_ARGS=(--keychain "$CODESIGN_KEYCHAIN")
fi

SIGN_ID=""
SIGN_LABEL=""
if [[ "$SIGNING_MODE" == "adhoc" || "$APP_IDENTITY" == "-" ]]; then
  [[ "$REQUIRE_IDENTITY" == "1" ]] && fail "REQUIRE_IDENTITY=1 não combina com assinatura ad-hoc explícita (SIGNING_MODE=adhoc ou APP_IDENTITY='-')"
  SIGN_ID="-"
  SIGN_LABEL="ad-hoc"
else
  if [[ -z "$APP_IDENTITY" ]]; then
    if identity_listed_by_name "$DEFAULT_IDENTITY" "${CODESIGN_KEYCHAIN:-}"; then
      APP_IDENTITY="$DEFAULT_IDENTITY"
    elif [[ "$REQUIRE_IDENTITY" == "1" ]]; then
      fail "REQUIRE_IDENTITY=1: identidade '$DEFAULT_IDENTITY' não encontrada no chaveiro; crie com Scripts/setup_dev_signing.sh --yes ou defina APP_IDENTITY"
    else
      echo "AVISO: identidade '$DEFAULT_IDENTITY' não encontrada; assinando AD-HOC. A permissão de Gravação de Tela será perdida a cada rebuild. Crie a identidade com Scripts/setup_dev_signing.sh --yes ou defina APP_IDENTITY (ou use REQUIRE_IDENTITY=1 para falhar em vez de cair em ad-hoc)." >&2
      SIGN_ID="-"
      SIGN_LABEL="ad-hoc"
    fi
  fi
  if [[ -z "$SIGN_ID" ]]; then
    SIGN_ID=$(resolve_identity_sha1 "$APP_IDENTITY" "${CODESIGN_KEYCHAIN:-}") || exit 1
    SIGN_LABEL="$APP_IDENTITY (SHA-1 $SIGN_ID)"
  fi
fi

for ARCH in "${ARCH_LIST[@]}"; do
  swift build -c "$CONF" --arch "$ARCH"
done

APP="$ROOT/${APP_NAME}.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"

# P47: app icon, built by Scripts/build_app_icon.sh from design/icons/icon-mac.svg and committed.
ICON_TARGET="$ROOT/Resources/AppIcon.icns"
[[ -f "$ICON_TARGET" ]] || fail "icon missing: $ICON_TARGET (run Scripts/build_app_icon.sh)"

LSUI_VALUE="false"
if [[ "$MENU_BAR_APP" == "1" ]]; then
  LSUI_VALUE="true"
fi

BUILD_TIMESTAMP=$(date -u +"%Y-%m-%dT%H:%M:%SZ")
GIT_COMMIT=$(git rev-parse --short HEAD 2>/dev/null || echo "unknown")

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key>
    <array><string>en</string><string>pt-BR</string></array>
    <key>CFBundleName</key><string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
    <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
    <key>CFBundleExecutable</key><string>${APP_NAME}</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>${MARKETING_VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
    <key>LSMinimumSystemVersion</key><string>${MACOS_MIN_VERSION}</string>
    <key>LSUIElement</key><${LSUI_VALUE}/>
    <key>BuildTimestamp</key><string>${BUILD_TIMESTAMP}</string>
    <key>GitCommit</key><string>${GIT_COMMIT}</string>
</dict>
</plist>
PLIST

build_product_path() {
  local name="$1"
  local arch="$2"
  echo "$(swift build -c "$CONF" --arch "$arch" --show-bin-path)/$name"
}

verify_binary_arches() {
  local binary="$1"; shift
  local expected=("$@")
  local actual
  actual=$(lipo -archs "$binary")
  local actual_count expected_count
  actual_count=$(wc -w <<<"$actual" | tr -d ' ')
  expected_count=${#expected[@]}
  if [[ "$actual_count" -ne "$expected_count" ]]; then
    echo "ERROR: $binary arch mismatch (expected: ${expected[*]}, actual: ${actual})" >&2
    exit 1
  fi
  for arch in "${expected[@]}"; do
    if [[ "$actual" != *"$arch"* ]]; then
      echo "ERROR: $binary missing arch $arch (have: ${actual})" >&2
      exit 1
    fi
  done
}

install_binary() {
  local name="$1"
  local dest="$2"
  local binaries=()
  for arch in "${ARCH_LIST[@]}"; do
    local src
    src=$(build_product_path "$name" "$arch")
    if [[ ! -f "$src" ]]; then
      echo "ERROR: Missing ${name} build for ${arch} at ${src}" >&2
      exit 1
    fi
    binaries+=("$src")
  done
  if [[ ${#ARCH_LIST[@]} -gt 1 ]]; then
    lipo -create "${binaries[@]}" -output "$dest"
  else
    cp "${binaries[0]}" "$dest"
  fi
  chmod +x "$dest"
  verify_binary_arches "$dest" "${ARCH_LIST[@]}"
}

install_binary "$APP_NAME" "$APP/Contents/MacOS/$APP_NAME"

# S06/S07: o servidor lê o receptor (cópia exata da POC) de Contents/Resources/receiver.
RECEIVER_SRC="$ROOT/Resources/receiver"
[[ -f "$RECEIVER_SRC/index.html" ]] || fail "receptor ausente em $RECEIVER_SRC"
# Fixed file list (same as the server's RouteTable manifest), in the order the version hash uses.
RECEIVER_FILES=(index.html css/tokens.css css/style.css js/protocol.js js/storage.js js/connection.js js/media.js js/i18n.js js/ui.js js/touch.js js/main.js icons/apple-touch-icon-152.png icons/apple-touch-icon-167.png icons/startup-portrait.png icons/startup-landscape.png)
RECEIVER_DST="$APP/Contents/Resources/receiver"
[[ -d "$RECEIVER_DST" ]] && find "$RECEIVER_DST" -mindepth 1 -delete
mkdir -p "$RECEIVER_DST/css" "$RECEIVER_DST/js" "$RECEIVER_DST/icons"
for f in "${RECEIVER_FILES[@]}" RECEIVER_ORIGIN.txt; do
  [[ -f "$RECEIVER_SRC/$f" ]] || fail "arquivo do receptor ausente: $f"
  cp "$RECEIVER_SRC/$f" "$RECEIVER_DST/$f"
done

# P32: versão do receptor = hash dos arquivos servidos (js/protocol.js com a versão "dev"). O host lê esta
# constante do js/protocol.js que serve; um iPad com a página antiga em memória recebe RECEIVER_OUTDATED.
RECEIVER_VER="$(cd "$RECEIVER_SRC" && cat "${RECEIVER_FILES[@]}" | shasum -a 256 | cut -c1-16)"
[[ "$RECEIVER_VER" =~ ^[0-9a-f]{16}$ ]] || fail "não foi possível calcular a versão do receptor"
grep -q "var RECEIVER_VERSION = 'dev';" "$RECEIVER_DST/js/protocol.js" || fail "RECEIVER_VERSION ausente em js/protocol.js"
sed -i '' "s/var RECEIVER_VERSION = 'dev';/var RECEIVER_VERSION = '$RECEIVER_VER';/" "$RECEIVER_DST/js/protocol.js"

# Bundle app resources (if any).
APP_RESOURCES_DIR="$ROOT/Sources/$APP_NAME/Resources"
if [[ -d "$APP_RESOURCES_DIR" ]]; then
  cp -R "$APP_RESOURCES_DIR/." "$APP/Contents/Resources/"
fi

# SwiftPM resource bundles are emitted next to the built binary.
PREFERRED_BUILD_DIR="$(dirname "$(build_product_path "$APP_NAME" "${ARCH_LIST[0]}")")"
shopt -s nullglob
SWIFTPM_BUNDLES=("${PREFERRED_BUILD_DIR}/"*.bundle)
shopt -u nullglob
if [[ ${#SWIFTPM_BUNDLES[@]} -gt 0 ]]; then
  for bundle in "${SWIFTPM_BUNDLES[@]}"; do
    cp -R "$bundle" "$APP/Contents/Resources/"
  done
fi

# --- WebRTC.framework (S03, R12) ---
WEBRTC_XC="$ROOT/.build/artifacts/webrtc/WebRTC/WebRTC.xcframework"
WEBRTC_FW="$WEBRTC_XC/macos-x86_64_arm64/WebRTC.framework"
if [[ ! -d "$WEBRTC_FW" ]]; then
  echo "ERROR: fatia macOS do WebRTC.framework não encontrada em $WEBRTC_FW" >&2
  exit 1
fi
# ditto preserva os symlinks Versions/Current do framework.
ditto "$WEBRTC_FW" "$APP/Contents/Frameworks/WebRTC.framework"

# I1: o que vai para o .app tem de ser idêntico à fatia macOS do zip auditado (já conferido por SHA-256).
VERIFY_TMP=$(mktemp -d "${TMPDIR:-/tmp}/webrtc-verify.XXXXXX")
trap 'rm -rf "$VERIFY_TMP"' EXIT
ditto -x -k "$WEBRTC_ZIP" "$VERIFY_TMP" || fail "não foi possível extrair $WEBRTC_ZIP"
AUDITED_FW=$(find "$VERIFY_TMP" -type d -name WebRTC.framework -path '*macos-*' -prune | head -1)
[[ -n "$AUDITED_FW" ]] || fail "fatia macOS do WebRTC.framework não encontrada dentro do zip auditado"
if ! cmp -s "$AUDITED_FW/Versions/A/WebRTC" "$APP/Contents/Frameworks/WebRTC.framework/Versions/A/WebRTC"; then
  fail "binário do WebRTC.framework em .build/artifacts difere do zip auditado; abortando"
fi
if ! diff -rq "$AUDITED_FW" "$APP/Contents/Frameworks/WebRTC.framework" >/dev/null 2>&1; then
  fail "WebRTC.framework em .build/artifacts difere do zip auditado (conteúdo); abortando"
fi
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/$APP_NAME"

# M5: remove rpaths absolutos (ex.: CLT) do binário; o runtime do Swift vem do SO e o WebRTC de @rpath/../Frameworks.
# Exceção (S07): /usr/lib/swift é do próprio SO (não vaza caminho de build) e o SwiftNIO liga
# @rpath/libswiftCompatibilitySpan.dylib, que só existe lá; sem ele o dyld aborta antes do main.
while IFS= read -r rp; do
  if [[ "$rp" == /* && "$rp" != "/usr/lib/swift" ]]; then
    install_name_tool -delete_rpath "$rp" "$APP/Contents/MacOS/$APP_NAME"
  fi
done < <(otool -l "$APP/Contents/MacOS/$APP_NAME" | awk '/cmd LC_RPATH/{f=1} f&&/ path /{print $2; f=0}')

# Todo @rpath/<lib> do binário tem de resolver por um dos rpaths que sobraram; senão o app nem abre.
verify_rpath_deps() {
  local bin="$1" dir rpaths dep found rp
  dir="$(dirname "$bin")"
  rpaths=()
  while IFS= read -r rp; do
    rp="${rp//@executable_path/$dir}"; rp="${rp//@loader_path/$dir}"
    rpaths+=("$rp")
  done < <(otool -l "$bin" | awk '/cmd LC_RPATH/{f=1} f&&/ path /{print $2; f=0}')
  while IFS= read -r dep; do
    found=0
    for rp in ${rpaths[@]+"${rpaths[@]}"}; do
      # -L: no macOS recente os dylibs do sistema vivem no cache do dyld e o caminho em disco é um symlink solto.
      if [[ -e "$rp/$dep" || -L "$rp/$dep" ]]; then found=1; break; fi
    done
    [[ $found -eq 1 ]] || fail "dependência @rpath/$dep não resolve por nenhum rpath do binário (rpaths: ${rpaths[*]-nenhum}); o dyld abortaria no arranque"
  done < <(otool -L "$bin" | awk '/@rpath\//{sub("@rpath/", "", $1); print $1}')
}
verify_rpath_deps "$APP/Contents/MacOS/$APP_NAME"

# LICENSE do WebRTC (o pacote não traz PATENTS).
mkdir -p "$APP/Contents/Resources/Licenses"
cp "$WEBRTC_XC/LICENSE" "$APP/Contents/Resources/Licenses/WebRTC-LICENSE" 2>/dev/null \
  || cp "$(dirname "$WEBRTC_XC")/LICENSE" "$APP/Contents/Resources/Licenses/WebRTC-LICENSE" 2>/dev/null \
  || { echo "ERROR: LICENSE do WebRTC não encontrado" >&2; exit 1; }

# Project license and third-party notices (see THIRD_PARTY_NOTICES.md).
cp "$ROOT/LICENSE" "$APP/Contents/Resources/Licenses/LICENSE" \
  || { echo "ERROR: LICENSE not found" >&2; exit 1; }
cp "$ROOT/THIRD_PARTY_NOTICES.md" "$APP/Contents/Resources/Licenses/THIRD_PARTY_NOTICES.md" \
  || { echo "ERROR: THIRD_PARTY_NOTICES.md not found" >&2; exit 1; }

cp "$ICON_TARGET" "$APP/Contents/Resources/AppIcon.icns"

# Ensure contents are writable before stripping attributes and signing.
chmod -R u+w "$APP"
# The hardened runtime keeps disable-library-validation, so nobody else may write into the bundle.
chmod -R go-w "$APP"

# Strip extended attributes to prevent AppleDouble files that break code sealing.
xattr -cr "$APP"
find "$APP" -name '._*' -delete

# Hardened runtime (plan 3.8): the only exception is disable-library-validation (see the file).
APP_ENTITLEMENTS=${APP_ENTITLEMENTS:-$ROOT/Resources/${APP_NAME}.entitlements}
[[ -f "$APP_ENTITLEMENTS" ]] || fail "entitlements file missing: $APP_ENTITLEMENTS"

# Hardened runtime (--options runtime) on the framework and the app, same identity on both. No Apple
# timestamp: a self-signed identity has none.
CODESIGN_ARGS=(--force --options runtime --timestamp=none ${KEYCHAIN_ARGS[@]+"${KEYCHAIN_ARGS[@]}"} --sign "$SIGN_ID")
echo "Assinando com: $SIGN_LABEL"

# Sign embedded frameworks and their nested binaries before the app bundle.
sign_frameworks() {
  local fw
  for fw in "$APP/Contents/Frameworks/"*.framework; do
    if [[ ! -d "$fw" ]]; then
      continue
    fi
    while IFS= read -r -d '' bin; do
      codesign "${CODESIGN_ARGS[@]}" "$bin"
    done < <(find "$fw" -type f -perm -111 -print0)
    codesign "${CODESIGN_ARGS[@]}" "$fw"
  done
}
sign_frameworks

codesign "${CODESIGN_ARGS[@]}" \
  --entitlements "$APP_ENTITLEMENTS" \
  "$APP"

echo "Created $APP"
codesign -d -r- "$APP" 2>&1 | sed -n 's/^#\{0,1\} \{0,1\}designated => /Designated requirement: /p'
