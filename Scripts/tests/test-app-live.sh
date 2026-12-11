#!/bin/bash
# Verificação REAL do app empacotado (S07), só no Mac: abre o Tagpane.app, confere que sobe o
# servidor (curl com a CA da POC => 200 em /), que a porta ocupada vira PORT_IN_USE (R11), que o
# protocolo responde (hello -> PIN errado -> AUTH_FAILED, JSON ruim, Origin errado) e encerra o app.
# O PIN certo e a aprovação NÃO são testados aqui: o app não tem canal remoto de aprovação (é um clique
# no menu). Esse caminho é coberto por test-pairing-live.sh (harness) e pelo gate G-S1 (iPad).
# Pré-requisitos: Tagpane.app já empacotado e assinado; TLS em Application Support (setup-tls.sh); IP da LAN no Mac (rota padrão ou HOST_IP=...);
# a POC e outros usos da porta 8443 fechados. Não mexe em chaveiro, CA nem firewall.
# Uso: Scripts/tests/test-app-live.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
APP="$ROOT/Tagpane.app"
TLS="${TLS_DIR:-$HOME/Library/Application Support/com.schiav.tagpane/tls}"
DATA="$(mktemp -d "${TMPDIR:-/tmp}/tagpane-live.XXXXXX")"   # --data-dir do app: mantém o teste fora do ~/Library
LOG="$DATA/logs/session.jsonl"
source "$HERE/lan-ip.sh"
HOST="$(lan_ip)"
[[ -n "$HOST" ]] || { echo "skip - sem IP de LAN neste Mac (defina HOST_IP)"; exit 0; }
PORT=8443

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }

[[ -d "$APP" ]] || { echo "skip - $APP não existe (rode Scripts/package_app.sh)"; exit 0; }
[[ -f "$TLS/server.key" ]] || { echo "skip - sem $TLS"; exit 0; }
ifconfig | grep -q "inet $HOST " || { echo "skip - $HOST não é um IP deste Mac"; exit 0; }
if lsof -nP -iTCP:$PORT -sTCP:LISTEN >/dev/null 2>&1; then
  echo "FAIL - a porta $PORT já está em uso antes do teste (feche a POC/app); abortando"; exit 1
fi

SERVE_PID=""
cleanup() {
  [[ -n "$SERVE_PID" ]] && kill "$SERVE_PID" 2>/dev/null
  rm -rf "$DATA"
  osascript -e 'tell application "Tagpane" to quit' >/dev/null 2>&1
}
trap cleanup EXIT

wait_for() { # wait_for <segundos> <comando...>
  local n=$1; shift
  for _ in $(seq 1 $((n*4))); do "$@" >/dev/null 2>&1 && return 0; sleep 0.25; done
  return 1
}
app_running() { pgrep -f "Tagpane.app/Contents/MacOS/Tagpane" >/dev/null; }
quit_app() {
  osascript -e 'tell application "Tagpane" to quit' >/dev/null 2>&1
  wait_for 8 bash -c '! pgrep -f "Tagpane.app/Contents/MacOS/Tagpane" >/dev/null' \
    || { pkill -TERM -f "Tagpane.app/Contents/MacOS/Tagpane"; sleep 1; }
}
log_lines() { [[ -f "$LOG" ]] && wc -l < "$LOG" | tr -d ' ' || echo 0; }
new_log() { tail -n +"$(( $1 + 1 ))" "$LOG" 2>/dev/null; }

app_running && { echo "FAIL - o app já está rodando; feche-o antes"; exit 1; }

# --- R11: porta ocupada => PORT_IN_USE com mensagem clara ---
BIN="$(cd "$ROOT" && swift build --product monitor-serve --show-bin-path 2>/dev/null)/monitor-serve"
[[ -x "$BIN" ]] || (cd "$ROOT" && swift build --product monitor-serve >/dev/null 2>&1)
"$BIN" --host "$HOST" --port $PORT --tls-dir "$TLS" --receiver-dir "$ROOT/Resources/receiver" >/dev/null 2>&1 &
SERVE_PID=$!
wait_for 10 lsof -nP -iTCP:$PORT -sTCP:LISTEN && ok "R11: a porta $PORT foi ocupada por outro processo (monitor-serve)" || bad "R11: monitor-serve não subiu"
BEFORE=$(log_lines)
open "$APP" --args --data-dir "$DATA" --host "$HOST"
wait_for 15 bash -c "tail -n +$((BEFORE+1)) '$LOG' 2>/dev/null | grep -q server-start-failed" \
  && ok "R11: o app registra server-start-failed" || bad "R11: sem server-start-failed no log"
