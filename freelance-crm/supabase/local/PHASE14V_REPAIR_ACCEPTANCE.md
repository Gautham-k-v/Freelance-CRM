# Phase 14V-REPAIR acceptance

Sanitized. Screenshots stay in the gitignored local directory because they can include original account names.

## Result

The administrator Employers layout defect was reproduced, traced to shared table and readiness CSS, and corrected. Shared tables now wrap long content, keep essential columns visible, and switch to cards below 1440px. PR `#9` remains open. `main` is unchanged. Production was not deployed. Phase 15 was not started.

## Employers root cause

At a 1440px viewport the remaining content area was about 1120px, later 1054px inside the table region. The Employers table forced `width: 100%` with automatic layout across nine columns. Compact readiness reused the two-column `.readiness-list` grid with `minmax(0, 1fr)` tracks and had no compact CSS. Labels and values overflowed 24px tracks. The Created heading compressed to about 74px. Active accounts also rendered the approval-ineligibility sentence in the compact cell.

## Corrections

- Compact readiness is a single-column summary. Long ineligibility reasons stay on the detail or review panel.
- Active-account lifecycle text is not shown as a compact table error.
- Shared tables use content-aware width, unwrapped headings, date-column nowrap, and bounded wrapping for long text.
- Desktop content uses the remaining width after the sidebar.
- Secondary columns hide from table-region container width.
- Tables switch to cards below 1440px so essential columns are not covered by sticky actions.
- Dashboard preview rows stack title and facts.

## Evidence

- Before Employers screenshots: `phase14v-repair-screens/before/`
- After Employers screenshots: `phase14v-repair-screens/after/`
- Populated route audit: `phase14v-repair-screens/audit/`
- Long-content table recapture: `phase14v-repair-screens/tables/`
- Routes visually reviewed: 59 populated surfaces from `src/App.jsx`
- ESLint: pass
- Vitest: 35 files, 189 tests, pass
- Local production build: pass
- GitHub Pages production-base build: pass
- Original users restored to 8 after fixture cleanup
- R69 residual media-token window remains recorded in `PHASE14V_R69_RECONCILIATION.md`

## Remaining limitations

- Native browser zoom was not used. CSS zoom at 125% and 200% was used as equivalent reflow testing.
- VoiceOver and NVDA remain deferred.
- No dedicated not-found page is implemented.
- R69 residual reconnect remains possible within the 60-second join TTL.
- Final merge readiness is not declared while that mandatory security residual remains.
