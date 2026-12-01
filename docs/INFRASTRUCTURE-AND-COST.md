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

## V7 deployment on an owner-managed Linux host

The local rehearsal uses the same HTTPS entry point as the production profile. The production profile needs
one approved Linux host, local persistent storage, a DNS name with a trusted certificate, and a dedicated
`retailpulse` operating-system user. The Node service terminates TLS directly on port 443. SQLite remains
the reporting authority in both profiles. Schema 2 and the Flutter v1 API are carried forward. PostgreSQL
and Workers remain future options if availability, capacity or deployment measurements require a change.

| Resource | Planned cost | Condition |
| --- | --- | --- |
| One Linux host and local SQLite volume | $0 incremental on an explicitly approved existing host | Confirm availability, commercial eligibility, owner, OS patching, space and network cap. |
| DNS and public TLS | $0 with an approved existing domain and free certificate issuance | Confirm record control, renewal and firewall policy. Rehearse certificate rotation. |
| Independent encrypted backup storage | $0 on an approved existing independent device or volume | Confirm retention, access controls, capacity, recovery key custody and off-host copy. |
| Privacy and support page | $0 on an approved static HTTPS host | Publish `deploy/public/index.html` after confirming the operator’s contact and retention policy. |

### Provision and migrate

1. Install the pinned Node 24 toolchain in the path from `deploy/retailpulse.service`. Stage a versioned,
   read-only source directory. Run `npm ci --omit=dev` from the locked source. Use a private local filesystem
   with SQLite locking, durable flush and hard links. Keep the database and TLS files outside the release
   directory. Permit port 443 only to the intended audience during the pilot.
2. Create the dedicated service account and private `/var/lib/retailpulse` volume directory with mode 0700.
   The account can write this directory. The source, systemd unit and environment file are root-owned.
   Allow the service account to read the TLS certificate and private key, with key access limited to its
   group. Set `RETAILPULSE_ORIGIN`, `RETAILPULSE_DB`, `RETAILPULSE_TLS_CERT` and
   `RETAILPULSE_TLS_KEY` using `deploy/service.env.example`. Use `umask 077` for operator commands.
3. Start from an empty volume with `node --env-file=/etc/retailpulse/service.env tools/operator.ts bootstrap
   <owner-spec.json> <protected-password-file>` as the service account. Use a validated owner specification
   and a one-time secret handoff. Enroll viewers using the authenticated owner’s `POST /v1/members` and
   correct location grants. Remove the enrollment password file after use. The mobile app signs in with
   the issued accounts.
4. For an existing book, freeze imports and take an encrypted backup. Restore to a new path, reconcile all
   business, source and fact IDs, receipts and revisions, and verify locations and exact per-currency amounts.
   Run `node --env-file=/etc/retailpulse/service.env tools/operator.ts migrate` against the restored path if
   it has schema 1. The HTTPS entry point requires the current schema and an enrolled business. Retain the
   source archive and pre-cutover book. Only one active instance may serve the accepted book.
5. Use the systemd unit from `deploy/`, start it and verify the trusted DNS name over HTTPS. Capture readiness,
   an owner import and replay, both roles’ report outcomes and a controlled service restart before enabling any
   release clients.

### Backup, recovery and incident response

- Create a protected file containing 32 cryptographically random bytes encoded as 64 hex characters. Store it
  separately from the backups and keep a recovery copy under owner control. Run
  `node --env-file=<service.env> tools/operator.ts backup <book.sqlite> <new-path.rpbackup> <key-file>`.
  Copy the encrypted artifact off-host and verify the copy before expiring any retained backup.
- Run `node --env-file=<service.env> tools/operator.ts restore <backup.rpbackup> <new-book.sqlite> <key-file>`.
  The format uses an authenticated version header and AES-256-GCM. The online SQLite backup includes committed
  WAL content. The tool validates the recovered schema, SQLite integrity and foreign keys in private temporary
  storage, clears bearer sessions, and publishes only into a fresh target on the same filesystem as the staging
  directory. The existing live book is preserved. Use encrypted storage for the original database and staging
  directory. If a process was terminated, inspect its isolated `.retailpulse-recovery-*` directory for residual
  plaintext and remove it after confirming the process exited.
- Recover in isolation first. Compare batch identities, revision, counts, accepted/rejected coverage and exact
  currency totals. Reconcile password changes, account disablements and grant revocations made after the
  backup before allowing users to reconnect. Recheck viewer and owner access and replay a known import.
- Capture `/readyz`, disk headroom, TLS expiry, restarts and the 429/5xx rate from redacted systemd logs.
  Request logs carry correlation ID, route template, status and latency. Keep logs off public endpoints.
  Watch denied reports and reconciliation failures, and review sustained admission errors before accepting
  more users. On service outage users see a retry state. An uncertain import can retry the same confirmation.
- Keep writes paused if scope, data or recovery checks fail. Preserve the failed volume, switch the service
  back to its prior verified binary or reconciled volume, verify readiness and the two-role workflow, and then
  reopen traffic. Reconcile any imports made since the last backup before reopening writes. A mobile rollback
  on Play uses a corrective build with a higher versionCode and the same permanent signing identities.

The owner still needs to designate the operator, support contact, deletion/retention schedule and acceptable
data-loss and recovery-time objectives. Separately qualify host capacity. Ten viewers refreshing six times
per busy hour and one import would send at least 62 requests before scope refreshes, retries and drill-down.
Measure latency, CPU, disk, Argon2id concurrency, egress and backups against the actual host limits.

## Future PostgreSQL projection proposal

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
