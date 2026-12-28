# Phase 14U responsive and accessibility verification

Genuine browser checks used Playwright against `http://127.0.0.1:5173` with disposable Phase 14U fixtures. Automated contrast math is supporting evidence only. This is not a full accessibility compliance claim.

## Viewports

1920, 1440, 1024, 768, 375, and 320.

## Roles

Administrator, developer, client, and employer. Public login chooser was also checked at every width.

## Results

- Document overflow: none on home or messages for every role and width.
- Mobile menu: Open menu was visible below 1024px for every role. Escape closed the drawer.
- Messaging composer: Send remained 40px tall. Composer did not cause document overflow at 375 or 320.
- Keyboard focus: Tab produced a visible outline or focus ring on the sampled pages.
- Messaging dialog: Escape closed the new-direct-message dialog.
- Leads table: document overflow stayed false at 1440 and 768. The table used intentional internal scrolling at 1440.

## Contrast

After the muted-text correction:

- Primary text on page background: 16.43:1
- Muted text `#5b6472` on page background: 5.54:1
- Faint text `#616b78` on page background: 5.01:1
- White on indigo: 6.29:1
- Danger on white: 6.47:1

## Limits

- VoiceOver and NVDA verification is deferred to Phase 18.
- Broader manual accessibility review is deferred to Phase 18.
- Contrast checks used token values, not every rendered pixel pair.
- Reduced-motion rules now cover the button spinner, messaging workspace, and drawer transition. Other incidental transitions were not exhaustively inventoried.
- Full WCAG compliance is not claimed.
