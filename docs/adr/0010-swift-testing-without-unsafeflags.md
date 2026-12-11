# ADR 0010: Swift Testing on Command Line Tools without `unsafeFlags`

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

Only the Command Line Tools are installed (no Xcode). In that setup SwiftPM does not find the Swift Testing `TestingMacros` plugin and `swift test` fails. The spike worked around it with `unsafeFlags(["-plugin-path", <CLT>])` in the test target of `Package.swift`. `unsafeFlags` makes a package unusable as a dependency of another package and hides an environment detail inside the manifest (review R-A, S1).

## Decision

`Package.swift` has no `unsafeFlags`. `Scripts/verify.sh` and `Scripts/soak.sh` detect the CLT-only case and pass `-Xswiftc -plugin-path -Xswiftc <CLT>/usr/lib/swift/host/plugins/testing` on the command line. When a full Xcode is selected, the flag is not added. The README documents that a bare `swift test` on a CLT-only machine needs the same flag.

## Consequences

- The manifest stays clean and consumable; the workaround lives in the scripts.
- Anyone running `swift test` by hand on a CLT-only machine must add the flag, or use `Scripts/verify.sh`.
- Not verified with a full Xcode selected.
