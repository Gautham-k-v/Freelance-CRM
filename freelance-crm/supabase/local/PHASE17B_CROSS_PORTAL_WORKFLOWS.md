# Phase 17B — Cross-Portal End-to-End Workflows Verification (Reconciled)

Sanitized. Executed in real headless Chrome + live REST/RPC/Storage/Mailpit/Node receipt worker against working-local `postgres` using strictly tracked disposable fixtures, followed by verified byte-exact baseline cleanup (both Phase 17A and Phase 17B MD5s identical before and after). Historical evidence is explicitly labeled and never presented as fresh execution.

---

## Workflow A — Lead to Client (100% Genuine Local End-to-End Executed)
| Step | Action Verified | Evidence Type | Result | Evidence |
|---|---|---|---|---|
| WFA-1 | Admin opens `/leads`, clicks `Add lead`, submits valid lead form | **Fresh Chrome UI** | **PASS** | Lead persisted to `public.leads` |
| WFA-2 | Admin opens `More -> Convert to client` & confirms modal | **Fresh Chrome UI** | **PASS** | Edge function created client (`pending_approval\|client`) & linked `leads.client_user_id` |
| WFA-3 | Actual local invitation email delivered to local Mailpit (`127.0.0.1:54324`) | **Fresh Local Email (Mailpit)** | **PASS** | `messages = 1`, verified `/auth/v1/verify` invite URL extracted; original `6` `email_outbox` rows untouched |
| WFA-4 | Unauthenticated Chrome opens real Mailpit invite URL -> `/accept-invite` -> sets password via UI | **Fresh Chrome UI** | **PASS** | Landed on `/accept-invite`, submitted password, profile transitioned to `active\|client` & navigated to `/portal` |
| WFA-5 | Fresh unauthenticated Chrome signs in at `/login/client` with newly set password | **Fresh Chrome UI** | **PASS** | Authenticated cleanly to `/portal` (`Overview`) |

---

## Workflow B — Project Delivery
| Step | Action Verified | Evidence Type | Result | Evidence |
|---|---|---|---|---|
| WF-B1 | Admin creates project with 2 tasks assigned to developer; developer sets Task One to `Completed` on `/work/tasks` | **Fresh Chrome UI + DB** | **PASS** | `tasks.status = 'completed'`, trigger updated `projects.progress = 50` |
| WF-B2 | Developer clicks `Save status` on `/work` immediately on initial load (`DEF-17B-01` post-fix) | **Fresh Chrome UI + DB** | **PASS** | Inserted row in `public.task_updates` (`0 -> 1`) + toast |
| WF-B3 | Owning Client A opens `/portal/projects/:id` | **Fresh Chrome UI** | **PASS** | Sees `50%` progress, milestones, updates, and files (`DEF-17B-06`); budget & internal tasks hidden |

---

## Workflow C — Communication, Documents & Meetings (Lifecycle vs Historical Media Explicitly Distinguished)
| Step | Action Verified | Evidence Type | Result | Evidence |
|---|---|---|---|---|
| WF-C1 | Admin uploads PDF (`application/pdf`) to private `project-files` bucket; disallowed MIME (`text/plain`) rejected `400` | **Fresh Storage API** | **PASS** | Upload `200`; `text/plain` rejected `400` |
| WF-C2 | Client A & assigned Developer download file; Client B denied | **Fresh Storage API** | **PASS** | Client A `200`, Developer `200`, Client B `400` |
| WF-C3 | Admin posts project message; Developer & Client A read; Client B denied | **Fresh REST API** | **PASS** | Insert `201`; Dev `1`, Client A `1`, Client B `0` |
| WFC-1 | Admin invokes `schedule_meeting` RPC inviting Client A | **Fresh Live RPC** | **PASS** | HTTP `200`, meeting created |
| WFC-2 | Client A accepts via `respond_meeting_invitation(accept=true)`; Client B calls `get_meeting` | **Fresh Live RPC** | **PASS** | Client A `200`; Client B denied `400` |
| WFC-3 | Client A & Admin call `join_meeting` (`status = active`) and `issue-meeting-token` (real LiveKit JWTs); Client B requests token | **Fresh Live RPC + Edge Fn** | **PASS** | Client A `200 (JWT)`, Admin `200 (JWT)`, Client B denied `403` |
| WFC-4 | Admin calls `end_meeting_for_everyone` (`status = completed`); Client A requests post-end token | **Fresh Live RPC + Edge Fn** | **PASS** | End `200 (completed)`; post-end token denied `403` |
| WF-C-HIST | Two-device physical audio/video/screen-share & R69 connected-media eviction (`<=8s`) | **Historical Evidence (Accepted Phase 17A)** | **HISTORICAL PASS** | `15/15` physical checks in Phase 17A + `16/16` R69 Vitest re-verified in Phase 17B (`DEF-17A-08` `left_at` deferred to P18) |

