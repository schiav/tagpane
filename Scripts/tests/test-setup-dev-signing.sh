#!/bin/bash
# Teste do Scripts/setup_dev_signing.sh (S04). NÃO toca no chaveiro real:
#  - casos 1-8 usam um `security` falso (variável SECURITY) que só registra as chamadas;
#  - o caso 9 usa um chaveiro TEMPORÁRIO (security create-keychain num mktemp -d, passado com
#    --keychain) e o apaga ao sair. Esse chaveiro entra na lista de busca do usuário? Não: o teste
#    confere que `security list-keychains -d user` fica idêntica. Defina SKIP_KEYCHAIN_TEST=1 para pulá-lo.
# Casos:
#   1) sem --yes: imprime o plano, rc=0, nenhuma chamada a `security`
#   2) --delete sem --yes: plano, rc=0, nenhuma chamada a `security`
#   3) certificado gerado: CA:FALSE, EKU codeSigning, RSA 2048, validade 3 anos, chave 0600
#   4) trap: falha depois da geração (security import falha) deixa o TMPDIR sem restos
#   5) trap: falha na geração (openssl falso) deixa o TMPDIR sem restos
#   6) identidade existente: avisa, rc=0, não importa
#   7) nome inválido é recusado
#   8) OpenSSL 3+ recebe -legacy; LibreSSL não
#   9) ciclo real em chaveiro temporário: cria, é idempotente, assina, remove
#  10) B3 (R-B): --keychain só com caminho absoluto existente
#  11) B2 (R-B): delete-identity -Z <sha1> (nunca -c); CN duplicado exige --sha1
# Uso: Scripts/tests/test-setup-dev-signing.sh
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../setup_dev_signing.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/setupsign-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
check() { # check <descrição> <comando...>
  local d="$1"; shift
  if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi
}

# security falso: registra argv em $FAKE_LOG.
mkdir -p "$WORK/fakebin"
cat > "$WORK/fakebin/security" <<'EOF'
#!/bin/bash
echo "$*" >> "$FAKE_LOG"
case "$1" in
  find-identity) printf '%s\n' "${FAKE_IDENTITY_OUTPUT:-     0 valid identities found}" ;;
  import) exit "${FAKE_IMPORT_RC:-0}" ;;
esac
exit 0
EOF
chmod +x "$WORK/fakebin/security"
export FAKE_LOG="$WORK/security.log"
export SECURITY="$WORK/fakebin/security"
: > "$FAKE_LOG"
DUMMY_KC="$WORK/dummy.keychain-db"; : > "$DUMMY_KC"

# --- 1) plano sem --yes ---
OUT=$("$SCRIPT" --keychain "$DUMMY_KC" 2>&1); RC=$?
[[ $RC -eq 0 && "$OUT" == *PLANO* && "$OUT" == *"-T /usr/bin/codesign"* ]] && ok "1) plano sem --yes: rc=0 e imprime o plano" || bad "1) plano sem --yes (rc=$RC)"
[[ ! -s "$FAKE_LOG" ]] && ok "1) plano não chama security (nem import)" || bad "1) plano chamou security: $(cat "$FAKE_LOG")"

# --- 2) --delete sem --yes ---
: > "$FAKE_LOG"
OUT=$("$SCRIPT" --delete --keychain "$DUMMY_KC" 2>&1); RC=$?
[[ $RC -eq 0 && "$OUT" == *PLANO* && "$OUT" == *delete-identity* ]] && ok "2) --delete sem --yes: rc=0 e imprime o plano" || bad "2) --delete plano (rc=$RC)"
[[ ! -s "$FAKE_LOG" ]] && ok "2) --delete em modo plano não chama security" || bad "2) --delete plano chamou security: $(cat "$FAKE_LOG")"

