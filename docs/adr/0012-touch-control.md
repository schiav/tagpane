# ADR 0012: Touch control from the iPad

- **Status:** Accepted
- **Date:** 2026-12-29

## Context

Touch was left out of 1.0 because it turns a one-way video product into one with an input channel: whoever holds an allowed iPad can act on the Mac. A trial on the iPad mini 3 (iOS 12.5.8) showed that clicking and scrolling from the iPad work.

## Decision

- **Transport:** an `input` message on the existing signalling WebSocket, not a WebRTC data channel. That socket is already encrypted, authenticated, tied to the session and rate-limited, and works with Safari 12; a data channel would add SDP and ICE surface.
- **Events:** mouse move, left and right click and pixel scrolling, posted with `CGEvent`. They need the Accessibility permission (ADR 0009).
- **Permission:** per remembered device, off by default, changed only from the Mac menu (Devices > device > Allow touch control). It is stored with the device record.
- **Scope:** the receiver sends positions as fractions of the video image and the host maps them into the bounds of the iPad's display. Tagpane's own menu, alerts and windows refuse gestures, so an allowed iPad cannot use them to approve another device or change a permission.
- **Limits:** a separate budget of 60 `input` messages per second (excess is dropped) for the streaming session of a device that has, or had in that session, the permission; everyone else stays under the signalling limit of 10 per second. Above 1,000 per second the connection is closed for any device, and at most 30 gestures wait in the injector.

## Consequences

- An allowed iPad, whoever holds it, or whoever steals its token can click anything shown on that display, including System Settings and windows dragged there ([`security.md`](../security.md)).
- No window dragging, text selection, keyboard or multi-touch on the Mac. Tagpane sends no keys, but clicks alone can turn on the macOS Accessibility Keyboard from System Settings and type with it.
- While Tagpane's menu is open, a tap or right click only closes it (`cancelTracking`, no event is posted), so the user is not stuck until someone reaches the Mac's mouse. Alerts stay open and need the Mac.
- A click within 40 points of the top of the display drops all gestures for 500 ms, because it may open Tagpane's menu before the guard learns of it.
- Removing Accessibility during a session is only noticed at the next gesture, which is dropped; the iPad is told and the menu check mark stays on.
- The WebSocket runs over TCP, so after a Wi-Fi stall gestures arrive late, in a burst.
- Automated tests use doubles; real `CGEvent` behaviour depends on manual checks on a Mac and an iPad.
