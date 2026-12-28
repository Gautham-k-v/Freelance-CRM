# Phase 14 messaging architecture

This document records the Phase 14A fresh audit and the selected Option C architecture. It does not authorize hosted installation or production deployment.

## Fresh baseline

Working-local identity at audit time:

- Database: `postgres` in `supabase_db_freelance-crm-local`
- Auth users: 8
- Google identities: 6
- `project_messages`: 0
- `project_message_reads`: 0
- Relationship mismatches: 0
- Lifecycle audit rows: 0
- Decision notices: 0
- Notifications: 2
- Email outbox rows: 2
- Public tracking objects: 0

The historical messaging audit score of 52.39% covered 23 earlier requirements. Option C is a larger scope. The fresh baseline below uses 40 equally weighted requirements. Each requirement scores 0, 0.5, or 1.

| # | Requirement | Score | Evidence |
| --- | --- | --- | --- |
| 1 | Project conversations | 1.0 | `project_messages` keyed by `project_ref` / `project_id`; `ProjectChat` and `ConversationDesk` |
| 2 | Direct conversations | 0 | No DM tables, RPCs, or UI |
| 3 | Custom group conversations | 0 | No group tables or membership model |
| 4 | Administrator messaging workspace | 0.5 | `/messages` lists authorized projects only |
| 5 | Developer messaging workspace | 0.5 | Chat is embedded on `/work`; no Messages nav item |
| 6 | Client messaging workspace | 0.5 | `/portal/messages` lists authorized projects only |
| 7 | Employer messaging workspace | 0 | Employer UI and message RLS exclude messaging |
| 8 | Secure realtime delivery | 0.5 | `postgres_changes` INSERT plus 12-second full reload; read channel is unfiltered |
| 9 | History pagination | 0 | Project chat loads the full thread |
| 10 | Unread counts | 0.5 | Per-project and header counts exist, capped at the latest 300 messages |
| 11 | Per-participant read receipts | 0.5 | `project_message_reads` stores per-user rows; UI shows Read if any other reader exists |
| 12 | Typing indicators | 0 | Not implemented |
| 13 | Privacy-aware presence | 0 | Not implemented |
| 14 | Secure attachments | 0 | Project files are separate from chat |
| 15 | Message replies | 0 | Flat chronological list |
| 16 | Conversation search | 0 | Not implemented |
| 17 | Message search | 0 | Not implemented |
| 18 | Conversation management | 0 | No archive, mute, pin, or mark-unread |
| 19 | Notification preferences | 0 | No mute or messaging notification preferences |
| 20 | Responsive and accessible interfaces | 0.5 | Basic desk layout and some labels; no dedicated messaging a11y suite |
| 21 | Account lifecycle enforcement | 1.0 | `can_read_record` requires `profile_status() = 'active'` |
| 22 | Conversation authorization | 0.5 | Project RLS exists; DM and group rules do not |
| 23 | Revocation of future access | 0.5 | Next REST read fails after project revocation; frontend and realtime recovery are incomplete |
| 24 | Public tracking isolation | 1.0 | Tracking reader returns public project fields only |
| 25 | Server-controlled authorship | 1.0 | Insert policy requires `author_id = auth.uid()`; UI does not send author |
| 26 | Least-privilege grants | 0.5 | Source scripts grant SELECT/INSERT; live working-local also grants UPDATE/DELETE/REFERENCES/TRIGGER to `authenticated` |
| 27 | Idempotent message submission | 0 | No client nonce or unique send key |
| 28 | Messaging rate limits | 0 | No per-user messaging limiter |
| 29 | Edit and delete own messages | 0 | Messages are append-only |
| 30 | Messaging notifications | 0.5 | Unread inbox exists; new messages do not create `notifications` rows |
| 31 | New-member history visibility | 0 | Groups do not exist |
| 32 | Search isolation | 0 | Search does not exist |
| 33 | Attachment isolation | 0 | Chat attachments do not exist |
| 34 | Reconnection and missed-event recovery | 0.5 | 12-second poll reloads the open project thread |
| 35 | Duplicate-event elimination | 0.5 | UI ignores a repeated message id |
| 36 | Subscription cleanup | 0.5 | Channel and interval clear on project change or unmount |
| 37 | Abuse protection | 0 | No messaging-specific limits |
| 38 | Messaging migration and rollback | 0 | No Option C install or rollback files |
| 39 | Dedicated messaging tests | 0 | No frontend messaging tests; SQL coverage is incidental |
| 40 | Current employer exclusion | 1.0 | Employer SELECT/INSERT policies deny message access |

