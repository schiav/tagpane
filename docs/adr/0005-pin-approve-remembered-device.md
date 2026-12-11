# ADR 0005: Pairing with PIN + approve once, then a remembered device

- **Status:** Accepted
- **Date:** 2026-12-08

## Context

The spike required a 6-digit PIN plus an approval on the Mac on every connection. The product goal is plug and play: open the icon on the iPad and it connects. No authentication would let anyone on the Wi-Fi watch the screen live; approving every connection is not plug and play and lets the wrong device be approved.

## Decision

- First pairing: **PIN + Approve**. The PIN proves the person at the iPad can see the Mac screen; Approve prevents accepting the wrong device. The PIN is shown only after "pair new iPad" and lasts 5 minutes.
- On approval, the Mac creates a `deviceId` (128 bits) and a `token` (256 bits from the system RNG) and sends them once over WSS.
- The Mac stores **only `SHA-256(token)`**, with `deviceId`, a label, timestamps and the last IP, in a `0600` file written atomically. No Keychain: a hash cannot be used to authenticate, and this avoids Keychain prompts with a self-signed identity. A leaked file grants no access.
- Reconnect: the first WebSocket message is `resume {deviceId, token}`. The host compares the hash in constant time and answers `paired` without approval. The same device resuming replaces its stale session (`REPLACED`).
- Revocation from the menu removes the record and closes the socket (`DEVICE_REVOKED`).
- Failed PINs and failed `resume` attempts share one rate limiter (5 per IP or 10 global in 60 s). The token never appears in logs; a test greps for it.

## Consequences

- The residual risk is copying the credential off the iPad, which needs physical access to it.
- Accepted for 1.0: someone already on the LAN can block returning devices for 60 s with about 10 fake `resume` attempts (availability only, no access granted). Re-evaluate if the app is used on untrusted networks.
- The PIN lifetime is measured with a clock that does not advance during Mac sleep; sockets die on sleep anyway, so the impact is a stale PIN staying valid.
- Supersedes the spike's PIN-on-every-connection flow.
