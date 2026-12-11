#!/bin/bash
# Canary only. Creates a throwaway CA restricted to 10.0.0.0/8 plus three server certificates that
# lie outside that range, to check on an iPad whether it applies Name Constraints declared on a root.
#
# Usage: create-ca.sh --canary [--canary-ip <IPv4>] [--out-dir <dir>] [--yes]
#
# This script only does the canary (--canary is required). For the TLS certificate use Scripts/setup-tls.sh.
# Background: the canary (G-P1, iOS 12.5.8, 2026-12-09) showed that iOS 12 ignores Name Constraints on
# the root, so a CA installed on the iPad is trusted for any site. See docs/security.md.
#
# - Plan mode by default: prints what it would do and writes nothing. --yes writes.
# - Canary CA: CN "Tagpane Canary CA (do not trust)", 30 days, RSA 2048 / SHA-256, CA:TRUE pathlen:0,
#   nameConstraints permitted;DNS:canary.invalid, permitted;IP:10.0.0.0/8. Its key is destroyed after
#   signing and needs no passphrase.
# - Leaves (all outside the constraints; the iPad must refuse all three): an IP (default: the active
#   interface address), a DNS name, and a CN-only certificate (no SAN).
# - Default output dir: ~/Library/Application Support/com.schiav.tagpane/canary.
# - Refuses to write through symlinks (output dir or files, dangling ones included).
set -euo pipefail

OPENSSL="${OPENSSL:-/opt/homebrew/bin/openssl}"
[ -x "$OPENSSL" ] || OPENSSL="$(command -v openssl || true)"
CA_CN="Tagpane Local CA"
DEFAULT_DIR="$HOME/Library/Application Support/com.schiav.tagpane/canary"

die() { echo "error: $*" >&2; exit 1; }

OUT_DIR=""; CANARY=0; CANARY_IP=""; YES=0

while [ $# -gt 0 ]; do
  case "$1" in
    --out-dir)   [ $# -ge 2 ] || die "--out-dir needs a value"; OUT_DIR="$2"; shift 2 ;;
    --canary-ip) [ $# -ge 2 ] || die "--canary-ip needs a value"; CANARY_IP="$2"; shift 2 ;;
    --canary)    CANARY=1; shift ;;
    --yes)       YES=1; shift ;;
    -h|--help)   sed -n '2,19p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ "${#OUT_DIR}" -le 1 ] || OUT_DIR="${OUT_DIR%/}"

[ -n "$OPENSSL" ] && [ -x "$OPENSSL" ] || die "openssl not found"
[ "$CANARY" -eq 1 ] || die "--canary is required; this script only runs the canary (for the TLS certificate use Scripts/setup-tls.sh)"

IPV4_RE='^(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})\.(0|[1-9][0-9]{0,2})$'
is_ipv4() {
  [[ "$1" =~ $IPV4_RE ]] || return 1
  local o; for o in "${BASH_REMATCH[@]:1}"; do [ "$o" -le 255 ] || return 1; done
}

active_ip() {
  local iface
  iface="$(route -n get default 2>/dev/null | awk '/interface:/ {print $2; exit}')"
  [ -n "$iface" ] || return 1
  ipconfig getifaddr "$iface" 2>/dev/null
}

DNS_NAME="canary.invalid"
IP_NET="10.0.0.0/255.0.0.0"   # OpenSSL wants the dotted mask (= 10.0.0.0/8)
[ -n "$CANARY_IP" ] || CANARY_IP="$(active_ip || true)"
[ -n "$CANARY_IP" ] || die "could not detect the active interface address; pass --canary-ip"
is_ipv4 "$CANARY_IP" || die "--canary-ip must be an IPv4 address"
[[ "$CANARY_IP" != 10.* ]] || die "--canary-ip must be outside 10.0.0.0/8"
CA_CN="Tagpane Canary CA (do not trust)"
CA_DAYS=30
CANARY_DNS_OUT="outside.example"; CANARY_CN_OUT="cn-only.example"

if [ -z "$OUT_DIR" ]; then
  OUT_DIR="$DEFAULT_DIR"
fi

FILES=(canary-ca.pem canary-server.key canary-server.crt canary-server-dns.key canary-server-dns.crt
       canary-server-cnonly.key canary-server-cnonly.crt)
[ ! -L "$OUT_DIR" ] || die "refusing to use a symlink as the output dir: $OUT_DIR"
for f in "${FILES[@]}"; do
  { [ ! -e "$OUT_DIR/$f" ] && [ ! -L "$OUT_DIR/$f" ]; } || die "refusing to overwrite $OUT_DIR/$f"
done

