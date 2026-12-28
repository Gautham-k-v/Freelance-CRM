# Phase 14P infrastructure inventory

Sanitized templates only. Do not record live secrets.

## Local services

| Service | Bind | Purpose |
| --- | --- | --- |
| Vite | `127.0.0.1:5173` | CRM UI |
| Supabase API | `127.0.0.1:54321` | Auth, REST, Realtime, Edge Functions |
| Postgres | local Docker `supabase_db_freelance-crm-local` | Authoritative meeting state |
| LiveKit | `127.0.0.1:7880` signaling, `7881` ICE TCP, UDP media range | Media plane |

LiveKit image pin: `livekit/livekit-server:v1.14.1`.

Local development uses a generated key pair stored only in gitignored files. The official `--dev` pair `devkey` / `secret` is not used for CRM acceptance.

Do not bind LiveKit to `0.0.0.0` for this phase. Do not expose the media server through a public tunnel.

## Required local ports

- TCP 7880: HTTP/WebSocket signaling
- TCP 7881: ICE TCP fallback
- UDP media ports as configured for loopback development

Browser secure context: `http://127.0.0.1` is treated as a secure context for `getUserMedia` in current Chromium. Production requires HTTPS.

## Environment templates

Frontend may receive only the public LiveKit URL, never the API secret.

Edge Functions need:

- `LIVEKIT_URL`
- `LIVEKIT_API_KEY`
- `LIVEKIT_API_SECRET`
- existing Supabase URL, anon key, service role, and `ALLOWED_ORIGINS`

## Production requirements not activated

- Public DNS and trusted TLS for signaling
- TURN/TLS and TURN/UDP for restrictive networks
- Host networking or correctly advertised node IP
- Firewall rules for signaling, ICE TCP, and UDP range
- Secret management outside Git
- Capacity planning from CPU and bandwidth, not from this local test
- Hosted reminder workers remain Phase 15

No paid LiveKit Cloud project is created.

## Failure and recovery

If LiveKit is down, token issuance and room administration fail closed. Meeting metadata remains in Postgres. Pending media commands retry with bounds. After LiveKit restart, reconciliation lists rooms and removes participants whose sessions are revoked or whose meetings are terminal.

If webhook delivery fails, authenticated RPC state remains authoritative; webhooks reconcile attendance and unexpected disconnects.
