#!/usr/bin/env bash
# S04: cria (ou remove) uma identidade de code signing autoassinada e estável para o spike.
# Adaptado do template do skill macos-spm-app-packaging com as mitigações do R6:
#   - SEM --yes só imprime o plano e sai 0 (não toca em chaveiro nenhum);
#   - chave e certificado só em mktemp -d (0700), apagados por trap em qualquer saída (inclusive erro/sinal);
#   - nada em /tmp fixo, nada no repo, a chave nunca é impressa;
#   - importa com -T /usr/bin/codesign apenas (e -x: chave não exportável);
#   - não usa sudo: a confiança para assinatura é só impressa como comando.
#
# Uso: Scripts/setup_dev_signing.sh [--yes] [--delete] [--name NOME] [--keychain CAMINHO] [--sha1 HASH]
#   --yes        executa de verdade (criar ou, com --delete, remover)
#   --delete     remove a identidade (também em modo plano por padrão)
#   --name       nome (CN) da identidade (padrão: "iPadMiniMonitor Dev (local)")
#   --keychain   chaveiro alvo (padrão: login). Caminho ABSOLUTO e existente (R-B B3). Existe para
#                testes com um chaveiro temporário; para uso real não passe.
#   --sha1       só com --delete: SHA-1 do certificado a remover (R-B B2). Obrigatório se mais de um
#                certificado tiver o mesmo nome (o script lista os hashes).
# Variáveis: OPENSSL (padrão /usr/bin/openssl), SECURITY (padrão: security do PATH).
#
# OpenSSL: usa /usr/bin/openssl (LibreSSL 3.3.x do sistema) porque seu PKCS#12 (3DES/RC2 + MAC SHA1)
# é o que `security import` lê. Com OpenSSL 3+/4 o padrão (AES-256 + PBKDF2) é recusado
# ("MAC verification failed"); nesse caso o script acrescenta -legacy sozinho.
set -euo pipefail

DEFAULT_NAME="iPadMiniMonitor Dev (local)"
DEFAULT_KEYCHAIN="$HOME/Library/Keychains/login.keychain-db"
VALID_DAYS=1095   # 3 anos
RSA_BITS=2048

OPENSSL=${OPENSSL:-/usr/bin/openssl}
SECURITY=${SECURITY:-security}

# is_sha1, validate_keychain_path, list_identities (R-B B1/B3)
# shellcheck disable=SC1091
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib/signing_identity.sh"

WORKDIR=""
cleanup() {
  if [[ -n "${WORKDIR:-}" && -d "$WORKDIR" ]]; then
    rm -rf "$WORKDIR"
  fi
}

die() { echo "ERRO: $*" >&2; exit 1; }

validate_name() {
  # O nome vai para um arquivo de configuração do openssl e para o -c do security:
  # só caracteres inofensivos (sem aspas, '=', '/', '\', '$', quebra de linha).
  [[ -n "$1" ]] || die "nome vazio"
  [[ ${#1} -le 64 ]] || die "nome longo demais (máx. 64)"
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9\ ().,_-]*$ ]] || die "nome inválido: use letras, números, espaço e ().,_-"
}

# Cria WORKDIR (0700) e instala o trap de limpeza. Chamar uma vez, antes de gerar qualquer chave.
make_workdir() {
  umask 077
  WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/ipadmm-signing.XXXXXX")
  chmod 700 "$WORKDIR"
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP
}

openssl_extra_args() {
  # OpenSSL 3+/4 precisa de -legacy no pkcs12 -export; LibreSSL não conhece a opção.
  if "$OPENSSL" version 2>/dev/null | grep -Eq '^OpenSSL [3-9]\.'; then
    echo "-legacy"
  fi
}

# generate_cert <dir> <nome>: escreve <dir>/dev.key (0600), <dir>/dev.crt e <dir>/openssl.cnf.
generate_cert() {
  local dir="$1" name="$2"
  cat > "$dir/openssl.cnf" <<EOF
[ req ]
distinguished_name = dn
x509_extensions = v3_codesign
prompt = no

[ dn ]
CN = $name

[ v3_codesign ]
basicConstraints = critical,CA:FALSE
keyUsage = critical,digitalSignature
extendedKeyUsage = critical,codeSigning
subjectKeyIdentifier = hash
EOF
  ( umask 077
    "$OPENSSL" req -x509 -newkey "rsa:$RSA_BITS" -sha256 -days "$VALID_DAYS" -nodes \
      -keyout "$dir/dev.key" -out "$dir/dev.crt" -config "$dir/openssl.cnf" >/dev/null 2>&1
  ) || die "falha ao gerar o certificado com $OPENSSL"
  chmod 600 "$dir/dev.key"
}