---

## Workflow D — Finance End-to-End (Controlled Local Verification + Genuine PDF Receipt Generation; Razorpay Live Mode OFF)
| Step | Action Verified | Evidence Type | Result | Evidence |
|---|---|---|---|---|
| WFD-1 | Admin creates sent invoice (`₹25,000 + 18% GST = ₹29,500`) and invokes `create_payment_request` RPC | **Fresh Live RPC** | **PASS** | HTTP `200`, `payment_requests` row created |
| WFD-2 | Controlled payment verification via `record_verified_razorpay_payment` (zero live Razorpay call) | **Fresh Controlled DB RPC** | **PASS** | `recorded = true`, `invoice_payments` recorded, invoice auto-`paid`, `payment_receipts` auto-enqueued (`RCT-2027-0104`, `pending`) |
| WFD-3 | Genuine PDF receipt generation via local `scripts/start-payment-receipt-worker.mjs --once` | **Fresh Local Worker + Storage** | **PASS** | Claimed `1`, generated `10,785`-byte `%PDF` in private `payment-receipts` bucket, SHA-256 verified, `receipt_status = generated`. *(Deno Edge `payment-receipt-worker` stack overflow logged as `DEF-17B-10` for Phase 19.)* |
| WFD-4 | Client A views receipt on `/portal/receipts`, views payment history on `/portal/payments`, downloads signed PDF via `payment-receipt-download`; Client B download denied | **Fresh Chrome UI + Edge Fn** | **PASS** | `uiReceipt = true`, `uiPayHistory = true`, Client A `200` (`%PDF` magic bytes verified, `10,785` B), Client B denied `403` |
| WFD-5 | Admin opens `/reports` and verifies `₹29,500` reconciled | **Fresh Chrome UI** | **PASS** | Reconciled in Admin Reports UI (`contains29500 = true`) |
| WF-D-DEFER | Genuine Razorpay Checkout & Live Mode webhook delivery (`P19-PAY-01..08`) | **Deferred (Phase 19)** | **DEFERRED** | Razorpay Live Mode remains strictly OFF (`RAZORPAY_LIVE_MODE = false`) |

---

## Workflow E — GitHub Authz / Scope Boundary vs Seeded Activity Publication (Explicitly Distinguished)
| Step | Action Verified | Evidence Type | Result | Evidence |
|---|---|---|---|---|
| WFE-1 | Live `github-project` Edge Function authz, validation & installation repo-scope boundary | **Fresh Live Edge Fn** | **PASS** | Unauth `401`, Client `403`, unsafe repo `400`, unauthorized repo `octocat/hello-world` `404 (not_found)` — verified without modifying protected GitHub integration config |
| WF-E1/E2 | Seeded `project_github_activity` commit + PR -> Admin `github_publish_activity` & `github_unpublish_activity` RPCs -> Client A `/portal/projects/:id` UI & RPC; Client B denied | **Fresh Seeded RPC + Chrome UI** | **PASS** | Publish -> Client A sees `1` summary (unpublished commit hidden), Client B denied `400`; Unpublish -> immediately removed (`0` rows) |
| WF-E-DEFER | Live GitHub.com repo connect / sync / disconnect / transfer lifecycle (`R-25`, `R-26`) | **Deferred (Phase 19)** | **DEFERRED** | Not freshly executed on live repo to preserve existing GitHub integration config |

---

## Workflow F — Access Revocation & Public Tracking (`TRK-1..TRK-6`)
- **WF-F1 (Remove Developer assignment):** Project REST drops `1 -> 0` and `project-files` download fails `400`.
- **WF-F2 (Reassign `client_user_id` A -> B):** Client A loses project (`0`) & Storage (`400`); Client B gains project (`1`) & Storage (`200`).
- **WF-F3 (Deactivate Client B):** REST drops to `0` and UI login held on `Account inactive`.
- **TRK-1..TRK-6 (Public Tracking):** Save config -> Enable sharing -> Generate one-time `#token` URL -> Guest sees ONLY approved fields (budget/tasks hidden) -> Rotate (old denied, new works) -> Revoke (denied) — **6/6 PASS**.