EV=$(new_log "$BEFORE" | grep server-start-failed | head -1)
[[ "$EV" == *PORT_IN_USE* && "$EV" == *"Porta 8443 em uso"* && "$EV" == *POC* ]] \
  && ok "R11: código PORT_IN_USE e mensagem clara ('Porta 8443 em uso. Feche a POC ...')" || bad "R11: evento: $EV"
quit_app
app_running && bad "R11: o app não encerrou" || ok "R11: app encerrado"
kill "$SERVE_PID" 2>/dev/null; wait "$SERVE_PID" 2>/dev/null; SERVE_PID=""
wait_for 5 bash -c "! lsof -nP -iTCP:$PORT -sTCP:LISTEN" && ok "porta $PORT liberada" || bad "porta $PORT ainda ocupada"

# --- App normal: sobe, serve, protocolo ---
BEFORE=$(log_lines)
open "$APP" --args --data-dir "$DATA" --host "$HOST"
wait_for 15 lsof -nP -iTCP:$PORT -sTCP:LISTEN && ok "o app abriu e o servidor está ouvindo na porta $PORT" || bad "o servidor não subiu"
LSOF=$(lsof -nP -iTCP:$PORT -sTCP:LISTEN 2>/dev/null | tail -n +2 | awk '{print $9}' | sort -u | tr '\n' ' ')
[[ "$LSOF" == "$HOST:$PORT " ]] && ok "bind só em $HOST:$PORT ($LSOF)" || bad "bind inesperado: '$LSOF'"

CODE=$(curl -sS -o /dev/null -w '%{http_code}' --cacert "$TLS/tagpane-ca.crt" "https://$HOST:$PORT/" 2>&1)
[[ "$CODE" == "200" ]] && ok "curl --cacert https://$HOST:$PORT/ => 200" || bad "curl => $CODE"
SHA_SERVED=$(curl -sS --cacert "$TLS/tagpane-ca.crt" "https://$HOST:$PORT/js/main.js" 2>/dev/null | shasum -a 256 | cut -d' ' -f1)
SHA_REPO=$(shasum -a 256 "$ROOT/Resources/receiver/js/main.js" | cut -d' ' -f1)
[[ "$SHA_SERVED" == "$SHA_REPO" ]] && ok "o js/main.js servido é idêntico ao do repositório (SHA-256 $SHA_SERVED)" || bad "js/main.js servido difere"
LOOP=$(curl -sS -o /dev/null -w '%{http_code}' --cacert "$TLS/tagpane-ca.crt" --connect-timeout 2 "https://127.0.0.1:$PORT/" 2>&1 || true)
[[ "$LOOP" != "200" ]] && ok "127.0.0.1:$PORT não responde (sem bind em todas as interfaces)" || bad "127.0.0.1:$PORT respondeu 200"

grep -q source-ready <(new_log "$BEFORE") && ok "log: source-ready (PIN gerado)" || bad "log sem source-ready"

python3 "$HERE/pairing_live_client.py" app --host "$HOST" --port $PORT --ca "$TLS/tagpane-ca.crt" > "${TMPDIR:-/tmp}/tagpane-app-ws.txt" 2>&1
RC=$?; sed 's/^/     /' "${TMPDIR:-/tmp}/tagpane-app-ws.txt"
[[ $RC -eq 0 ]] && ok "cliente WS contra o app: hello -> PIN errado, JSON ruim e Origin errado" || bad "cliente WS contra o app (rc=$RC)"

# o log do app não tem PIN de 6 dígitos solto nem texto de requisição
if new_log "$BEFORE" | grep -Eq '"(pin|candidate)"|pair-request'; then bad "o log do app tem pin/pair-request"; else ok "o log do app não tem PIN nem pair-request"; fi
new_log "$BEFORE" | grep -q pair-failed && ok "log: pair-failed registrado para o PIN errado" || bad "log sem pair-failed"

quit_app
app_running && bad "o app não encerrou" || ok "app encerrado"
wait_for 5 bash -c "! lsof -nP -iTCP:$PORT -sTCP:LISTEN" && ok "porta $PORT liberada ao sair" || bad "porta $PORT ainda ocupada após sair"

echo "---"; echo "$PASS ok, $FAIL falhas"
[[ $FAIL -eq 0 ]]
