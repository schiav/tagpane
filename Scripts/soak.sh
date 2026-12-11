#!/bin/bash
# Soak sampler for the G-P4 gate and the README numbers.
#
# Default mode: runs MediaSoakTests (real host peer + libwebrtc receiver in the same process, loopback,
# synthetic 1024x768@30 frames; no iPad needed) and samples that process every 10 s with `ps`
# (CPU% per interval, from the process CPU time, and RSS), plus fps and kbps taken from the test's own stats lines.
# --attach PID: samples a running process (e.g. the real Tagpane app) with `ps` only, and takes fps/kbps
# from the `send-stats` events appended to the app's media.jsonl while sampling. Starts nothing.
#
# Output: <out>/samples.csv and <out>/report.md.
#
# Usage: Scripts/soak.sh [--minutes N] [--out DIR] [--attach PID]
#   --minutes N   duration, may be fractional (default 10)
#   --out DIR     output directory (default .local/soak/<timestamp>)
#   --attach PID  sample an existing process instead of running the loopback soak
#
# Test hooks (env): SOAK_RUNNER (command run instead of `swift test`), SOAK_INTERVAL (seconds between
# samples, default 10), SOAK_MEDIA_LOG (media.jsonl path for --attach).
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 1

MINUTES=10; OUT=""; ATTACH=""
usage() { sed -n '2,/^set -uo/p' "$0" | sed '$d' | sed 's/^# \{0,1\}//'; }
while [[ $# -gt 0 ]]; do
  case "$1" in
    --minutes) MINUTES="${2:-}"; shift 2 || exit 2 ;;
    --out) OUT="${2:-}"; shift 2 || exit 2 ;;
    --attach) ATTACH="${2:-}"; shift 2 || exit 2 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "soak: unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done
if ! [[ "$MINUTES" =~ ^[0-9]+([.][0-9]+)?$ ]] || [[ "$(awk -v m="$MINUTES" 'BEGIN{print (m>0)}')" != 1 ]]; then
  echo "soak: --minutes must be a positive number" >&2; exit 2
fi
INTERVAL="${SOAK_INTERVAL:-10}"
SECONDS_TOTAL="$(awk -v m="$MINUTES" 'BEGIN{printf "%d", m*60+0.5}')"
[[ -z "$OUT" ]] && OUT=".local/soak/$(date +%Y%m%d-%H%M%S)"
if [[ -n "$ATTACH" ]]; then
  if ! [[ "$ATTACH" =~ ^[0-9]+$ ]] || ! kill -0 "$ATTACH" 2>/dev/null; then
    echo "soak: --attach needs the PID of a running process" >&2; exit 2
  fi
fi
mkdir -p "$OUT" || exit 1
CSV="$OUT/samples.csv"; REPORT="$OUT/report.md"
echo "t_s,cpu_pct,rss_kb,fps,kbps" > "$CSV"
PROBE="$OUT/probe.log"; : > "$PROBE"
RUNNER_PID=""
PREV_CPU=""; PREV_T=0
cleanup() { [[ -n "$RUNNER_PID" ]] && kill "$RUNNER_PID" 2>/dev/null; return 0; }
trap cleanup EXIT INT TERM

# Last "<key>=<value>" of a stats line in the probe log; "-" when absent.
probe_field() { # $1 key
  grep -E '^s[0-9]+ t=' "$PROBE" | tail -1 | sed -nE "s/.*[ ]$1=([^ ]+).*/\1/p" | grep . || echo "-"
}
MEDIA_LOG="${SOAK_MEDIA_LOG:-$HOME/Library/Logs/Tagpane/media.jsonl}"
MEDIA_LOG_SHOWN="${MEDIA_LOG/#$HOME/~}"   # reports get pasted into issues/docs: no home path
MEDIA_OFFSET=0
[[ -n "$ATTACH" && -f "$MEDIA_LOG" ]] && MEDIA_OFFSET="$(wc -c < "$MEDIA_LOG" | tr -d ' ')"
# Latest send-stats event appended since sampling began: prints "fps kbps" or "- -".
app_stats() {
  [[ -f "$MEDIA_LOG" ]] || { echo "- -"; return; }
  tail -c +"$((MEDIA_OFFSET + 1))" "$MEDIA_LOG" | grep '"event":"send-stats"' | tail -1 | python3 -c '
import json, sys
line = sys.stdin.read().strip()
if not line:
    print("- -")
else:
    d = json.loads(line).get("details", {})
    print(d.get("fps", "-"), d.get("kbps", "-"))'
}

sample() { # $1 pid, $2 elapsed seconds, $3 fps, $4 kbps
  local line cpu rss ctime
  # `ps %cpu` is a decaying average since process start on macOS, so CPU is computed per interval from the
  # cumulative CPU time (`ps -o time=`, [[H:]M:]SS.cc) between two samples. The first sample has no interval ("-").
  line="$(ps -o time=,rss= -p "$1" 2>/dev/null | awk 'NF==2{print $1, $2}')"
  [[ -z "$line" ]] && return 1
  rss="${line#* }"
  ctime="$(echo "${line% *}" | awk -F: '{s=0; for(i=1;i<=NF;i++) s=s*60+$i; printf "%.2f", s}')"
  cpu="-"
  if [[ -n "$PREV_CPU" ]] && (( $2 > PREV_T )); then
    cpu="$(awk -v a="$ctime" -v b="$PREV_CPU" -v dt="$(( $2 - PREV_T ))" 'BEGIN{printf "%.1f", (a-b)/dt*100}')"
  fi
  PREV_CPU="$ctime"; PREV_T="$2"
  echo "$2,$cpu,$rss,$3,$4" >> "$CSV"
}

