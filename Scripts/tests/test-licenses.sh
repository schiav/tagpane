#!/bin/bash
# Fails if LICENSE or THIRD_PARTY_NOTICES.md is missing, or if a dependency from
# Package.resolved (identity or pinned version) is not mentioned in the notices.
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
FAIL=0
bad() { echo "FAIL - $1"; FAIL=1; }
ok()  { echo "ok   - $1"; }

[[ -s LICENSE ]] && ok "LICENSE present" || bad "LICENSE missing or empty"
[[ -s THIRD_PARTY_NOTICES.md ]] && ok "THIRD_PARTY_NOTICES.md present" || bad "THIRD_PARTY_NOTICES.md missing or empty"
[[ -s Package.resolved ]] || { bad "Package.resolved missing"; exit 1; }
[[ -s THIRD_PARTY_NOTICES.md ]] || exit 1

n=0
while IFS=$'\t' read -r id ver; do
  n=$((n+1))
  # Identity is matched case-insensitively ("webrtc" appears as WebRTC).
  grep -qiF -- "$id" THIRD_PARTY_NOTICES.md || bad "dependency '$id' not in THIRD_PARTY_NOTICES.md"
  grep -qF -- "$ver" THIRD_PARTY_NOTICES.md || bad "version $ver of '$id' not in THIRD_PARTY_NOTICES.md"
done < <(python3 -c 'import json
for p in json.load(open("Package.resolved"))["pins"]:
    print(p["identity"], p["state"]["version"], sep="\t")')
[[ $n -gt 0 ]] && ok "$n pinned dependencies covered" || bad "no pins parsed from Package.resolved"
grep -qi "BoringSSL" THIRD_PARTY_NOTICES.md && ok "BoringSSL covered" || bad "BoringSSL missing"
grep -q "__HOLDER__" LICENSE && bad "LICENSE still has the __HOLDER__ placeholder" || ok "LICENSE holder set"
[[ $FAIL -eq 0 ]] && { echo "test-licenses: OK"; exit 0; }
exit 1
