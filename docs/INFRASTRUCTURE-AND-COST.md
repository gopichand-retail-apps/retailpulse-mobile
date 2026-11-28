# Infrastructure and cost register

Incremental spend: **$0**. Checked 2026-11-28. Everything below runs locally on existing hardware, and no
account, card, trial, cloud build, store or hosted service is used.

| Item | Provider | Plan | Billing certainty | Quota or limit | Fallback |
| --- | --- | --- | --- | --- | --- |
| Reporting service | Local Node 24.15.0 (workspace copy) | Open source | Not billable | Process-local limits; 127.0.0.1 only | n/a |
| Database | Built-in `node:sqlite` file | Open source | Not billable | Local disk | n/a |
| Flutter 3.50.1, Dart 3.14, Gradle 9.5.0, JDK 21.0.11+10 | Local toolchains | Open source | Not billable | Local CPU | n/a |
| Android emulator `RetailPulse_RPA_API35` | Local Android SDK | Free | Not billable | Local RAM, 6 GB data partition | n/a |
| Packages | pub.dev, npm registry | Public registries, free downloads | Not billable | Locks committed | Offline cache |
| iOS build | Not used | n/a | n/a | Needs an eligible Mac with Xcode | Pending (owner hardware) |
| HTTPS hosting, monitoring, AI | Not used | n/a | n/a | n/a | Left disconnected |

Before any remote use, verify the provider's current official terms and allowed use, any hard caps, the billing
linkage, and combined platform usage. Record the result here first. Alerts are not spending caps. If eligibility or
cost cannot be verified, the integration stays disconnected.

## Hosted projection proposal

SQLite schema 2 is the reference. The first external candidate would use a dedicated RetailPulse Mobile
PostgreSQL database and HTTPS API. The app would remain a reporting projection. Imports would be owner-only,
with scoped dashboard and drill-down reads for granted users. Provider, region, identity, retention, operations
owner, support contact and recovery targets await owner review. A managed PostgreSQL service such as Neon is a
candidate. The current Node API needs a separate hosting profile and database adapter before any runtime trial.

1. Take and restore a private SQLite backup, freeze imports for cutover, and record the final business revision.
   Rehearse using an isolated synthetic SQLite book first.
2. Apply a versioned PostgreSQL schema to an isolated target under a migration role. Preserve business, source,
   store, fact, batch and audit IDs, both revision fields, declarations and blocked days. Store business dates
   as `DATE` and minor units/revisions as `BIGINT`. Retain both uniqueness constraints on fact revisions
   and current logical lines, and both replay uniqueness constraints on batch digest and preview ID.
   Re-enroll hosted identity before exposure. Start fresh hosted sessions, preview tokens and report snapshots.
3. Serialize import writers per business inside a pinned transaction. Commit fact revisions, coverage, audit
   and visible revision together. Reconcile counts, exact amounts by store/day/currency, blocked and missing
   days, grants, cursors and rejected replay. Run concurrent and lost-response cases, cold start and independent
   backup restore before pointing an authorized mobile build at the target.
4. Use a restricted synthetic pilot before an owner-approved rollout. Halt on reconciliation, grant, latency or
   budget errors. Keep the frozen SQLite backup. Before returning to SQLite after any hosted writes, export and
   reconcile the new receipts and facts against the restored copy with writers paused. Confirm the previous
   endpoint and revision before reopening imports.

Planning load only. Ten viewers refreshing six times per busy hour, plus one import preview and commit, would
produce 62 API requests in that hour before sign-in, scope, drill-down and retries. The API currently caps CSV
at 1 MiB and 5,000 rows. Measure requests, statements per import, CPU, latency, cold starts, retained storage,
backup storage and egress with that load before choosing a provider or runtime. Budget ceiling is $0 incremental.
Hosted plan eligibility and shared quota are unverified. On quota or connectivity failure, show unavailable
coverage and retry the same import confirmation when its outcome is uncertain.
