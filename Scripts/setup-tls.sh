#!/bin/bash
# Sets up (or renews) the Tagpane TLS material with an EPHEMERAL certificate authority.
# This is the only supported way to create the TLS material.
#
# Usage: setup-tls.sh [--dns <name.local>] [--host <IPv4>] [--out-dir <dir>] [--renew] [--yes]
#
# - Plan mode by default: prints the plan and writes nothing. --yes writes.
# - Why ephemeral: iOS 12.5.8 does NOT apply Name Constraints declared on a root (canary G-P1, see
#   docs/security.md), so a CA installed on the iPad is trusted for ANY site. Keeping its key, even
#   encrypted, would be a standing risk. So the CA key exists only while this script runs and is
#   deleted before it ends; renewing means a NEW CA, which is installed on the iPad again.
# - Everything is built in a private temp dir (mktemp -d, 0700) removed by a trap on normal exit, error, Ctrl-C, TERM and HUP
#   (SIGKILL/power loss skip the trap; the next run sweeps orphans older than 10 min)
#   (success, error, Ctrl-C). The CA key (RSA 2048, no passphrase) never leaves that dir.
# - CA: CN "Tagpane Local CA <YYYY-MM-DD>" (no IP), SHA-256, 825 + 7 days,
#     basicConstraints = critical, CA:TRUE, pathlen:0; keyUsage = critical, keyCertSign, cRLSign;
#     nameConstraints  = critical, permitted;DNS:<name>.local, permitted;IP:<a.b.c>.0/24.
#   The constraints are kept because macOS enforces them and they cost nothing; the iOS 12 trust
#   store ignores them, which is why the key is thrown away.
# - Server certificate: SAN DNS:<name>.local + IP:<IPv4>, EKU serverAuth, CA:FALSE, 825 days.
# - Defaults, found at run time: name = `scutil --get LocalHostName` + ".local"; IPv4 = the address
#   of the default-route interface.
# - Output (default ~/Library/Application Support/com.schiav.tagpane/tls, 0700):
#   server.key (0600), server.crt, tagpane-ca.crt (public certificate only: install it on the iPad).
# - Never overwrites. --renew first moves the existing files to <out-dir>/backup/<date>/ (only after
#   the new set was built and verified; if the swap fails the old files are put back).
# - Refuses to write through symlinks. Prints SHA-256 fingerprints and the expiry date.
set -euo pipefail
export LC_ALL=C

OPENSSL="${OPENSSL:-/opt/homebrew/bin/openssl}"
[ -x "$OPENSSL" ] || OPENSSL="$(command -v openssl || true)"
SERVER_DAYS=825
CA_DAYS=$((SERVER_DAYS + 7))
DEFAULT_OUT="$HOME/Library/Application Support/com.schiav.tagpane/tls"

die() { echo "error: $*" >&2; exit 1; }

DNS_NAME=""; HOST=""; OUT_DIR=""; RENEW=0; YES=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dns)     [ $# -ge 2 ] || die "--dns needs a value"; DNS_NAME="$2"; shift 2 ;;
    --host)    [ $# -ge 2 ] || die "--host needs a value"; HOST="$2"; shift 2 ;;
    --out-dir) [ $# -ge 2 ] || die "--out-dir needs a value"; OUT_DIR="$2"; shift 2 ;;
    --renew)   RENEW=1; shift ;;
    --yes)     YES=1; shift ;;
    -h|--help) sed -n '2,29p' "$0"; exit 0 ;;
    *) die "unknown argument: $1" ;;
  esac
done
[ -n "$OPENSSL" ] && [ -x "$OPENSSL" ] || die "openssl not found"
[ -n "$OUT_DIR" ] || OUT_DIR="$DEFAULT_OUT"
[ "${#OUT_DIR}" -le 1 ] || OUT_DIR="${OUT_DIR%/}"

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

if [ -z "$DNS_NAME" ]; then
  h="$(scutil --get LocalHostName 2>/dev/null || true)"
  [ -n "$h" ] || die "could not read LocalHostName; pass --dns"
  DNS_NAME="$h.local"