# --- 3) certificado gerado ---
(
  set -e
  # shellcheck disable=SC1090
  source "$SCRIPT"
  d="$WORK/gen"; mkdir -m 700 "$d"
  generate_cert "$d" "Teste Cert (local)"
) && ok "3) generate_cert executa" || bad "3) generate_cert falhou"
CRT="$WORK/gen/dev.crt"; KEY="$WORK/gen/dev.key"
TXT=$(/usr/bin/openssl x509 -in "$CRT" -noout -text 2>/dev/null)
[[ "$TXT" == *"Code Signing"* ]] && ok "3) EKU codeSigning" || bad "3) EKU codeSigning ausente"
[[ "$TXT" == *"CA:FALSE"* ]] && ok "3) CA:FALSE" || bad "3) CA:FALSE ausente"
[[ "$TXT" == *"(2048 bit)"* ]] && ok "3) RSA 2048" || bad "3) RSA 2048"
[[ "$TXT" == *"Digital Signature"* ]] && ok "3) keyUsage digitalSignature" || bad "3) keyUsage"
[[ "$TXT" == *"CN=Teste Cert (local)"* || "$TXT" == *"CN = Teste Cert (local)"* ]] && ok "3) CN correto" || bad "3) CN"
check "3) validade >= 1094 dias" /usr/bin/openssl x509 -in "$CRT" -noout -checkend $((1094*86400))
if /usr/bin/openssl x509 -in "$CRT" -noout -checkend $((1096*86400)) >/dev/null 2>&1; then
  bad "3) validade excede 1096 dias"; else ok "3) validade <= 1096 dias (3 anos)"; fi
[[ "$(stat -f %Lp "$KEY")" == "600" ]] && ok "3) chave com permissão 0600" || bad "3) permissão da chave: $(stat -f %Lp "$KEY")"

# --- 4) trap: import falha depois de gerar a chave ---
: > "$FAKE_LOG"
SB="$WORK/sb4"; mkdir "$SB"
TMPDIR="$SB" FAKE_IMPORT_RC=1 "$SCRIPT" --yes --keychain "$DUMMY_KC" >/dev/null 2>&1; RC=$?
[[ $RC -ne 0 ]] && ok "4) falha do import => rc != 0" || bad "4) esperava rc != 0"
grep -q '^import ' "$FAKE_LOG" && ok "4) o import foi de fato tentado (a chave existiu)" || bad "4) import não foi tentado; o teste não exercitou o trap"
[[ -z "$(ls -A "$SB")" ]] && ok "4) trap limpou o diretório temporário" || bad "4) sobrou: $(ls -A "$SB")"

# --- 5) trap: openssl falha na geração ---
printf '#!/bin/bash\nexit 1\n' > "$WORK/fakebin/openssl-fail"; chmod +x "$WORK/fakebin/openssl-fail"
: > "$FAKE_LOG"
SB="$WORK/sb5"; mkdir "$SB"
TMPDIR="$SB" OPENSSL="$WORK/fakebin/openssl-fail" "$SCRIPT" --yes --keychain "$DUMMY_KC" >/dev/null 2>&1; RC=$?
[[ $RC -ne 0 ]] && ok "5) falha do openssl => rc != 0" || bad "5) esperava rc != 0"
[[ -z "$(ls -A "$SB")" ]] && ok "5) trap limpou o diretório temporário" || bad "5) sobrou: $(ls -A "$SB")"
! grep -q '^import ' "$FAKE_LOG" && ok "5) sem import após falha" || bad "5) import chamado após falha"

# --- 6) identidade existente ---
: > "$FAKE_LOG"
SB="$WORK/sb6"; mkdir "$SB"
OUT=$(TMPDIR="$SB" FAKE_IDENTITY_OUTPUT='  1) ABCDEF "iPadMiniMonitor Dev (local)" (CSSMERR_TP_NOT_TRUSTED)' "$SCRIPT" --yes --keychain "$DUMMY_KC" 2>&1); RC=$?
[[ $RC -eq 0 && "$OUT" == *"já existe"* ]] && ok "6) identidade existente: avisa e sai 0" || bad "6) rc=$RC"
! grep -q '^import ' "$FAKE_LOG" && ok "6) não duplica (sem import)" || bad "6) importou de novo"
[[ -z "$(ls -A "$SB")" ]] && ok "6) nada gerado em disco" || bad "6) gerou arquivos"

# --- 7) nome inválido ---
for n in 'a"b' 'a=b' 'x/y' '$(id)' ''; do
  "$SCRIPT" --name "$n" --keychain "$DUMMY_KC" >/dev/null 2>&1 && bad "7) aceitou nome inválido: '$n'" || ok "7) recusa nome inválido: '$n'"
done
"$SCRIPT" --name "Outro Nome (dev)" --keychain "$DUMMY_KC" 2>&1 | grep -q 'CN="Outro Nome (dev)"' && ok "7) --name é usado no plano" || bad "7) --name ignorado"

