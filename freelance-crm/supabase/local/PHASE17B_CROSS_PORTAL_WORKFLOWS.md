# Phase 17B — Cross-Portal End-to-End Workflows Verification

Sanitized. Executed in real headless Chrome + live REST/RPC/Storage against working-local `postgres` using strictly tracked disposable fixtures, followed by verified byte-exact baseline cleanup (`Baseline exact match after cleanup: true`).

---

## Workflow A — Lead to Client
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-A1 | Admin opens `/leads`, clicks `Add lead`, submits valid lead form | **PASS** | Lead persisted to `public.leads` |
| WF-A2 | Admin opens row `More` menu -> `Convert to client` -> confirms modal | **PASS** | Edge function created client account & linked `leads.client_user_id` in DB |
| WF-A3 | Admin navigates to `/clients` | **PASS** | Converted client visible in client roster |
| WF-A4 | Converted client completes password setup & signs in on `/login/client` | **PASS** | Redirected cleanly to `/portal` with active client workspace |

---

## Workflow B — Project Delivery
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-B1 | Admin creates project with 2 tasks assigned to developer; developer signs in to `/work/tasks` and sets Task One to `Completed` | **PASS** | DB persisted `tasks.status='completed'` and trigger auto-updated `projects.progress = 50` |
| WF-B2 | Developer submits `Save status` on `/work` immediately on initial load (`DEF-17B-01` post-fix) | **PASS** | Persisted new row in `public.task_updates` (`before=0 -> after=1`) + toast confirmation |
| WF-B3 | Owning Client A opens `/portal/projects/:id` | **PASS** | Sees `50%` progress, milestones, project updates, and authorized files (`DEF-17B-06`); project budget (`180,000`) and internal tasks remain strictly hidden |

---

## Workflow C — Communication, Documents & Meetings
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-C1 | Admin uploads PDF (`application/pdf`) to private `project-files` bucket (`<projectId>/<adminId>/<ts>-spec.pdf`) | **PASS** | Upload HTTP `200`; disallowed MIME (`text/plain`) rejected `400` by bucket allowlist |
| WF-C2 | Authorized Client A and assigned Developer download file; unrelated Client B attempts download | **PASS** | Client A `200`, Developer `200`, unrelated Client B denied `400` |
| WF-C3 | Admin posts project message into auto-created project conversation | **PASS** | Insert `201`; Developer reads `1`, Client A reads `1`, unrelated Client B reads `0` |
| WF-C4 | Admin schedules project meeting & invites Developer and Client A | **PASS** | Invited participant reads `1` meeting; unrelated Client B reads `0`; R69 enforcement (`16/16` + Phase 17A physical `15/15`) preserved |

---

## Workflow D — Finance End-to-End (Controlled Local Fixtures, Razorpay Live Mode OFF)
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-D1 | Admin creates sent invoice (`₹25,000 + 18% GST = ₹29,500`), invokes authorized `create_payment_request` RPC, and records controlled payment `₹29,500` | **PASS** | RPC returned `200` (`PR-2027-*`), payment `201`, invoice auto-transitioned to `paid|29500.00|29500.00` |
| WF-D2 | Owning Client A opens `/portal/payments` & `/portal/invoices/:id`; Client B queries REST | **PASS** | Client A sees payment request (`₹29,500`) & recorded payment reference; Client B receives `0` payment requests & `0` payments |
| WF-D3 | Receipt preparation & refund snapshot SQL suites + Admin Dashboard/Reports reconciliation | **PASS** | Phase 15A disposable receipt test PASS, Phase 16C SQL (`9/9`, `21/21`) PASS, Phase 16B SQL (`31/31`) PASS, Dashboard & Reports reconcile exact INR totals |

---

## Workflow E — GitHub Visibility & Publish Lifecycle
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-E1 | Admin connects repo, syncs unpublished commit + PR, then publishes PR via authorized `github_publish_activity` RPC (direct SQL `client_visible=true` is blocked by DB security trigger) | **PASS** | Publish RPC `200`; Client A reads `1` published summary via `client_read_published_github_activity` RPC & sees it in `/portal/projects/:id` UI; unpublished internal commit never appears; unrelated Client B denied (`400`) |
| WF-E2 | Admin unpublishes via `github_unpublish_activity` RPC | **PASS** | Unpublish RPC `200`; Client A RPC immediately returns `0` rows and summary disappears from Client UI |

---

## Workflow F — Access Revocation Across Application Boundaries
| Step | Action Verified | Result | Evidence |
|---|---|---|---|
| WF-F1 | Remove Developer's `project_assignments` row | **PASS** | Developer project read drops `1 -> 0` and Storage `project-files` download immediately fails (`400`) |
| WF-F2 | Reassign project `client_user_id` from Client A to Client B | **PASS** | Client A immediately loses project (`0`) & Storage (`400`); Client B immediately gains project (`1`) & Storage (`200`) |
| WF-F3 | Deactivate Client B (`profiles.status = 'inactive'`) | **PASS** | Client B REST project read immediately drops to `0`, and UI sign-in is blocked on the `Account inactive` hold screen |

---

## Bonus: Public Tracking Token Lifecycle (Section 9)
- `TRK-1..TRK-6`: Save public config -> Enable sharing -> Generate one-time fragment URL -> Guest views approved title & hides budget/tasks -> Rotate link -> Old URL denied & new URL works -> Revoke link -> Denied — **6/6 PASS**.
