# Phase 15 notification event matrix

Sanitized. Recipients are role descriptions, not original account identities.

| Event | Recipients | In-app | Email | Preference | Dedup |
| --- | --- | --- | --- | --- | --- |
| Account invitation | Invitee via invitation mail, not the CRM outbox | No | Invitation path | Mandatory invitation delivery | Invitation claim |
| `account.approved` / `account.rejected` | Affected account | Yes | No, existing approval path does not enqueue | Mandatory | Lifecycle insert |
| `task.assigned` / `task.status` / `task.updated` / `task.deleted` | Assignee and authorized project parties already selected by existing triggers | Yes | Yes | Activity | Existing task keys |
| `project.update` / `project.milestone` | Client, employer, assigned developer, admins as existing producers decide | Yes | Yes | Activity | Existing project keys |
| `document.uploaded` | Existing document producer recipients | Yes | Yes | Activity | Existing document keys |
| `message.project` / `message.direct` / `message.group` | Conversation or project participants except the author | Yes | Yes | Messages | Message id + recipient. Body text is omitted |
| `meeting.call.incoming` / `meeting.call.missed` | Callee | Yes | Yes | Meetings | Call id |
| `meeting.invitation` / `meeting.cancelled` | Invitee | Yes | Yes | Meetings | Invitation id |
| `meeting.reminder` | Active eligible meeting recipient | Yes | Yes | Reminders | Reminder id. Cancelled or completed meetings are suppressed |
| `task.due_soon` / `task.overdue` | Active assigned developer with project access | Yes | Yes | Reminders | Task + recipient + due date. Completed tasks excluded |
| `project.due_soon` / `project.overdue` | Active client and employer on the project | Yes | Yes | Reminders | Project + recipient + deadline |
| `invoice.sent` / `invoice.paid` / payment events | Existing invoice producers | Yes | Yes | Finance | Existing invoice keys |
| `invoice.due_soon` / `invoice.overdue` | Active invoice client | Yes | Yes | Reminders | Invoice + recipient + due date. Draft, paid, void, and zero-balance excluded |
| `salary.paid` | Developer | Yes | Yes | Finance | Existing salary keys |
| `payment.request` / `payment.succeeded` / `payment.receipt` | Prepared for Phase 16B/16C | Prepared | Prepared | Finance, mandatory for request, success, and receipt | To be produced in Phase 16 |
| Project creation and assignment | Not produced by the current CRM | No | No | Activity if added later | Not added in Phase 15 to avoid a new noisy producer |

Defaults: every optional in-app and email channel is enabled. Missing preference rows use those defaults.

Project creation is listed in the Phase 15 audit request. The accepted baseline has no producer for it, and Phase 15 reuses existing producers.
