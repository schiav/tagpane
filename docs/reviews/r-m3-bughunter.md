# R-M3 (bug-hunter): review of P10–P15

Scope: commits `211a1d9..d9c700c` (P10 create-ca, P11 server cert/renewal, P12 hardened runtime,
P13 expiry in the menu, P14 multi-name `ServerIdentity`, P15 bundle ID + migration).
Method: ran everything myself in temp dirs with fictional values (`example-mac.local`, `192.0.2.x`); did not
touch the real CA, keychain, `.local/tls`, the POC or the vault. `Scripts/verify.sh` → `verify: OK`
(Swift: 258 tests in 39 suites, includes my 2 new ones; `test-package-app.sh` 21 ok, `test-create-server-cert.sh` 61 ok).

**Verdict: APPROVED WITH CONDITIONS** (0 blocking, 3 "should fix", 4 suggestions).

## Should fix

### D1 — Migration is skipped if the scripts created the new directory first (P15 × P10/P11)
`AppPaths.migrateLegacyData` (AppPaths.swift, guard `!fm.fileExists(atPath: dataDirectory.path)`).
The plan §3.6 flow runs `create-ca.sh` (writes `…/com.schiav.tagpane/ca`) and `create-server-cert.sh`
(`…/tls`) **before** the first launch of the renamed app. The new dir then exists, migration returns `false`
and the legacy data (pairing/devices, legacy TLS) is never copied; no error, no log.
Repro: test `migratesEvenWhenScriptsAlreadyCreatedTheNewDirectory`
(`Tests/MonitorCoreTests/AppPathsMigrationBugHunterTests.swift`, wrapped in `withKnownIssue`, shows the failed expectation).
Suggestion: decide "already migrated" by a marker file (e.g. `.migrated-from-legacy`) or merge item by item
(copy only entries missing in the new dir).

### D2 — A copy that fails halfway blocks every later attempt
Same function. `copyItem` creates the destination and fails on an unreadable file → partial new dir remains →
next launch: "new dir exists" → no retry, the user silently ends with partial data. Also `main.swift` skips `prepare()`
in that run because `migrateLegacyData()` and `prepare()` share one `do`.
Repro: test `failedCopyDoesNotLeaveAPartialDirectoryThatBlocksRetry` (chmod 000 on one file).
Suggestion: copy to `<new>.migrating`, then `moveItem` atomically; or remove the partial directory on failure; keep
`prepare()` outside the `do` of the migration.

### S1 — `create-server-cert.sh` dies on a pt-BR locale (validity calculation)
Line 99: `date -j -u -f "%b %e %T %Y %Z" "$CA_END"` uses the user's locale for `%b`; OpenSSL prints English
(`Dec 10 …`). Repro: `LC_ALL=pt_BR.UTF-8 Scripts/create-server-cert.sh --ca-dir <ca> --dns example-mac.local --host 192.0.2.5`
→ `date: illegal time format`, exit ≠ 0, even in plan mode, with no `error:` prefix. The owner of this Mac is Brazilian;
Terminal on a pt-BR Mac normally sets `LANG=pt_BR.UTF-8`. Under `LC_ALL=C` it works (all 61 script tests run in `C`/unset, so they miss it).
Suggestion: `LC_ALL=C date -j -u -f …` (or parse with `openssl x509 -checkend`/python). Add a test running with `LC_ALL=pt_BR.UTF-8`.

## Suggestions

### M1 — `create-ca.sh` leaves an orphan key and fails silently if the second step fails
Line 200–204: `genpkey` writes `tagpane-ca.key`; if `req -x509` fails (stderr is `2>/dev/null`, `set -e` exits) there is
**no message**, and the next run says `refusing to overwrite …tagpane-ca.key`, so the user must delete it by hand.
Repro: `OPENSSL=<wrapper that fails on "req">` → rc=1, silent, `ls out` shows only the key, rerun refuses.
Suggestion: generate in `$WORK` and move both files only at the end (or trap-remove on failure) and print an error.

