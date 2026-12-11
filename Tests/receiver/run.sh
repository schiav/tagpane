#!/bin/bash
# Runs the receiver's pure-logic tests in the system `jsc` (no dependencies) and enforces the ES5
# dialect on the receiver sources (plan §2.4). Exit non-zero on any failure.
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT" || exit 1
JSC="${JSC:-/System/Library/Frameworks/JavaScriptCore.framework/Versions/Current/Helpers/jsc}"
[[ -x "$JSC" ]] || { echo "receiver tests: jsc not found at $JSC" >&2; exit 1; }
RECV=Resources/receiver
rc=0

# ES5 guard: reject syntax the project excludes (arrow, template, let/const, class, async, spread).
# Comment-only lines are skipped so prose can mention these words.
for f in "$RECV"/js/*.js; do
  hits="$(grep -nE '=>|`|\blet\b|\bconst\b|\bclass +[A-Za-z_]|\basync\b|\.\.\.' "$f" | grep -vE '^[0-9]+:[[:space:]]*(//|/?\*)' || true)"
  if [[ -n "$hits" ]]; then echo "ES5 guard FAIL in $f:"; echo "$hits"; rc=1; fi
done
[[ $rc -eq 0 ]] && echo "ES5 guard: ok"

# Tests/receiver/<name>.test.js is run against $RECV/<name>.js plus the harness. When there is no
# $RECV/<name>.js the test loads what it needs itself (integration tests with a fake DOM).
shopt -s nullglob
for t in Tests/receiver/*.test.js; do
  name="$(basename "$t" .test.js)"
  echo "==> $name"
  src=()
  [[ -f "$RECV/js/$name.js" ]] && src=("$RECV/js/$name.js")
  if ! "$JSC" -e 'var window = this; window.IMM = {};' \
      Tests/receiver/harness.js ${src[@]+"${src[@]}"} "$t" -e 'runAll();'; then
    rc=1
  fi
done
exit $rc
