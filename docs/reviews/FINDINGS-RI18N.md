# R-I18N review (bug-hunter)

Scope: `main`, commits `15d3b47` (Mac app) and `fe31e05` (receiver) after `21a8334`.

**Verdict: approved with conditions.** 0 blocking, 1 important, 6 minor. Conditions: I1 (fix or consciously accept) and the visual check in section 4.

## 1. Verified (real runs)

| Check | Result |
|---|---|
| `Scripts/verify.sh` | `verify: OK` |
| `Scripts/tests/test-no-personal-data.sh` | ok, 234 files |
| Receiver jsc suites with my new file | all pass (5 new tests) |
| ES5 | `run.sh` guard ok; my grep for arrows, backticks, let/const, class, `.includes`, `startsWith`, `Object.assign/entries/values`, `padStart`, `?.`, `??` in i18n/ui/main/media: only in comments |
| Mac catalog | 148 `L10nKey` cases = 148 table rows; placeholders equal in both languages |
| Receiver catalog | 125 keys in en and pt-BR, identical sets, none empty; only `cap.app` is unused (M4) |
| Receiver delivery | `/js/i18n.js` in `RouteTable` (`Routes.swift:32`), in `RECEIVER_FILES` of `package_app.sh` (same order), in `ReceiverAndTLSTests`. SHA-256 of every file in `RECEIVER_ORIGIN.txt` matches the tree (recomputed). |
| `receiverVersion` | `'dev'` in source by design; `package_app.sh` replaces it with a hash of the file list, which now includes `i18n.js`. Nothing to fix. |
| `index.html` | order protocol, storage, connection, media, i18n, ui, main; all scripts external, no inline handler or `style=`; CSP unchanged; initial content English, `lang="en"` overwritten by `applyStatic`. |
| Receiver interpolation | single pass; `X$&Y` and `{s}` inside values are not re-expanded. |

Good: production reads the language through `Strings.current` / `IMM.i18n` everywhere (menu, alerts, notification, Settings, first steps, receiver screens, diagnostics); Mac tests do not depend on the machine language; `receiver_flow` boots all real scripts with `navigator.language` set.

## 2. Findings

### Important

**I1. Portuguese label hard-coded and persisted for unknown devices.**
`Sources/MonitorCore/DeviceRegistry.swift:54` (`fallbackLabel = "Dispositivo"`), used at `Session.swift:416` and `DeviceRegistry.swift:177`. For a non-iOS user agent or blank label the device is named "Dispositivo", saved, and shown in the menu (Devices, Forget title, `Forget {0}` VoiceOver label) and in Settings, also for English users. Tests pin the Portuguese word (`SessionResumeTests.swift:244-245`, `DeviceRegistryTests.swift:129`).
Repro: `grep -rn "Dispositivo" Sources Tests`; `SessionController.deviceLabel(userAgent: "curl/8")` returns `"Dispositivo"` in any language.
Fix: store a sentinel/empty value, resolve with a new `L10nKey` (`deviceGeneric`: "Device"/"Dispositivo") at presentation; treat stored `"Dispositivo"` as the sentinel. Not blocking: a real iPad always sends iPad/OS.

### Minor

- **M1.** `Sources/MonitorHost/ConnectedDotImage.swift:14`: `accessibilityDescription = "Conectado"`; VoiceOver speaks Portuguese in the English UI. Use `Strings.current(.connectedNow)`.
- **M2.** `Resources/receiver/js/media.js:91`: `new Error('timeout do ICE gathering')`. Not visible (only `e.code` is used), but Portuguese in the receiver code.
- **M3. Language choice and wording.** (a) Only the first preferred language is read: `["fr","pt-BR"]` gives English while system dialogs (`CFBundleLocalizations`) pick Portuguese; `["en-US","pt-BR"] -> en` is pinned and correct. (b) Mac and iPad choose independently (ADR 0011), so the receiver can name Mac items in the other language ("Tagpane › Pair new iPad…", "Approve"); worth one README sentence. (c) Terms: Mac "PIN" vs receiver "code"; Mac "monitor" vs receiver `lead.hdmi`/`title.busy` "display".
- **M4.** `cap.app` is unused (parity test hides it); `ui.js:373` comment still says "Navegador incompatível".
- **M5.** `Strings.callAsFunction` substitutes `{0}`, `{1}` sequentially, so an argument containing `{1}` is expanded by the next pass. Safe today (`sessionPairRequest`: IP, then the sanitised UA, last); the receiver already does one pass. Do the same on the Mac before the next two-argument template.
- **M6.** `SignalOutbound.publicMessages` (`Protocol.swift:299-320`) still sends Portuguese `message` text; the receiver ignores it (verified), so it is dead text that would mix languages if shown later. `issuePortInUse` says "Close the POC…", a project name end users do not know (pre-existing).

## 3. Hard-coded visible text outside the catalogs

Scanned `Sources/**/*.swift`, `Resources/receiver/js`, `css`, `index.html`. User-visible: `DeviceRegistry.swift:54` (I1), `ConnectedDotImage.swift:14` (M1). Not user-visible: `media.js:91` (M2), `Protocol.swift:299-320` (M6); logs and `monitor-serve` output stay Portuguese by design. `index.html`: only the brand "Tagpane" lacks `data-i18n` (set by `ui.render`). Technical text left on purpose: `RTCPeerConnection (WebRTC)`, `video.srcObject`, the diagnostics `<pre>`, units `s/min/h/fps/Mbps`. No hard-coded English UI text found.

## 4. Length: for the owner's visual check

English is shorter almost everywhere (Mac: only `glyphAsk` and `nothingToBringMessage` exceed 1.3x and +8 chars, neither tight). Receiver buttons are at most 10 characters in English (`Disconnect` 10 vs 11; `Pair again` 10 vs 14). Look at, on the iPad mini:
1. `pin.label` "Code · on the Mac: Tagpane › Pair new iPad…" (43 chars; Portuguese 44): longest caption, check the wrap above the input.
2. `cap.error` "Error · PERMISSION_REQUIRED" (27): English prefix one char longer.
3. `field.ice` "Network (ICE)" (13 vs 10) in the diagnostics grid; `title.connecting` "Connecting to the Mac…" (22 vs 18).
4. `overlay.since` " · {d} ago" with "1 h 05 min ago" in the overlay tag.
5. Mac menu: "Bring windows to the main display", "Approve in Login Items…", "Pairing request from {IP} {user agent}".

## 5. Tests that pass without covering production

None found that skip production code. Small gaps: the flow test's fake DOM has no `querySelectorAll`, so `applyStatic` returns 0 there (static markup is covered by `i18n.test.js` with hand-made nodes plus regex checks on the real `index.html`; confirm in a real browser in the visual check, iPad in Portuguese and in English); `["fr","pt-BR"]` is not pinned (M3).

## 6. Tests added (only under `Tests/`)

`Tests/receiver/i18n_review.test.js`, 5 green tests, run by `Tests/receiver/run.sh` and so by `verify.sh`: every state × host reason code × override × both languages yields no raw key, `undefined`/`null` or unfilled placeholder; English screens and dictionary have no Portuguese accents/words, double spaces or ASCII apostrophes; en/pt length ratio per key stays within 0.4x-1.6x; `setLocale` with `pt_BR`, `en-US`, empty switches the real screens. No Swift tests for I1/M1: they would fail today and break `verify.sh`.
