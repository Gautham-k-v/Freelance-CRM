# Freelance CRM design-system usage

Sanitized. This is the durable visual contract for later work.

## Tokens

Use the semantic tokens in `src/index.css`. Do not hardcode the Phase 14U palette in components.

- Primary: `--indigo`, `--indigo-hover`, `--indigo-active`
- Surfaces: `--bg`, `--surface`, `--surface-muted`
- Text: `--text`, `--muted`, `--faint`
- Status: `--danger`, `--success`, `--warning`, `--info`
- Meeting canvas: `--media-canvas`, `--media-tile`

Preserve Inter, the existing spacing, radius, shadow, control-height, and breakpoint scales.

## Shared components

Inspect these before creating a new control:

- `src/components/Button.jsx` and `PrimaryButton.jsx`
- `src/components/PageHeader.jsx`
- `src/components/Modal.jsx`
- `src/components/SearchInput.jsx`
- `src/components/FilterDropdown.jsx`
- `src/components/EmptyState.jsx`, `ErrorState.jsx`, `Skeleton.jsx`
- `src/context/ToastContext.jsx`

## Buttons

- Primary: the main page or dialog action
- Secondary: cancel, back, close, filter, export, view
- Ghost: low-emphasis contextual actions
- Destructive: delete, remove, revoke, reject, end meeting for everyone
- Icon buttons: use `.icon-btn` with an accessible name

Do not stretch ordinary desktop actions across a card unless the layout is a mobile form action.

## Forms

Place text, select, textarea, date, and month controls in `.field`, `.filter`, or `.search`. Keep native date, time, month, password, and file behavior. Preserve labels, required markers, helper text, and existing validation.

## Tables, cards, and overlays

Reuse shared table, badge, card, modal, and menu styles. Keep sticky action columns and internal table scrolling. Do not introduce a second modal system.

Shared tables use content-aware width (`width: max-content; min-width: 100%`) so columns are not squeezed into the remaining content area. Headings stay unwrapped. Date columns use `.col-date`. Compact account readiness uses a single-column `.readiness-compact` summary. Long approval-ineligibility reasons stay on the detail or review panel. Active-account lifecycle text is not shown as a compact table error. Desktop content uses the remaining width after the sidebar. Secondary columns hide from the table-region container width. Long table text wraps within a bounded column so essential status, readiness, amount, and action columns stay visible. Tables switch to cards below 1440px when the remaining content area cannot keep those columns readable. Sticky action columns must not cover readiness, status, or date values.

Available content width is the viewport minus sidebar, header, padding, and nested panels. Do not treat viewport width as content width. Do not treat zero document overflow as proof that internal layout is intact.

## Intentional native-control exceptions

Correctly styled native controls may remain:

- Header account chip and Sign out
- Action-menu items
- Conversation and messaging list buttons
- Meeting control bar
- Hidden file inputs
- Native date, time, month, checkbox, and password-manager fields
- Public tracking page isolation from CRM providers, LiveKit, and Google Fonts

## Accessibility

Keep visible focus, accessible names, form labels, dialog Escape handling, and reduced-motion support. Do not claim full WCAG compliance from automated checks alone.
