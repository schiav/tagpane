# ADR 0006: Device credential in `localStorage` only (no cookie)

- **Status:** Accepted
- **Date:** 2026-12-10

## Context

ADR 0005 needs the iPad to keep a credential. The first receiver version also wrote a copy in a cookie as a fallback in case `localStorage` did not persist on iOS 12. Gate G-P0 then showed that `localStorage` persists for the home-screen app on iOS 12.5.8 (over 24 h, across a reboot and app switching). A security review (finding M2) showed the cookie was the problem: browsers send cookies to any HTTPS service on the same host, on any port, because cookies do not isolate by port.

## Decision

The credential lives **only** in `localStorage` (`imm.credential`). The cookie fallback was removed. The token leaves the device only inside the `resume` message, after the `Origin` check. Writes are confirmed by reading back before showing "Paired". On each load the receiver expires the legacy `imm_cred` cookie (`Max-Age=0`, same attributes) to clean devices that had it.

## Consequences

- If iOS clears `localStorage` (Safari data cleanup, low storage) the iPad goes back to "Pair" and needs a new PIN pairing. This costs convenience only; it grants no access.
- No cross-site WebSocket hijack surface through ambient cookies.
- Partially revises the credential storage part of ADR 0005.
