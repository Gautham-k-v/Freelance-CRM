# Phase 14P requirement-to-evidence matrix

Scoring method, fixed before implementation:

- 80 equally weighted requirements
- Each requirement scores 0, 0.5, or 1
- 0 = absent, 0.5 = partial source or incomplete evidence, 1 = source complete for that requirement
- Source completion = sum / 80
- Runtime, security, design, Git, and hosted readiness are reported separately and do not change these weights
- Optional items are marked; none of the 80 below are optional
- Mandatory security failures block acceptance even if the percentage is high

Fresh baseline at 14P-A: meeting-specific requirements score 0. Reused platform controls score partial or full only where evidence already exists.

| ID | Subphase | Requirement | Baseline | Notes |
| --- | --- | --- | --- | --- |
| R01 | A | Architecture and threat model | 0 | Documents created in 14P-A; scored after commit |
| R02 | A | Pinned LiveKit versions from official sources | 0 | Versions identified; pin lands with infrastructure |
| R03 | B | Normalized meeting schema | 0 | |
| R04 | B | RLS and least-privilege grants | 0 | |
| R05 | B | Controlled lifecycle RPCs | 0 | |
| R06 | B | Legal meeting and call transitions | 0 | |
| R07 | B | Disposable migration and rollback | 0 | |
| R08 | C | Local LiveKit health and loopback bind | 0 | |
| R09 | C | Trusted short-TTL token issuance | 0 | |
| R10 | C | Webhook signature verification and dedupe | 0 | |
| R11 | C | Media-admin outbox and reconciliation | 0 | |
| R12 | D | Direct voice call | 0 | |
| R13 | D | Direct video call | 0 | |
| R14 | D | Incoming, outgoing, accept, decline, cancel | 0 | |
| R15 | D | Busy, missed, timeout, end, duration | 0 | |
| R16 | D | Server timeout and browser-close safety | 0 | |
| R17 | D | Cross-call and multi-device policy | 0 | |
| R18 | D | No automatic media permission | 0 | Existing app does not request media; keep this invariant |
| R19 | E | Project and group meetings | 0 | |
| R20 | E | Grid, active speaker, participant list | 0 | |
| R21 | E | Join, leave, raise hand, reconnect | 0 | |
| R22 | E | Capacity 8 enforcement | 0 | |
| R23 | E | Membership removal affects meetings | 0 | |
| R24 | E | History hidden from new members | 0 | |
| R25 | F | Screen and supported window share | 0 | |
| R26 | F | Device selection and mute/camera toggle | 0 | |
| R27 | F | Host screen-share permission at media server | 0 | |
| R28 | F | Track cleanup and native share stop | 0 | |
| R29 | G | Schedule, edit, cancel | 0 | |
| R30 | G | Time zone and join window | 0 | |
| R31 | G | Invitation accept/decline | 0 | |
| R32 | G | Local reminder generation and dedupe | 0 | |
| R33 | H | Waiting room with no media before admission | 0 | |
| R34 | H | Admit, reject, timeout | 0 | |
| R35 | H | Lock, remove, host transfer, co-host | 0 | |
| R36 | H | End for everyone | 0 | |
| R37 | I | Call and meeting history | 0 | |
| R38 | I | Privacy-safe meeting notifications | 0 | |
| R39 | I | Notification isolation and mute | 0 | |
| R40 | J | SDK connection-quality indicators | 0 | |
| R41 | J | Reconnect with reauthorization | 0 | |
| R42 | J | Revoked reconnect denial | 0 | |
| R43 | K | Four-role meeting entry points | 0 | |
| R44 | K | Responsive meeting UI | 0 | |
| R45 | K | Accessibility of call and meeting controls | 0 | |
| R46 | K | Lazy LiveKit load; tracking isolation | 0.5 | Tracking already uses a separate bundle |
| R47 | K | Bundle measurement | 0.5 | Baseline App chunk 710.21 kB recorded |
| R48 | L | Role-access matrix runtime | 0 | |
| R49 | L | Two-session audio/video transport | 0 | |
| R50 | L | Screen-share runtime evidence | 0 | |
| R51 | L | Waiting-room and host security runtime | 0 | |
| R52 | L | Active media revocation measurement | 0 | |
| R53 | L | Token and webhook abuse tests | 0 | |
| R54 | L | Concurrency scenarios | 0 | |
| R55 | L | Rate limits | 0 | |
| R56 | L | Local capacity evidence | 0 | |
| R57 | L | Scheduled meeting runtime | 0 | |
| R58 | L | Rollback and reinstall rehearsal | 0 | |
| R59 | M | Original-data preservation | 1 | Baseline verified at 14P-A start |
| R60 | M | Fixture cleanup | 0 | |
| R61 | SEC | Account eligibility on every meeting operation | 0.5 | Messaging helpers exist; meetings do not |
| R62 | SEC | Relationship-based meeting authorization | 0.5 | Conversation helpers exist |
| R63 | SEC | No automatic admin access to private meetings | 0.5 | Messaging policy exists |
| R64 | SEC | Public tracking isolation | 1 | Tracking reader and separate bundle exist |
| R65 | SEC | No LiveKit on `/track` | 1 | Current tracking entry does not import CRM App |
| R66 | SEC | Token identity and room binding | 0 | |
| R67 | SEC | No client room-admin grants | 0 | |
| R68 | SEC | Active connected-participant removal | 0 | |
| R69 | SEC | Residual token window documented and measured | 0 | Design bound 60s recorded in architecture |
| R70 | SEC | Secrets absent from Git and browser | 0.5 | Existing secret hygiene; LiveKit secrets not yet introduced |
| R71 | DES | Phase 14U tokens and shared components | 1 | Accepted design system present |
| R72 | DES | Dedicated incoming-call interface | 0 | |
| R73 | DES | Dark canvas limited to media stage | 0 | |
| R74 | REG | Messaging acceptance preserved | 1 | Accepted Phase 14 platform |
| R75 | REG | Frontend 182/182 baseline | 1 | Accepted 14U count; rerun after changes |
| R76 | REG | Four-role authorization preserved | 1 | |
| R77 | GIT | Incremental commits and pushes | 0 | |
| R78 | GIT | Feature PR against develop, unmerged | 0 | |
| R79 | HOST | Production hosting documented, not activated | 0.5 | Inventory drafted; production not claimed |
| R80 | EXCL | Recording, guests, E2EE, dial-in excluded | 1 | Not implemented; exclusion preserved |

Fresh source baseline: **10.5 / 80 = 13.125%**.

This baseline is not runtime acceptance of meetings. No meeting feature is implemented yet.

## Current scores after 14P-A documentation

| ID | Score | Evidence |
| --- | --- | --- |
| R01 | 1 | Architecture, threat model, diagrams, and this matrix |
| R02 | 0.5 | Official versions identified; packages and image not yet pinned in runtime files |
| R69 | 0.5 | Residual 60-second self-hosted bound documented; not yet measured |

Current source score after 14P-A docs: **12.5 / 80 = 15.625%**.

## Current scores after 14P-B

| ID | Score | Evidence |
| --- | --- | --- |
| R03 | 1 | Meeting tables installed |
| R04 | 1 | RLS enabled; writes revoked from authenticated |
| R05 | 1 | Lifecycle RPCs installed |
| R06 | 1 | Meeting and call state checks plus RPC transitions |
| R07 | 1 | Disposable rollback, reinstall, and 14/14 runtime tests |
| R61 | 1 | Meeting RPCs require `meeting_account_ready()` |
| R62 | 1 | Conversation access required for calls and meetings |
| R63 | 1 | Disposable test hid private direct calls from administrators |

Current source score after 14P-B: **20.0 / 80 = 25.000%**.
