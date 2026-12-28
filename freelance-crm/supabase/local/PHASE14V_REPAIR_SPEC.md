# Phase 14V-REPAIR specification

Sanitized. Do not record credentials, tokens, original message bodies, original account emails, or private media here.

## Objective

Detect and correct confirmed broken layouts across the Freelance CRM. Previous zero document-overflow results are insufficient. Internal overlap, clipping, compression, and wrapping must be inspected.

This is the mandatory corrective follow-up to Phase 14V.

## Reported defect

Administrator Employers page `/employers` showed overlapping readiness labels and values, a compressed Created column, truncated headings, excessive row height, uncontrolled wrapping, poor column widths, empty row space, and misleading approval-ineligibility prominence for active accounts.

## Execution

- Continue on `feature/advanced-meeting-platform` from the actual latest synchronized HEAD.
- Preserve accepted commits. Do not reset, merge PR `#9`, modify `main`, deploy, or start Phase 15.
- Reproduce the Employers defect in a genuine browser before correcting it.
- Fix shared table and account-readiness layout at the shared-component level.
- Inspect every implemented route from application configuration.
- Use disposable fixtures with realistic long content.
- Do not treat a passing build, unit tests, or zero document overflow as visual acceptance.
- Retain the outstanding R69 residual media-token limitation. Do not declare final merge readiness while a mandatory security blocker remains.

## Design system

Preserve Phase 14U tokens, Inter, shared components, and the dark meeting canvas. Do not introduce another global theme.
