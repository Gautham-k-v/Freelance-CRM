# Phase 17A two-physical-device local network architecture & teardown record

Sanitized. Do not commit private keys, certificates, passwords, tokens, or raw media credentials.

**STATUS: EXECUTED WITH OPERATOR APPROVAL FOR PHYSICAL ACCEPTANCE AND FULLY REVERTED TO ORIGINAL LOOPBACK-ONLY STATE.**

---

## 1. Ephemeral architecture used for two-device physical acceptance

Because the initial home Wi-Fi router (`192.168.1.0/24`) enforced AP/Client isolation (blocking L2 peer ARP and TCP packets between laptops), two-device physical acceptance ran over the **Lenovo Windows Mobile Hotspot (`192.168.137.0/24`)**:

- **Host (MacBook Air)**: `192.168.137.93`
- **Peer / Hotspot Gateway (Lenovo Windows laptop)**: `192.168.137.1`
- **Certificate trust**: Ephemeral Local Root CA (`CN=Freelance-CRM Local Acceptance Root CA (192.168.1.60)`, `SHA-1: 71A4AEC86D134B76CE7C3852FC521D3BC07EF4A0`, `SHA-256: 4B:BF:23:0F:D1:A4:CB:93:34:58:84:D4:6D:39:DD:0A:B0:3E:ED:39:F5:C1:39:0B:7B:B5:E3:77:98:E7:64:CF`) stored solely in gitignored `freelance-crm/supabase/local/.backups/p17a-lan/certs/` (`0600` private keys), with a 7-day leaf certificate issued for `SAN: IP:192.168.137.93, IP:127.0.0.1, DNS:localhost`.
- **Hardened same-origin HTTPS/WSS reverse proxy (`lan-tls-proxy.mjs`, strict source-IP allowlist `192.168.137.1` + host loopback)**:
  - `https://192.168.137.93:8443` → same-origin router:
    - `/auth/v1/*` (blocking `/auth/v1/admin/*` with `403`), `/rest/v1/*`, `/realtime/v1/*`, `/storage/v1/*` → `127.0.0.1:54321` (Supabase Kong)
    - `/functions/v1/{issue-meeting-token,verify-message-attachment,reconcile-meeting-media}` → `127.0.0.1:54321` (all other Edge Functions blocked with `403`)
    - all other SPA routes → `127.0.0.1:5174` (ephemeral LAN Vite server; original `127.0.0.1:5173` untouched)
  - `wss://192.168.137.93:8445` → `127.0.0.1:7880` (LiveKit Signaling Gate, blocking `/twirp/*` with `403`; R69 enforcement preserved)
- **LiveKit ICE media**: Temporarily bound to `192.168.137.93:7881/tcp` and `192.168.137.93:7882/udp` (`rtc.node_ip: 192.168.137.93`) while keeping LiveKit backend (`127.0.0.1:17891`) and Admin Twirp (`127.0.0.1:17890`) strictly loopback-only.
- **macOS `pf` anchor (`com.apple/p17a-lan`)**: Blocked all 9 protected internal ports (`54322`, `54323`, `54324`, `54321`, `17890`, `17891`, `7880`, `5173`, `5174`) on `en0` and permitted only `192.168.137.1 -> 192.168.137.93` on `8443/tcp`, `8445/tcp`, `7881/tcp`, `7882/udp`. Verified on Lenovo: `9/9` protected TCP ports `False`, `3/3` required TCP ports `True`.

---

## 2. Verified post-test restoration & wildcard-binding audit

All temporary LAN exposure has been closed and verified:

| Service | Post-Cleanup Bind | Status |
| --- | --- | --- |
| Temporary TLS proxy (`8443`, `8445`) | **Stopped / Not listening** | Closed |
| Ephemeral LAN Vite (`5174`) | **Stopped / Not listening** | Closed |
| Original Vite dev server | `127.0.0.1:5173` | Loopback-only (`200`) |
| Signaling Gate (`start-meeting-media-gate.mjs`) | `127.0.0.1:7880` | Loopback-only (`200`, Twirp blocked `401`) |
| Signaling Gate Admin Twirp | `127.0.0.1:17890` | Loopback-only (`/rtc` blocked `503`) |
| LiveKit container backend | `127.0.0.1:17891 -> 7880/tcp` | Loopback-only (`200`) |
| LiveKit container ICE media (`livekit.local.yaml`, `node_ip: 127.0.0.1`) | `127.0.0.1:7881/tcp`, `127.0.0.1:7882/udp` | Loopback-only |
| Edge Runtime (`supabase functions serve`) | Restored to original `supabase/functions/.env.local` | Original loopback config |
| macOS `pf` temporary anchor (`com.apple/p17a-lan`) | Flushed via `restore-pf.sh`; `pfctl -X` token released (`pf-enable-token.txt` removed) | Restored to original pre-acceptance `Status: Disabled` |
| macOS Application Firewall (`socketfilterfw`) | Preserved unchanged | `Firewall is enabled. (State = 1)` |
| Temporary Local Root CA (`SHA-1: 71A4AEC86D134B76CE7C3852FC521D3BC07EF4A0`) | Deleted from macOS `login.keychain-db` and Lenovo `Cert:\CurrentUser\Root` | Verified empty on both devices |

### Residual local network exposure & mitigation (default Supabase CLI Docker ports `54321–54324`)
Standard local Supabase CLI containers (`supabase_kong`, `supabase_db`, `supabase_studio`, `supabase_inbucket`) remain wildcard-bound (`0.0.0.0` / `[::]`) on ports `54321`, `54322`, `54323`, and `54324`, matching the exact pre-acceptance local development baseline (`Up 6 days`). No persistent firewall or Supabase configuration was silently modified.

- **Risk boundary:** Home Wi-Fi must **not** be classified as guaranteed safe solely because earlier peer-to-peer connectivity failed on the router (router AP/Client isolation behavior is an external network setting that can change, vary by band/SSID, or fail open). Any device able to reach the MacBook Air on the active LAN could attempt to reach wildcard-bound ports `54321–54324` unless blocked at the host or stopped.
- **Mitigations (operator-controlled):**
  1. Stop the local Supabase stack (`supabase stop`) whenever local development is inactive or before joining shared/untrusted Wi-Fi networks.
  2. Keep macOS Application Firewall enabled (`State = 1`), and if persistent host-level blocking of `54321–54324` on `en0` or loopback-only Docker port rebinding is desired, apply it only under explicit operator/administrator approval.
  3. Temporary Phase 17A exposure (`8443`, `8445`, `5174`, `192.168.137.93:7881/7882`) and the temporary Local Root CA (`SHA-1: 71A4AEC86D134B76CE7C3852FC521D3BC07EF4A0`) remain completely removed from both devices.

---

## 3. Hosted production architecture (separate — Phase 19)

Local hotspot/LAN acceptance does **not** constitute hosted production networking readiness. Phase 19 production deployment requires managed TLS/DNS, hosted LiveKit Cloud or dedicated SFU + TURN relay for WAN/cellular NAT traversal, hosted Supabase Edge Functions with production secrets/origins, and production firewall/WAF hardening.
