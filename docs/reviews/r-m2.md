# R-M2: review of M2 (P02–P09)

Reviewer: bug-hunter. Range: `git log spike-encerrado..HEAD` (8 commits, d7d19e7 → 8bb3707).
(Intended path `docs/reviews/r-m2.md`; my write tool refused it, so the report is here. Hermes: `mkdir -p docs/reviews && git mv`/`mv FINDINGS-RM2.md docs/reviews/r-m2.md` when committing.)

**Verdict: approved with conditions** (0 blocking, 2 should-fix, 4 suggestions).

## What was checked and is fine

- **Test counts per target** (real `swift test` at HEAD; "before" = `@Test` count at `spike-encerrado`, grep-based, since P04 only renamed files):

  | Target | before (tag) | after (HEAD) | note |
  |---|---|---|---|
  | MonitorCoreTests | 238 | 247 | +9 from P05 (AppPaths/rotation) |
  | MonitorMediaTests | 35 | 35 | P04 rename only |
  | MonitorNetTests | 75 (grep) | 74 (runner) | grep count identical before/after; the 1-off is a grep artefact |
  | MonitorHostTests | – | 3 | new (P07) |

  With my probe test: Core 248, total 3 known issues. P04 diff: 11 renames, 30 lines +/−, no logic change.
- **`verify.sh` fails when it should.** Green at HEAD (rc=0, ~2 min: build, test, 4 offline script tests). In a scratch copy with `HostController.stop()` mutated (I1 fix removed), `swift test` goes red, `verify: FAILED`, rc=1. `unsafeFlags` is gone from `Package.swift`.
- **P07 tests test what they say.** In the same mutated copy `stopDuringStartLeavesNoRunningEngine` goes red (`engine.running == false`) while the other two stay green, so it reproduces I1. The other two assert offer content/sessionId and the `stop` reason (`iceFailed`) through the real `SessionController`.
- **Permissions and rotation.** `StartupLog.append`: dir 0700, file 0600 (`fchmod`), rotates before writing, rotated files keep 0600, an oversized line does not loop. Covered by `LogRotationTests`/`AppPathsTests`.
- **Rename.** `Tagpane.app` packages, passes `codesign --verify --deep --strict`, `CFBundleExecutable`/`CFBundleName` = Tagpane; `test-package-app.sh` passes. Remaining old names are intentional/harmless (Keychain identity `iPadMiniMonitor Dev (local)`, bundle ID, queue labels).
- **Links.** `git show spike-encerrado:reports/s07.md` works; tag is annotated; README links to `docs/spike/*` exist.

## Findings

### F1 · should-fix · `test-app-live.sh` still reads the old log (`--live` broken)
`Scripts/tests/test-app-live.sh:15`: `LOG="$ROOT/.local/logs/s07.jsonl"`. After P05 the app writes `session.jsonl` in `~/Library/Logs/Tagpane/` (or `<data-dir>/logs`). Nothing writes `.local/logs`, so the `server-start-failed`, `source-ready`, `pair-failed` checks (lines 61–94) can only fail, and the "no PIN in the log" check passes vacuously on an empty file.
Repro: `grep -rn "local/logs" Sources` is empty; `grep -n LOG= Scripts/tests/test-app-live.sh`. Not run end to end (needs LAN IP and packaged app).
Fix: launch the app with `--data-dir "$TMP"` and read `$TMP/logs/session.jsonl` (also keeps the test out of the real `~/Library`).

### F2 · should-fix · TLS fallback looks only at `server.crt`
`AppPaths.effectiveTLSDirectory` (AppPaths.swift:55) switches to the new directory as soon as `server.crt` exists. If the manual copy from the README is interrupted (crt copied, key not), the app does not fall back to `.local/tls` and fails with `tlsFiles`. A stale certificate also silently shadows a newer legacy one.
Evidence: `Tests/MonitorCoreTests/AppPathsTests.swift`, `partialNewTLSDirectoryStillFallsBackToLegacy`, wrapped in `withKnownIssue` so the suite stays green; it turns red once fixed (then drop the wrapper).
Fix: require both `server.crt` and `server.key`; log which directory was chosen.

### F3 · suggestion · `verify.sh` header over-promises; plan scope not yet there
- Header says no TLS material needed, but `test-package-app.sh` needs `.local/vendor/WebRTC-M158.xcframework.zip`. In a copy without `.local`, 7 checks fail with "zip auditado ausente". Skip with a clear message, or state the prerequisite.
- §5 lists release build, ES5/`jsc`, codesign + hardened-runtime check, launching the app; P03's card only asks green/red, so not a defect. `verify.sh` builds debug, §5 says `-c release`.

### F4 · suggestion · `--data-dir` chmods whatever it is given
`AppPaths.prepare()` (AppPaths.swift:46–52) runs `chmod 0700` on the override even if it already exists and is not ours (`--data-dir ~/Documents`). Only tighten directories the app created, or refuse a non-empty directory without a marker.

### F5 · suggestion · leftovers
- `spike-encerrado` is at `0f2f7bd` (includes P01 and the M1 prototype commits); plan §5 says `f796985`.
- `Package.swift:11` cites `reports/s06-dependencias.md`, which now exists only at the tag.
- README still says "Status S01: sem WebRTC e sem dependências externas." (false) and mixes Portuguese.
- A stale ignored `iPadMiniMonitor.app` sits in the repo root (untracked).

### F6 · suggestion · log rotation is process-local
`StartupLog.lock` serializes threads only; `monitor-serve` and the app sharing one `--data-dir` could rotate the same file concurrently. Not reproduced; low impact.

## Open points
- Fix F1 and F2 before M3 (the bundle-ID change makes the new TLS location the normal path).
- Not covered: live tests (LAN IP/screen permission) and a real GUI launch.

## Files touched by this review
`FINDINGS-RM2.md` (new), `Tests/MonitorCoreTests/AppPathsTests.swift` (+1 test). No production code, no commit.