# make_p12 <dir> <nome> <senha>: escreve <dir>/dev.p12 (o arquivo só existe no WORKDIR 0700).
# Senha vazia não serve: `security import` falha com "MAC verification failed". A senha é
# descartável (gerada por execução, só protege este arquivo temporário) e vai ao openssl por env,
# não por argv.
make_p12() {
  local dir="$1" name="$2" extra
  extra=$(openssl_extra_args)
  # shellcheck disable=SC2086
  P12_PASS="$3" "$OPENSSL" pkcs12 -export $extra -inkey "$dir/dev.key" -in "$dir/dev.crt" -name "$name" \
    -out "$dir/dev.p12" -passout env:P12_PASS >/dev/null 2>&1 || die "falha ao gerar o PKCS#12 com $OPENSSL"
}

# identity_listed <nome> <chaveiro> [-v]: sucesso se o chaveiro lista a identidade pelo nome.
identity_listed() {
  local name="$1" keychain="$2" flag="${3:-}" out
  # shellcheck disable=SC2086
  out=$("$SECURITY" find-identity $flag -p codesigning "$keychain" 2>/dev/null) || return 1
  grep -Fq "\"$name\"" <<<"$out"
}

print_trust_hint() {
  local name="$1" keychain="$2"
  cat <<EOF

Confiança para assinatura (normalmente desnecessária; só se o codesign recusar a identidade; NÃO é executada por este script):
  security find-certificate -c "$name" -p "$keychain" > "\$TMPDIR/ipadmm-dev.pem"
  security add-trusted-cert -r trustRoot -p codeSign -k "$keychain" "\$TMPDIR/ipadmm-dev.pem"
  rm -f "\$TMPDIR/ipadmm-dev.pem"
(só este certificado, só no chaveiro indicado, só a política codeSign; o macOS pede a senha.)
Para desfazer: security remove-trusted-cert "\$TMPDIR/ipadmm-dev.pem" (ou use --delete).
EOF
}

print_plan_create() {
  local name="$1" keychain="$2"
  cat <<EOF
PLANO (nada foi feito; passe --yes para executar):
  1. Verificar se a identidade "$name" já existe em $keychain (se existir: avisa e sai 0).
  2. Gerar em diretório temporário 0700 (apagado ao sair): certificado autoassinado,
     RSA $RSA_BITS, SHA-256, validade ${VALID_DAYS} dias (3 anos), CA:FALSE, EKU codeSigning, CN="$name".
  3. Empacotar em PKCS#12 com $OPENSSL (compatível com 'security import').
  4. security import ... -k $keychain -T /usr/bin/codesign -x   (só o codesign acessa a chave; não exportável).
     O macOS pode pedir a senha do chaveiro e, no 1º codesign, "Permitir sempre".
  5. Imprimir a variável APP_IDENTITY e, se preciso, como marcar confiança para assinatura (sem sudo).
  Nenhum arquivo de chave é escrito no repo nem em /tmp fixo; a chave nunca é impressa.
EOF
}

print_plan_delete() {
  local name="$1" keychain="$2" sha1="${3:-<SHA-1 resolvido pelo nome>}"
  cat <<EOF
PLANO (nada foi feito; passe --yes para executar):
  1. Verificar se a identidade "$name" existe em $keychain e resolver o SHA-1 (se houver mais de um
     certificado com esse nome, o script recusa e pede --sha1).
  2. security delete-identity -Z $sha1 $keychain   (remove certificado + chave privada; por hash, não por nome).
  3. Se você marcou confiança manualmente, remova-a também (security remove-trusted-cert).
EOF
}