fi
if [ -z "$HOST" ]; then
  HOST="$(active_ip || true)"
  [ -n "$HOST" ] || die "could not detect the active interface address; pass --host"
fi
is_ipv4 "$HOST" || die "--host must be an IPv4 address (e.g. 192.0.2.10)"
DNS_NAME="$(printf '%s' "$DNS_NAME" | tr 'A-Z' 'a-z')"
[[ "$DNS_NAME" != *..* ]] || die "--dns must not contain '..'"
[[ "$DNS_NAME" =~ ^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$ ]] || die "--dns has invalid characters"
[[ "$DNS_NAME" == *.local ]] || die "--dns must end in .local"
IP_NET="${HOST%.*}.0/255.255.255.0"
TODAY="$(date +%Y-%m-%d)"
CA_CN="Tagpane Local CA $TODAY"

FILES=(server.key server.crt tagpane-ca.crt)
[ ! -L "$OUT_DIR" ] || die "refusing to use a symlink as the output dir: $OUT_DIR"
EXISTING=()
for f in "${FILES[@]}"; do
  if [ -e "$OUT_DIR/$f" ] || [ -L "$OUT_DIR/$f" ]; then EXISTING+=("$f"); fi
done
if [ ${#EXISTING[@]} -gt 0 ] && [ "$RENEW" -ne 1 ]; then
  die "$OUT_DIR/${EXISTING[0]} already exists; not overwriting (use --renew to back it up and replace)"
fi

echo "Plan:"
echo "  CA (ephemeral):  CN=$CA_CN; RSA 2048 / SHA-256, $CA_DAYS days; CA:TRUE pathlen:0"
echo "                   nameConstraints: DNS:$DNS_NAME, IP:$IP_NET (iOS 12 ignores them)"
echo "                   key without passphrase, only in a private temp dir, deleted after signing"
echo "  Server:          SAN DNS:$DNS_NAME, IP:$HOST; EKU serverAuth; CA:FALSE; $SERVER_DAYS days"
echo "  Output:          $OUT_DIR/{server.key (0600), server.crt, tagpane-ca.crt} (dir 0700)"
[ ${#EXISTING[@]} -eq 0 ] || echo "  Renew:           ${EXISTING[*]} will be moved to $OUT_DIR/backup/<date>/"
if [ "$YES" -ne 1 ]; then
  echo "Plan mode: nothing was written. Re-run with --yes to create."
  exit 0
fi

# ---- write mode ----
umask 077
# A SIGKILL, power loss or panic skips the trap below and can leave a CA key in an old temp dir.
# Sweep such orphans (ours, real dirs, older than 10 min so a concurrent run is left alone).
find "${TMPDIR:-/tmp}" -maxdepth 1 -type d -name 'tagpane-tls.*' -user "$(id -u)" -mmin +10 \
  -exec rm -r -f {} + 2>/dev/null || true
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tagpane-tls.XXXXXX")"
chmod 700 "$WORK"
STG=""
cleanup() { rm -r -f "$WORK"; [ -z "$STG" ] || rm -r -f "$STG"; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

ossl() { # prints a short, secret-free error instead of exiting silently
  "$OPENSSL" "$@" 2>"$WORK/err" || { echo "error: openssl $1 failed: $(head -c 400 "$WORK/err")" >&2; exit 1; }
}
fp() { "$OPENSSL" x509 -in "$1" -outform DER | "$OPENSSL" sha256 | awk '{print toupper($NF)}' | sed 's/../&:/g; s/:$//'; }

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
cat > "$WORK/server.cnf" <<EOF
basicConstraints = critical, CA:FALSE
keyUsage = critical, digitalSignature, keyEncipherment
extendedKeyUsage = serverAuth
subjectAltName = DNS:$DNS_NAME, IP:$HOST
subjectKeyIdentifier = hash
authorityKeyIdentifier = keyid
EOF

ossl req -x509 -newkey rsa:2048 -nodes -sha256 -days "$CA_DAYS" -config "$WORK/ca.cnf" \
  -keyout "$WORK/ca.key" -out "$WORK/tagpane-ca.crt"
ossl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$WORK/server.key"
ossl req -new -key "$WORK/server.key" -subj "/CN=$DNS_NAME" -out "$WORK/server.csr"
SERIAL="0x$("$OPENSSL" rand -hex 16 | sed 's/^[89a-f]/7/')"
ossl x509 -req -sha256 -days "$SERVER_DAYS" -in "$WORK/server.csr" -CA "$WORK/tagpane-ca.crt" \
  -CAkey "$WORK/ca.key" -set_serial "$SERIAL" -extfile "$WORK/server.cnf" -out "$WORK/server.crt"

# Delete the CA key now. Plain rm is deliberate: on APFS overwriting a file first guarantees nothing
# (copy-on-write, snapshots), and it is not needed because the file never left this 0700 temp dir.
rm -f "$WORK/ca.key"
[ ! -e "$WORK/ca.key" ] || die "the CA key could not be deleted"

# Verify before publishing (also enforces the CA's Name Constraints).
ossl verify -CAfile "$WORK/tagpane-ca.crt" "$WORK/server.crt" >/dev/null

mkdir -p "$OUT_DIR"
[ ! -L "$OUT_DIR" ] || die "refusing to use a symlink as the output dir: $OUT_DIR"
chmod 700 "$OUT_DIR"

# Stage inside OUT_DIR (same filesystem) so publishing is a rename.
STG="$(mktemp -d "$OUT_DIR/.staging.XXXXXX")"
cp "$WORK/server.key" "$STG/server.key"
cp "$WORK/server.crt" "$STG/server.crt"
cp "$WORK/tagpane-ca.crt" "$STG/tagpane-ca.crt"

BK=""
PLACED=()
rollback() {
  local f
  for f in ${PLACED[@]+"${PLACED[@]}"}; do rm -f "$OUT_DIR/$f"; done
  if [ -n "$BK" ]; then
    for f in ${EXISTING[@]+"${EXISTING[@]}"}; do [ ! -e "$BK/$f" ] || mv "$BK/$f" "$OUT_DIR/$f"; done
    rmdir "$BK" 2>/dev/null || true
  fi
}
if [ ${#EXISTING[@]} -gt 0 ]; then
  BK="$OUT_DIR/backup/$TODAY"
  n=1; while [ -e "$BK" ]; do n=$((n + 1)); BK="$OUT_DIR/backup/$TODAY-$n"; done
  mkdir -p "$BK"; chmod 700 "$OUT_DIR/backup" "$BK"
  for f in "${EXISTING[@]}"; do
    mv "$OUT_DIR/$f" "$BK/$f" || { rollback; die "could not back up $f; nothing changed"; }
  done
fi
for f in "${FILES[@]}"; do
  # mv -n never overwrites; the check catches a file that appeared meanwhile.
  { mv -n "$STG/$f" "$OUT_DIR/$f" && [ ! -e "$STG/$f" ]; } || { rollback; die "could not publish $f; restored the previous files"; }
  PLACED+=("$f")
done
[ -z "$BK" ] || echo "Backed up ${EXISTING[*]} to $BK"
chmod 600 "$OUT_DIR/server.key"
chmod 644 "$OUT_DIR/server.crt" "$OUT_DIR/tagpane-ca.crt"

[ ! -e "$WORK/ca.key" ] || die "the CA key still exists"
echo "Created in $OUT_DIR: ${FILES[*]}"
echo "The CA key was deleted (it only existed in a temp dir during signing)."
echo "CA SHA-256:     $(fp "$OUT_DIR/tagpane-ca.crt")"
echo "Server SHA-256: $(fp "$OUT_DIR/server.crt")"
echo "Server certificate expires: $("$OPENSSL" x509 -in "$OUT_DIR/server.crt" -noout -enddate | cut -d= -f2)"
cat <<EOF

On the iPad:
  1. AirDrop $OUT_DIR/tagpane-ca.crt to it and install the profile (Settings > Profile Downloaded).
  2. Settings > General > About > Certificate Trust Settings: turn on full trust for "$CA_CN".
  3. After a renewal, remove the OLD Tagpane CA profile from the iPad (Settings > General > Profiles).
EOF
