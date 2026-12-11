#!/bin/bash
# Test of Scripts/soak.sh. The loopback runner and the sampling interval are replaced by fakes
# (SOAK_RUNNER / SOAK_INTERVAL), so no swift build, WebRTC or network is involved.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
REAL="$(cd "$HERE/../.." && pwd)"
SOAK="$REAL/Scripts/soak.sh"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/soak-test.XXXXXX")"
ATT_PID=""
trap '[[ -n "$ATT_PID" ]] && kill "$ATT_PID" 2>/dev/null; rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "ok   - $1"; }
bad() { FAIL=$((FAIL+1)); echo "FAIL - $1"; }
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# Fake runner: behaves like MediaSoakTests (writes the Probe lines to $RD_SOAK_OUT, then lives for RD_SOAK s).
FAKE="$WORK/fake-runner.sh"
{
  echo '#!/bin/bash'
  echo 'out="$RD_SOAK_OUT"; secs="${RD_SOAK%%,*}"'
  echo 'echo "# start rss=1000KB threads=10 pid=$$" >> "$out"'
  echo 'echo "# session 1 answer ok profile=42e01f rss=2000KB threads=20" >> "$out"'
  echo 't=0'
  echo 'while (( t < secs )); do'
  echo '  sleep 1; t=$((t+1))'
  echo '  if (( t % 2 == 0 )); then echo "s1 t=${t}s rss=$((2000+t*10))KB threads=20 ice=2 fps=29.$((t%10)) kbps=$((900+t))" >> "$out"; fi'
  echo 'done'
} > "$FAKE"
chmod +x "$FAKE"

# 1) fractional --minutes: both files exist and the report has every field.
OUT="$WORK/out1"
SOAK_RUNNER="$FAKE" SOAK_INTERVAL=2 bash "$SOAK" --minutes 0.1 --out "$OUT" > "$WORK/run1.log" 2>&1
check "report.md exists" "[[ -f $OUT/report.md ]]"
check "samples.csv exists" "[[ -f $OUT/samples.csv ]]"
check "csv header" "head -1 $OUT/samples.csv | grep -qx 't_s,cpu_pct,rss_kb,fps,kbps'"
check "csv has >= 2 sample rows" "(( \$(tail -n +2 $OUT/samples.csv | wc -l) >= 2 ))"
for f in "CPU median" "RSS at t=0 (run < 10 min)" "RSS final" "RSS ratio" "FPS median" "First bitrate sample" "Samples" "G-P4"; do
  check "report has field: $f" "grep -q '$f' $OUT/report.md"
done
check "short run labels the RSS reference sample" "grep -q 'RSS at t=0 (run < 10 min): ' $OUT/report.md"
check "report never contains the home path" "! grep -qF \"\$HOME\" $OUT/report.md"
check "cpu column: first sample is '-', later ones are per-interval numbers" "awk -F, 'NR==2{ok=(\$2==\"-\")} NR>2 && \$2!~/^[0-9]+\\.[0-9]\$/{ok=0} END{exit !ok}' $OUT/samples.csv"
check "RSS ratio is numeric" "grep 'RSS ratio' $OUT/report.md | grep -Eq '[0-9]+\.[0-9]+'"
check "first bitrate sample is numeric" "grep 'First bitrate sample' $OUT/report.md | grep -Eq '[0-9]+'"
check "fps median is numeric" "grep 'FPS median' $OUT/report.md | grep -Eq '[0-9]+\.[0-9]'"

# 2) default output dir is documented.
check "help mentions .local/soak" "bash $SOAK --help 2>&1 | grep -q '.local/soak'"

# 3) bad arguments fail.
check "rejects non-numeric minutes" "! bash $SOAK --minutes abc --out $WORK/x >/dev/null 2>&1"
check "rejects unknown flag" "! bash $SOAK --bogus >/dev/null 2>&1"
check "rejects --attach with a dead pid" "! bash $SOAK --attach 999999 --out $WORK/y >/dev/null 2>&1"

# 4) --attach: samples a real process and reads send-stats from a fake media log.
sleep 30 & ATT_PID=$!
MLOG="$WORK/media.jsonl"; : > "$MLOG"
( sleep 1; for i in 1 2 3 4 5 6; do
    echo "{\"details\":{\"fps\":\"29.$i\",\"kbps\":\"$((800+i))\"},\"event\":\"send-stats\",\"level\":\"info\",\"state\":\"media\",\"ts\":\"x\"}" >> "$MLOG"; sleep 1; done ) &
OUT2="$WORK/out2"
SOAK_MEDIA_LOG="$MLOG" SOAK_INTERVAL=1 bash "$SOAK" --attach "$ATT_PID" --minutes 0.1 --out "$OUT2" > "$WORK/run2.log" 2>&1
check "attach: files exist" "[[ -f $OUT2/report.md && -f $OUT2/samples.csv ]]"
check "attach: report notes the mode" "grep -qi 'attach' $OUT2/report.md"
check "attach: fps from the app log" "grep 'FPS median' $OUT2/report.md | grep -Eq '29\.'"
check "attach: first bitrate from the app log" "grep 'First bitrate sample' $OUT2/report.md | grep -Eq '80[0-9]'"
wait

echo; echo "soak tests: $PASS passed, $FAIL failed"
[[ $FAIL -eq 0 ]]
