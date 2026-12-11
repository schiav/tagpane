# ADR 0004: Address the host by its mDNS `.local` name

- **Status:** Accepted
- **Date:** 2026-12-09

## Context

A web origin is scheme + host + port. The home-screen icon and `localStorage` (where the credential lives, ADR 0006) are bound to the origin. With an IP in the URL, a DHCP change strands the icon and the stored credential, and regenerating the certificate does not fix that. The spike hard-coded one LAN IP.

## Decision

The origin is `https://<mac-name>.local:<port>`, using the Mac's Bonjour name. The server certificate carries `DNS:<mac-name>.local` plus the current IPv4 in its SAN. If the IP changes, the host rebinds, refreshes the allowed ICE candidates and ends the session with `NETWORK_CHANGED`. The certificate does not need regenerating because the name stays the same. The interface is chosen by a pure, testable function over the default-route path.

Fallback considered: reserve a fixed IP in the router (no code, but the origin stays tied to that IP).

## Consequences

- The iPad must resolve `.local` through mDNS. This was checked on the device in gate G-P0 before implementation; the risk was a slow IPv6 link-local attempt.
- Renaming the Mac changes the origin, so the icon and the pairing are lost and the certificate must be reissued.
- The default network interface is detected automatically; preferences offer a manual IP override.
