#!/bin/bash
# Permanent guard: fails if any tracked (or untracked, non-ignored) file contains personal data.
# The patterns are assembled from fragments so this file does not leak them in clear text.
#
# Usage: test-no-personal-data.sh            check; exit 1 on any hit
#        test-no-personal-data.sh --report   print "PATTERN_NAME<TAB>count<TAB>file" (never the matched text)
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
SELF="Scripts/tests/test-no-personal-data.sh"

# name|ERE (case-insensitive unless noted with a leading '!' meaning case-sensitive)
a="gus"; b="tavo"; c="rodri"; d="gues"; e="gu"; f="email"; g="mac-"; h="mini"; i="/Us"; j="ers/"
net="192"; net2="168"; net3="15"
PATTERNS=(
  "LAN_IP|${net}\\.${net2}\\.${net3}\\."
  "OWNER_FIRST_NAME|${a}${b}"
  "OWNER_LAST_NAME|${c}${d}"
  "OWNER_EMAIL_ID|${e}${f}"
  "MAC_HOSTNAME|${g}${h}"
  "MAC_HOSTNAME|${h}-de-"
  "ISP_NAME|!\\bV${h:0:0}ivo\\b"
  "MAC_ADDRESS|(^|[^0-9a-fA-F:])([0-9a-fA-F]{2}:){5}[0-9a-fA-F]{2}([^0-9a-fA-F:]|\$)"
)

files() {
  git ls-files -co --exclude-standard | while IFS= read -r p; do
    [[ -f "$p" && "$p" != "$SELF" ]] && printf '%s\n' "$p"
  done
}

# Counts matching lines of $2 for pattern spec $1 (prints a number).
count_hits() {
  local spec="$1" file="$2" re="${1#*|}" flag="-i"
  if [[ "$re" == '!'* ]]; then re="${re#!}"; flag=""; fi
  # shellcheck disable=SC2086
  grep -aE $flag -c -- "$re" "$file" 2>/dev/null || true
}

# USER_PATH: an absolute home path whose user is not the documented dummy "someone"/"example".
count_user_path() {
  grep -aoE "${i}${j}[A-Za-z0-9_.-]*" "$1" 2>/dev/null | grep -avE "${i}${j}(someone|example)$" | wc -l | tr -d ' '
}

TOTAL=0
REPORT=0
[[ "${1:-}" == "--report" ]] && REPORT=1

while IFS= read -r file; do
  for spec in "${PATTERNS[@]}"; do
    n="$(count_hits "$spec" "$file")"; n="${n:-0}"
    if (( n > 0 )); then
      TOTAL=$((TOTAL + n))
      if (( REPORT )); then printf '%s\t%s\t%s\n' "${spec%%|*}" "$n" "$file"
      else echo "FAIL - ${spec%%|*} x$n in $file"; fi
    fi
  done
  n="$(count_user_path "$file")"
  if (( n > 0 )); then
    TOTAL=$((TOTAL + n))
    if (( REPORT )); then printf '%s\t%s\t%s\n' "USER_PATH" "$n" "$file"
    else echo "FAIL - USER_PATH x$n in $file"; fi
  fi
done < <(files)

if (( REPORT )); then echo "TOTAL	$TOTAL"; exit 0; fi
if (( TOTAL > 0 )); then echo "no-personal-data: FAILED ($TOTAL hits)"; exit 1; fi
echo "ok   - no personal data patterns in $(files | wc -l | tr -d ' ') files"
