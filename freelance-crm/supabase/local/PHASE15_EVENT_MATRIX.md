# Phase 15 notification event matrix

Sanitized. Recipients are role descriptions, not original account identities.

| Event | Recipients | In-app | Email | Preference | Dedup |
| --- | --- | --- | --- | --- | --- |
| Account invitation | Invitee via invitation mail, not the CRM outbox | No | Invitation path | Mandatory invitation delivery | Invitation claim |
| `account.approved` / `account.rejected` | Affected account | Yes | No, existing approval path does not enqueue | Mandatory | Lifecycle insert |
| `task.assigned` / `task.status` / `task.updated` / `task.deleted` | Assignee and authorized project parties already selected by existing triggers | Yes | Yes | Activity | Existing task keys |
| `project.created` | Assigned client when a project is created with that client, including atomic create followed by client assignment | Yes | Yes | Activity | Project + client |
| `project.client_assigned` | Newly assigned client after creation | Yes | Yes | Activity | Project + client |
| `project.reassigned` | Newly assigned client or employer after a replacement | Yes | Yes | Activity | Project + new recipient + previous recipient |
| `project.client_removed` / `project.employer_removed` / `project.developer_removed` | Account whose access was removed | Yes | Yes | Activity | Removal keys. Link is the role notification page. Body omits the project name |
| `project.developer_assigned` | Assigned developer from `project_assignments` or `projects.developer_user_id` | Yes | Yes | Activity | Assignment id, or project + developer when no assignment row exists |
| `project.employer_assigned` | Assigned employer | Yes | Yes | Activity | Project + employer |
| `project.update` / `project.milestone` | Client, employer, assigned developer, admins as existing producers decide | Yes | Yes | Activity | Existing project keys |
| `document.uploaded` | Existing document producer recipients | Yes | Yes | Activity | Existing document keys |
| `message.project` / `message.direct` / `message.group` | Conversation or project participants except the author | Yes | Yes | Messages | Message id + recipient. Body text is omitted |
| `meeting.call.incoming` / `meeting.call.missed` | Callee | Yes | Yes | Meetings | Call id |
| `meeting.invitation` / `meeting.cancelled` | Invitee | Yes | Yes | Meetings | Invitation id |
| `meeting.reminder` | Active eligible meeting recipient | Yes | Yes | Reminders | Reminder id. Cancelled or completed meetings are suppressed |
| `task.due_soon` / `task.overdue` | Active assigned developer with project access | Yes | Yes | Reminders | Task + recipient + due date. Completed tasks excluded |
| `project.due_soon` / `project.overdue` | Active client and employer on the project | Yes | Yes | Reminders | Project + recipient + deadline. Completed projects excluded |
| `invoice.sent` / `invoice.paid` / payment events | Existing invoice producers | Yes | Yes | Finance | Existing invoice keys |
| `invoice.due_soon` / `invoice.overdue` | Active invoice client | Yes | Yes | Reminders | Invoice + recipient + due date. Draft, paid, void, and zero-balance excluded |
| `salary.paid` | Developer | Yes | Yes | Finance | Existing salary keys |
| `payment.request` / `payment.succeeded` / `payment.receipt` | Prepared for Phase 16B/16C | Prepared | Prepared | Finance, mandatory for request, success, and receipt | To be produced in Phase 16 |

Defaults: every optional in-app and email channel is enabled. Missing preference rows use those defaults.

Minor project field edits such as a name change do not create assignment notifications. Notification insert failures do not roll back the project write.

Reminder dates use the UTC calendar date. The CRM does not store a separate user timezone for deadline reminders.