do_create() {
  local name="$1" keychain="$2"
  if identity_listed "$name" "$keychain"; then
    echo "AVISO: a identidade \"$name\" já existe em $keychain; nada a fazer." >&2
    if ! identity_listed "$name" "$keychain" -v; then
      echo "  (aparece como NOT_TRUSTED, esperado; o codesign assina mesmo assim)" >&2
      print_trust_hint "$name" "$keychain"
    fi
    echo "Use: export APP_IDENTITY='$name'  (ou deixe o package_app.sh detectar sozinho)"
    return 0
  fi
  [[ -f "$keychain" ]] || die "chaveiro não encontrado: $keychain"

  make_workdir
  generate_cert "$WORKDIR" "$name"
  local p12_pass
  p12_pass=$("$OPENSSL" rand -hex 16)
  make_p12 "$WORKDIR" "$name" "$p12_pass"
  # -P expõe a senha descartável em argv por instantes; é o único modo não interativo do security import.
  "$SECURITY" import "$WORKDIR/dev.p12" -k "$keychain" -P "$p12_pass" -T /usr/bin/codesign -x >/dev/null \
    || die "security import falhou"
  p12_pass=""; cleanup; WORKDIR=""   # a chave sai do disco assim que foi importada

  if ! identity_listed "$name" "$keychain"; then
    die "importação concluída, mas a identidade \"$name\" não aparece em find-identity"
  fi
  echo "Identidade \"$name\" criada em $keychain (válida por $VALID_DAYS dias)."
  if ! identity_listed "$name" "$keychain" -v; then
    echo "Obs.: aparece como CSSMERR_TP_NOT_TRUSTED (esperado em autoassinado); o codesign assina mesmo assim."
    print_trust_hint "$name" "$keychain"
  fi
  echo
  echo "Use: export APP_IDENTITY='$name'  (ou deixe o package_app.sh detectar sozinho)"
  echo "No 1º codesign o macOS pode pedir acesso à chave: escolha \"Permitir sempre\"."
}

do_delete() {
  local name="$1" keychain="$2" sha1="${3:-}" hashes count
  hashes=$(list_identities "$keychain" | awk -F'\t' -v n="$name" '$2 == n { print $1 }' | sort -u)
  if [[ -n "$sha1" ]]; then
    sha1=$(tr 'a-f' 'A-F' <<<"$sha1")
    if ! grep -qx "$sha1" <<<"$hashes"; then
      echo "AVISO: nenhum certificado \"$name\" com SHA-1 $sha1 em $keychain; nada a remover." >&2
      return 0
    fi
  else
    count=$(grep -c . <<<"$hashes" || true)
    if [[ "$count" -eq 0 ]]; then
      echo "AVISO: a identidade \"$name\" não existe em $keychain; nada a remover." >&2
      return 0
    fi
    if [[ "$count" -gt 1 ]]; then
      echo "ERRO: $count certificados diferentes se chamam \"$name\" em $keychain. Escolha um com --sha1:" >&2
      sed 's/^/  /' <<<"$hashes" >&2
      return 1
    fi
    sha1="$hashes"
  fi
  # -Z (hash), nunca -c: o -c casa por substring do CN e poderia apagar outra identidade (R-B B2).
  "$SECURITY" delete-identity -Z "$sha1" "$keychain" >/dev/null || die "security delete-identity falhou"
  echo "Identidade \"$name\" (SHA-1 $sha1) removida de $keychain."
}

main() {
  local yes=0 delete=0 name="$DEFAULT_NAME" keychain="$DEFAULT_KEYCHAIN" sha1=""
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --yes) yes=1 ;;
      --delete) delete=1 ;;
      --name) [[ $# -ge 2 ]] || die "--name exige um valor"; name="$2"; shift ;;
      --keychain) [[ $# -ge 2 ]] || die "--keychain exige um valor"; keychain="$2"; shift ;;
      --sha1) [[ $# -ge 2 ]] || die "--sha1 exige um valor"; sha1="$2"; shift ;;
      -h|--help) sed -n '2,24p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; return 0 ;;
      *) die "argumento desconhecido: $1" ;;
    esac
    shift
  done
  validate_name "$name"
  validate_keychain_path "$keychain" || exit 1
  if [[ -n "$sha1" ]]; then
    [[ $delete -eq 1 ]] || die "--sha1 só vale com --delete"
    is_sha1 "$sha1" || die "--sha1 inválido: esperado 40 dígitos hexadecimais"
  fi

  if [[ $delete -eq 1 ]]; then
    if [[ $yes -eq 0 ]]; then print_plan_delete "$name" "$keychain" "${sha1:-}"; return 0; fi
    do_delete "$name" "$keychain" "$sha1"
  else
    if [[ $yes -eq 0 ]]; then print_plan_create "$name" "$keychain"; return 0; fi
    do_create "$name" "$keychain"
  fi
}

# Permite `source` nos testes sem executar.
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  main "$@"
fi
