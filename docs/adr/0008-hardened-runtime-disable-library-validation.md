# ADR 0008: Hardened runtime with `disable-library-validation`

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

The spike build had no hardened runtime (`flags=0x0`) and no entitlements, so another process of the same user could inject a dylib with `DYLD_INSERT_LIBRARIES` and inherit the Screen Recording permission (review R-B, M1). But `WebRTC.framework` comes from a third party and carries no Team ID, and the app is signed with a self-made local identity, so library validation would refuse to load it.

## Decision

`Scripts/package_app.sh` signs the framework and the app with `--options runtime` and the same stable identity. `Resources/Tagpane.entitlements` holds exactly one entitlement: `com.apple.security.cs.disable-library-validation`. `allow-dyld-environment-variables` is deliberately absent, so dyld ignores `DYLD_*` and `DYLD_INSERT_LIBRARIES` is blocked. The packaging step also requires the audited WebRTC zip, compares the embedded framework against it, and fails otherwise.

## Consequences

- With library validation off, a dylib written into the bundle would load, and the app also holds Screen Recording and Accessibility (ADR 0009). Exploiting this needs write access to the bundle, so install `Tagpane.app` in a folder other users cannot write to (for example a per-user Applications folder).
- Permissions are bound to the code-signing requirement: always re-sign with the same stable identity. An ad-hoc re-sign drops the grant instead of widening it.
- Keep the entitlement set minimal; adding one needs its own ADR.
