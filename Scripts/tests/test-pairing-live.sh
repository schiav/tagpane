#!/bin/bash
# Teste do pareamento sobre WSS real (S07), no harness `monitor-serve --control-stdin` (mesmo servidor,
# protocolo, pareamento e sessão do app; a aprovação/recusa são comandos no stdin em vez de cliques).
# Percorre hello -> PIN errado -> PIN certo -> aprovação simulada -> paired -> stop, recusa simulada,
# mensagem malformada/grande, socket sem hello e vazamento de PIN no log. Detalhes: pairing_live_client.py.
# Precisa de TLS em Application Support (setup-tls.sh; TLS_DIR=... para outro) e de um IP de LAN neste Mac (rota padrão ou HOST_IP=...).
# Usa a porta 8444 por padrão (PORT=...), para não colidir com o app (8443).
# Uso: Scripts/tests/test-pairing-live.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
TLS="${TLS_DIR:-$HOME/Library/Application Support/com.schiav.tagpane/tls}"
source "$HERE/lan-ip.sh"
HOST="$(lan_ip)"
[[ -n "$HOST" ]] || { echo "skip - sem IP de LAN neste Mac (defina HOST_IP)"; exit 0; }
PORT="${PORT:-8444}"

if [[ ! -f "$TLS/server.key" || ! -f "$TLS/tagpane-ca.crt" ]]; then
  echo "skip - $TLS sem certificado; teste de pareamento real não executado"
  exit 0
fi
if ! ifconfig | grep -q "inet $HOST "; then
  echo "skip - $HOST não é um IP deste Mac; teste de pareamento real não executado"
  exit 0
fi

cd "$ROOT" || exit 1
swift build --product monitor-serve >/dev/null 2>&1 || { echo "FAIL - swift build --product monitor-serve"; exit 1; }
BIN="$(swift build --product monitor-serve --show-bin-path 2>/dev/null)/monitor-serve"

python3 "$HERE/pairing_live_client.py" harness \
  --host "$HOST" --port "$PORT" --ca "$TLS/tagpane-ca.crt" \
  --serve-bin "$BIN" --tls-dir "$TLS" --receiver-dir "$ROOT/Resources/receiver"
