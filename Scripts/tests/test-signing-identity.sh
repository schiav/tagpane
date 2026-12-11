#!/bin/bash
# Teste de Scripts/lib/signing_identity.sh (R-B: B1 assinar pelo SHA-1, B3 --keychain absoluto e existente).
# Usa um `security` FALSO (variável SECURITY); não toca em chaveiro nenhum.
# Uso: Scripts/tests/test-signing-identity.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
LIB="$HERE/../lib/signing_identity.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/signid-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }

H1=B97A99FCAFA83AC810CA1F401951B619DB2A5630
H2=1111111111111111111111111111111111111111
H3=2222222222222222222222222222222222222222

mkdir -p "$WORK/fakebin"
printf '%s\n' '#!/bin/bash' \
  'echo "$*" >> "$FAKE_LOG"' \
  'if [[ "$1" == find-identity ]]; then' \
  '  printf "%s\n" "Policy: Code Signing" "  Matching identities" "$FAKE_IDENTITIES" "     1 identities found"' \
  'fi' \
  'exit 0' > "$WORK/fakebin/security"
chmod +x "$WORK/fakebin/security"
export SECURITY="$WORK/fakebin/security" FAKE_LOG="$WORK/log"
: > "$FAKE_LOG"
# shellcheck disable=SC1090
[[ -f "$LIB" ]] && source "$LIB" || { echo "FAIL - biblioteca ausente: $LIB"; exit 1; }

run() { # run <FAKE_IDENTITIES> <função> <args...>  → stdout em $OUT, stderr em $ERR, rc em $RC
  local ids="$1"; shift
  OUT=$(FAKE_IDENTITIES="$ids" "$@" 2>"$WORK/err"); RC=$?
  ERR=$(cat "$WORK/err")
}

ONE="  1) $H1 \"iPadMiniMonitor Dev (local)\" (CSSMERR_TP_NOT_TRUSTED)"
TWO="$ONE
  2) $H2 \"iPadMiniMonitor Dev (local)\" (CSSMERR_TP_NOT_TRUSTED)"
SUBSTR="$ONE
  2) $H3 \"iPadMiniMonitor Dev (local) copy\" (CSSMERR_TP_NOT_TRUSTED)"

# --- is_sha1 ---
is_sha1 "$H1" && ok "is_sha1 aceita 40 hex maiúsculos" || bad "is_sha1 maiúsculo"
is_sha1 "$(tr A-F a-f <<<"$H1")" && ok "is_sha1 aceita minúsculos" || bad "is_sha1 minúsculo"
for x in "" abc "${H1}0" "${H1:1}" "Z${H1:1}" "-A${H1:2}"; do
  is_sha1 "$x" && bad "is_sha1 aceitou '$x'" || ok "is_sha1 recusa '$x'"
done

# --- B1: resolve o nome exato para o SHA-1 ---
run "$ONE" resolve_identity_sha1 "iPadMiniMonitor Dev (local)"
[[ $RC -eq 0 && "$OUT" == "$H1" ]] && ok "B1: nome exato resolve para o SHA-1" || bad "B1: rc=$RC out='$OUT' err='$ERR'"

run "$SUBSTR" resolve_identity_sha1 "iPadMiniMonitor Dev (local)"
[[ $RC -eq 0 && "$OUT" == "$H1" ]] && ok "B1: nome que é substring de outro CN NÃO casa com o outro" || bad "B1 substring: rc=$RC out='$OUT'"

run "$TWO" resolve_identity_sha1 "iPadMiniMonitor Dev (local)"
[[ $RC -ne 0 && "$ERR" == *"ambígu"* && "$ERR" == *"$H1"* && "$ERR" == *"$H2"* ]] \
  && ok "B1: dois certificados com o mesmo CN => falha listando os dois hashes" || bad "B1 ambíguo: rc=$RC err='$ERR'"

run "$ONE" resolve_identity_sha1 "Outro Nome"
[[ $RC -ne 0 && -z "$OUT" && "$ERR" == *"não encontrada"* ]] && ok "B1: nome ausente => falha" || bad "B1 ausente: rc=$RC"

run "$TWO" resolve_identity_sha1 "$H2"
[[ $RC -eq 0 && "$OUT" == "$H2" ]] && ok "B1: SHA-1 explícito desambigua" || bad "B1 sha explícito: rc=$RC out='$OUT'"

run "$ONE" resolve_identity_sha1 "$(tr A-F a-f <<<"$H1")"
[[ $RC -eq 0 && "$OUT" == "$H1" ]] && ok "B1: SHA-1 em minúsculas é normalizado" || bad "B1 sha minúsculo: out='$OUT'"

run "$ONE" resolve_identity_sha1 "$H2"
[[ $RC -ne 0 && "$ERR" == *"não encontrada"* ]] && ok "B1: SHA-1 que não está no chaveiro => falha" || bad "B1 sha ausente: rc=$RC"

run "" resolve_identity_sha1 "$H1"
[[ $RC -ne 0 ]] && ok "B1: chaveiro sem identidades => falha" || bad "B1 vazio"

# mesmo hash listado duas vezes (vários chaveiros na busca) não é ambiguidade
run "$ONE
  2) $H1 \"iPadMiniMonitor Dev (local)\" (CSSMERR_TP_NOT_TRUSTED)" resolve_identity_sha1 "iPadMiniMonitor Dev (local)"
[[ $RC -eq 0 && "$OUT" == "$H1" ]] && ok "B1: mesmo hash repetido não é ambiguidade" || bad "B1 repetido: rc=$RC out='$OUT'"

# o chaveiro vai ao find-identity
: > "$FAKE_LOG"
run "$ONE" resolve_identity_sha1 "iPadMiniMonitor Dev (local)" "$WORK/kc.keychain-db"
grep -q "find-identity -p codesigning $WORK/kc.keychain-db" "$FAKE_LOG" && ok "B1: o chaveiro é repassado ao find-identity" || bad "B1 chaveiro: $(cat "$FAKE_LOG")"

# identity_exists: usado pelo package_app (nome padrão presente?) sem falhar por ambiguidade
run "$ONE" identity_listed_by_name "iPadMiniMonitor Dev (local)"
[[ $RC -eq 0 ]] && ok "identity_listed_by_name: presente" || bad "identity_listed_by_name presente"
run "$ONE" identity_listed_by_name "Outro"
[[ $RC -ne 0 ]] && ok "identity_listed_by_name: ausente" || bad "identity_listed_by_name ausente"

# --- B3: --keychain só com caminho absoluto existente ---
touch "$WORK/real.keychain-db"
validate_keychain_path "$WORK/real.keychain-db" 2>/dev/null && ok "B3: caminho absoluto existente é aceito" || bad "B3 aceito"
for x in "" "-x" "--list" "relativo.keychain-db" "./rel.keychain-db" "$WORK/nao-existe.keychain-db" "$WORK" "/tmp"; do
  if validate_keychain_path "$x" 2>"$WORK/e"; then bad "B3: aceitou '$x'"; else
    [[ -s "$WORK/e" ]] && ok "B3: recusa '$x' com mensagem" || bad "B3: recusou '$x' sem mensagem"
  fi
done

echo "---"; echo "$PASS ok, $FAIL falhas"
[[ $FAIL -eq 0 ]]