# --- 8) -legacy só com OpenSSL 3+ ---
printf '#!/bin/bash\necho "OpenSSL 3.5.0 8 Apr 2025"\n' > "$WORK/fakebin/openssl3"; chmod +x "$WORK/fakebin/openssl3"
printf '#!/bin/bash\necho "LibreSSL 3.3.6"\n' > "$WORK/fakebin/libressl"; chmod +x "$WORK/fakebin/libressl"
R3=$(OPENSSL="$WORK/fakebin/openssl3" bash -c "source '$SCRIPT'; openssl_extra_args")
RL=$(OPENSSL="$WORK/fakebin/libressl" bash -c "source '$SCRIPT'; openssl_extra_args")
[[ "$R3" == "-legacy" && -z "$RL" ]] && ok "8) -legacy só com OpenSSL 3+" || bad "8) extra: '$R3' / '$RL'"

# --- 10) B3: --keychain só com caminho absoluto existente (valida mesmo no modo plano) ---
for kc in "relativo.keychain-db" "./rel.keychain-db" "-x" "$WORK/nao-existe.keychain-db" ""; do
  : > "$FAKE_LOG"
  OUT=$("$SCRIPT" --keychain "$kc" 2>&1); RC=$?
  [[ $RC -ne 0 && "$OUT" == *keychain* ]] && ok "10) B3: recusa --keychain '$kc'" || bad "10) B3: aceitou/sem mensagem '$kc' (rc=$RC)"
  [[ ! -s "$FAKE_LOG" ]] && ok "10) B3: nada chamou security com '$kc'" || bad "10) B3: security chamado: $(cat "$FAKE_LOG")"
done
OUT=$("$SCRIPT" --delete --keychain "-x" --yes 2>&1); RC=$?
[[ $RC -ne 0 ]] && ok "10) B3: --delete --yes também recusa --keychain '-x'" || bad "10) B3: --delete aceitou '-x'"

# --- 11) B2: delete-identity -Z <sha1>, nunca -c (que casa por substring) ---
HA=B97A99FCAFA83AC810CA1F401951B619DB2A5630; HB=1111111111111111111111111111111111111111
ONEID="  1) $HA \"iPadMiniMonitor Dev (local)\" (CSSMERR_TP_NOT_TRUSTED)"
: > "$FAKE_LOG"
OUT=$(FAKE_IDENTITY_OUTPUT="$ONEID" "$SCRIPT" --delete --yes --keychain "$DUMMY_KC" 2>&1); RC=$?
[[ $RC -eq 0 ]] && ok "11) B2: --delete --yes com uma identidade: rc=0" || bad "11) B2: rc=$RC ($OUT)"
grep -q "^delete-identity -Z $HA $DUMMY_KC\$" "$FAKE_LOG" && ok "11) B2: chamou delete-identity -Z <sha1> <chaveiro>" || bad "11) B2: log: $(cat "$FAKE_LOG")"
! grep -q 'delete-identity.* -c ' "$FAKE_LOG" && ok "11) B2: nunca usa -c" || bad "11) B2: usou -c"

# o nome é substring do CN de OUTRA identidade: só apaga a de nome exato
: > "$FAKE_LOG"
SUBID="$ONEID
  2) $HB \"iPadMiniMonitor Dev (local) copy\" (CSSMERR_TP_NOT_TRUSTED)"
FAKE_IDENTITY_OUTPUT="$SUBID" "$SCRIPT" --delete --yes --keychain "$DUMMY_KC" >/dev/null 2>&1
grep -q "^delete-identity -Z $HA " "$FAKE_LOG" && ! grep -q "$HB" <(grep '^delete-identity' "$FAKE_LOG") \
  && ok "11) B2: não apaga a identidade de CN parecido" || bad "11) B2 substring: $(cat "$FAKE_LOG")"

# dois certificados com o mesmo CN: recusa e pede --sha1; com --sha1 apaga só aquele
: > "$FAKE_LOG"
TWOID="$ONEID
  2) $HB \"iPadMiniMonitor Dev (local)\" (CSSMERR_TP_NOT_TRUSTED)"
