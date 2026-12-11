#!/usr/bin/env bash
# Installs Tagpane.app into ~/Applications (so the login item does not point at the build folder).
# Quits a running copy cleanly (AppleScript quit, never a kill), swaps the bundle with ditto, relaunches.
#
# Usage: Scripts/install.sh [--build] [--app PATH] [--dest DIR] [--no-launch] [--dry-run]
#   --build      run Scripts/package_app.sh first (default: use the existing .app in the repo root)
#   --app PATH   bundle to install (default: <repo>/Tagpane.app)
#   --dest DIR   install directory (default: ~/Applications)
#   --no-launch  do not reopen the app afterwards
#   --dry-run    print what would happen; change nothing
set -euo pipefail

ROOT=$(cd "$(dirname "$0")/.." && pwd)
APP_NAME=${APP_NAME:-Tagpane}
BUNDLE_ID=${BUNDLE_ID:-com.schiav.tagpane}
QUIT_TIMEOUT=${QUIT_TIMEOUT:-15}

SRC="$ROOT/$APP_NAME.app"
DEST_DIR="$HOME/Applications"
BUILD=0; LAUNCH=1; DRY=0

fail() { echo "ERROR: $*" >&2; exit 1; }
usage() { sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'; }

while [[ $# -gt 0 ]]; do
  case "$1" in
    --build) BUILD=1 ;;
    --app) [[ $# -ge 2 ]] || fail "--app needs a path"; SRC=$2; shift ;;
    --dest) [[ $# -ge 2 ]] || fail "--dest needs a directory"; DEST_DIR=$2; shift ;;
    --no-launch) LAUNCH=0 ;;
    --dry-run) DRY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage >&2; fail "unknown option: $1" ;;
  esac
  shift
done

DEST="$DEST_DIR/$APP_NAME.app"

run() { # run <cmd...>: echo in dry-run, execute otherwise
  if [[ $DRY -eq 1 ]]; then echo "[dry-run] $*"; else "$@"; fi
}

is_running() {
  [[ "$(osascript -e "application id \"$BUNDLE_ID\" is running" 2>/dev/null || echo false)" == "true" ]]
}

if [[ $BUILD -eq 1 ]]; then
  run "$ROOT/Scripts/package_app.sh"
fi

if [[ $DRY -eq 0 ]]; then
  [[ -d "$SRC" ]] || fail "bundle not found: $SRC (run with --build or Scripts/package_app.sh first)"
  [[ -f "$SRC/Contents/Info.plist" ]] || fail "not an app bundle (no Contents/Info.plist): $SRC"
elif [[ ! -d "$SRC" && $BUILD -eq 0 ]]; then
  echo "[dry-run] note: $SRC does not exist; a real run would fail (use --build)"
fi

# Quit cleanly. If the app does not leave within QUIT_TIMEOUT s, give up: no force kill.
if [[ $DRY -eq 1 ]]; then
  echo "[dry-run] osascript -e 'tell application id \"$BUNDLE_ID\" to quit' (only if running; waits up to ${QUIT_TIMEOUT}s)"
elif is_running; then
  echo "Quitting $APP_NAME..."
  osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  waited=0
  while is_running; do
    [[ $waited -lt $QUIT_TIMEOUT ]] || fail "$APP_NAME did not quit within ${QUIT_TIMEOUT}s; close it and run again (the script never kills it)"
    sleep 1; waited=$((waited + 1))
  done
fi

# Swap: copy next to the destination first, then rename, so a failed copy leaves the old install intact.
STAGE="$DEST_DIR/.$APP_NAME.app.new"
BACKUP="$DEST_DIR/.$APP_NAME.app.old"
run mkdir -p "$DEST_DIR"
run rm -rf "$STAGE" "$BACKUP"
run ditto "$SRC" "$STAGE"
if [[ $DRY -eq 1 || -e "$DEST" ]]; then run mv "$DEST" "$BACKUP"; fi
if ! run mv "$STAGE" "$DEST"; then
  # The old app was already moved aside: put it back so a failed swap never leaves no app at all.
  if [[ -e "$BACKUP" && ! -e "$DEST" ]]; then mv "$BACKUP" "$DEST" || true; fi
  run rm -rf "$STAGE"
  fail "could not move the new bundle into place; the previous install was restored"
fi
run rm -rf "$BACKUP"
[[ $DRY -eq 1 ]] || echo "Installed: $DEST"

if [[ $LAUNCH -eq 1 ]]; then
  run open "$DEST"
fi
