# ADR 0001: Native Swift sender instead of Electron

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

The proof of concept was an Electron app (Electron → WebRTC/H.264 → Safari on an iPad mini 3, iOS 12.5.8). The project wanted a lighter menu-bar sender and needed to know whether a native rewrite (ScreenCaptureKit, VideoToolbox through libwebrtc, AppKit) was worth it. The condition was a spike that had to prove capture → H.264 → Safari 12, with build and tests using only the Command Line Tools (no Xcode). Electron stayed as plan B.

## Decision

The Mac sender is a native Swift app (SwiftPM, AppKit menu bar, SwiftUI preferences). The spike passed its hypotheses (HS1–HS7) and no stop criterion fired, so Electron is dropped.

Efficiency measured in the spike (S09), same scenario for both: a 1024×768 virtual display animated by a separate process, streamed to the iPad for 5 minutes, `ps` sampled every 5 s over the whole process tree:

| | Swift | Electron POC | Ratio |
|---|---|---|---|
| CPU % (median) | 4.9 | 35.0 | ~7× less |
| RSS MB (median) | ~119 | ~467 | ~4× less |
| Receiver fps (median) | 29.2 | 29.2 | same |

Rust was considered and rejected: the app is almost all Apple frameworks (capture, hardware encoding, menu bar), so Rust would need community bindings and `unsafe` FFI, and H.264 interoperability of Rust WebRTC stacks with Safari 12 was unproven.

## Consequences

- One run per side, no confidence interval; battery, GPU and heat were not measured. The numbers are indicative for this scenario only.
- A third-party prebuilt libwebrtc binary (`stasel/WebRTC`) enters the supply chain. It is pinned by SHA-256 and checked by `Scripts/package_app.sh` (see ADR 0008).
- A stable signing identity is needed so the Screen Recording permission survives rebuilds (verified in the spike, HS2).
- Source: `docs/spike/resultado-spike.md` §3 and `docs/spike/s09-eficiencia.md`.
