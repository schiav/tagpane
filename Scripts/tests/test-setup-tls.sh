#!/bin/bash
# Tests for Scripts/setup-tls.sh. Everything happens in a temp dir (--out-dir, TMPDIR pointing inside
# it); the real Application Support dir is never touched. example-mac.local /
# 192.0.2.x are fictional.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../setup-tls.sh"
OPENSSL=/opt/homebrew/bin/openssl
[ -x "$OPENSSL" ] || OPENSSL="$(command -v openssl)"
T="$(mktemp -d "${TMPDIR:-/tmp}/test-setup-tls.XXXXXX")"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/tmp"

PASS=0; FAIL=0
ok()   { PASS=$((PASS + 1)); echo "  ok: $1"; }
bad()  { FAIL=$((FAIL + 1)); echo "  FAIL: $1"; }
check()     { local d="$1"; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
check_not() { local d="$1"; shift; if "$@" >/dev/null 2>&1; then bad "$d"; else ok "$d"; fi; }
contains() { grep -q -- "$2" <<<"$1"; }

DNS=example-mac.local
IP=192.0.2.77
run() { TMPDIR="$T/tmp" "$SCRIPT" --dns "$DNS" --host "$IP" "$@"; }
epoch() { date -j -u -f "%b %e %T %Y %Z" "$1" +%s; }
days_of() {
  local nb na
  nb="$("$OPENSSL" x509 -in "$1" -noout -startdate | cut -d= -f2)"
  na="$("$OPENSSL" x509 -in "$1" -noout -enddate | cut -d= -f2)"
  echo $(( ($(epoch "$na") - $(epoch "$nb")) / 86400 ))
}
# Any private key in a tree, by content (a CA key could have any name).
keys_in() { grep -rl -- "PRIVATE KEY" "$1" 2>/dev/null | sed "s|^$1/||" | sort; }
tmp_clean() { [ -z "$(ls -A "$T/tmp")" ]; }

OUT="$T/out"
echo "== plan mode"
plan="$(run --out-dir "$OUT" 2>&1)"; rc=$?
[ $rc -eq 0 ] && ok "plan exits 0" || bad "plan exits 0"
contains "$plan" "DNS:$DNS, IP:$IP" && ok "plan shows the SAN" || bad "plan shows the SAN"
check "plan writes nothing" test ! -e "$OUT"
check "plan leaves no temp dir" tmp_clean
check_not "unknown argument fails" "$SCRIPT" --bogus
check_not "non-.local --dns rejected" "$SCRIPT" --dns example.com --host $IP --out-dir "$T/x"
check_not "bad --host rejected" "$SCRIPT" --dns $DNS --host 999.1.1.1 --out-dir "$T/x"
check_not "--dns with '..' rejected" "$SCRIPT" --dns a..local --host $IP --out-dir "$T/x"

echo "== issue"
run="$(run --out-dir "$OUT" --yes 2>&1)"; rc=$?
if [ $rc -eq 0 ]; then ok "--yes exits 0"; else bad "--yes exits 0"; echo "$run"; exit 1; fi
[ "$(ls -A "$OUT" | sort | tr '\n' ' ')" = "server.crt server.key tagpane-ca.crt " ] && ok "writes exactly server.key, server.crt, tagpane-ca.crt" || bad "writes exactly the three files"
[ "$(stat -f %Lp "$OUT")" = 700 ] && ok "out dir is 0700" || bad "out dir is 0700"
[ "$(stat -f %Lp "$OUT/server.key")" = 600 ] && ok "server.key is 0600" || bad "server.key is 0600"
[ "$(keys_in "$OUT")" = "server.key" ] && ok "the only private key in the output is server.key" || bad "the only private key in the output is server.key"
check "no CA key or temp dir left behind" tmp_clean
check "no key file outside server.key anywhere under the test dir" test "$(keys_in "$T" | grep -vc '^out/server.key$')" -eq 0
check "server.key is not encrypted-stale: matches the certificate" bash -c "[ \"\$('$OPENSSL' x509 -in '$OUT/server.crt' -noout -pubkey | '$OPENSSL' sha256)\" = \"\$('$OPENSSL' pkey -in '$OUT/server.key' -pubout | '$OPENSSL' sha256)\" ]"
check "openssl verify of the server cert against tagpane-ca.crt" "$OPENSSL" verify -CAfile "$OUT/tagpane-ca.crt" "$OUT/server.crt"
check "Apple engine accepts the chain for the name" security verify-cert -c "$OUT/server.crt" -r "$OUT/tagpane-ca.crt" -p ssl -s $DNS -L -n

echo "== CA profile"
has() { case "$CTXT" in *"$2"*) ok "$1";; *) bad "$1";; esac; }
CTXT="$("$OPENSSL" x509 -in "$OUT/tagpane-ca.crt" -noout -text)"
has "CN has today's date" "CN=Tagpane Local CA $(date +%Y-%m-%d)"
case "$CTXT" in *"CN=Tagpane Local CA $(date +%Y-%m-%d)"*"$IP"*) bad "CN has no IP";; *) ok "CN has no IP";; esac
has "RSA 2048" "2048 bit"; has "SHA-256" "sha256WithRSAEncryption"
has "basicConstraints critical" "Basic Constraints: critical"; has "CA:TRUE, pathlen:0" "CA:TRUE, pathlen:0"
has "keyUsage critical" "Key Usage: critical"; has "keyCertSign, cRLSign" "Certificate Sign, CRL Sign"
has "nameConstraints critical" "Name Constraints: critical"
has "permitted DNS" "DNS:$DNS"; has "permitted /24" "IP:192.0.2.0/255.255.255.0"
CD="$(days_of "$OUT/tagpane-ca.crt")"
[ "$CD" -eq 832 ] && ok "CA validity is 832 days" || bad "CA validity is 832 days (got $CD)"

