# Phase 14U visual audit

Sanitized design inventory. Do not record credentials, tokens, original message bodies, or original account emails here.

## Baseline identities

- Branch created from synchronized `develop`: `ab357ed52946428e996a5f8142dd97dc45779533`
- Accepted Phase 14 merge: `84e6385a12ed4c438c324c3b3fd891aa507e858f`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- Feature branch: `feature/ui-design-system-refinement`

## Working-local health at audit start

- Vite `127.0.0.1:5173`: 200
- REST `127.0.0.1:54321`: 200
- Auth health: 200
- Messaging installation: present (`public.conversations` and related Phase 14 objects)
- Auth users: 8
- Active accounts: 4
- Pending approval accounts: 4
- Leads: 2 and 3
- Projects: 1 and 2
- Project conversations: 2 structural project conversations

Authorized later working-local changes, preserved rather than deleted:

- Google identities: 7, including one identity created on 2026-12-28. The accepted Phase 14O checkpoint recorded 6.
- Project messages: 2 rows on project 1, created on 2026-12-28. The accepted Phase 14O checkpoint recorded 0.
- Notifications: 4, including 2 created on 2026-12-28. The accepted checkpoint recorded 2.
- Email outbox: 4, including 2 created on 2026-12-28. The accepted checkpoint recorded 2.

## Established brand identity

The current CRM is a light-only indigo SaaS interface.

| Token or trait | Current value |
| --- | --- |
| Brand primary | `#4f46e5` |
| Brand primary hover / text | `#4338ca` |
| Brand soft | `#eef2ff` |
| Page background | `#f5f6fa` |
| Surface | `#ffffff` |
| Primary text | `#111827` |
| Secondary text | `#6b7280` |
| Muted / faint text | `#9ca3af` |
| Border | `#e7e8ee` |
| Strong border | `#e5e7eb` |
| Card radius | `12px` |
| Auth card radius | `16px` |
| Button radius | `8px` |
| Button height | `40px` |
| Sidebar width | `272px` |
| Header height | `64px` |
| Typeface | Inter, with system fallbacks |
| Icons | Custom inline SVG set in `src/components/icons.jsx` |
| Theme switching | None. `color-scheme: light` only |
| Auth background | Existing indigo radial wash over `--bg` |

Public tracking intentionally does not load Google Fonts. That security boundary stays in place.

`src/App.css` is unused Vite starter CSS and is not imported.

## Routes inspected

Public: login chooser, four role sign-in pages, developer and employer registration, password recovery, pending-approval hold, public tracking unavailable state.

Authenticated, using disposable Phase 14U fixtures: administrator dashboard, leads, clients, developers, employers, projects, tasks, documents via project files, invoices, payments, expenses, salary, reports, notifications, settings, team access, and messages. Developer home, tasks, salary, messages, notifications, settings. Client overview, projects, documents, invoices, messages, notifications, profile. Employer home, messages, account security.

Genuine browser screenshots were captured at 1440px and selected 375px views before source changes. Screenshots that displayed original account emails or original message bodies were inspected locally and were not committed.

## Design issue inventory

Severity: high = breaks consistency or usability on a primary workflow; medium = visible inconsistency; low = polish.

| ID | Severity | Issue | Affected routes |
| --- | --- | --- | --- |
| U-01 | High | Messaging controls are native unstyled buttons. They do not use `.btn` variants, heights, or the indigo primary treatment except Send. | `/messages`, `/work/messages`, `/portal/messages`, `/company/messages` |
| U-02 | High | Unread count uses `.nav-count` inside a CSS grid inbox button, so the badge stretches into a full-width indigo bar. | All four messaging workspaces |
| U-03 | High | Messaging page renders two `Messages` headings. `PageHeader` ignores `description` and `eyebrow`, so the intended subtitle never appears. | All four messaging workspaces |
| U-04 | High | Messaging search, composer, and group fields are not using the shared field styles. | All four messaging workspaces |
| U-05 | High | Developer and employer shells omit `admin-shell`, so Logout keeps the native button border and nav links miss the shared button reset. | `/work/*`, `/company/*` |
| U-06 | Medium | Shared tokens cover brand, surface, and text, but danger, success, warning, info, hover surfaces, and many status colors remain hardcoded hex values. | Global CSS |
| U-07 | Medium | Button system has primary, secondary, danger, and ghost only. Outline, link, icon, small, large, and loading variants are missing. | Global |
| U-08 | Medium | Lead Delete uses ghost styling. Tracking rotate uses destructive styling. Destructive meaning is inconsistent. | `/leads`, project tracking |
| U-09 | Medium | Leads table actions clip at 1440px (`Convert to client`, `Unlink`). Tables become horizontally scrollable only at 1240px. | `/leads` and other wide tables |
| U-10 | Medium | Messaging dialog is a bottom-right panel with unstyled candidate buttons, unlike the centered CRM modal. | Messaging compose dialogs |
| U-11 | Medium | Native file input is the attachment control. | Messaging composer |
| U-12 | Medium | Presence is text-only (`Online` / `Offline`) with no compact indicator besides the words. Status is readable, but the inbox has no avatar or presence mark. | Messaging |
| U-13 | Medium | Breakpoints are fragmented: 480, 640, 720, 800, 860, 900, 1024, 1100, 1240. Messaging stacks at 800px while the app sidebar changes at 1024px. | Global |
| U-14 | Medium | Loading states are plain text. There is no shared skeleton. Empty states exist and are consistent on CRM modules. | Global, especially messaging |
| U-15 | Medium | Reduced-motion rules apply only inside the messaging workspace. Admin drawer still animates. | Global |
| U-16 | Low | Auth screens use a restrained indigo radial wash. Preserve it as existing brand treatment. | Login, registration, recovery, hold |
| U-17 | Low | Public tracking uses a simpler type stack because Google Fonts are blocked. Preserve that boundary. | `/track` |
| U-18 | Low | Header search placeholder says `Search clients` on every admin page. | Admin workspace |
| U-19 | Low | No toast system. Notices use inline banners. | Global |
| U-20 | Low | Focus-visible outline exists globally. Messaging native buttons inherit it, but hit targets and grouping are weak. | Messaging |

## Requirement-based consistency baseline

A refined screen is consistent when all of the following are true:

1. Primary actions use the existing indigo brand, not a new accent.
2. Buttons share height, radius, weight, hover, focus, disabled, and loading behavior.
3. Cancel and close actions are secondary or ghost, not destructive.
4. Destructive red is reserved for delete, revoke, disable, and similar irreversible actions.
5. Forms use the shared field border, radius, and indigo focus ring.
6. Cards, tables, dialogs, and empty states reuse the existing surface, border, radius, and shadow.
7. Status uses a badge or text label, not color alone.
8. Messaging uses the same CRM tokens and button system. It does not introduce a second theme.
9. Messaging headers leave room for future call controls without adding non-functional call buttons.
10. Role navigation keeps existing authorization. Visual alignment does not add unauthorized links.
11. Original data, RLS, authentication, and messaging security contracts stay unchanged.
12. Light theme remains the only theme unless a later phase authorizes switching.

## Out of scope

- Phase 14P calling
- Phase 15 notification workers
- Schema, RLS, or authorization changes for visual reasons
- Production deployment
- A new theme-switching system
