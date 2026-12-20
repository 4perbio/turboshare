# Security

## Threat model

TurboShare is meant for **trusted local networks** such as home or office Wi-Fi. Traffic is plain HTTP, because browsers reject self-signed certificates on LAN IPs. Anyone who can sniff the network can read what is transferred.

| Threat | Mitigation |
| --- | --- |
| A stranger on the LAN sends files | One-time 128-bit pairing token from the QR code. Without it every API returns 401. Each token works once and expires after 10 min. |
| A malicious web page in the user's browser calls the API (CSRF) | The `X-TurboShare` header is required, which forces a CORS preflight the server never approves. The cookie is `SameSite=Strict`. |
| DNS rebinding | The `Host` header must be an IP of this machine (or loopback) with the right port. |
| Path traversal and overwrites | `sanitizeFileName` keeps only the last path segment, strips control, reserved, invisible and bidi characters, and renames reserved Windows names. Partial files use server ids, and finished files never overwrite. |
| Disk exhaustion | Declared size plus all reserved bytes plus a 500 MB margin is checked against free space. Uploads can't exceed their declared size. Abandoned uploads are deleted. |
| Memory exhaustion | Every body is streamed or read with a hard cap: text 64 KiB, JSON 4 KiB, chunks 16 MiB. |
| Request floods | Per-session token bucket, plus a cap of 4 active uploads per session. |
| XSS via names or texts | The receiver renders with Flutter `Text` (no HTML). The sender uses `textContent` only, under a strict CSP. |

## Not covered

- Eavesdropping or tampering on the network (no TLS).
- A compromised receiver or sender device.
- Malicious file *contents*. TurboShare saves files as they are and never executes them, so scan untrusted files as you would any download.

## Reporting a vulnerability

Please use [GitHub private vulnerability reporting](../../security/advisories/new) instead of a public issue.
