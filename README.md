# Tagpane

A macOS menu-bar app that turns an old iPad mini into a second monitor over the local network.

Tagpane is named after a little girl who loves playing with product tags.

![An iPad mini 3 on iOS 12 showing the Mac's extended desktop through Tagpane](docs/media/streaming.jpg)

![A stopwatch window dragged from the Mac onto the iPad, still running there](docs/media/demo.gif)

| Pairing with a one-time code | Approve on the Mac | Connection details |
|---|---|---|
| ![Pairing screen on the iPad, with the one-time code](docs/media/pairing.png) | ![The iPad waiting for approval on the Mac](docs/media/approve.png) | ![Diagnostics screen with codec, rate and ICE state](docs/media/diagnostics.png) |

*Screenshots from a real iPad mini 3 (the UI follows the system language: English or Portuguese); the Mac's host name is masked.*

## What it is, and why

Tagpane captures a physical (dummy HDMI) display on the Mac and streams it to Safari on the iPad as low-latency WebRTC video. The iPad runs a small web page added to the Home Screen; nothing is installed on it. The Mac side is a native Swift app (AppKit, ScreenCaptureKit, SwiftNIO, libwebrtc).

It exists because the target iPad, an **iPad mini 3 stuck on iOS 12.5.8**, cannot run Sidecar or any current "iPad as a display" app. What it does have is Safari 12, which decodes H.264 over WebRTC. The project is built around that constraint: a receiver written in plain ES5, a sender that negotiates only what Safari 12 accepts, and a trust model that works on an OS from 2019.

## Highlights

- **Native Swift, not Electron.** Same scenario and same iPad, 5 minutes of streaming, against the Electron proof of concept ([`docs/spike/s09-eficiencia.md`](docs/spike/s09-eficiencia.md), [ADR 0001](docs/adr/0001-native-swift-over-electron.md)):

  | | Tagpane (Swift) | Electron POC |
  |---|---|---|
  | CPU, median | 4.9 % | 35.0 % |
  | RSS, median | ~119 MB | ~467 MB |
  | Frame rate at the receiver, median | 29.2 fps | 29.2 fps |

  About 7× less CPU and 4× less memory at the same frame rate (1024×768). One scenario on one iPad; it does not measure start-up, long sessions or other hardware.
- **Works on a real iPad mini 3 / iOS 12.5.8.** In the spike gate (three consecutive sessions of 6–8 minutes) video started about 1 s after approval, at a median of 29.2 fps ([`docs/spike/resultado-spike.md`](docs/spike/resultado-spike.md), in Portuguese). Results of the longer soak run are not published in this repository, so no long-session figures are claimed.
- **No Xcode, no build step for the receiver.** Command Line Tools only; the receiver is ES5 served as-is.
- **720 Swift tests** (Swift Testing), receiver tests in JavaScriptCore and offline script tests, all behind one command: `Scripts/verify.sh`.
- **Reviewed.** Independent bug-hunting and security reviews are in [`docs/reviews/`](docs/reviews/); decisions are recorded as [ADRs](docs/adr/README.md).

## How it works

```mermaid
flowchart LR
  D[Dummy HDMI display<br/>1024x768] -->|ScreenCaptureKit| C[Tagpane.app<br/>libwebrtc, H.264 via VideoToolbox]
  C <-->|HTTPS + WSS signalling, port 8443| N[SwiftNIO server]
  C ==>|WebRTC video over the LAN| S[iPad Safari 12<br/>ES5 receiver]
  N -.serves the receiver page.-> S
```

The Mac serves the receiver page and a WebSocket signalling channel over TLS. After a one-time pairing, opening the icon on the iPad starts the session by itself. Details: [`docs/architecture.md`](docs/architecture.md).

## Requirements

- macOS 14 or later with the **Command Line Tools** (`xcode-select --install`). Full Xcode is not needed and was not tested.
- A **dummy HDMI plug (or a second display) set to 1024×768**. Tagpane streams that display; it does not create virtual displays.
- The iPad on the **same Wi-Fi network** as the Mac, with Safari 12 or later.
- The macOS **Screen Recording** permission for Tagpane.
- Network access once, to fetch the audited WebRTC binary (below).

## Build, test, package, install

```sh
git clone <repo-url> tagpane && cd tagpane

# 1. Audited WebRTC binary (pinned release; the scripts check its SHA-256)
mkdir -p .local/vendor
curl -L -o .local/vendor/WebRTC-M159.xcframework.zip \
  https://github.com/stasel/WebRTC/releases/download/159.0.0/WebRTC-M159.xcframework.zip
shasum -a 256 .local/vendor/WebRTC-M159.xcframework.zip
# expected: 34c3be7fbb40818e1f56215d58998811771692c8324d4583a1237ecc6fbaffa7

# 2. Build and run every test (Swift, receiver in jsc, script tests)
Scripts/verify.sh            # ends with "verify: OK"

# 3. TLS material for this Mac (the first call only prints the plan)
Scripts/setup-tls.sh
Scripts/setup-tls.sh --yes

# 4. Package and install into ~/Applications
Scripts/install.sh --build
```

Notes:

- `Scripts/secret-scan.sh` runs [gitleaks](https://github.com/gitleaks/gitleaks) over the tracked files; known test fixtures are listed in `.gitleaksignore`.
- `Scripts/verify.sh` adds the Swift Testing plugin flag by itself on a Command Line Tools-only setup ([ADR 0010](docs/adr/0010-swift-testing-without-unsafeflags.md)). `Scripts/verify.sh --live` also runs the tests that need the TLS material, the LAN address or a packaged app.
- `Scripts/package_app.sh` builds `Tagpane.app` without installing it. Without a stable signing identity it falls back to ad-hoc signing and warns: macOS then forgets the Screen Recording grant after each rebuild. `Scripts/setup_dev_signing.sh` creates a local self-signed identity (without `--yes` it only prints the plan; with it, it writes to your login keychain).
- `Scripts/setup-tls.sh` writes `server.key`, `server.crt` and `tagpane-ca.crt` to `~/Library/Application Support/com.schiav.tagpane/tls/`. `--renew` replaces them and keeps the old files in `tls/backup/<date>/`. Without them the app shows a TLS error in its menu.
- `swift run monitor-serve` is a headless server used as the harness of the live tests. It is not part of the shipped app.

## First pairing

1. AirDrop `tagpane-ca.crt` (from the `tls/` folder above) to the iPad, install the profile and turn on full trust for it (Settings → General → About → Certificate Trust Settings).
2. In Safari on the iPad open `https://<your-mac-name>.local:8443`, then **Share → Add to Home Screen**. Open the new icon: pairing must happen inside the Home Screen app, which has storage separate from Safari.
3. In the Tagpane menu-bar menu choose **Pair new iPad…** (**Parear novo iPad…** in Portuguese). A 6-digit code appears; type it on the iPad.

   The Mac app and the iPad receiver each pick English or Brazilian Portuguese independently (the Mac from its system language list, the iPad from its browser languages), so the two screens can be in different languages.
4. Choose **Approve** (**Aprovar** in Portuguese) in the Mac menu. The iPad stores a credential; from then on, tapping the icon connects with no action on the Mac.

Remembered devices are listed under **Aparelhos** in the menu, where each can be forgotten.

## Touch control

Optional and **off by default**. An allowed iPad can click and scroll on its own display, so read the [security notes](docs/security.md) (in Portuguese) first.

To turn it on, in the Tagpane menu choose **Devices** → the iPad → **Allow touch control** (**Aparelhos** → **Permitir controle por toque**). It needs the macOS **Accessibility** permission: if it is missing, Tagpane asks for it and leaves the option off; grant it in System Settings and choose the option again. Turn it off by unchecking the same item.

| On the iPad | Result |
|---|---|
| Tap (shorter than 0.6 s) | Click; two quick taps on the same spot double-click |
| One-finger drag, at 100 % zoom | Scroll; a flick keeps coasting, and a new touch stops it without clicking |
| Hold still for 0.6 s | Right click |
| Hold a corner for 0.6 s | Opens Tagpane's panel on the iPad (a tap on the video closes it); nothing happens on the Mac |
| Pinch, or drag while zoomed in | Safari zooms and pans; nothing happens on the Mac |

Limitations:

- No window dragging or text selection, no keyboard, no multi-touch gestures on the Mac.
- Tagpane's own menu, alerts and windows ignore the iPad. If the menu is open, a tap only closes it.
- After a click in the top 40 points of the iPad display (the menu bar area), all gestures are ignored for 500 ms.
- If Accessibility is removed during a session, the next gesture is dropped and the iPad stops sending them. After granting it again, uncheck and check the menu item, or reconnect the iPad.
- While the panel or Diagnostics is open, dragging does not scroll and holding does not right-click.

## Data and logs

| What | Where |
|---|---|
| Data (TLS files, remembered devices, monitor identity) | `~/Library/Application Support/com.schiav.tagpane/` (dirs 0700) |
| Logs | `~/Library/Logs/Tagpane/`: `app.jsonl`, `session.jsonl`, `media.jsonl` (files 0600, rotated at 5 MB × 3) |

`--data-dir <path>` overrides both: data in `<path>`, logs in `<path>/logs`.

## Security in five lines

- Everything runs over HTTPS/WSS with a certificate from a CA that exists only while it signs: the CA key is deleted right after issuing, barring a crash or power loss mid-run ([ADR 0007](docs/adr/0007-ephemeral-ca.md)), because iOS 12 ignores Name Constraints.
- First pairing needs a PIN shown on the Mac plus an explicit approval; the Mac stores only a SHA-256 hash of the device token ([ADR 0005](docs/adr/0005-pin-approve-remembered-device.md)).
- Failed PINs and resumes are rate-limited per IP; the server answers a closed set of routes and checks `Host` and `Origin`.
- Hardened runtime is on, with one documented exception (`disable-library-validation`) for the WebRTC framework ([ADR 0008](docs/adr/0008-hardened-runtime-disable-library-validation.md)); Accessibility is requested only when you ask to move windows or allow touch control ([ADR 0009](docs/adr/0009-accessibility-on-demand.md), [ADR 0012](docs/adr/0012-touch-control.md)).
- Logs never contain the PIN, tokens or user agents. Full analysis (in Portuguese): [`docs/security.md`](docs/security.md).

## Known limitations

- Tested only with one iPad mini 3 on iOS 12.5.8, one Mac and one dummy display at 1024×768. Other hardware is unverified.
- One active session at a time.
- Not notarized. It is signed locally (ad-hoc or a self-signed identity), so it is meant to be built from source.
- Renewing the certificate means installing the new CA on the iPad again and removing the old one.
- Log rotation is process-local: do not run the app and `monitor-serve` on the same `--data-dir`.
- `docs/spike/`, `docs/reviews/`, `docs/security.md` and `docs/plano-produto.md` are working records written in Portuguese.

## Repository layout

```
Sources/
  MonitorCore/    pure logic: protocol, pairing, session state machine, config, SDP checks
  MonitorNet/     SwiftNIO HTTPS/WSS server
  MonitorMedia/   ScreenCaptureKit capture, libwebrtc pipeline and peer session
  MonitorHost/    orchestration: HostController, device store, power/network watchers
  Tagpane/        the menu-bar app (AppKit)
  monitor-serve/  headless server for live tests
Resources/receiver/   the ES5 receiver page served to the iPad
Tests/                Swift Testing targets + receiver tests (jsc)
Scripts/              verify, TLS, packaging, install, soak, script tests
docs/                 architecture, ADRs, security notes, reviews, spike archive
```

## Built with an AI agent team

Tagpane was planned, written and reviewed by a small team of AI agents coordinated through a Kanban board, with a human owner who sets scope and passes the gates that need a real iPad. An Architect plans and writes the cards, Coders implement them, a Bug Hunter attacks each milestone with failing tests, and a Sentinel does the security review. Their written reviews are in [`docs/reviews/`](docs/reviews/).

## License

See [`LICENSE`](LICENSE). Third-party components and their licenses are listed in [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md).
