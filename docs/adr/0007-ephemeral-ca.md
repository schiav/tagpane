# ADR 0007: Ephemeral CA, key deleted after issuing

- **Status:** Accepted
- **Date:** 2026-12-09

## Context

The iPad must trust the host's HTTPS/WSS certificate, so a local CA certificate is installed on it. The original plan restricted that CA with X.509 Name Constraints (only the `.local` name and the LAN /24) so a leaked CA key could not impersonate other sites. Canary test G-P1 on iOS 12.5.8: a CA constrained to `canary.invalid` + `10.0.0.0/8` still validated server certificates outside those names, with no warning. **iOS 12 does not enforce Name Constraints declared on the root**, so a CA installed on the iPad is valid for any site.

## Decision

The CA private key exists only during issuance and is deleted right after signing (`Scripts/setup-tls.sh`). There is no persistent CA and no passphrase to keep. The key lives in a private `0700` temp directory removed by a `trap` (also on error, Ctrl-C, TERM and HUP), and each run sweeps orphaned temp directories older than 10 minutes (SIGKILL or power loss skip the `trap`). Renewing means generating a new CA and reinstalling it on the iPad.

Server certificates are RSA 2048/SHA-256, `CA:FALSE`, SAN `DNS` + `IP`, EKU serverAuth, 825 days (the 398-day limit applies to public CAs, not user-installed ones).

The script still adds Name Constraints to the CA because macOS enforces them and they cost nothing, but the real protection on iOS 12 is that the key no longer exists. `Scripts/create-ca.sh --canary` repeats the test on another iOS version.

## Consequences

- Anyone with `server.crt` + `server.key` can impersonate only Tagpane (the leaf is not a CA), for up to 825 days.
- The CA installed on the iPad stays trusted for any site but has no key left to sign with. The leftover risk is a forgotten old CA, so remove it after each renewal.
- After `--renew` the old `server.key` stays valid in a backup directory until it expires; delete it once the iPad uses the new CA.
- Overwriting the key before deleting adds nothing on APFS (copy-on-write), so it is a plain `rm` plus a check that the file is gone.
- Details: `docs/security.md`.