OUT=$(FAKE_IDENTITY_OUTPUT="$TWOID" "$SCRIPT" --delete --yes --keychain "$DUMMY_KC" 2>&1); RC=$?
[[ $RC -ne 0 && "$OUT" == *"--sha1"* && "$OUT" == *"$HA"* && "$OUT" == *"$HB"* ]] && ok "11) B2: CN duplicado => recusa e lista os hashes" || bad "11) B2 duplicado rc=$RC out=$OUT"
! grep -q '^delete-identity' "$FAKE_LOG" && ok "11) B2: CN duplicado não apagou nada" || bad "11) B2: apagou com CN duplicado"
: > "$FAKE_LOG"
FAKE_IDENTITY_OUTPUT="$TWOID" "$SCRIPT" --delete --yes --sha1 "$HB" --keychain "$DUMMY_KC" >/dev/null 2>&1; RC=$?
[[ $RC -eq 0 ]] && grep -q "^delete-identity -Z $HB $DUMMY_KC\$" "$FAKE_LOG" && ok "11) B2: --sha1 apaga exatamente aquele certificado" || bad "11) B2 --sha1: rc=$RC log=$(cat "$FAKE_LOG")"
"$SCRIPT" --delete --yes --sha1 "xyz" --keychain "$DUMMY_KC" >/dev/null 2>&1 && bad "11) B2: aceitou --sha1 inválido" || ok "11) B2: recusa --sha1 inválido"
OUT=$("$SCRIPT" --delete --sha1 "$HA" --keychain "$DUMMY_KC" 2>&1)
[[ "$OUT" == *"-Z $HA"* ]] && ok "11) B2: o plano mostra o -Z" || bad "11) B2: plano sem -Z: $OUT"

# --- 9) ciclo real em chaveiro temporário ---
if [[ "${SKIP_KEYCHAIN_TEST:-0}" == "1" ]]; then
  echo "skip - 9) ciclo em chaveiro temporário (SKIP_KEYCHAIN_TEST=1)"
else
  unset SECURITY
  KC="$WORK/tmp.keychain-db"; NAME="Teste S04 (tmp)"
  BEFORE=$(security list-keychains -d user 2>&1)
  if security create-keychain -p x "$KC" >/dev/null 2>&1 && security unlock-keychain -p x "$KC" >/dev/null 2>&1; then
    SB="$WORK/sb9"; mkdir "$SB"
    TMPDIR="$SB" "$SCRIPT" --yes --keychain "$KC" --name "$NAME" >/dev/null 2>&1; RC=$?
    [[ $RC -eq 0 ]] && security find-identity -p codesigning "$KC" 2>/dev/null | grep -Fq "\"$NAME\"" \
      && ok "9) identidade criada no chaveiro temporário" || bad "9) criação (rc=$RC)"
    [[ -z "$(ls -A "$SB")" ]] && ok "9) nenhum arquivo de chave restou" || bad "9) sobrou: $(ls -A "$SB")"
    "$SCRIPT" --yes --keychain "$KC" --name "$NAME" >/dev/null 2>&1
    N=$(security find-identity -p codesigning "$KC" 2>/dev/null | grep -Fc "\"$NAME\"")
    [[ "$N" == "1" ]] && ok "9) idempotente: continua 1 identidade" || bad "9) identidades após repetir: $N"
    cp /usr/bin/true "$WORK/bin"
    if codesign --force --sign "$NAME" --keychain "$KC" "$WORK/bin" >/dev/null 2>&1; then
      DR1=$(codesign -d -r- "$WORK/bin" 2>&1 | grep designated)
      codesign --force --sign "$NAME" --keychain "$KC" "$WORK/bin" >/dev/null 2>&1
      DR2=$(codesign -d -r- "$WORK/bin" 2>&1 | grep designated)
      [[ -n "$DR1" && "$DR1" == "$DR2" ]] && ok "9) codesign assina e o designated requirement é estável" || bad "9) DR instável"
    else
      bad "9) codesign recusou a identidade"
    fi
    "$SCRIPT" --delete --yes --keychain "$KC" --name "$NAME" >/dev/null 2>&1
    security find-identity -p codesigning "$KC" 2>/dev/null | grep -Fq "\"$NAME\"" \
      && bad "9) --delete --yes não removeu" || ok "9) --delete --yes remove a identidade"
    security delete-keychain "$KC" >/dev/null 2>&1
    AFTER=$(security list-keychains -d user 2>&1)
    [[ "$BEFORE" == "$AFTER" ]] && ok "9) lista de chaveiros do usuário inalterada" || bad "9) lista de chaveiros mudou"
  else
    echo "skip - 9) não foi possível criar chaveiro temporário"
  fi
fi

echo "---"; echo "$PASS ok, $FAIL falhas"
[[ $FAIL -eq 0 ]]
