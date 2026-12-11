#!/bin/bash
# Tests for Scripts/create-ca.sh (canary only; the persistent CA flow was removed). Everything happens in a temp dir; nothing is installed in the
# keychain and no real key or hostname is used (example-mac.local / 192.0.2.0/24 are fictional).
#
# About `security verify-cert` (Apple's engine): `-r <root>` supplies the anchor for that one
# verification without installing anything, so the Name Constraints enforcement of the Apple
# engine on the macOS side is exercised for real. Controls below prove the anchor matters
# (no -r => untrusted) and that the engine checks the host name (so a pass is not vacuous).
# What this does NOT prove: that iOS 12 applies constraints declared on the root itself; that is
# the --canary test on the iPad (plan section 3.6).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="$ROOT/Scripts/create-ca.sh"
OPENSSL=/opt/homebrew/bin/openssl
[ -x "$OPENSSL" ] || OPENSSL="$(command -v openssl)"

T="$(mktemp -d "${TMPDIR:-/tmp}/test-create-ca.XXXXXX")"
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok: $1"; }
fail() { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$name"; else fail "$name"; fi; }
check_not() { local name="$1"; shift; if "$@" >/dev/null 2>&1; then fail "$name"; else ok "$name"; fi; }

echo "== canary"
CAN="$T/canary"
"$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$CAN" >/dev/null 2>&1
check "canary plan writes nothing" test ! -e "$CAN"
if "$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$CAN" --yes >/dev/null 2>&1; then
  ok "canary --yes succeeds (no passphrase needed)"
else
  fail "canary --yes succeeds"
fi
CTXT="$("$OPENSSL" x509 -in "$CAN/canary-ca.pem" -noout -text)"
case "$CTXT" in *"IP:10.0.0.0/255.0.0.0"*) ok "canary CA restricted to 10.0.0.0/8";; *) fail "canary CA restricted to 10.0.0.0/8";; esac
case "$("$OPENSSL" x509 -in "$CAN/canary-server.crt" -noout -text)" in *"IP Address:192.0.2.77"*) ok "canary server cert has the outside IP";; *) fail "canary server cert has the outside IP";; esac
check_not "canary server cert is refused by openssl" "$OPENSSL" verify -CAfile "$CAN/canary-ca.pem" "$CAN/canary-server.crt"
check_not "canary server cert is refused by the Apple engine" security verify-cert -c "$CAN/canary-server.crt" -r "$CAN/canary-ca.pem" -p ssl -s 192.0.2.77 -L -n
check_not "canary CA key is not kept" test -e "$CAN/canary-ca.key"
check_not "canary refuses a --canary-ip inside 10/8" "$SCRIPT" --canary --canary-ip 10.1.1.1 --out-dir "$T/c2" --yes

echo "== canary: DNS and CN-only leaves"
for n in canary-server-dns canary-server-cnonly; do
  check "$n.crt and .key exist" test -s "$CAN/$n.crt" -a -s "$CAN/$n.key"
done
check_not "canary DNS leaf is refused by openssl" "$OPENSSL" verify -CAfile "$CAN/canary-ca.pem" "$CAN/canary-server-dns.crt"
# No refusal asserted for the CN-only leaf: whether a client applies Name Constraints to the CN is
# exactly what the iPad canary has to find out (OpenSSL itself does not refuse it).
case "$("$OPENSSL" x509 -in "$CAN/canary-server-dns.crt" -noout -text)" in *"DNS:outside.example"*) ok "canary DNS leaf has the outside name";; *) fail "canary DNS leaf has the outside name";; esac
CNTXT="$("$OPENSSL" x509 -in "$CAN/canary-server-cnonly.crt" -noout -text)"
case "$CNTXT" in *"Subject Alternative Name"*) fail "CN-only leaf has no SAN";; *) ok "CN-only leaf has no SAN";; esac
case "$CNTXT" in *"CN=cn-only.example"*) ok "CN-only leaf carries the outside CN";; *) fail "CN-only leaf carries the outside CN";; esac
check_not "Apple engine refuses the canary DNS leaf" security verify-cert -c "$CAN/canary-server-dns.crt" -r "$CAN/canary-ca.pem" -p ssl -s outside.example -L -n
CANOUT="$("$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$T/can-roteiro" --yes 2>&1)"
case "$CANOUT" in *"canary-server-dns"*"canary-server-cnonly"*"REFUSED"*) ok "canary prints the test script";; *) fail "canary prints the test script";; esac

echo "== --canary is required"
UN="$("$SCRIPT" --out-dir "$T/un" --yes 2>&1)"; rc=$?
[ $rc -ne 0 ] && ok "without --canary it fails" || fail "without --canary it fails"
case "$UN" in *"--canary is required"*"setup-tls.sh"*) ok "requires --canary and points to setup-tls.sh";; *) fail "requires --canary: $UN";; esac
check "nothing written" test ! -e "$T/un"
check_not "--pass-fd no longer exists" "$SCRIPT" --canary --canary-ip 192.0.2.77 --pass-fd 7 --out-dir "$T/un2" --yes

echo "== symlinks"
mkdir -p "$T/sl/real"; ln -s "$T/sl/real" "$T/sl/linkdir"
check_not "refuses a symlinked OUT_DIR (plan mode too)" "$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$T/sl/linkdir"
check_not "refuses a symlinked OUT_DIR (--yes)" "$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$T/sl/linkdir/" --yes
mkdir -p "$T/sl/out2"; ln -s "$T/sl/victim2" "$T/sl/out2/canary-ca.pem"
check_not "refuses a dangling symlink as an output file" "$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$T/sl/out2" --yes
check "nothing written through the symlinks" test -z "$(ls -A "$T/sl/real")" -a ! -e "$T/sl/victim2"

echo "== failure handling"
cat > "$T/failreq.sh" <<'EOS'
#!/bin/bash
[ "$1" = "req" ] && { echo "boom" >&2; exit 1; }
exec "$REAL_OPENSSL" "$@"
EOS
chmod +x "$T/failreq.sh"
FOUT="$(REAL_OPENSSL="$OPENSSL" OPENSSL="$T/failreq.sh" "$SCRIPT" --canary --canary-ip 192.0.2.77 --out-dir "$T/fail" --yes 2>&1)"; rc=$?
[ $rc -ne 0 ] && ok "fails when req fails" || fail "fails when req fails"
case "$FOUT" in *"error:"*) ok "prints an error when req fails";; *) fail "prints an error when req fails: $FOUT";; esac
check "no orphan key after a failed req" test -z "$(ls -A "$T/fail")"

echo
echo "test-create-ca: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