echo "== server certificate"
CTXT="$("$OPENSSL" x509 -in "$OUT/server.crt" -noout -text)"
has "SAN DNS" "DNS:$DNS"; has "SAN IP" "IP Address:$IP"
has "EKU serverAuth" "TLS Web Server Authentication"; has "CA:FALSE" "CA:FALSE"
has "RSA 2048" "2048 bit"; has "SHA-256" "sha256WithRSAEncryption"
SD="$(days_of "$OUT/server.crt")"
[ "$SD" -eq 825 ] && ok "server validity is 825 days" || bad "server validity is 825 days (got $SD)"
contains "$run" "$("$OPENSSL" x509 -in "$OUT/tagpane-ca.crt" -outform DER | "$OPENSSL" sha256 | awk '{print toupper($NF)}' | sed 's/../&:/g; s/:$//')" && ok "prints the CA fingerprint" || bad "prints the CA fingerprint"
contains "$run" "Server SHA-256: " && contains "$run" "expires: " && ok "prints the server fingerprint and expiry" || bad "prints fingerprint and expiry"
contains "$run" "AirDrop" && contains "$run" "Certificate Trust Settings" && contains "$run" "OLD" && ok "prints the iPad steps" || bad "prints the iPad steps"
! grep -q "PRIVATE KEY" <<<"$run" && ok "output never prints a key" || bad "output never prints a key"

echo "== no overwrite"
before="$(shasum "$OUT"/* | shasum)"
check_not "refuses to overwrite without --renew" run --out-dir "$OUT" --yes
[ "$(shasum "$OUT"/* | shasum)" = "$before" ] && ok "existing files untouched" || bad "existing files untouched"

