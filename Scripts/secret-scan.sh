#!/bin/bash
# Scans only the tracked files (what a clone gets) with gitleaks; .build/.local are ignored.
# Usage: Scripts/secret-scan.sh   (needs gitleaks: brew install gitleaks)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
command -v gitleaks >/dev/null || { echo "secret-scan: gitleaks not installed (brew install gitleaks)" >&2; exit 2; }
TMP="$(mktemp -d "${TMPDIR:-/tmp}/secret-scan.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
cd "$ROOT"
git ls-files -z | xargs -0 -I{} rsync -R "{}" "$TMP/"
cd "$TMP"
gitleaks detect --no-git --source . --gitleaks-ignore-path .gitleaksignore --redact --no-banner
