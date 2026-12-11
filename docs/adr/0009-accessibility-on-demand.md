# ADR 0009: Accessibility permission only on demand ("Trazer janelas")

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

When the iPad disconnects, windows can stay on the virtual 1024×768 display and become unreachable. Moving windows of other apps needs the macOS Accessibility permission, which is powerful and unrelated to the app's main job (capture, which needs Screen Recording). Prompting at launch or polling the permission would add noise and attack surface.

## Decision

The menu item "Trazer janelas para a tela principal" (enabled only while the virtual display is present) is the only user of Accessibility. The permission is requested at first use, from that user action (`AXIsProcessTrustedWithOptions` with the prompt option), never at launch and never by a polling timer. After a 30 s disconnect with windows still on the iPad screen, a notification offers the same action; stopping from the menu does not notify. The window sweep and the mover are behind protocols and tested with doubles, without real AX.

## Consequences

- Users who never need the feature never see the prompt.
- The grant is bound to the signing identity (ADR 0008); a different identity asks again.
- Real AX behaviour is not covered by automated tests; it depends on manual checks on a Mac.