echo "Plan:"
echo "  CA subject:        CN=$CA_CN"
echo "  Algorithm:         RSA 2048 / SHA-256, valid $CA_DAYS days"
echo "  basicConstraints:  critical, CA:TRUE, pathlen:0"
echo "  keyUsage:          critical, keyCertSign, cRLSign"
echo "  nameConstraints:   critical, permitted;DNS:$DNS_NAME, permitted;IP:$IP_NET"
echo "  Output dir:        $OUT_DIR (0700)"
echo "  Files:             ${FILES[*]} (CA key destroyed after signing)"
echo "  Canary leaves:     IP:$CANARY_IP | DNS:$CANARY_DNS_OUT | CN-only $CANARY_CN_OUT, no SAN (all outside the constraints; the iPad must refuse all three)"
if [ "$YES" -ne 1 ]; then
  echo "Plan mode: nothing was written. Re-run with --yes to create."
  exit 0
fi

# ---- write mode ----
umask 077
mkdir -p "$OUT_DIR"
[ ! -L "$OUT_DIR" ] || die "refusing to use a symlink as the output dir: $OUT_DIR"
chmod 700 "$OUT_DIR"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/tagpane-ca.XXXXXX")"
trap 'rm -r -f "$WORK"' EXIT

# Runs openssl; on failure prints the (passphrase-free) stderr instead of exiting silently.
ossl() {
  "$OPENSSL" "$@" 2>"$WORK/err" || { echo "error: openssl $1 failed: $(head -c 400 "$WORK/err")" >&2; exit 1; }
}

# Everything is built in $WORK and published at the end, so a failure never leaves an orphan key.
publish() { # publish <src> <name> <mode>: never overwrites, never writes through a symlink
  ( set -C; cat "$1" > "$OUT_DIR/$2" ) || die "could not write $OUT_DIR/$2"
  chmod "$3" "$OUT_DIR/$2"
}

cat > "$WORK/ca.cnf" <<EOF
[req]
distinguished_name = dn
prompt = no
x509_extensions = ext
[dn]
CN = $CA_CN
[ext]
basicConstraints = critical, CA:TRUE, pathlen:0
keyUsage = critical, keyCertSign, cRLSign
subjectKeyIdentifier = hash
nameConstraints = critical, permitted;DNS:$DNS_NAME, permitted;IP:$IP_NET
EOF

ossl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$CA_DAYS" \
  -config "$WORK/ca.cnf" -keyout "$WORK/ca.key" -out "$WORK/canary-ca.pem"
canary_leaf() { # canary_leaf <name> <CN> <SAN or empty>
  ossl req -new -newkey rsa:2048 -nodes -sha256 -subj "/CN=$2" -keyout "$WORK/$1.key" -out "$WORK/$1.csr"
  {
    echo "basicConstraints = critical, CA:FALSE"
    echo "keyUsage = critical, digitalSignature, keyEncipherment"
    echo "extendedKeyUsage = serverAuth"
    [ -z "$3" ] || echo "subjectAltName = $3"
  } > "$WORK/$1.cnf"
  ossl x509 -req -sha256 -days 30 -in "$WORK/$1.csr" -CA "$WORK/canary-ca.pem" \
    -CAkey "$WORK/ca.key" -CAcreateserial -CAserial "$WORK/ca.srl" -extfile "$WORK/$1.cnf" -out "$WORK/$1.crt"
}
canary_leaf canary-server "Tagpane Canary Server" "IP:$CANARY_IP"
canary_leaf canary-server-dns "$CANARY_DNS_OUT" "DNS:$CANARY_DNS_OUT"
canary_leaf canary-server-cnonly "$CANARY_CN_OUT" ""
rm -f "$WORK/ca.key"
publish "$WORK/canary-ca.pem" canary-ca.pem 644
for n in canary-server canary-server-dns canary-server-cnonly; do
  publish "$WORK/$n.key" "$n.key" 600
  publish "$WORK/$n.crt" "$n.crt" 644
done
CERT="$OUT_DIR/canary-ca.pem"

echo "Created in $OUT_DIR:"
printf '  %s\n' "${FILES[@]}"
"$OPENSSL" x509 -in "$CERT" -noout -fingerprint -sha256
cat <<EOF

Canary script (install ONLY canary-ca.pem on the iPad; remove the profile right after the test):
  1. Serve canary-server.crt/.key (IP:$CANARY_IP) and open https://$CANARY_IP:<port>/ -> must be REFUSED.
  2. Same with canary-server-dns.crt/.key (DNS:$CANARY_DNS_OUT), reached as https://$CANARY_DNS_OUT:<port>/
     (point the name at the Mac, e.g. a hosts entry or proxy) -> must be REFUSED.
  3. Same with canary-server-cnonly.crt/.key (CN=$CANARY_CN_OUT, no SAN), https://$CANARY_CN_OUT:<port>/ -> must be REFUSED.
  Any of the three accepted = the iPad ignores Name Constraints on the root (iOS 12.5.8 did, on
  2026-12-09): a CA installed there is trusted for any site, so Scripts/setup-tls.sh keeps no CA key.
EOF