echo "== renew"
OLD_SERIAL="$("$OPENSSL" x509 -in "$OUT/server.crt" -noout -serial)"
OLD_CA_FP="$("$OPENSSL" x509 -in "$OUT/tagpane-ca.crt" -noout -fingerprint -sha256)"
run --out-dir "$OUT" --renew --yes >/dev/null 2>&1 && ok "--renew exits 0" || bad "--renew exits 0"
BK="$(ls -d "$OUT"/backup/*/ 2>/dev/null | head -1)"
[ -n "$BK" ] && [ -f "${BK}server.crt" ] && [ -f "${BK}server.key" ] && [ -f "${BK}tagpane-ca.crt" ] && ok "old files moved to backup/<date>/" || bad "old files moved to backup/<date>/"
[ "$(basename "$BK")" = "$(date +%Y-%m-%d)" ] && ok "backup dir is named by date" || bad "backup dir is named by date"
[ "$("$OPENSSL" x509 -in "${BK}server.crt" -noout -serial)" = "$OLD_SERIAL" ] && ok "backup holds the old certificate" || bad "backup holds the old certificate"
[ "$("$OPENSSL" x509 -in "$OUT/server.crt" -noout -serial)" != "$OLD_SERIAL" ] && ok "new certificate replaced the old" || bad "new certificate replaced the old"
[ "$("$OPENSSL" x509 -in "$OUT/tagpane-ca.crt" -noout -fingerprint -sha256)" != "$OLD_CA_FP" ] && ok "renewal makes a NEW CA" || bad "renewal makes a NEW CA"
check "renewed certificate verifies" "$OPENSSL" verify -CAfile "$OUT/tagpane-ca.crt" "$OUT/server.crt"
[ "$(keys_in "$OUT" | grep -vc '^backup/.*/server.key$')" = 1 ] && ok "still no CA key in the output or backup" || bad "still no CA key in the output or backup"
check "temp dir clean after renew" tmp_clean
run --out-dir "$OUT" --renew --yes >/dev/null 2>&1
[ "$(ls -d "$OUT"/backup/*/ | wc -l | tr -d ' ')" = 2 ] && ok "second renew the same day gets its own backup dir" || bad "second renew gets its own backup dir"

echo "== failure in the middle (injected): no CA key survives"
cat > "$T/failverify.sh" <<'EOS'
#!/bin/bash
# Fails `openssl verify`, which runs after signing, i.e. while the CA key would still be around.
[ "$1" = "verify" ] && { echo "boom" >&2; exit 1; }
exec "$REAL_OPENSSL" "$@"
EOS
chmod +x "$T/failverify.sh"
FOUT="$T/failout"
msg="$(REAL_OPENSSL="$OPENSSL" OPENSSL="$T/failverify.sh" run --out-dir "$FOUT" --yes 2>&1)"; rc=$?
[ $rc -ne 0 ] && ok "fails when verify fails" || bad "fails when verify fails"
contains "$msg" "error:" && ok "prints an error" || bad "prints an error"
check "nothing was published" test ! -e "$FOUT"
check "temp dir (with the CA key) removed after the failure" tmp_clean
check "no key file anywhere new" test "$(keys_in "$T" | grep -vc '^out/')" -eq 0
cat > "$T/failsign.sh" <<'EOS'
#!/bin/bash
[ "$1" = "x509" ] && [ "$2" = "-req" ] && { echo "boom" >&2; exit 1; }
exec "$REAL_OPENSSL" "$@"
EOS
chmod +x "$T/failsign.sh"
REAL_OPENSSL="$OPENSSL" OPENSSL="$T/failsign.sh" run --out-dir "$FOUT" --yes >/dev/null 2>&1; rc=$?
[ $rc -ne 0 ] && tmp_clean && [ ! -e "$FOUT" ] && ok "failure while signing also leaves nothing" || bad "failure while signing also leaves nothing"

