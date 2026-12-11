# ADR 0003: ES5 receiver served as-is, no build step

- **Status:** Accepted
- **Date:** 2026-12-09

## Context

The receiver is a web page opened as a home-screen app on iOS 12.5.8. A native receiver would need Xcode support for that target, a free signing profile that expires every 7 days, and UIKit instead of SwiftUI, so the web page was kept. Safari 12 does accept much of ES2015–2017, so ES5 is a project choice, not a hard limit.

## Decision

The receiver (`Resources/receiver`) is plain ES5 with no modules, no transpiler and no bundler. The files reach the iPad exactly as they are in the repository. They are tested on the host with JavaScriptCore (`jsc`) scripts, without a browser.

## Consequences

- Zero build step: what the tests run is what the iPad runs, and the dialect is the one validated in the device gates. It also runs untranslated on any old WebKit.
- More verbose code (no arrow functions, classes or modules), and newer APIs need feature checks.
- Re-open only if the receiver grows enough for this to hurt.
- A stale page can stay in memory on the iPad after an update, so the receiver reports its version and the host answers `RECEIVER_OUTDATED` when it differs.
