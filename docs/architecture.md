# Architecture

Tagpane has two halves: a native Swift **host** on the Mac (capture, WebRTC, HTTPS/WSS server, menu-bar UI) and an ES5 **receiver** page that Safari 12 on the iPad loads from the host. This document describes how they fit together. Decisions and their trade-offs are in the [ADRs](adr/README.md).

## SwiftPM targets

```mermaid
flowchart TD
  Tagpane[Tagpane<br/>menu-bar app] --> Host[MonitorHost]
  Tagpane --> Core
  Tagpane --> Media
  Host[MonitorHost<br/>orchestration] --> Core[MonitorCore<br/>pure logic]
  Host --> Media[MonitorMedia<br/>capture + libwebrtc]
  Host --> Net[MonitorNet<br/>HTTPS/WSS server]
  Media --> Core
  Net --> Core
  Serve[monitor-serve<br/>headless harness] --> Core
  Serve --> Net
```

| Target | Role | Notes |
|---|---|---|
| `MonitorCore` | Wire protocol and parser, pairing (PIN, limits), device registry, session state machine, config validation, SDP checks, bitrate policy, display choice, log lines | No I/O frameworks, Swift 6. Most of the unit tests live here. |
| `MonitorNet` | SwiftNIO + NIOSSL server: static receiver files, `/healthz`, WebSocket upgrade | Closed route table; `Host`/`Origin` checks; per-IP limits. |
| `MonitorMedia` | ScreenCaptureKit capture, frame pipeline, libwebrtc peer connection | The only target that touches libwebrtc's non-`Sendable` Objective-C types, so it stays in Swift 5 language mode; the rest is Swift 6. |
| `MonitorHost` | `HostController` wires the server, the session controller and the media engine behind small protocols; device store, power and network observers, window mover | Protocols make the controller testable with fakes. |
| `Tagpane` | AppKit menu-bar app and Preferences windows | Thin: presentation logic lives in `MonitorCore`/`MonitorHost`. |
| `monitor-serve` | Headless server used by the live tests | Development tool; the app does not depend on it. |

Dependencies are pinned to exact versions in `Package.swift`: libwebrtc (M159 xcframework, supply chain checked by SHA-256 in the packaging scripts), SwiftNIO, swift-nio-ssl, swift-atomics, swift-collections, swift-system. See [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md).

## Addressing and serving

The origin is `https://<mac-name>.local:8443`, using the Mac's Bonjour name; the certificate carries that DNS name and the current IPv4 in its SAN ([ADR 0004](adr/0004-mdns-local-address.md)). If the interface address changes, the host rebinds and ends the session with `NETWORK_CHANGED`. The server serves only the receiver files (`index.html`, CSS, JS, icons) and `/healthz`, and upgrades one WebSocket path for signalling.

The receiver is plain ES5 with no build step, served as it sits in `Resources/receiver/` ([ADR 0003](adr/0003-es5-receiver-without-build.md)). It carries a `RECEIVER_VERSION`; the host compares it with the copy it serves and answers `RECEIVER_OUTDATED` (without spending the PIN) if a Home Screen app still runs an old page, so the receiver reloads once. In the source tree the version is `dev`; `Scripts/package_app.sh` replaces it with a hash of the receiver files in the packaged copy.

## Pairing flow

First pairing uses a PIN plus approval on the Mac; after that the iPad reconnects with a stored credential ([ADR 0005](adr/0005-pin-approve-remembered-device.md), [ADR 0006](adr/0006-credential-in-localstorage-only.md)).

```mermaid
sequenceDiagram
  participant U as User
  participant R as iPad receiver
  participant H as Mac host
  U->>H: menu: pair new iPad
  H-->>U: shows 6-digit PIN (5 min)
  U->>R: types PIN
  R->>H: pair-request {pin, capabilities, remember}
  H-->>U: pending request
  U->>H: Approve
  H-->>R: paired
  H-->>R: credential {deviceId, token} (once)
  Note over H: stores only SHA-256(token)
  R->>H: receiver-ready
  H-->>R: offer (SDP)
  R->>H: answer (SDP)
  R->>H: playing {width, height}
  loop every few seconds
    R->>H: stats {fps, kbps, ...}
  end
  Note over R,H: later visits: resume {deviceId, token} replaces pair-request, no approval
```

Failed PINs and failed `resume` attempts share one rate limiter. Revoking a device from the menu removes its record and closes its socket (`DEVICE_REVOKED`). A device that resumes while a stale session exists replaces it (`REPLACED`).

