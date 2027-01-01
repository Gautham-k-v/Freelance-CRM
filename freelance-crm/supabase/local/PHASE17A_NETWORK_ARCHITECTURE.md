# Phase 17A two-physical-device local network architecture

Sanitized. Do not commit private keys, certificates, passwords, tokens, or raw media credentials.

**APPROVAL STATUS: DESIGN ONLY — NOT APPLIED.**
Per Phase 17A Section 7, no local CA certificate has been installed, no firewall rule has been changed, no LiveKit or Vite LAN binding has been modified, and no public tunnel has been opened. Operator approval is required before executing the steps below.

---

## 1. Audited current local networking & hardware

- **Host machine**: MacBook Air on trusted LAN (`en0`: `192.168.1.60/24`).
- **Local physical devices detected on MacBook Air**:
  - Microphones: `MacBook Air Microphone` (built-in default), `iPhone Microphone`, `Microsoft Teams Audio` (virtual).
  - Speakers: `MacBook Air Speakers` (built-in default), `Microsoft Teams Audio`.
  - Cameras: `FaceTime HD Camera`, `iPhone Camera`.
- **Installed TLS tools**: `openssl` (`/opt/homebrew/bin/openssl`). `mkcert`, `caddy`, and `nginx` are not installed.
- **Current service bindings**:

| Service | Current Bind | Purpose | LAN Exposure Rule |
| --- | --- | --- | --- |
| Vite dev server | `127.0.0.1:5173` | Frontend SPA | Keep loopback; front with trusted LAN HTTPS reverse proxy |
| Signaling gate (`start-meeting-media-gate.mjs`) | `127.0.0.1:7880` | **Sole authorized client media admission & WebSocket proxy** | Keep loopback; front via HTTPS proxy `/rtc` -> `ws://127.0.0.1:7880` |
| Signaling gate Admin Twirp | `127.0.0.1:17890` | Reconciler/watchdog LiveKit admin API only | **NEVER expose on LAN or internet** |
| LiveKit container HTTP/WS backend | `127.0.0.1:17891 -> 7880/tcp` | Internal backend behind signaling gate | **NEVER bypass gate or expose directly** |
| LiveKit container ICE TCP / UDP media | `127.0.0.1:7881/tcp`, `127.0.0.1:7882/udp` (`node_ip: 127.0.0.1`) | WebRTC RTP/ICE media plane | Must bind LAN `192.168.1.60:7881/tcp` & `192.168.1.60:7882/udp` with `node_ip: 192.168.1.60` for two-device LAN ICE |
| Supabase Kong gateway | `0.0.0.0:54321 -> 8000/tcp` | Auth, REST, Realtime, Storage, Edge Functions | Front via same HTTPS proxy (`/supabase/*` or dedicated HTTPS port) to avoid mixed-content blocks |
| Postgres DB (`54322`), Studio (`54323`), Mailpit (`54324`), Docker API | Local Docker ports | Internal dev infrastructure | **NEVER expose to public internet; restrict to host/loopback** |

---

## 2. Why two physical devices require trusted local HTTPS

1. **Browser secure-context requirement**: Browsers treat `http://127.0.0.1` and `http://localhost` as secure contexts, so single-machine physical media works on the MacBook Air today at `http://127.0.0.1:5173`. However, a **second physical device** (Lenovo laptop or phone) connecting to `http://192.168.1.60:5173` is NOT a secure context — `navigator.mediaDevices.getUserMedia` and `getDisplayMedia` are blocked by browser security policy unless served over **trusted HTTPS**.
2. **Mixed-content & WebSocket TLS**: Once the frontend runs on `https://192.168.1.60:8443`, both Supabase (`https://`) and LiveKit signaling (`wss://`) MUST also use TLS; browsers block `ws://` and `http://` calls from an `https://` page.
3. **No shortcuts**: Disabling browser certificate verification, accepting untrusted certs via insecure flags, or reopening `cloudflared` / temporary public URLs is forbidden.
4. **Signaling-gate preservation**: Client media WebSockets MUST still terminate through `start-meeting-media-gate.mjs` (`127.0.0.1:7880`) so the 65 s restart hold, fail-closed admission check, and R69 `8000 ms` enforcement contract remain 100% intact. LiveKit `:17891` and admin Twirp `:17890` remain loopback-only.
5. **ICE & TURN**: On the same flat LAN (`192.168.1.0/24`), direct LAN UDP (`7882/udp`) and ICE-TCP (`7881/tcp`) with `rtc.node_ip: 192.168.1.60` provide direct ICE connectivity without TURN. (If client isolation is enabled on the Wi-Fi router, LAN device-to-device packets will be dropped by the AP and must be disabled on the router; hosted WAN TURN is deferred to Phase 19.)

