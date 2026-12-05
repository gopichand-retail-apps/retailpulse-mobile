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

This historical runbook applies to the SQLite HTTPS rehearsal. Use RETAILPULSE_ENV=rehearsal with a
loopback localhost origin and private disposable certificate. For connected production follow the
[PostgreSQL and identity deployment](#connected-release-deployment) below. The service still uses
one dedicated retailpulse OS account and Node terminates TLS directly.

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
   `RETAILPULSE_TLS_KEY` in a protected rehearsal-specific environment file. Use `umask 077` for operator commands.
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


## Connected release deployment

The manifest is [retailpulse.service](../deploy/retailpulse.service) with [the production environment template](../deploy/service.env.example). The proposed hosts are an owner-approved Linux Node host, Neon for the reporting book and one approved Supabase Auth project per environment. Protect the runtime URL and TLS key outside the checkout. Use a separate migration account, with the runtime grants from [postgres-roles.sql](../deploy/postgres-roles.sql). The server requires a migrated schema and at least one active staff binding before it opens the production listener. The migration account is absent from the unit environment. The service accepts a direct PostgreSQL URL, enforces certificate validation, and caps the local pool at four connections. Use the direct endpoint for migrations and verify actual transport and rotation in staging.

| Resource | $0 pilot estimate and qualification |
| --- | --- |
| HTTPS API, DNS and TLS | $0 incremental on an explicitly approved existing host and domain with certificate renewal. This is conditional on the owner confirming service capacity, availability, OS maintenance and allowed use. |
| Neon PostgreSQL | The public Free listing shows 100 CU-hours per project per month and 1 GB per project. Confirm regional availability, compute limits, aggregate storage, egress, restore window and the account’s current headroom. Use the public budget in the sizing calculation and measure actual Neon usage before increasing the pilot. [Neon pricing](https://neon.com/pricing) |
| Supabase Auth | The public Free listing shows 50,000 MAU, two active projects and 5 GB uncached egress. Count unique active staff across all apps sharing the issuer. Confirm the owner’s projects, provider eligibility, quota and email delivery if the enrollment method needs email. [Supabase pricing](https://supabase.com/pricing) |
| Recovery and support | $0 incremental only with approved independent encrypted backup storage, a verified recovery secret and a support destination staffed by the operator. |

For sizing, a pilot with 20 staff, one daily report and four additional reads each produces at most 3,000 client report requests per month at 30 days, plus logins and imports. With a 25 KiB response budget that is about 73 MiB of API response data. At a hypothetical 0.25 CU while active for four hours daily, a 30-day month uses 30 CU-hours. Idle timers, parallel apps, branch activity, database traffic, retained historical facts, backup storage and browser auth traffic must be measured on the approved environment. See the recorded local 5,000-row test in [release evidence](RELEASE-EVIDENCE.md). Use redacted request durations and statuses for 429, 503, import reconciliation failures, source watermark gaps and sustained high latency. On quota failure the API reports a retryable failure, and a previously sent confirmation can be checked using the same receipt key. There is no paid fallback.

### Cutover and recovery

1. Inventory SQLite schema, business, source, location, staff and grant IDs, snapshots, in-flight previews and original payload form. Take an encrypted backup with **tools/operator.ts backup**, restore to a new private path and migrate that copy to the current schema. Keep the unchanged source and backup.
2. Apply the PostgreSQL schema with **node tools/postgres-transfer.ts migrate** and the protected **RETAILPULSE_PG_MIGRATION_URL**. Freeze the old writer before the authoritative copy. Run **node tools/postgres-transfer.ts transfer <restored-copy>** against an empty shadow target. It compares canonical per-table hashes and counts and exact per-location currency totals. Any mismatch rolls back the copy. Inspect the last SQLite revision and the target revision before enabling writes.
3. Preserve unexpired commits and cursors across the switch. A previously issued SQLite session cannot authorize the connected API. Use a fresh linked identity, replay a known receipt and read a historical snapshot, then run one isolated correction and compare totals and old-line visibility. Check an expired cursor produces a fresh-report action.
4. Before PostgreSQL has new writes, rollback by directing clients to the frozen old writer with approved matching identity and service settings. Once PostgreSQL has new writes, pause ingestion, archive its new batches, reconcile revisions and recover forward on a clean PostgreSQL target. Copying the old SQLite book back over the database would discard acknowledged writes.
5. For PostgreSQL disaster recovery, the operator records a consistent protected **pg_dump** from the direct endpoint and restores it into a fresh authorized target with **pg_restore**. Keep a separately encrypted backup, verify grants, receipt replay, counts, stock-independent per-currency totals and historical pages from the recovered target. Confirm backup frequency, maximum acceptable data loss and time to reopen, recovery keys, rotation and operator contacts before production. Stage the restore under the runtime role before releasing writes.

### Issuer and provider enrollment

1. The identity operator configures Supabase Auth with asymmetric JWT keys, public sign-up off, anonymous sign-in off, and manual identity linking enabled only for controlled enrollment. Restrict provider applications to intended accounts or groups where supported. Use distinct environment and app callback registrations. Disable any sign-in method after enrollment that the operator has not approved for staff use. [Supabase general configuration](https://supabase.com/docs/guides/auth/general-configuration) · [Identity linking](https://supabase.com/docs/guides/auth/auth-identity-linking)
2. Create the issuer identity through the admin interface. Verify the person against the organization’s staff directory, hand over the initial sign-in securely, and manually link the verified provider identity while signed in as that staff member. Record the issuer UUID and confirmed provider identity, and keep the existing immutable RetailPulse person ID and business/location grant. Use an operator-controlled enrollment address and verify the issuer’s automatic-linking behavior in staging. Do not enroll by matching email or domain. A test account reusing an external email must acquire neither a new issuer identity nor access to the pre-enrolled subject.
3. With the verified staff member, obtain short-lived issuer proof from the controlled enrollment session into a protected file. The migration operator runs **node tools/postgres-transfer.ts link <protected-access-token-file> <staff-id>** with **RETAILPULSE_AUTH_ISSUER** and the migration URL. The command verifies issuer, signing key, audience, expiry and subject, then stores the binding. The person ID comes from the verified staff record. Check an unknown subject receives 403, and retire the token file through the enrollment process. Revocation sets **staff_identity.revoked_at**, **person.disabled_at** or **location_grant.revoked_at** through the authorized operator path and revokes the issuer session where appropriate.
4. Register the provider callback as the Supabase project’s **/auth/v1/callback**. Register the native return URL in the Supabase allowlist as **<application-id>.auth://callback**, using the actual Android package or iOS bundle ID. Set Flutter **RP_API_BASE**, **RP_AUTH_ORIGIN**, **RP_AUTH_PUBLISHABLE_KEY**, **RP_AUTH_CALLBACK_SCHEME** and comma-separated **RP_AUTH_PROVIDERS**. Supported identifiers are **google**, **azure**, **apple** and **facebook**. Register the Azure tenant, the Apple services identifier and rotating client secret, and the other provider client credentials in the approved issuer configuration. The mobile bundle uses a publishable key only. [Native callbacks](https://supabase.com/docs/guides/auth/native-mobile-deep-linking)
5. For every configured provider on physical Android and iOS, verify the exact production scheme returns to the initiating app, cancellation leaves the sign-in screen usable, expiry rotates or purges the secure credential, an unknown signup leaves no user row, and removing the app grant blocks the next report and receipt replay. Inspect outbound destinations and confirm that protected groups and duplicate-email identities are denied. These checks authorize enabling each provider. The isolated JWT and browser fixtures cover app behavior locally.

### Promotion checklist

The operations owner approves the support and privacy URLs, registered app identity, Android version code and upload signer before release. Compare the signed AAB manifest, SDK inventory, output digest and expected package and signer with the owner’s Play record. Run install and upgrade on ARM64 hardware via the intended test track, including 16 KB operation where applicable, TalkBack, file chooser, offline/reconnect and both access roles. Record Play Data safety for configured identity and reporting destinations, reviewer access, audience, content rating and retention. Pause rollout for denied-scope regressions, receipt inconsistencies or identity callback failure and use a higher version code for the corrective release. [Play target API](https://support.google.com/googleplay/android-developer/answer/11926878) · [16 KB checks](https://developer.android.com/guide/practices/page-sizes)
