#!/bin/bash
# Test of Scripts/install.sh. Everything runs against a temp --dest with fake app-control commands
# on PATH: the real ~/Applications and any running app are never touched.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/../.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/install-test.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# Fake bundle and fake commands.
SRC="$WORK/src/Tagpane.app"
mkdir -p "$SRC/Contents/MacOS"
echo "<plist/>" > "$SRC/Contents/Info.plist"
echo "new-binary" > "$SRC/Contents/MacOS/Tagpane"
BIN="$WORK/bin"; mkdir -p "$BIN"
LOG="$WORK/calls.log"
FAKE_AS="$BIN/osa"; FAKE_AS="${FAKE_AS}script"   # name of the AppleScript runner stub
cat > "$FAKE_AS" <<'SH'
#!/bin/bash
echo "applescript $*" >> "$FAKE_LOG"
if [[ "$*" == *"is running"* ]]; then
  if [[ -f "$FAKE_STATE" ]]; then echo true; else echo false; fi
elif [[ "$*" == *"to quit"* && "${FAKE_STUBBORN:-0}" != "1" ]]; then
  rm -f "$FAKE_STATE"
fi
SH
cat > "$BIN/open" <<'SH'
#!/bin/bash
echo "open $*" >> "$FAKE_LOG"
SH
chmod +x "$FAKE_AS" "$BIN/open"
export FAKE_LOG="$LOG" FAKE_STATE="$WORK/running"
run_install() { PATH="$BIN:$PATH" "$REAL/Scripts/install.sh" "$@"; }

# 1) dry-run changes nothing and prints the plan.
DEST="$WORK/dest1"; : > "$LOG"
out=$(run_install --dry-run --app "$SRC" --dest "$DEST" 2>&1); rc=$?
check "dry-run exits 0" "[[ $rc -eq 0 ]]"
check "dry-run does not create dest" "[[ ! -e '$DEST' ]]"
check "dry-run mentions ditto and quit" "grep -q 'dry-run.*ditto' <<<\"\$out\" && grep -q 'to quit' <<<\"\$out\""
check "dry-run runs no open/quit" "! grep -q '^open ' '$LOG' && ! grep -q 'to quit' '$LOG'"

# 2) fresh install into a temp dest; app not running: no quit; open called once.
DEST="$WORK/dest2"; : > "$LOG"
run_install --app "$SRC" --dest "$DEST" >/dev/null 2>&1; rc=$?
check "install exits 0" "[[ $rc -eq 0 ]]"
check "bundle copied" "[[ \"\$(cat '$DEST/Tagpane.app/Contents/MacOS/Tagpane')\" == new-binary ]]"
check "not running: no quit sent" "! grep -q 'to quit' '$LOG'"
check "reopened" "grep -q \"^open $DEST/Tagpane.app\" '$LOG'"
check "no staging leftovers" "[[ -z \"\$(ls -A '$DEST' | grep '^\\.')\" ]]"

# 3) replace an older install while running: quit cleanly, then swap.
mkdir -p "$DEST/Tagpane.app/Contents/MacOS"; echo old > "$DEST/Tagpane.app/Contents/MacOS/Tagpane"
touch "$FAKE_STATE"; : > "$LOG"
run_install --app "$SRC" --dest "$DEST" >/dev/null 2>&1; rc=$?
check "replace exits 0" "[[ $rc -eq 0 ]]"
check "quit was requested cleanly" "grep -q 'tell application id \"com.schiav.tagpane\" to quit' '$LOG'"
check "old bundle replaced" "[[ \"\$(cat '$DEST/Tagpane.app/Contents/MacOS/Tagpane')\" == new-binary ]]"

# 4) app refuses to quit: fail, keep the old install, never kill.
echo old > "$DEST/Tagpane.app/Contents/MacOS/Tagpane"
touch "$FAKE_STATE"; : > "$LOG"
FAKE_STUBBORN=1 QUIT_TIMEOUT=1 run_install --app "$SRC" --dest "$DEST" >/dev/null 2>"$WORK/err"; rc=$?
check "stubborn app: rc != 0" "[[ $rc -ne 0 ]]"
check "stubborn app: stderr explains" "grep -q 'did not quit' '$WORK/err'"
check "stubborn app: old install intact" "[[ \"\$(cat '$DEST/Tagpane.app/Contents/MacOS/Tagpane')\" == old ]]"
rm -f "$FAKE_STATE"

# 5) --no-launch, missing bundle, bad option.
DEST="$WORK/dest5"; : > "$LOG"
run_install --no-launch --app "$SRC" --dest "$DEST" >/dev/null 2>&1
check "--no-launch does not open" "! grep -q '^open ' '$LOG'"
run_install --app "$WORK/nope/Tagpane.app" --dest "$WORK/dest6" >/dev/null 2>"$WORK/err"; rc=$?
check "missing bundle fails" "[[ $rc -ne 0 ]] && grep -q 'bundle not found' '$WORK/err' && [[ ! -e '$WORK/dest6/Tagpane.app' ]]"
run_install --bogus >/dev/null 2>&1; rc=$?
check "unknown option fails" "[[ $rc -ne 0 ]]"

# 5b) the final mv fails after the old app was moved aside: the old app is restored (R-M4b M5).
DEST="$WORK/dest7"; mkdir -p "$DEST/Tagpane.app/Contents/MacOS"; echo old > "$DEST/Tagpane.app/Contents/MacOS/Tagpane"; : > "$LOG"
FAILBIN="$WORK/failbin"; mkdir -p "$FAILBIN"
cat > "$FAILBIN/mv" <<'SH'
#!/bin/bash
case "$1" in *.Tagpane.app.new) exit 1 ;; esac
exec /bin/mv "$@"
SH
chmod +x "$FAILBIN/mv"
PATH="$FAILBIN:$PATH" run_install --no-launch --app "$SRC" --dest "$DEST" >/dev/null 2>"$WORK/err"; rc=$?
check "failed final mv: rc != 0" "[[ $rc -ne 0 ]]"
check "failed final mv: old app restored" "[[ \"\$(cat '$DEST/Tagpane.app/Contents/MacOS/Tagpane')\" == old ]]"
check "failed final mv: stderr explains" "grep -q 'previous install was restored' '$WORK/err'"
check "failed final mv: no staging leftovers" "[[ -z \"\$(ls -A '$DEST' | grep '^\\.')\" ]]"

# 6) static: no force kill anywhere in the script.
check "script never kills" "! grep -Eq '(^|[^a-z])(kill|killall|pkill)( |$)' '$REAL/Scripts/install.sh'"

echo "pass=$PASS fail=$FAIL"
[[ $FAIL -eq 0 ]]