---

## 3. Proposed trusted local HTTPS architecture (for operator approval)

All certificates stay strictly outside Git (e.g. `freelance-crm/supabase/local/.certs/`, gitignored, `0600` private keys).

```text
[MacBook Air Browser]  ──┐
[Lenovo Laptop Browser]──┼──► HTTPS/WSS (TLS 1.3, Local Root CA trusted on both devices)
[Optional Phone]       ──┘       │
                                 ▼
              Node TLS Reverse Proxy on 192.168.1.60 (local-only script)
                ├── https://192.168.1.60:8443/*     ──► http://127.0.0.1:5173  (Vite SPA)
                ├── https://192.168.1.60:8444/*     ──► http://127.0.0.1:54321 (Supabase Kong: Auth/REST/RT/Storage/Functions)
                └── wss://192.168.1.60:8445/*       ──► ws://127.0.0.1:7880    (Signaling Gate -> LiveKit :17891)

LiveKit Media Plane (UDP/TCP RTP only):
  192.168.1.60:7881/tcp + 192.168.1.60:7882/udp (rtc.node_ip: 192.168.1.60)

Strictly loopback / NEVER proxied:
  - Signaling Gate Admin Twirp (127.0.0.1:17890)
  - LiveKit internal backend (127.0.0.1:17891)
  - Postgres (54322), Studio (54323), Mailpit (54324), Docker socket
```

### Exact configuration changes required ONLY after operator approval

1. **Generate private local Root CA & leaf certificate** using `openssl` (SAN: `IP:192.168.1.60`, `IP:127.0.0.1`, `DNS:localhost`) in `freelance-crm/supabase/local/.certs/` (excluded from Git).
2. **Trust the local Root CA (`local-ca.crt` only — never copy the CA private key)** on:
   - MacBook Air (macOS Keychain → Always Trust)
   - Lenovo laptop (Windows Trusted Root Certification Authorities / Linux CA store / browser cert store)
   - Optional phone (iOS Profile + Certificate Trust Settings / Android User CA).
3. **Run an ephemeral local TLS proxy** on `192.168.1.60` ports `8443` (Vite), `8444` (Supabase Kong), `8445` (Signaling Gate `127.0.0.1:7880`), preserving `Host`/`X-Forwarded-Proto` and WebSocket upgrade headers.
4. **Update local-only runtime env (temporary for testing, then revert)**:
   - `ALLOWED_ORIGINS` in `freelance-crm/supabase/functions/.env.local`: add `https://192.168.1.60:8443`.
   - `LIVEKIT_WS_URL` in `freelance-crm/supabase/functions/.env.local`: `wss://192.168.1.60:8445`.
   - `VITE_SUPABASE_URL` / `VITE_LIVEKIT_URL` for the LAN Vite session: `https://192.168.1.60:8444` and `wss://192.168.1.60:8445`.
   - LiveKit local container config (`livekit.local.yaml`): set `rtc.node_ip: 192.168.1.60` and publish `192.168.1.60:7881:7881/tcp` and `192.168.1.60:7882:7882/udp` (while keeping `127.0.0.1:17891:7880/tcp` loopback-only!).
5. **macOS Firewall**: Allow incoming LAN connections on `8443/tcp`, `8444/tcp`, `8445/tcp`, `7881/tcp`, `7882/udp` ONLY while the local test session is active; tear down the TLS proxy and revert LiveKit/env to `127.0.0.1` immediately after acceptance completes.

---

## 4. Operator approval checklist

Please confirm before we execute any networking/certificate changes:

- [ ] Approve generating an ephemeral local Root CA + SAN certificate for `192.168.1.60` in gitignored `freelance-crm/supabase/local/.certs/`
- [ ] Approve trusting the public CA cert (`local-ca.crt`) on your MacBook Air and Lenovo laptop (and phone if testing mobile)
- [ ] Approve starting the local TLS proxy (`8443`/`8444`/`8445`) and temporarily binding LiveKit ICE media (`7881/tcp`, `7882/udp`) to `192.168.1.60` while keeping Admin Twirp (`:17890`), LiveKit backend (`:17891`), DB, Studio, and Mailpit strictly local
- [ ] Confirm both devices are on the same trusted Wi-Fi LAN (`192.168.1.0/24`) without AP client isolation