echo "== SIGINT while running: temp dir removed"
cat > "$T/slow.sh" <<'EOS'
#!/bin/bash
[ "$1" = "x509" ] && [ "$2" = "-req" ] && exec sleep 30
exec "$REAL_OPENSSL" "$@"
EOS
chmod +x "$T/slow.sh"
REAL_OPENSSL="$OPENSSL" OPENSSL="$T/slow.sh" TMPDIR="$T/tmp" "$SCRIPT" --dns $DNS --host $IP --out-dir "$T/sigout" --yes >/dev/null 2>&1 &
BGPID=$!
for _ in $(seq 1 50); do [ -n "$(ls -A "$T/tmp" 2>/dev/null)" ] && sleep 1 && break; sleep 0.2; done
CHILD="$(pgrep -P $BGPID | head -1)"
kill -INT $BGPID 2>/dev/null; [ -z "$CHILD" ] || kill -INT "$CHILD" 2>/dev/null
wait $BGPID 2>/dev/null
check "temp dir removed after SIGINT" tmp_clean
check "nothing published after SIGINT" test ! -e "$T/sigout/server.key"

echo "== atomic renewal"
RN="$T/o-atomic"
run --out-dir "$RN" --yes >/dev/null 2>&1
before="$(cd "$RN" && find . -type f | sort | xargs shasum | shasum)"
SHIM="$T/shim"; mkdir -p "$SHIM"
cat > "$SHIM/mv" <<EOS
#!/bin/bash
for a in "\$@"; do case "\$a" in */server.crt) case "\$*" in *.staging*) exit 1;; esac;; esac; done
exec /bin/mv "\$@"
EOS
chmod +x "$SHIM/mv"
PATH="$SHIM:$PATH" run --out-dir "$RN" --renew --yes >/dev/null 2>&1; rc=$?
[ $rc -ne 0 ] && ok "renew fails when publishing fails" || bad "renew fails when publishing fails"
[ "$(cd "$RN" && find . -type f | sort | xargs shasum | shasum)" = "$before" ] && ok "old set restored after a failed publish" || bad "old set restored after a failed publish"
check "no staging dir left behind" test -z "$(ls -A "$RN" | grep '^\.staging' || true)"
check "temp dir clean" tmp_clean

echo "== symlinks"
mkdir -p "$T/sl/real"; ln -s "$T/sl/real" "$T/sl/linkdir"
check_not "refuses a symlinked out dir (plan mode too)" run --out-dir "$T/sl/linkdir"
check_not "refuses a symlinked out dir (--yes)" run --out-dir "$T/sl/linkdir" --yes
check_not "refuses a symlinked out dir with trailing slash" run --out-dir "$T/sl/linkdir/" --yes
ln -s "$T/sl/dangling" "$T/sl/dl"
check_not "refuses a dangling symlinked out dir" run --out-dir "$T/sl/dl" --yes
mkdir -p "$T/sl/out2"; ln -s "$T/sl/victim" "$T/sl/out2/server.crt"
check_not "refuses a dangling symlink as an output file" run --out-dir "$T/sl/out2" --yes
check "nothing written through the symlinks" test -z "$(ls -A "$T/sl/real")" -a ! -e "$T/sl/victim" -a ! -e "$T/sl/dangling"

echo "== --dns normalization and locale"
run --out-dir "$T/up" --yes >/dev/null 2>&1
TMPDIR="$T/tmp" "$SCRIPT" --dns EXAMPLE-MAC.LOCAL --host $IP --out-dir "$T/up2" --yes >/dev/null 2>&1
contains "$("$OPENSSL" x509 -in "$T/up2/server.crt" -noout -ext subjectAltName 2>&1)" "DNS:$DNS" && ok "--dns is lowercased" || bad "--dns is lowercased"
LC_ALL=pt_BR.UTF-8 LANG=pt_BR.UTF-8 run --out-dir "$T/loc" --yes >/dev/null 2>&1 && ok "works under pt_BR.UTF-8" || bad "works under pt_BR.UTF-8"

echo
echo "test-setup-tls: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
