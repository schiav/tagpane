# Architecture Decision Records

Short records (Context, Decision, Consequences) of the decisions that shape Tagpane. Status values: Accepted, Superseded.

| # | Decision | Status | Date |
|---|---|---|---|
| 0001 | [Native Swift sender instead of Electron](0001-native-swift-over-electron.md) | Accepted | 2026-12-08 |
| 0002 | [WebRTC video with H.264 Constrained Baseline](0002-webrtc-h264-constrained-baseline.md) | Accepted | 2026-12-08 |
| 0003 | [ES5 receiver served as-is, no build step](0003-es5-receiver-without-build.md) | Accepted | 2026-12-09 |
| 0004 | [Address the host by its mDNS `.local` name](0004-mdns-local-address.md) | Accepted | 2026-12-09 |
| 0005 | [Pairing with PIN + approve once, then a remembered device](0005-pin-approve-remembered-device.md) | Accepted | 2026-12-08 |
| 0006 | [Device credential in `localStorage` only (no cookie)](0006-credential-in-localstorage-only.md) | Accepted | 2026-12-10 |
| 0007 | [Ephemeral CA, key deleted after issuing](0007-ephemeral-ca.md) | Accepted | 2026-12-09 |
| 0008 | [Hardened runtime with `disable-library-validation`](0008-hardened-runtime-disable-library-validation.md) | Accepted | 2026-12-10 |
| 0009 | [Accessibility permission only on demand](0009-accessibility-on-demand.md) | Accepted | 2026-12-10 |
| 0010 | [Swift Testing on Command Line Tools without `unsafeFlags`](0010-swift-testing-without-unsafeflags.md) | Accepted | 2026-12-10 |
| 0011 | [Localization (en, pt-BR) without Xcode catalogs](0011-localization-without-xcode.md) | Accepted | 2026-12-11 |
| 0012 | [Touch control from the iPad](0012-touch-control.md) | Accepted | 2026-12-29 |

Sources: `docs/plano-produto.md`, `docs/spike/`, `docs/security.md`, `docs/reviews/`. A new ADR takes the next number; a changed decision gets a new ADR and the old one is marked Superseded.