Fresh Option C baseline: **12.0 / 40 = 30.00%**.

## Existing implementation reused

Reuse these objects. Do not drop them.

- `public.project_messages` and `public.project_message_reads`
- Existing message IDs, authors, timestamps, project associations, and read receipts
- `can_read_record`, `is_project_member`, `is_admin`, `app_role`, `profile_status`
- `ProjectChat`, `ConversationDesk`, unread helpers in `portalData.js`
- Admin `/messages` and client `/portal/messages`
- Developer project chat on `/work`
- `supabase_realtime` publication of the two current message tables
- Private `project-files` bucket for project documents, kept separate from chat attachments
- Existing notification and email-outbox tables

Current limits that Phase 14 must close:

- One conversation type only
- Unbounded project history load
- Unread scan capped at 300 messages
- Coarse sender receipt label
- 12-second polling fallback
- No developer or employer inbox routes
- Live extra table privileges on the two message tables
- No messaging tests

## Selected data model

Introduce a normalized conversation layer and keep `project_messages` as the project-thread store so existing IDs remain valid.

### `public.conversations`

- `id uuid` primary key
- `kind text` check in (`project`, `direct`, `group`)
- `project_id integer` unique when `kind = 'project'`, otherwise null
- `direct_user_low uuid` and `direct_user_high uuid` unique as a pair when `kind = 'direct'`
- `title text` and `description text` for groups
- `created_by uuid`
- `created_at`, `updated_at`
- `archived_at` for group archive by an authorized manager

Project conversation identity is the project. Direct conversation identity is the ordered participant pair. Group identity is the conversation row plus explicit membership.

### `public.conversation_members`

Used for direct and group conversations only.

- `conversation_id`, `user_id`
- `member_role` in (`owner`, `manager`, `member`)
- `joined_at`, `left_at`, `history_visible_from`
- Unique active membership per conversation and user

Project conversations do **not** store independent membership rows. Access is derived from current project authorization. A stored project-chat membership must not survive project-access revocation.

### Message storage

- Project messages remain in `project_messages`. Add nullable `conversation_id`, `reply_to_id`, `client_nonce`, `edited_at`, `deleted_at`, and `message_kind`.
- Direct and group messages live in `public.conversation_messages` with the same identity, authorship, reply, nonce, edit, and deletion fields.
- Existing `project_message_reads` remains the project receipt table.
- Direct and group receipts live in `public.conversation_message_reads`.

A later compatibility view is unnecessary while the current project UI still reads `project_messages`.

### Preferences, attachments, limits

- `public.conversation_preferences`: per-user archive, mute, pin, marked-unread, last-read cursor
- `public.message_attachments`: conversation-bound metadata, generated object name, sanitized display name, size, detected type, owner
- Private storage bucket `message-attachments`
- `public.messaging_rate_limits`: per-user, per-action windows
- `public.messaging_presence_preferences`: optional visibility

## Authorization

Every messaging function requires `profile_status() = 'active'` and a non-null `auth.uid()`. Authentication alone is not enough.

### Project conversations

Readable and writable when the caller is an active administrator, or when `can_read_record('projects', project_id)` is true for an active client or developer.

Employers remain excluded from project chat until the dedicated employer path is installed. That later path may grant an active employer access only when `projects.employer_user_id = auth.uid()`. It must not grant client, developer, salary, invoice, or document rights beyond existing employer permissions.

Administrators can read project conversations because project chat is an operational project record. That administrative project-chat access does not grant automatic access to private direct messages.

### Direct conversations