## Media pipeline

```mermaid
flowchart LR
  A[ScreenCaptureKit<br/>SCStream, NV12 frames] --> B[VideoPipeline<br/>RTCCVPixelBuffer, no copy]
  B --> C[RTCVideoSource]
  C --> D[libwebrtc encoder<br/>VideoToolbox H.264<br/>Constrained Baseline 42e01f]
  D -->|RTP over UDP, LAN| E[Safari 12<br/>video element]
  F[repeat timer] -.resends last frame.-> B
```

- **Capture.** One `SCStream` on the dummy display, chosen by fixed criteria (not main, external, 1024×768 at scale 1, not overlapping the main display) rather than by name. The identity of the chosen display is remembered, so the resolution fix can be offered for that screen when other externals are connected.
- **No copy.** The `CVPixelBuffer` from ScreenCaptureKit is wrapped, not copied, and the VideoToolbox encoder reads it directly.
- **Static screens.** ScreenCaptureKit only delivers frames when the screen changes, so a timer re-sends the last frame when none arrives for a second to keep the iPad from going black.
- **Codec.** H.264 Constrained Baseline, `packetization-mode=1`, pinned with `setCodecPreferences`; the remote SDP is validated and its ICE candidates are filtered to the host's /24 ([ADR 0002](adr/0002-webrtc-h264-constrained-baseline.md)).
- **Bitrate.** A bandwidth-estimator configuration and a small `BitratePolicy` raise the starting bitrate so the first seconds are not blurry.
- **Health.** A `SessionWatchdog` combines ICE state and receiver stats to end a stalled session instead of leaving a black screen.

## Session state machine

The `SessionController` in `MonitorCore` owns the state behind a lock; side effects (send, close, log, notify) run after the lock is released. A clock tick from the UI (about every 250 ms) drives the timeouts.

```mermaid
stateDiagram-v2
  [*] --> IDLE
  IDLE --> SOURCE_READY: display source available,<br/>host waits for an iPad
  SOURCE_READY --> NEGOTIATING: PIN approved or<br/>remembered device resumes
  NEGOTIATING --> STREAMING: receiver reports playing
  NEGOTIATING --> STOPPING: timeout, SDP/ICE failure, stop
  STREAMING --> STOPPING: stop, socket lost, sleep,<br/>network change, revoke, replaced
  STOPPING --> SOURCE_READY: a parked resume takes over
  STOPPING --> IDLE: capture released
```

Every end of a session carries a typed reason (`SignalReason`, for example `USER_STOP`, `CONNECTION_LOST`, `HOST_SLEEP`, `NETWORK_CHANGED`, `ICE_FAILED`), which the receiver maps to a message and a retry policy. Only an authenticated device can get `BUSY`; unauthenticated sockets are limited separately.

## Touch control

