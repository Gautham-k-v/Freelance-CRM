# Phase 19 hosted media & communication production requirements

Sanitized. Preserve all existing `P19-PAY-01` through `P19-PAY-08` blockers in `PHASE19_PAYMENT_RELEASE_BLOCKERS.md` without modification.

## Hosted communication & LiveKit media requirements (Phase 19)

| ID | Requirement | Rationale |
| --- | --- | --- |
| `P19-MED-01` | Production TLS (`https://` and `wss://`) with public CA-issued certificates on frontend, Supabase gateway, and signaling gate | Required by browser secure-context rules for `getUserMedia`/`getDisplayMedia` and mixed-content protection on non-loopback origins. |
| `P19-MED-02` | Dedicated hosted LiveKit deployment behind the production signaling gate | Preserve the signaling gate as the sole client media admission path; never expose LiveKit Admin Twirp or internal HTTP/WS endpoints publicly. |
| `P19-MED-03` | Hosted TURN/TLS relay (port 443/TCP & 5349/TLS) + ICE connectivity across symmetric NAT, corporate firewalls, and cellular networks | Local LAN testing verifies direct ICE only; real WAN/mobile users require authenticated short-lived TURN credentials. |
| `P19-MED-04` | Managed production supervision for media reconciler, media watchdog, and fail-closed admission hold | Carry forward the R69 `ENFORCED_BOUND_MS = 8000` conditional architecture (or a formally approved hosted timing contract) with isolated health alerts and automatic restart hold. |
| `P19-MED-05` | Production `ALLOWED_ORIGINS`, webhook signature secret rotation, and strict LiveKit API key rotation | Prevent cross-origin token issuance and forged LiveKit webhook delivery in production. |
| `P19-MED-06` | Asynchronous attachment malware scanning pipeline before marking private chat attachments downloadable | Local implementation validates file size, MIME, magic bytes, private bucket ACL, and signed URLs, and explicitly does NOT claim malware scanning. |
| `P19-MED-07` | Authenticated production email provider for communication/meeting notifications & reminders (replacing Mailpit) | Preserve privacy-safe notification templates (no raw private message bodies in email) and deduplication guarantees. |
| `P19-MED-08` | Real WAN/cellular network interruption, packet-loss, and multi-region latency acceptance testing | Local verification covers controlled offline recovery and trusted LAN only. |
