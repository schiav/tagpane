#!/bin/bash
# One-command verification: swift build + swift test + the offline script tests.
# Exits non-zero on any failure. Does not need network, screen-recording permission,
# the TLS material, or the keychain (script tests use fakes / temp copies).
# It DOES need the audited WebRTC zip at .local/vendor/WebRTC-M158.xcframework.zip (test-package-app.sh
# fails with "zip auditado ausente" without it).
#
# When `xcode-select -p` points at the Command Line Tools, SwiftPM cannot find the Swift Testing
# macro plugin, so we pass -Xswiftc -plugin-path here instead of using unsafe flags in Package.swift.
#
# Usage: Scripts/verify.sh [--live]   (--live also runs the tests that need the TLS material, the LAN IP
#                                      or a packaged app: they skip or fail when prerequisites are missing)
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

LIVE=0
[[ "${1:-}" == "--live" ]] && LIVE=1

OFFLINE_TESTS=(
  test-create-ca.sh
  test-setup-tls.sh
  test-package-app.sh
  test-app-icon.sh
  test-install.sh
  test-setup-dev-signing.sh
  test-signing-identity.sh
  test-soak.sh
  test-no-personal-data.sh
  test-licenses.sh
)
LIVE_TESTS=(
  test-tls-ciphers.sh
  test-pairing-live.sh
  test-app-live.sh
)

SWIFT_EXTRA=()
DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
if [[ "$DEV_DIR" == "/Library/Developer/CommandLineTools" ]]; then
  PLUGINS="$DEV_DIR/usr/lib/swift/host/plugins/testing"
  [[ -d "$PLUGINS" ]] && SWIFT_EXTRA=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
fi

FAILED=()
step() {
  local name="$1"; shift
  echo "==> $name"
  if "$@"; then echo "    ok: $name"; else echo "    FAIL: $name"; FAILED+=("$name"); fi
}

step "swift build" swift build ${SWIFT_EXTRA[@]+"${SWIFT_EXTRA[@]}"}
step "swift test" swift test ${SWIFT_EXTRA[@]+"${SWIFT_EXTRA[@]}"}

step "Tests/receiver/run.sh (jsc + ES5 guard)" bash Tests/receiver/run.sh

TESTS=("${OFFLINE_TESTS[@]}")
[[ $LIVE -eq 1 ]] && TESTS+=("${LIVE_TESTS[@]}")
for t in "${TESTS[@]}"; do
  step "Scripts/tests/$t" bash "Scripts/tests/$t"
done

echo
if [[ ${#FAILED[@]} -gt 0 ]]; then
  echo "verify: FAILED (${#FAILED[@]}):"; printf '  - %s\n' "${FAILED[@]}"
  exit 1
fi
echo "verify: OK"
