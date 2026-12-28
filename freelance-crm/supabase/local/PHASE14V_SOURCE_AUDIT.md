# Phase 14V source audit

Sanitized. Source inspection is not browser acceptance. Confirmed visual defects require genuine browser review.

## Shared system

The application already uses Inter, Phase 14U tokens, shared `.btn` variants, `.field` / `.filter` / `.search` control styles, `PageHeader`, `Modal`, `ToastProvider`, `EmptyState`, `ErrorState`, and `Skeleton`.

Native inputs and selects without a class name are usually styled by a parent `.field` or `.filter`. Those are not automatic defects.

## Candidate issues from source

| ID | Route | Component | File | Existing appearance | Expected design | Severity | Proposed correction |
| --- | --- | --- | --- | --- | --- | --- | --- |
| S-01 | Developer shell | Sidebar | `src/components/Sidebar.jsx` | Logout is omitted for developers | Same logout control as other roles | Medium | Show the existing Logout control for developers |
| S-02 | Meetings | Pre-join and device settings | `MeetingPrejoin.jsx`, `MeetingStage.jsx` | Device selects sit in layout wrappers without `.field` styles | Shared select height, border, chevron, and focus ring | High | Apply shared field styling to meeting device selects |
| S-03 | Meetings | Schedule form | `MeetingPanel.jsx` | Title, agenda, and datetime controls are not in `.field` | Shared form-control styling | High | Wrap or style schedule controls with the shared field system |
| S-04 | Profile | Profile hero | `ProfilePage.jsx` | PageHeader `h1` plus a second profile `h1` | One page heading; profile name as a section heading or styled identity | Medium | Keep one `h1` and preserve the identity layout |
| S-05 | Meeting canvas | Participant tile | `src/index.css` | Hardcoded `#0b1220` | Semantic media token | Low | Tokenize the tile background |
| S-06 | Filters | Select chevron | `src/index.css` | SVG stroke `%236b7280` | Current muted or faint token color | Low | Update the chevron to the current muted color |
| S-07 | Design enforcement | Token test | `src/test/designTokens.test.js` | `split('*,', 2)` inspects only a short CSS slice | Check the stylesheet after the token block | Medium | Repair the test so later hardcoded hex values are detected |

## Allowlist candidates

These native controls are styled by dedicated CSS and are not treated as defects unless browser review shows otherwise:

- Header account chip and Sign out
- Action menu trigger and items
- Conversation desk items
- Messaging inbox and search-result buttons
- Developer project record cards
- Meeting control bar
- Hidden messaging file input
- Modal backdrop
- Progress-bar width inline styles
- Action-menu position inline styles

## Scan notes

- No `window.alert` usage in application source
- No hardcoded hex colors in JSX
- Most unclassed selects and textareas sit inside `.field`
- Global `button, input, select, textarea { font: inherit }` is a reset, not a complete control style
