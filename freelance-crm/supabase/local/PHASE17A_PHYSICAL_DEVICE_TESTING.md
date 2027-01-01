# Phase 17A physical-device & two-device manual testing guide

Sanitized. Do not commit disposable account passwords, tokens, or private recordings.

Synthetic Chromium fake-device tests (`--use-fake-device-for-media-stream`) have already passed locally, **but they do NOT count as physical microphone, physical speaker, physical camera, physical screen-share, or two-physical-device acceptance**.

Use disposable acceptance accounts ONLY. Never reset or reuse the 8 original baseline accounts.

---

## Disposable acceptance accounts (provisioned on operator start; deleted immediately after test)

| Alias | Role | Portal Login URL (Track A / Track B) | Purpose |
| --- | --- | --- | --- |
| `Client Host` | `client` | `/login/client` -> `/portal/messages` | Initiates direct voice/video calls, hosts project/group meetings, admits waiting room, tests host controls & screen share |
| `Dev Guest` | `developer` | `/login/developer` -> `/work/messages` | Receives incoming calls, joins waiting room, verifies physical mic/speaker/camera/screen share on second device |
| `Admin Observer` (optional) | `admin` | `/login/admin` -> `/messages` | Verifies admin sees project chat/meetings and does NOT see private DM/group conversations |

Exact disposable emails and one-time passwords will be generated locally when you approve starting the physical test session and cleaned up immediately afterward.

---

## Track A — Single-device physical media check (MacBook Air, ready immediately without cert changes)

- **URL**: `http://127.0.0.1:5173` (loopback is already a browser secure context).
- **Browser setup**: Open two separate browser profiles or Chrome normal + Chrome Incognito on the MacBook Air (use headphones on one or keep speakers low to avoid acoustic feedback).

### Track A checklist

1. **Physical camera preview (`MeetingPrejoin`)**
   - Sign in as `Client Host` → open project conversation → click **Start meeting**.
   - Confirm camera and microphone stay OFF until you click **Start preview**.
   - Click **Start preview** → grant macOS Chrome camera & microphone permissions → confirm live image from `FaceTime HD Camera` appears.
   - Switch Microphone/Camera dropdowns if multiple devices exist (`MacBook Air Microphone`, `iPhone Microphone`, `FaceTime HD Camera`) → click **Join meeting**.
   - Expected: selected pre-join device is active in `MeetingStage` (DEF-17A-02).
2. **Physical microphone & speaker**
   - Sign in as `Dev Guest` in the second window → join the meeting (host admits from waiting room).
   - Speak into `MacBook Air Microphone` → confirm audible voice through `MacBook Air Speakers` / headphones, and active-speaker outline highlights the speaker.
   - Test **Mute microphone** / **Unmute microphone** and **Device settings** speaker (`audiooutput`) switcher.
3. **Physical camera toggle & track cleanup**
   - Toggle **Turn camera off** → confirm camera LED turns off and avatar placeholder displays.
   - Toggle **Turn camera on** → confirm live video resumes.
   - Click **Leave** / **End meeting** → confirm macOS camera/mic indicator dot in menu bar disappears completely (hardware tracks released).
4. **Physical screen sharing**
   - Re-join video meeting → click **Share screen** → pick a window/tab → confirm presenter layout + thumbnail strip displays live screen content in the second window → click **Stop sharing**.
5. **Permission denied recovery**
   - Block camera/microphone in browser site settings for one tab → start preview / toggle camera or mic → confirm accessible error alert appears cleanly without console errors.

---

## Track B — Two-physical-device LAN acceptance (MacBook Air + Lenovo laptop + optional phone)

**Prerequisite**: Operator approves and activates the trusted local HTTPS architecture in `PHASE17A_NETWORK_ARCHITECTURE.md`.

- **Frontend URL (all devices)**: `https://192.168.1.60:8443`
- **Device 1 (MacBook Air)**: Sign in as `Client Host` (`/login/client` → `/portal/messages`).
- **Device 2 (Lenovo laptop)**: Sign in as `Dev Guest` (`/login/developer` → `/work/messages`).
- **Device 3 (optional mobile phone)**: Sign in as `Dev Guest` or `Client Host` to verify responsive mobile touch layout, camera/mic, and attachment download on real mobile hardware.

### Track B checklist

| Step | Action | Expected Physical Outcome | Pass / Fail / Notes |
| --- | --- | --- | --- |
| B-01 | Verify HTTPS padlock on Lenovo laptop at `https://192.168.1.60:8443` | Trusted TLS certificate, zero browser security warnings | [ ] |
| B-02 | Send direct message & PDF attachment from MacBook Air → Lenovo | Instant real-time delivery on Lenovo; actual PDF downloads cleanly | [ ] |
| B-03 | MacBook Air initiates **Voice call** → Lenovo accepts | Ringing dialog on Lenovo; clear two-way physical voice audio via real microphones and speakers; mute/unmute works on both devices | [ ] |
| B-04 | End voice call → immediately start **Video call** from MacBook Air | Video prejoin has camera enabled (no audio-only lock); both devices see each other's real camera feeds | [ ] |
| B-05 | MacBook Air starts **Project video meeting** (waiting room ON); Lenovo joins | Lenovo enters Waiting Room (no media); MacBook Air clicks **Admit**; both exchange live camera + voice | [ ] |
| B-06 | MacBook Air starts **Screen share** → stops sharing → Lenovo shares screen | Presenter layout renders live remote screen pixels; Stop sharing restores grid | [ ] |
| B-07 | Host controls on MacBook Air: Raise hand (Lenovo), Meeting chat, Lock meeting, Co-host, Remove participant | Live UI updates on both devices; removed Lenovo participant disconnects within `<= 8000 ms` and cannot rejoin | [ ] |
| B-08 | **Genuine network interruption**: Toggle Wi-Fi OFF for 5 s on Lenovo during call/chat, send message from MacBook Air, toggle Wi-Fi ON | Lenovo shows `Reconnecting` → reconnects automatically and recovers missed message | [ ] |
| B-09 | **Hardware track cleanup**: End meeting / close tab on both devices | Camera LED and OS microphone indicator turn off on both MacBook Air and Lenovo | [ ] |
| B-10 | (Optional phone) Open `https://192.168.1.60:8443` on phone | Clean mobile layout, readable controls, attachment download, physical mic/camera | [ ] |
| B-11 | **Post-test teardown** | Delete disposable fixtures, stop local TLS proxy, revert LiveKit/env to `127.0.0.1`, verify baseline fingerprints unchanged | [ ] |