### M2 — `--dns` case handling is inconsistent
`create-server-cert.sh`/`create-ca.sh`: `[[ $DNS == *.local ]]` is case-sensitive, so `EXAMPLE-MAC.LOCAL` → "must end in .local",
while `ServerIdentity.sanitizedMDNSName` accepts `.LOCAL`. Harmless with the default (`scutil` + lowercase `.local`).
Also `a..local` passes the regex (fails later at `openssl verify` with a generic message). Name matching itself is fine:
cert `example-mac.local` under a CA constrained to `Example-Mac.local` verifies, subdomains are permitted by the constraint (expected),
trailing dot and `:port` are rejected by the regex. Low priority: validate labels (`^([A-Za-z0-9-]{1,63}\.)+local$`).

### M3 — Renewal: not atomic after the move; certificate warning only covers the leaf
- `--renew` moves the old files to `backup/<date>[-n]` and only then writes the new ones. Checked: wrong passphrase and empty passphrase
  fail **before** any move (old pair stays, 13 entries unchanged); two/three consecutive renewals create `…-2` correctly; spaces in
  paths work for `--ca-dir`/`--out-dir`. Remaining gap: if the write after the move fails (disk full), the server is left without a pair
  (backup holds it). Minor.
- The menu line (P13) looks at the leaf only and is computed once at startup (`certificateNotAfter`); after `--renew` the line only
  updates on restart (the server also keeps the old cert in memory, so it is consistent). The CA's own expiry (3 years, what the
  iPad trusts) is never warned about; leaf validity shrinks as the CA gets close, so the warning appears eventually. Consider warning on the CA date too.
- The migration copies (does not delete) the legacy directory, so any private key in it now exists twice. Intentional ("never move"); flag for Sentinel / the plan's cleanup step.

### M4 — Passphrase edge cases (checked, OK, for the record)
Empty passphrase: `create-ca` → "at least 8 characters", `create-server-cert` → "empty passphrase"; closed `--pass-fd 9` → clean error;
passphrase without trailing newline works; passphrase never in argv (fd:3) or output.

## What is good (verified)
- Name Constraints enforced both by OpenSSL and Apple's engine (tests' controls are sound: no `-r` ⇒ untrusted, wrong host ⇒ rejected).
- Out-of-constraint SAN (other name, other IP) is refused before publishing; nothing is written to the output dir.
- Validity: `--days 0` and `398` rejected; default `min(397, CA left)`; CA with 10 days left → 10 days. Expiry logic in Swift
  (`CertificateExpiry`) is pure and handles `<= 0`, 0 days and 30.x days sensibly.
- `ServerIdentity`: Host/Origin compared exact except case; scheme case-sensitive; trailing dot, other port and other scheme rejected;
  names sanitized to a single label (+`.local`), lowercased, de-duplicated.
- **DYLD test (K3) does prove the refusal**: it has a control (same app re-signed without runtime **does** load the marker dylib, so the probe works),
  checks the hardened app actually ran (`--version`, rc=0, dyld runs before `main`), and checks that the marker file is absent. Entitlements are
  asserted as exactly `{disable-library-validation: true}`. Limits: ad-hoc signing only (the self-signed identity should behave the same;
  covered by G-P1), and the marker is ad-hoc signed, so the test shows the env var is ignored, not that library validation is off — the latter is
  needed for WebRTC and is checked implicitly by the app running.

## Tests added
`Tests/MonitorCoreTests/AppPathsMigrationBugHunterTests.swift` — 2 tests (D1, D2), using `withKnownIssue` so `verify.sh` stays green;
when the bug is fixed they flag "known issue did not occur": remove the wrapper then. Shell-side findings (S1, M1) were reproduced by hand
(commands above); not added to `Scripts/tests` because I may only write under `Tests/`.

## Forwarded to Sentinel
Duplicated private key after migration (M3), `disable-library-validation` residual risk (§3.8) unchanged by this review.
