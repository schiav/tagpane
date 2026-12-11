# ADR 0002: WebRTC video with H.264 Constrained Baseline

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

The receiver is Safari 12 on iOS 12.5.8. Its WebRTC stack decodes H.264, but not necessarily the newer profiles libwebrtc may prefer. The libwebrtc build uses a VideoToolbox hardware encoder, and its default codec list puts a High-profile entry (`640c1f`) ahead of Constrained Baseline (`42e01f`).

## Decision

Video is sent over WebRTC with H.264 **Constrained Baseline**, `profile-level-id=42e01f`, `packetization-mode=1`. The sender pins the codec with `setCodecPreferences`, and the remote SDP is validated before use. The encoder is VideoToolbox (no OpenH264 in the binary).

Verified on the real device in spike gate G-S2: three consecutive sessions of 6–8 minutes, streaming within about 1 s after approval, median 29.2 fps at 1024×768.

## Consequences

- `setCodecPreferences` is the deprecated `void` variant in the Swift import (the `error:` variant is not imported). It works and leaves a deprecation warning; revisit on the next WebRTC update.
- The first seconds can look soft while WebRTC ramps up bandwidth. The bitrate ceiling is a tunable, not a fixed property.
- A WebRTC version bump needs a new supply-chain review and a new device gate.
- Remote SDP is untrusted input: a malformed answer once crashed the host (found in review, fixed, fuzzed). Keep tests against real peer output, not only synthetic SDP.
