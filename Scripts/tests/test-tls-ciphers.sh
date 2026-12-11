#!/bin/bash
# Teste real das suítes TLS 1.2 (B1 da R-C do Sentinel): só ECDHE + AEAD (GCM/ChaCha20).
# Sobe o harness `monitor-serve` (mesmo servidor do app) e usa `openssl s_client -tls1_2 -cipher`:
# ECDHE-RSA-AES128-GCM-SHA256 (a do Safari do iOS 12) tem de negociar; CBC e troca de chave RSA têm de falhar.
# Precisa de TLS em Application Support (setup-tls.sh; TLS_DIR=... para outro) e de um IP de LAN neste Mac (rota padrão ou HOST_IP=...); senão, "skip". Porta 8445 por padrão (PORT=...).
# Uso: Scripts/tests/test-tls-ciphers.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
TLS="${TLS_DIR:-$HOME/Library/Application Support/com.schiav.tagpane/tls}"
source "$HERE/lan-ip.sh"
HOST="$(lan_ip)"
[[ -n "$HOST" ]] || { echo "skip - sem IP de LAN neste Mac (defina HOST_IP)"; exit 0; }
PORT="${PORT:-8445}"
OPENSSL="${OPENSSL:-/usr/bin/openssl}"

if [[ ! -f "$TLS/server.key" || ! -f "$TLS/tagpane-ca.crt" ]]; then
  echo "skip - $TLS sem certificado; teste de suítes TLS não executado"; exit 0
fi
if ! ifconfig | grep -q "inet $HOST "; then
  echo "skip - $HOST não é um IP deste Mac; teste de suítes TLS não executado"; exit 0
fi

cd "$ROOT" || exit 1
swift build --product monitor-serve >/dev/null 2>&1 || { echo "FAIL - swift build --product monitor-serve"; exit 1; }
BIN="$(swift build --product monitor-serve --show-bin-path 2>/dev/null)/monitor-serve"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/tls-ciphers.XXXXXX")"
"$BIN" --host "$HOST" --port "$PORT" --tls-dir "$TLS" --receiver-dir "$ROOT/Resources/receiver" >"$WORK/serve.out" 2>&1 &
PID=$!
cleanup() { kill "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT
for _ in $(seq 1 50); do grep -q "ouvindo" "$WORK/serve.out" && break; sleep 0.2; done
grep -q "ouvindo" "$WORK/serve.out" || { echo "FAIL - monitor-serve não subiu"; cat "$WORK/serve.out"; exit 1; }

pass=0; fail=0
ok()  { echo "ok   - $1"; pass=$((pass+1)); }
bad() { echo "FAIL - $1"; fail=$((fail+1)); }

# handshake <args...>: imprime "Cipher is ..." do s_client ou nada se falhou
handshake() {
  echo | "$OPENSSL" s_client -connect "$HOST:$PORT" -servername "$HOST" -CAfile "$TLS/tagpane-ca.crt" "$@" 2>&1
}

out="$(handshake -tls1_2 -cipher ECDHE-RSA-AES128-GCM-SHA256)"
if echo "$out" | grep -q "Cipher is ECDHE-RSA-AES128-GCM-SHA256\|Cipher    : ECDHE-RSA-AES128-GCM-SHA256"; then
  ok "TLS 1.2 ECDHE-RSA-AES128-GCM-SHA256 negocia (suíte do Safari do iOS 12)"
else bad "ECDHE-RSA-AES128-GCM-SHA256 deveria negociar"; echo "$out" | tail -5; fi

out="$(handshake -tls1_2 -cipher ECDHE-RSA-AES256-GCM-SHA384)"
echo "$out" | grep -q "ECDHE-RSA-AES256-GCM-SHA384" && ok "TLS 1.2 ECDHE-RSA-AES256-GCM-SHA384 negocia" || bad "ECDHE-RSA-AES256-GCM-SHA384 deveria negociar"

# Suítes que DEVEM falhar (handshake failure / sem cifra compartilhada)
for suite in ECDHE-RSA-AES128-SHA ECDHE-RSA-AES256-SHA ECDHE-RSA-AES128-SHA256 AES128-GCM-SHA256 AES128-SHA DHE-RSA-AES128-GCM-SHA256; do
  out="$(handshake -tls1_2 -cipher "$suite")"
  if echo "$out" | grep -qE "Cipher is $suite|Cipher    : $suite"; then
    bad "$suite negociou (deveria falhar)"
  elif echo "$out" | grep -qiE "handshake failure|no ciphers available|no cipher match|alert|SSL routines|Cipher is \(NONE\)|Cipher    : 0000"; then
    ok "TLS 1.2 $suite é recusada"
  else
    bad "$suite: resultado inesperado"; echo "$out" | tail -5
  fi
done

out="$(handshake -tls1_3)"
echo "$out" | grep -qE "TLSv1.3" && ok "TLS 1.3 continua negociando" || bad "TLS 1.3 deveria negociar"

out="$(handshake -tls1_1)"
echo "$out" | grep -qE "Cipher is \(NONE\)|alert|handshake failure|no protocols" && ok "TLS 1.1 recusado" || bad "TLS 1.1 deveria ser recusado"

echo "$pass ok, $fail falhas"
[[ $fail -eq 0 ]]
