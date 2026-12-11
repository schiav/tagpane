#!/usr/bin/env bash
# Funções compartilhadas de assinatura (R-B: B1 e B3). Para `source`, não executar.
# Usa ${SECURITY:-security}, para os testes trocarem o `security` por um falso.

# is_sha1 <texto>: 40 dígitos hexadecimais.
is_sha1() {
  [[ "${1:-}" =~ ^[0-9A-Fa-f]{40}$ ]]
}

# validate_keychain_path <caminho>: B3. Caminho absoluto e existente. Um valor começando com '-'
# viraria opção do `security`; o '/' inicial garante que nunca vira.
validate_keychain_path() {
  local kc="${1:-}"
  if [[ -z "$kc" || "$kc" != /* ]]; then
    echo "ERRO: --keychain/CODESIGN_KEYCHAIN exige caminho absoluto (recebi '${kc}')" >&2
    return 1
  fi
  if [[ ! -f "$kc" ]]; then
    echo "ERRO: chaveiro não encontrado (ou não é um arquivo): $kc (--keychain exige o caminho de um arquivo existente)" >&2
    return 1
  fi
}

# list_identities [chaveiro]: linhas "<SHA-1><TAB><nome exato>" de `find-identity -p codesigning`,
# sem -v (um autoassinado aparece como NOT_TRUSTED e o codesign assina mesmo assim).
list_identities() {
  local out
  out=$("${SECURITY:-security}" find-identity -p codesigning ${1:+"$1"} 2>/dev/null) || return 1
  sed -n 's/^[[:space:]]*[0-9]*)[[:space:]]*\([0-9A-Fa-f]\{40\}\)[[:space:]]*"\(.*\)".*$/\1\t\2/p' <<<"$out" \
    | awk -F'\t' '{ print toupper($1) "\t" $2 }'
}

# identity_listed_by_name <nome> [chaveiro]: sucesso se há ao menos uma identidade com esse CN exato.
identity_listed_by_name() {
  local name="$1" kc="${2:-}"
  list_identities "$kc" | awk -F'\t' -v n="$name" '$2 == n { found = 1 } END { exit !found }'
}

# resolve_identity_sha1 <nome-exato-ou-sha1> [chaveiro]: imprime o SHA-1 (maiúsculo) da identidade.
# Falha (mensagem em stderr) se não existir ou se o nome casar com certificados DIFERENTES.
resolve_identity_sha1() {
  local want="$1" kc="${2:-}" all hashes count
  all=$(list_identities "$kc") || { echo "ERRO: find-identity falhou" >&2; return 1; }
  if is_sha1 "$want"; then
    want=$(tr 'a-f' 'A-F' <<<"$want")
    if awk -F'\t' -v h="$want" '$1 == h { found = 1 } END { exit !found }' <<<"$all"; then
      echo "$want"
      return 0
    fi
    echo "ERRO: identidade de assinatura não encontrada pelo SHA-1 $want" >&2
    return 1
  fi
  hashes=$(awk -F'\t' -v n="$want" '$2 == n { print $1 }' <<<"$all" | sort -u)
  count=$(grep -c . <<<"$hashes" || true)
  if [[ -z "$hashes" || "$count" -eq 0 ]]; then
    echo "ERRO: identidade de assinatura \"$want\" não encontrada" >&2
    return 1
  fi
  if [[ "$count" -gt 1 ]]; then
    {
      echo "ERRO: identidade \"$want\" ambígua: $count certificados diferentes têm esse nome. Passe o SHA-1:"
      sed 's/^/  /' <<<"$hashes"
    } >&2
    return 1
  fi
  echo "$hashes"
}
