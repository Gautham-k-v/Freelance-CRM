# Phase 14V route inventory

Sanitized. Routes are taken from `src/App.jsx`. Unimplemented business features are outside this audit.

Unique implemented path patterns: 53. `/login/:role` is one pattern covering four login surfaces, so visual review covers 56 public and authenticated surfaces plus session gates and overlays.

## Public and authentication

| Route | Surface |
| --- | --- |
| `/login` | Role-selection login |
| `/login/admin` | Administrator login |
| `/login/developer` | Developer login |
| `/login/client` | Client login |
| `/login/employer` | Employer login |
| `/signup/developer` | Developer registration |
| `/signup/employer` | Employer registration |
| `/signup/developer/verify` | Developer email verification / OTP |
| `/signup/employer/verify` | Employer email verification / OTP |
| `/signup/developer/password` | Developer password setup |
| `/signup/employer/password` | Employer password setup |
| `/forgot-password` | Forgot password |
| `/reset-password` | Reset password |
| `/accept-invite` | Invitation acceptance |
| `/track` | Public project tracking, including invalid and expired links |

Session gates are not separate routes: checking session, pending approval, rejected account, inactive account, no role, and account setup needed.

Authenticated `*` and `/` redirect to the role home. No dedicated not-found page is implemented.

## Administrator

| Route | Surface |
| --- | --- |
| `/dashboard` | Dashboard |
| `/clients` | Clients and invitations |
| `/clients/:clientId` | Client details |
| `/leads` | Leads, conversion, review |
| `/projects` | Projects and creation |
| `/projects/:projectId` | Project details, editing, milestones, updates, assignments, tasks, documents, messaging, tracking |
| `/developers` | Developers and employees |
| `/developers/:developerId` | Developer details |
| `/employers` | Employers |
| `/employers/:employerId` | Employer details |
| `/tasks` | Tasks |
| `/messages` | Messaging, meetings, call history, scheduling |
| `/notifications` | Notifications |
| `/invoices` | Invoices |
| `/invoices/:invoiceId` | Invoice details and payments |
| `/invoices/:invoiceId/edit` | Invoice editing |
| `/invoices/:invoiceId/print` | Invoice print |
| `/expenses` | Expenses |
| `/payments` | Salary and payments |
| `/reports` | Reports |
| `/settings` | Settings, tax, team access, failed email queue |
| `/profile` | Profile |

## Developer

| Route | Surface |
| --- | --- |
| `/work` | Dashboard and assigned projects |
| `/work/tasks` | Assigned tasks and status controls |
| `/work/salary` | Salary information |
| `/work/messages` | Messaging and meetings |
| `/work/notifications` | Notifications |
| `/settings` | Settings and security |

## Client

| Route | Surface |
| --- | --- |
| `/portal` | Dashboard |
| `/portal/projects` | Projects |
| `/portal/projects/:projectId` | Project progress, milestones, updates, documents |
| `/portal/documents` | Documents |
| `/portal/invoices` | Invoices |
| `/portal/invoices/:invoiceId` | Invoice details and payments |
| `/portal/invoices/:invoiceId/print` | Invoice print |
| `/portal/messages` | Messaging and meetings |
| `/portal/notifications` | Notifications |
| `/portal/profile` | Profile |
| `/settings` | Settings and security |

## Employer

| Route | Surface |
| --- | --- |
| `/company` | Dashboard and projects |
| `/company/projects/:projectId` | Project details and authorized team information |
| `/company/messages` | Messaging and meetings |
| `/company/security` | Account security |
| `/settings` | Redirects employers to `/company/security` |

## Shared overlays

Meeting host, incoming and outgoing calls, pre-join, device settings, messaging compose dialogs, CRM modals, action menus, account menu, mobile drawer, toasts.

## Outside scope

Salary for clients, invoices for developers, employer invoices, and a dedicated not-found page are not implemented routes.