MODE="loopback (MediaSoakTests, host + receiver in one process)"
START=$SECONDS
if [[ -n "$ATTACH" ]]; then
  MODE="attach (pid $ATTACH; CPU/RSS from ps, fps/kbps from send-stats in $MEDIA_LOG_SHOWN)"
  echo "soak: attaching to pid $ATTACH for ${SECONDS_TOTAL}s, every ${INTERVAL}s"
  while :; do
    el=$((SECONDS - START))
    read -r f k <<< "$(app_stats)"
    sample "$ATTACH" "$el" "$f" "$k" || { echo "soak: pid $ATTACH exited" >&2; break; }
    (( el >= SECONDS_TOTAL )) && break
    sleep "$INTERVAL"
  done
else
  # The Swift test loops in 10 s steps; round up so short runs still produce stats lines.
  RD_SECS=$(( (SECONDS_TOTAL + 9) / 10 * 10 )); (( RD_SECS < 10 )) && RD_SECS=10
  export RD_SOAK="$RD_SECS,1" RD_SOAK_OUT="$PROBE"
  if [[ -n "${SOAK_RUNNER:-}" ]]; then
    RD_SOAK="$SECONDS_TOTAL,1"
    "$SOAK_RUNNER" > "$OUT/runner.log" 2>&1 & RUNNER_PID=$!
  else
    EXTRA=()
    DEV_DIR="$(xcode-select -p 2>/dev/null || true)"
    if [[ "$DEV_DIR" == "/Library/Developer/CommandLineTools" ]]; then
      PLUGINS="$DEV_DIR/usr/lib/swift/host/plugins/testing"
      [[ -d "$PLUGINS" ]] && EXTRA=(-Xswiftc -plugin-path -Xswiftc "$PLUGINS")
    fi
    echo "soak: building and starting the loopback soak (${RD_SECS}s)..."
    swift test ${EXTRA[@]+"${EXTRA[@]}"} --filter MediaSoakTests > "$OUT/runner.log" 2>&1 & RUNNER_PID=$!
  fi
  # Wait (build time excluded) until the test reports its pid and the answer was applied.
  for _ in $(seq 1 1800); do
    grep -q 'answer ok' "$PROBE" && break
    kill -0 "$RUNNER_PID" 2>/dev/null || break
    sleep 1
  done
  TPID="$(sed -nE 's/^# start .*pid=([0-9]+).*/\1/p' "$PROBE" | head -1)"
  if [[ -z "$TPID" ]] || ! grep -q 'answer ok' "$PROBE"; then
    echo "soak: the soak did not start (see $OUT/runner.log)" >&2; exit 1
  fi
  START=$SECONDS
  echo "soak: sampling pid $TPID every ${INTERVAL}s"
  while kill -0 "$RUNNER_PID" 2>/dev/null; do
    el=$((SECONDS - START))
    sample "$TPID" "$el" "$(probe_field fps)" "$(probe_field kbps)" || break
    sleep "$INTERVAL"
  done
  wait "$RUNNER_PID" 2>/dev/null; RUNNER_PID=""
fi

N="$(tail -n +2 "$CSV" | wc -l | tr -d ' ')"
if (( N < 1 )); then echo "soak: no samples collected" >&2; exit 1; fi

# Report: medians over the samples; RSS reference = the sample closest to 10 min when the run lasted that
# long, otherwise the first sample (the report says which one).
python3 - "$CSV" "$REPORT" "$MODE" "$MINUTES" <<'PY'
import csv, statistics, sys
csv_path, report_path, mode, minutes = sys.argv[1:5]
rows = list(csv.DictReader(open(csv_path)))
t = [float(r["t_s"]) for r in rows]
def num(x):
    try: return float(x)
    except ValueError: return None
cpu = [c for c in (num(r["cpu_pct"]) for r in rows) if c is not None]    # "-" = first sample, no interval yet
rss = [int(r["rss_kb"]) for r in rows]
def nums(key):
    out = []
    for r in rows:
        try: out.append(float(r[key]))
        except ValueError: pass
    return out
fps, kbps = nums("fps"), nums("kbps")
ref_i = min(range(len(t)), key=lambda i: abs(t[i] - 600)) if t[-1] >= 600 else 0
ref, final = rss[ref_i], rss[-1]
ratio = final / ref
full = t[-1] >= 600
ref_label = "RSS at 10 min" if full else "RSS at t=0 (run < 10 min)"
verdict = ("PASS" if ratio <= 1.1 else "FAIL") if full else "n/a (run shorter than 10 min; ratio is vs the first sample)"
fmt = lambda xs, f: f % statistics.median(xs) if xs else "n/a"
lines = [
    "# Soak report", "",
    f"- Mode: {mode}",
    f"- Requested duration: {minutes} min; sampled span: {t[-1]:.0f} s",
    f"- Samples: {len(rows)}", "",
    f"- CPU median: {fmt(cpu, '%.1f')} % (per sample interval, from process CPU time)",
    f"- {ref_label}: {ref} KB (sample at t={t[ref_i]:.0f} s)",
    f"- RSS final: {final} KB (t={t[-1]:.0f} s)",
    f"- RSS ratio (final / 10 min): {ratio:.3f}",
    f"- G-P4 criterion (RSS ratio <= 1.1): {verdict}",
    f"- FPS median: {fmt(fps, '%.1f')}",
    f"- First bitrate sample: {('%.0f kbps' % kbps[0]) if kbps else 'n/a'}",
    "",
]
open(report_path, "w").write("\n".join(lines))
PY
echo "soak: wrote $REPORT and $CSV"
cat "$REPORT"