A direct conversation may exist only when `messaging_direct_allowed(user_a, user_b)` is true:

- Both accounts are active and have an assigned role
- The two users are distinct
- At least one shared authorized relationship exists:
  - either user is an active administrator and the other is an active CRM member, or
  - they currently share a project through client assignment, developer assignment or `project_assignments`, access grant, or employer assignment
- Cross-client pairs with no shared project are denied
- Unrelated employer-to-client or employer-to-developer pairs are denied

The participant picker returns only currently authorized counterparts. It is not a global directory.

### Custom groups

- Active administrators may create groups and add currently authorized members
- Ordinary users may create a group only from people they are already allowed to message directly
- Ordinary users cannot add unrelated accounts
- Group membership never grants project, invoice, document, salary, or task access
- Newly added members see messages from `history_visible_from` onward, defaulting to `joined_at`
- Administrators do not receive automatic read access to private group history

### Administrative moderation

Phase 14 does not add a hidden administrator reader for private direct or group messages. Moderation of those conversations requires a later, separately authorized policy.

## Realtime

Private conversation content uses authorized `postgres_changes` subscriptions filtered by conversation or project, plus private broadcast channels named from the conversation id. Public channels must not carry message bodies, attachment paths, receipts, or presence.

Typing and presence use private conversation channels. Typing rows are not persisted. Presence is visible only to current authorized participants and only when the subject has not hidden presence.

Realtime authorization must be verified against the local Realtime service. Table RLS is necessary and is not assumed to cover every channel mechanism.

## History, unread, receipts

- Initial load is bounded, default 50 messages
- Older pages use a cursor of `(created_at, id)`
- Unread counts come from server-side queries against receipts or last-read cursors, not from a 300-message client window
- Own messages never increment unread counts
- A sender sees Sent after the server accepts the row, Failed if the write fails, and Read only for participants whose receipt rows exist
- Delivery to a recipient device is not claimed

## Attachments

Allowlist: JPEG, PNG, WebP, GIF, and PDF. Maximum 10 MiB. The server stores a generated object name. Display names are sanitized. SVG and HTML are rejected. Downloads use short-lived signed URLs or authorized storage reads. Malware scanning is not claimed.

Signed URLs remain usable until they expire even after membership revocation. Database and storage policy checks still deny new authorized downloads after revocation.

## Notifications

New-message notifications use the existing `notifications` table. Title and body must not include private message text. Deep links point at the role messaging route. Mute suppresses notification rows for that user and conversation. Email sending stays disabled. Phase 15 owns email-worker activation.

## Revocation boundaries

After account deactivation or membership loss:

- Future SELECT, INSERT, search, attachment download, and notification preview fail
- The frontend clears conversation state on the next authorization failure or session change
- Realtime subscriptions are removed on logout, conversation switch, and detected authorization loss

Already downloaded messages, copied text, and unexpired signed URLs cannot be remotely erased.

## Public tracking isolation

`/track` and `read-project-tracking` remain anonymous public readers. They must not query messaging tables, return conversation identifiers, or subscribe to messaging channels.

## Migration and rollback

Install order on disposable databases first, then working-local:

1. Conversation schema and project-conversation backfill
2. Direct and group membership functions
3. Message extensions, receipts, preferences, search, and rate limits
4. Attachment metadata and storage policies
5. Notification triggers
6. Employer project-chat authorization

Rollback runs in reverse on disposable databases only. Rollback drops Phase 14 objects and restores prior project-message policies and grants. It does not delete original `project_messages` rows. Direct messages, groups, attachments, and preference rows created after installation are Phase 14 data and are removed by disposable rollback. Working-local must not be rolled back merely to demonstrate rollback.

Existing empty message tables mean the first working-local install has no historical message rows to rewrite. The migration still preserves the table identity and any later original rows.

## Comparator

After Phase 14 objects exist, older catalog comparator modes must fail closed. A new `--messaging-installed` mode will be added with the database install.

## Out of scope

- Hosted Supabase installation
- Production deployment
- Hosted email sending
- Phase 15 notification-worker activation
- Unrestricted administrator reading of private messages