Off by default, allowed per device from the Mac menu ([ADR 0012](adr/0012-touch-control.md)). The gestures are listed in the [README](../README.md#touch-control).

```
touch.js -> input (WebSocket) -> SessionController.handleInput -> RemoteInputInjector -> CGEvent
```

Both messages carry the protocol version `v`, like the others.

| Message | Direction | Fields |
|---|---|---|
| `input-state` | host → receiver | `enabled`. Sent `true` when an allowed device starts streaming with Accessibility granted; `true` or `false` when the menu choice changes during streaming; `false` when a gesture finds Accessibility removed. |
| `input` | receiver → host | `sessionId`, `kind` (`tap`, `right-click`, `scroll`), `x`, `y` (0 to 1, fractions of the video image), `dx`, `dy` (display points, at most 2000 in magnitude; zero for clicks). No other fields; at most 256 bytes. |

A well-formed gesture that is not allowed (no permission, not streaming, wrong session) is dropped without an error. The budget is 60 per second, excess dropped, only for the streaming session of a device that has, or had in that session, the permission. Otherwise `input` counts against the signalling limit of 10 messages per second, and exceeding it ends the connection with `RATE_LIMITED`. So does passing 1,000 per second on any device. At most 30 gestures wait in the injector; newer ones are dropped.

The injector maps positions into the current bounds of the iPad's display and works on its own serial queue; queued gestures are discarded when the permission is turned off or the session ends. `OwnUIGuard` refuses every gesture while Tagpane's menu or an alert is open, on any point where the frontmost window is Tagpane's, and when the window list cannot be read. Two taps within 0.5 s and 24 points make a double click. After a click in the top 40 points of the display, all gestures are dropped for 500 ms.

## Ephemeral PKI

`Scripts/setup-tls.sh` creates a CA in a private `0700` temp directory, signs one server certificate (RSA 2048, SHA-256, `CA:FALSE`, SAN `DNS` + `IP`, EKU serverAuth, 825 days), deletes the CA key and writes only `server.key`, `server.crt` and the public `tagpane-ca.crt` to the data directory. The reason: a canary test on iOS 12.5.8 showed that iOS 12 does not enforce Name Constraints declared on a root, so a kept CA key could impersonate any site for that iPad. With no key left, the residual risk is a forgotten old CA on the iPad; renewing means a new CA and reinstalling it ([ADR 0007](adr/0007-ephemeral-ca.md), [`security.md`](security.md)). The app never creates or reads any CA key.

## Logs and data

- Data: `~/Library/Application Support/com.schiav.tagpane/` (`tls/`, the remembered-device file, `monitor.json` with the display's vendor, model and serial); directories `0700`, files `0600`, written atomically.
- Logs: `~/Library/Logs/Tagpane/` with `app.jsonl`, `session.jsonl`, `media.jsonl`, one JSON object per line, rotated at 5 MB × 3.
- Logs carry codes, phases, counters and fps/kbps. They never carry the PIN, tokens or user agents; tests grep for them.
- `--data-dir <path>` moves data to `<path>` and logs to `<path>/logs`.

## Tests

| Layer | Where | What it covers |
|---|---|---|
| Swift Testing | `Tests/Monitor{Core,Net,Media,Host}Tests` | 718 tests: protocol parsing with hostile input, pairing and rate limits, session state machine and races, TLS and routes against a live local server, media engine with a fake peer and real libwebrtc offers, host orchestration with fakes |
| JavaScriptCore | `Tests/receiver/` (run by `Tests/receiver/run.sh`) | The ES5 receiver in a headless `jsc` harness, plus a guard that rejects syntax newer than ES5 |
| Scripts | `Scripts/tests/` | TLS issuing and renewal, packaging (including the WebRTC checksum guards), install, signing identity, soak report, licenses, and a guard that fails if personal data is committed |

Real-device and long-session checks (gates with the iPad) are manual and recorded in the reviews and the spike archive, not in CI.

## `Scripts/verify.sh`

One command that exits non-zero on the first kind of failure it can see: `swift build`, `swift test`, `Tests/receiver/run.sh`, then every offline script test. It needs no network, no Screen Recording permission, no TLS material and no keychain access (script tests use fakes and temp copies), but it does need the audited WebRTC zip in `.local/vendor/`. On a Command Line Tools-only setup it adds `-Xswiftc -plugin-path` for the Swift Testing macro plugin, so `Package.swift` stays free of `unsafeFlags` ([ADR 0010](adr/0010-swift-testing-without-unsafeflags.md)). `--live` adds the tests that need the TLS material, the LAN address or a packaged app.

## Security-relevant choices

- Hardened runtime with `disable-library-validation`, because WebRTC.framework carries no Team ID ([ADR 0008](adr/0008-hardened-runtime-disable-library-validation.md)).
- Accessibility permission is requested only from a user action, never at launch ([ADR 0009](adr/0009-accessibility-on-demand.md)).
- Touch control is off by default, per device, limited to the iPad's display and kept away from Tagpane's own UI ([ADR 0012](adr/0012-touch-control.md)).

## ADR index

[0001 Swift over Electron](adr/0001-native-swift-over-electron.md) · [0002 H.264 Constrained Baseline](adr/0002-webrtc-h264-constrained-baseline.md) · [0003 ES5 receiver](adr/0003-es5-receiver-without-build.md) · [0004 mDNS name](adr/0004-mdns-local-address.md) · [0005 PIN + approve](adr/0005-pin-approve-remembered-device.md) · [0006 credential in localStorage](adr/0006-credential-in-localstorage-only.md) · [0007 ephemeral CA](adr/0007-ephemeral-ca.md) · [0008 hardened runtime](adr/0008-hardened-runtime-disable-library-validation.md) · [0009 Accessibility on demand](adr/0009-accessibility-on-demand.md) · [0010 Swift Testing on CLT](adr/0010-swift-testing-without-unsafeflags.md) · [0011 localization](adr/0011-localization-without-xcode.md) · [0012 touch control](adr/0012-touch-control.md)
