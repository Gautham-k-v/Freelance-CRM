# Phase 14P-CLOSURE — final visual verification and media security resolution

Sanitized execution specification. Do not record credentials, tokens, original message bodies, original account emails, or private media.

## Objective

Close the remaining mandatory acceptance gaps from Phase 14P, Phase 14V, and Phase 14V-REPAIR. Do not repeat completed global design audits. Do not redesign the CRM. Preserve verified improvements.

## Starting identities

- Branch: `feature/advanced-meeting-platform`
- Starting HEAD: `f202fa8d70d1301266ee51ca7792d76410522dfa`
- `origin/develop`: `2200ce2c0d8fa9930f973da749472285897c6dec`
- `origin/main`: `7ba4755bf6b86525986d235c5947d92098eca237`
- PR `#9` remains open

If the actual feature HEAD has advanced, preserve subsequent verified commits. Do not reset.

## Required work

1. Recapture non-table routes affected by the last shared CSS correction.
2. Review the table-to-card breakpoint against actual content width.
3. Attempt native browser zoom, or document the limitation and a manual checklist.
4. Implement a dedicated branded not-found page if none exists.
5. Re-evaluate R69 against the original master security contract and supported LiveKit behavior.
6. Run failure-condition media tests and measure publication and subscription access.
7. Preserve original data, commit incrementally, and report actual results.

## Constraints

- Do not merge PR `#9`
- Do not modify `main`
- Do not deploy
- Do not start Phase 15
- Do not activate paid or hosted infrastructure
- Do not silently redefine R69
- Do not report final merge readiness while the mandatory security contract remains unsatisfied
