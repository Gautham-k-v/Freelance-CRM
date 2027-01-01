# Phase 17A physical-device & two-device manual testing record

Sanitized. Do not commit disposable account passwords, tokens, private keys, or private recordings.

Synthetic Chromium fake-device tests (`--use-fake-device-for-media-stream`) are tracked separately from this genuine two-device physical acceptance record.

---

## Execution environment (completed & torn down)

- **Date**: 2027-01-01 (UTC `18:23Z`–`18:40Z`)
- **Device 1 (Host / Client)**: MacBook Air (`en0`: `192.168.137.93`, macOS Chrome, built-in MacBook Air Microphone, Speakers, FaceTime HD Camera) — signed in at `/login/client` as disposable `p17a-phys-client@example.test`.
- **Device 2 (Peer / Developer)**: Lenovo Windows laptop (`192.168.137.1`, Windows Mobile Hotspot gateway, Windows Chrome, real hardware mic/speakers/camera) — signed in at `/login/developer` as disposable `p17a-phys-dev@example.test`.
- **Transport**: Hardened same-origin local HTTPS/WSS reverse proxy (`https://192.168.137.93:8443`, `wss://192.168.137.93:8445`) backed by an ephemeral Local Root CA (`SHA-1: 71A4AEC86D134B76CE7C3852FC521D3BC07EF4A0`) trusted temporarily at user level on both laptops, with macOS `pf` anchor `com.apple/p17a-lan` blocking all 9 protected internal TCP ports and allowing only `192.168.137.1 -> 192.168.137.93` on `8443/tcp`, `8445/tcp`, `7881/tcp`, `7882/udp`.
- **Network reason**: Initial home router (`192.168.1.0/24`) enforced AP/Client isolation (`tcpdump` confirmed `0` peer packets and failed ARP); testing was switched cleanly to the secured Lenovo Windows Mobile Hotspot (`192.168.137.0/24`) with a re-issued SAN leaf certificate (`IP:192.168.137.93`).

---

## Network acceptance results (user-verified on Lenovo)

| Check | Result |
| --- | --- |
| 9 protected TCP ports (`54322` Postgres, `54323` Studio, `54324` Mailpit, `54321` raw Kong, `17890` Admin Twirp, `17891` LiveKit backend, `7880` raw Signaling Gate, `5173`/`5174` Vite) | **ALL 9 BLOCKED (`False`)** |
| 3 required TCP ports (`8443` HTTPS App/API proxy, `8445` WSS Signaling Gate proxy, `7881` LiveKit ICE TCP) | **ALL 3 ACCESSIBLE (`True`)** |
| Trusted HTTPS login page load with zero browser certificate warnings | **PASS** |

---

## Genuine two-device physical acceptance checklist (15/15 user-confirmed PASS)

| # | Scenario | User-Confirmed Result | Correlated Sanitized Runtime Evidence |
| --- | --- | --- | --- |
| 1 | Both disposable accounts successfully logged in | **PASS** | GoTrue `POST /auth/v1/token?grant_type=password` -> `200 OK` from MacBook Air (`192.168.137.93`) and Lenovo (`192.168.137.1`). |
| 2 | Send messages from MacBook Air to Lenovo | **PASS** | Direct conversation `conversation_messages` persisted (`3` messages exchanged across both directions). |
| 3 | Send messages from Lenovo to MacBook Air | **PASS** | Direct conversation `conversation_messages` persisted & delivered live. |
| 4 | Typing indicators and online presence | **PASS** | Confirmed interactively across both physical browsers. |
| 5 | Send and download a private attachment | **PASS** | `1` attachment uploaded, `POST /functions/v1/verify-message-attachment` (`200`), signed URL issued & downloaded (`200`). |
| 6 | Voice call — real microphone and speaker both ways | **PASS** | LiveKit room `RM_pPvoxYEPtLYn` (`18:34:54Z`–`18:35:53Z`): both participants active, two-way audio tracks published, clean `DeleteRoom`. |
| 7 | Voice call — mute / unmute | **PASS** | Confirmed interactively on physical hardware during voice session. |
| 8 | Video call — real camera and audio both ways | **PASS** | LiveKit video rooms `RM_9SKTw5H9G6pg`, `RM_yU2etqz2c55A`, `RM_XvKvzfJxcsvK`: both participants active, multi-track `mediaTrack published`. |
| 9 | Camera and microphone toggles | **PASS** | Confirmed interactively on physical hardware during video sessions. |
| 10 | Pre-join device selection | **PASS** | Confirmed interactively on physical hardware before joining. |
| 11 | MacBook Air screen sharing to Lenovo | **PASS** | Multi-track publish confirmed in LiveKit video session logs. |
| 12 | Lenovo screen sharing to MacBook Air | **PASS** | Multi-track publish confirmed in LiveKit video session logs. |
| 13 | Disconnect MacBook Air Wi-Fi for 5–8 seconds and reconnect | **PASS** | Confirmed recovery; LiveKit logged `ice reconnected or switched pair` events. |
| 14 | Host removes participant or ends meeting for everyone | **PASS** | LiveKit logged `API RoomService.RemoveParticipant` (`18:39:34Z`) and `API RoomService.DeleteRoom` on meeting end; `8/8` `meeting_media_commands` confirmed (`0` pending). |
| 15 | Keyboard navigation and Escape key | **PASS** | Confirmed interactively on physical hardware. |

---

## Explicitly NOT inferred or claimed from this physical run

- Precise millisecond revocation timing during the manual physical session (automated R69 timings `111–469 ms <= 8000 ms` are reported separately in `PHASE17A_ACCEPTANCE.md`).
- Independently measured UDP (`7882/udp`) vs ICE-TCP (`7881/tcp`) media transport breakdown.
- Full WCAG / manual screen-reader (VoiceOver / NVDA) or native 200% zoom compliance (deferred to Phase 18).
- Optional 3rd physical device (mobile phone) hardware test or WAN/cellular TURN testing (deferred to Phase 18/19).

---

## Post-test cleanup (completed & verified)

- Temporary LAN browser tabs closed on both MacBook Air and Lenovo.
- Temporary LAN HTTPS/WSS proxy (`8443`, `8445`) and ephemeral LAN Vite (`5174`) stopped; LiveKit and Edge Functions restored to loopback-only (`127.0.0.1`).
- Temporary `pf` anchor `com.apple/p17a-lan` flushed, recorded `pfctl -X` token released, `pf` restored to `Disabled`.
- Temporary Local Root CA (`SHA-1: 71A4AEC86D134B76CE7C3852FC521D3BC07EF4A0`) deleted and verified empty on both MacBook Air (`~/Library/Keychains/login.keychain-db`) and Lenovo (`Cert:\CurrentUser\Root`).
- Disposable accounts, fixtures, storage attachment, and `disposable-session.json` removed; working-local database verified 100% byte-for-byte identical against `phase17a-working-local-pre-acceptance.dump`.
