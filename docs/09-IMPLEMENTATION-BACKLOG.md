# Implementation backlog

Milestones follow specification §7: A metrics/source/contract, B authorized dashboards and drill-down, C offline
freshness and export, D profiling and learning labs, E release evidence.

## Done in RP-A (milestones A and part of B)

Net merchandise sales from an owner-imported `sales_export.v1` file, with preview, dedupe, corrections, coverage
and reconciliation. Roles and location scope are enforced on the service. Trend, accessible table and snapshot
drill-down are in place. See [progress](10-PROGRESS-AND-HANDOFF.md).

## Next slices (proposed, in order)

| Slice | Requirement | Acceptance | Depends on |
| --- | --- | --- | --- |
| RP-B1 | RP-03 offline cache | Encrypted or protected aggregate cache keyed by business, grant scope, formula, snapshot, period and currency. Owner-approved maximum offline lifetime. Purge on logout or 401. No detail or export offline. Refresh on resume. | Owner approves the TTL and lifetime |
| RP-B2 | RP-04 saved views | Filter definitions saved per identity and revalidated on reopen; missing sites labeled | none |
| RP-B3 | RP-04 export | Reauthorize; freeze the snapshot revision; CSV formula protection; bounded rows; explicit destination; filters, time zone and formula version in the file | none |
| RP-B4 | Period comparison | Equal complete periods only; prior zero means no percentage | none |
| RP-B5 | Restricted-viewer disclosure | Withhold small groups, including differencing across filters | Owner approves the threshold |
| RP-B6 | Owner UI for locations, members and revocation | Same API as the operator flows; last-owner protection | none |
| RP-B7 | Rejected-row export from preview | Sanitized row-error CSV | none |
| RP-C1 | Inventory, order, support and workforce metrics | Each needs its own authorized source and coverage rule | Separate source approvals |
| RP-D1 | Profiling | Profile build on an identified device; 12-month series with 1,000 rows; p50/p95, memory, frames | Physical device |
| RP-E1 | Release | Owner key, permanent ID, HTTPS service, upgrade test, iOS build on a Mac | Owner actions |

## Documentation

The specification lists more deliverables than RP-A justifies writing now. Still to write:

- `01-PRODUCT-REQUIREMENTS.md`
- `02-USER-FLOWS-AND-UX.md`
- `05-SECURITY-AND-PERMISSIONS.md` (the matrix lives in [architecture §7](03-ARCHITECTURE.md#7-security-privacy-and-egress) for now)
- `07-MOBILE-BUILD-AND-RELEASE.md` (see [release evidence](RELEASE-EVIDENCE.md) for now)
- `08-PERFORMANCE-AND-ACCESSIBILITY.md`
- `11-PORTFOLIO-EVIDENCE.md`
- `DEVICE-COMPATIBILITY.md`, `REAL-DATA-ONBOARDING.md`, `SCREEN-DESIGN-SPEC.md` (with wireframes),
  `REQUIREMENTS-TRACEABILITY.md`
- An OpenAPI 3.1 file
- The remaining learning documents `00`–`04` and `06`–`10`

Each will be written from verified behavior, not ahead of it.
