# RetailPulse mobile architecture

Status as of 2026-11-29 · slice RP-A and V7 release rehearsal. Terms follow the specification:
**proposed**, **implemented**, **tested**, **field-verified**, **blocked**, **unverified**.

## Contents

1. [Scope and boundaries](#1-scope-and-boundaries)
2. [Overview](#2-overview)
3. [Decisions](#3-decisions)
4. [Module map](#4-module-map)
5. [Screens and navigation](#5-screens-and-navigation)
6. [Flows, failure and retry](#6-flows-failure-and-retry)
7. [Security, privacy and egress](#7-security-privacy-and-egress)
8. [Design and accessibility](#8-design-and-accessibility)
9. [Support matrix](#9-support-matrix)
10. [Capability status](#10-capability-status)
11. [Limits and extension rules](#11-limits-and-extension-rules)
12. [Connected release path](#12-connected-release-path)
13. [Use cases and independent checks](#13-use-cases-and-independent-checks)
14. [Trace a source line](#14-trace-a-source-line)

## 1. Scope and boundaries

**Users and jobs.**

- *Business owner:* enrolls data, imports exports, reads all locations.
- *Location manager:* reads assigned locations and their contributing lines.
- *Restricted viewer:* reads aggregates of assigned locations, with no rows and no export.

The job is to explain a reported net sales number down to the permitted source lines.

**Observed boundaries.**

- Archived APP-07 (`../../RetailPulse/retailpulse-backend`) is a Node ESM + SQLite analytics API. It has no
  employee authorization, uses UTC day windows, and reports a percentage at a zero baseline. The specification
  says those cannot be reused as business-local or comparable metrics, and the owner forbade changes to the ten
  existing apps.
- The modernization contracts C-07 (sale/return posting) and C-09 (reporting read) are proposed. The approved import contract is the versioned CSV.

**Chosen boundary.** This repository has its own small reporting service ([ADR 001](adr/001-reporting-service.md)).
The Node ESM API uses SQLite for loopback IT and PostgreSQL for the connected release. Writes serialize by business revision. It sits behind authentication, accepts only owner-imported
exports, and owns only metric definitions, imported facts, coverage and snapshots. It never writes to orders,
sales, stock, support or time systems.

## 2. Overview

```mermaid
flowchart LR
  subgraph Device["Android / iOS device"]
    UI["Flutter UI<br/>lib/features"] --> State["Riverpod state<br/>session · filter · series"]
    State --> Repo["Repositories<br/>report · import"]
    Repo --> Api["ApiClient<br/>lib/core/api_client.dart"]
    Store["SecureSessionStore<br/>Keystore / Keychain"] --- State
    Copy["retailpulse.model.json<br/>CopyCatalog"] --- UI
  end
  Api -- "HTTP debug loopback or profile-specific HTTPS" --> Http
  subgraph Service["Reporting service"]
    Http["http.ts<br/>Host/Origin, limits, envelope"] --> Routes["routes.ts"]
    Routes --> Identity["identity/*"]
    Routes --> Ingest["ingest/*"]
    Routes --> Reporting["reporting/*"]
    Identity & Ingest & Reporting --> DB[("SQLite IT or PostgreSQL release")]
  end
```

## 3. Decisions

| Decision | Alternatives | Why |
| --- | --- | --- |
| [ADR 001](adr/001-reporting-service.md): separate loopback reporting service in this repo | Modify APP-07; on-device-only book | Owner forbids APP-07 changes. Roles and a second scoped session need server enforcement. |
| SQLite via built-in `node:sqlite`, WAL, `BEGIN IMMEDIATE` | PostgreSQL | The spec keeps SQLite unless measured concurrency demands more. No extra service or cost. |
| Facts tagged with `revision` / `superseded_revision`; snapshot = business revision | Copy aggregates per snapshot | Exact historical drill-down without duplicating data. Visible revision changes atomically. |
| Riverpod 3.5 as the single state approach | Provider, Bloc, `setState` only | Named in the spec. Dispose-based cancellation plus discarding of late results. |
| ISO code money display (`USD 60.49`) | Locale symbol (`$60.49`) | In English, `intl` renders CAD as `$`, which is ambiguous beside USD. |
| Bars drawn with `CustomPainter` | Chart package | One small, legitimate chart need. Shapes differ by coverage, so color is not the only signal. |
| Server-side aggregation; the client never sums money | Client totals | The server owns money. The client formats integer minor units only. |
| Node HTTPS API with an explicit PostgreSQL release profile | SQLite on a private volume for rehearsal | A shared domain implementation and a transaction-pinned writer preserve receipts and past revisions when changing engines. |

## 4. Module map

| Module | Responsibility | Public contract | Owned data | Depends on | Extraction constraints |
| --- | --- | --- | --- | --- | --- |
| `server/identity` | Bootstrap, sessions, grants, scope | `bootstrapOwner`, `signIn`, `authenticate`, `signOut`, `addLocation`, `addMember`, `revokeGrant`, `describeScope`, `readableLocation` | `business`, `location`, `person`, `location_grant`, `session` | `db`, `audit`, `contracts` | `business.current_revision` is shared with ingest; extraction would need a revision service |
| `server/ingest` | Parse, classify, preview, commit | `parseSalesExport`, `previewImport`, `commitImport` | `data_source`, `import_preview`, `import_batch`, `sales_fact` | identity (`readableLocation`, `requireRole`), `db`, `audit` | Commit advances `business.current_revision` in the same transaction |
| `server/reporting` | Net sales series, snapshots, drill-down | `netSalesSeries`, `netSalesRows`, `netSalesDefinition` | `report_snapshot`, `server_secret` | identity, reads `import_batch` and `sales_fact` through an owned read projection | Reads ingest tables directly (a documented read projection; no writes) |
| `server/http`, `routes` | Transport, admission, error envelope | Routes in [contracts](04-DATA-AND-API-CONTRACTS.md#3-rest-routes) | none | all modules | none |
| `server/serve.ts`, `tools/operator.ts`, `tools/recovery.ts` | HTTPS startup, operator enrollment, migration and encrypted recovery | Configured origin, bootstrap, migrate, backup, restore | Entire SQLite book and encrypted backup | Node HTTPS, SQLite online backup, AES-GCM | One service instance and a private persistent volume |
| `lib/features/session` | Sign-in, scope, token storage | `sessionProvider`, `SessionStore` | secure-storage key `retailpulse.session.v1` | `ApiClient` | none |
| `lib/features/report` | Filter, series, chart, table, drill-down | `reportFilterProvider`, `seriesProvider`, `ReportRepository` | in-memory only | session, `ApiClient` | none |
| `lib/features/import` | Owner file pick, preview, commit | `ImportRepository`, `ExportFileSource` | none | session, `ApiClient` | none |

There are no cycles. The server's modules communicate by in-process calls only.

## 5. Screens and navigation

`MaterialApp` uses a session gate, not tabs:

- signed out → `SignInPage`
- signed in → `OverviewPage`, keyed by session
- pushed from the overview: `ImportPage` (owner only), `DrillDownPage`, and the filter bottom sheet

Signing out immediately clears the report selection and returns to the sign-in screen. A current scope request
that receives a 401 uses the same local purge. A change to effective grants, capabilities or source access closes
child routes and rebuilds the default selection from the confirmed scope. Refreshing coverage metadata without
an access change preserves the selected report. The wireframes and per-screen state specification remain in the
backlog.

| Screen | Primary action | States implemented |
| --- | --- | --- |
| Sign-in | Sign in | empty and invalid fields (focus moves to the first), refusal announced, rate-limited, unreachable |
| Overview | Read the metric; change filters | loading; complete, partial and missing coverage; owner/other onboarding; error with retry; session ended; restricted viewer |
| Filter sheet | Apply | typed date and calendar, order and length validation, cancel keeps the current report |
| Drill-down | Load more | loading, empty, expired snapshot, revoked access (rows cleared), retry, 1,000-row bound |
| Import | Preview, then confirm | no file, too large, not UTF-8, header invalid, rejected rows, already imported, unknown outcome → check again, receipt |

## 6. Flows, failure and retry

```mermaid
sequenceDiagram
  participant O as Owner app
  participant S as Service
  participant D as Reporting book
  O->>S: POST /v1/imports/previews (csv, coverage)
  S->>D: classify against committed facts (read)
  S-->>O: counts, totals, rejections, previewId
  O->>S: POST /v1/imports/previews/{id}/commit
  S->>D: Lock revision, classify, write batch and facts, reconcile totals, commit
  S-->>O: receipt (201), or the original receipt on repeat (200)
  participant M as Manager app
  M->>S: GET /v1/reports/net_sales/series
  S->>D: coverage + sums at revision R, store snapshot
  S-->>M: observation coverage, nullable amounts, source import bounds, totals, snapshotId
  M->>S: GET /v1/reports/net_sales/rows?snapshotId&cursor
  S->>D: recheck role, grant and expiry · rows visible at R
```

- **Commit timeout or unreachable service:** the import page reports an unknown outcome. *Check again* repeats the
  commit, which is idempotent per preview and per file hash.
- **Preview overtaken by another commit:** 409 `PREVIEW_STALE`, and the owner previews again.
- **Reconciliation mismatch:** rollback, 500 `RECONCILIATION_FAILED`, an audit row, and the previous revision stays
  visible.
- **Filter changed while loading:** the old request is aborted on provider dispose and its late result is discarded.
- **Drill-down after expiry (410) or revocation (404):** the rows already shown are cleared.
- **On resume:** the overview checks scope before reloading the series. Only the active token and latest request
  generation can apply a scope result or authorize a vault purge. Sign-in, sign-out and controller disposal supersede
  pending scope work. Vault mutations are serialized so a new token is written after an accepted clear. The server
  revocation request carries the originating token, while local sign-out takes effect immediately.
- **On return from filters or import:** the overview applies the returned selection only if it still belongs to the
  same session and access scope.

The report counts days with contributing facts as observed even when opposing lines sum to zero. An incompletely
covered USD +500 sale and −500 return yield two contributors, partial observation coverage and an unknown final
net. A verified empty day and a verified offsetting pair both yield numeric zero. A nonzero amount from partial
coverage is shown as observed. The API keeps the v1 point fields for existing clients and adds
`observationCoverage`. The updated app can also infer it from the contributor count on older services.
See the [series response contract](04-DATA-AND-API-CONTRACTS.md#3-rest-routes).

The freshness section shows the last commit time and the earliest and latest imported range endpoints for each
source at the selected location. The bounds can span gaps and extend outside the report period. The daily
coverage and totals apply to the report period displayed at the top of the overview.

## 7. Security, privacy and egress

| Role | Read aggregates | Read rows | Import | Manage locations and members |
| --- | --- | --- | --- | --- |
| Owner | All business locations | Yes | Yes | Yes |
| Location manager | Granted locations | Yes | No (403) | No (403) |
| Restricted viewer | Granted locations | No (403 `DETAIL_FORBIDDEN`) | No | No |

**Server controls.**

- Deny by default. Health and readiness are anonymous. IT and rehearsal also expose the synthetic password sign-in route.
- The development entry point accepts only a loopback `Host` on its bound port. The HTTPS entry point accepts
  the configured authority with TLS 1.2 or later and checks the certificate hostname and dates at startup.
  Both entry points reject browser origins and cross-site fetch requests.
- Bodies are limited to 64 KiB (1.5 MiB for previews), read as a stream. CSVs are limited to 1 MiB and 5,000 rows.
- Sign-in is limited to 20 per minute and runs after cheap validation, before Argon2id. Previews are limited to 12
  per minute per person, requests to 600 per minute, and concurrency to 8. A 429 includes `Retry-After: 60`.
- Responses carry `Cache-Control: no-store`, `nosniff`, and a correlation ID in a sanitized error envelope.
- Denied 403 and 404 responses are audited with actor, action, result and correlation ID.
- Passwords use Argon2id (64 MiB, 3 passes) with constant-work verification. Tokens are 256-bit random values
  stored only as SHA-256 hashes.
- Drill-down cursors are HMAC-SHA256 with a per-database key, bound to the snapshot, and only canonical encodings
  are accepted.

**Client controls.**

- The token lives in the Keystore or Keychain (`first_unlock_this_device`).
- Android store packaging checks the effective Flutter HTTPS origin against approved build configuration and
  verifies the selected upload certificate fingerprint. The disposable rehearsal profile accepts an isolated
  localhost certificate as a trust root for that origin. The store build rejects that define.
- App backup and device transfer are excluded (`allowBackup=false`, legacy rules, Android 12+ rules).
- Release network security permits no cleartext. The debug overlay allows cleartext to `127.0.0.1` and `localhost`
  only.
- Importing uses the system document picker (Storage Access Framework), so no storage permission is requested.

| Data | Destination | Purpose | Trigger | Retention | Deletion |
| --- | --- | --- | --- | --- | --- |
| Synthetic login and password | Loopback API | IT sign-in | Submit the form | The device holds no password | n/a |
| Issuer session | Approved issuer, system browser and reporting API | Connected sign-in | Select configured provider | The refresh credential stays in device secure storage until revoked or removed | Sign-out clears the local credential and revokes its issuer refresh session |
| Session token | Device secure storage | Stay signed in | Successful sign-in | Until sign-out or expiry (12 h absolute, 60 min idle) | Sign-out or confirmed session denial |
| Picked CSV contents | Configured reporting service | Preview and import | Owner picks a file and presses Preview | The raw file is parsed in memory. The normalized preview expires in 15 min and is removed opportunistically. Accepted lines remain as facts. | Owner-approved retention and data-request handling pending |

The connected client uses a system browser for sign-in. It contacts the configured Supabase Auth issuer and the selected identity provider. The API checks the issuer’s public signing keys and connects to the private PostgreSQL runtime endpoint. The client includes no advertising, analytics or crash-reporting SDK.

SQLite backup uses a consistent online snapshot followed by authenticated AES-256-GCM encryption.
Restore validates in private temporary storage, clears sessions and publishes to a fresh database path.
Fact and receipt identifiers, the active revision, grants and historical snapshot lineage are retained.
The operator reconciles changes newer than the backup before opening the restored book to clients.
See [the deployment and recovery runbook](INFRASTRUCTURE-AND-COST.md#v7-deployment-on-an-owner-managed-linux-host).

## 8. Design and accessibility

Tokens come from the specification and live in `lib/app/theme.dart`:

| Token | Light | Dark |
| --- | --- | --- |
| Paper | `#FAFAF8` | `#17202A` |
| Ink | `#212930` | `#E9EFF4` |
| Accent | `#244F82` | `#93C2F5` |
| Secondary series | `#936321` | `#E2B26B` |

Status colors are always paired with an icon and text. Every text and status token measures at least 4.5:1
against paper in a unit test.

- Spacing follows the 4/8/12/16/24/32 scale. Body text is 16, section titles 24, and figures are tabular.
- Layout is one column below 808 px of card width. Wider, the chart and table sit side by side. Below 480 px, or
  above 1.3× text scale, the table becomes labeled rows, so nothing scrolls horizontally.
- The chart uses filled bars for complete days, outlined bars for provisional amounts, diamonds for partial days
  with unknown net and circles for missing days. Its semantics summarize the range and both kinds of gaps.
  Screen-reader adjustment and keyboard arrows select a day and announce its amount and coverage. Each table
  row reads as one sentence.

**Pending.** The design-reference comparison the spec asks for (three references, two layouts) has not been
recorded. TalkBack, VoiceOver, 200% scaling on hardware and contrast in packaged builds are unverified.

## 9. Support matrix

| Target | Minimum | Evidence |
| --- | --- | --- |
| Android phone | API 24 (Flutter default), compile SDK 36 | Emulator `RetailPulse_RPA_API35` (Pixel 6 profile, Android 15, x86_64). No physical device yet. |
| Android tablet | API 24 | Wide layout covered by widget test only |
| iOS | Flutter default deployment target | Blocked: no Mac/Xcode in this environment |

The app works in portrait and landscape, with touch, keyboard and screen readers (the last two unverified on
device). It is online-only in RP-A.

## 10. Capability status

| Capability | Acceptance | Owner / path | Status | Evidence | Risk |
| --- | --- | --- | --- | --- | --- |
| RP-01 net sales with coverage | 1000 + (−200) = 800, currencies separated, inferred gaps and rejected days stay unknown | `server/reporting/net-sales.ts` | tested locally | `tests/reporting.test.ts` | Business dates come from source files. Full coverage requires the explicit sales and returns declarations. |
| Import with preview, dedupe, corrections | Re-import is a no-op; stale preview refused; failure keeps snapshot | `server/ingest/*` | tested | `tests/reporting.test.ts`, `tests/concurrency.test.ts` | Per-location batches only |
| Scoped reads and drill-down | Manager denied other locations; viewer has no rows; revoke stops paging | `server/identity/access.ts`, `server/reporting/*` | tested | `tests/reporting.test.ts`, `tests/http.test.ts` | Small-group withholding not built |
| RP-02 trend and accessible table | Table equals chart points; compact at large text | `lib/features/report/*` | tested (widget and emulator) | `test/overview_test.dart`, `integration_test/report_flow_test.dart` | Screen reader unverified on device |
| Stale-response protection | Older filter result never replaces newer | `lib/features/report/report_state.dart` | tested | `test/report_state_test.dart` | none |
| Session and grant changes | Late scope responses leave the active session and its selections intact | `lib/features/session/session_controller.dart`, `lib/app/app.dart` | tested locally | `test/session_test.dart`, `test/app_flow_test.dart` | Physical shared-device use awaits field testing |
| Coverage and source freshness | Offsetting partial days remain unknown and source bounds disclose gaps | `server/reporting/net-sales.ts`, `lib/features/report` | tested locally | `tests/reporting.test.ts`, `test/overview_test.dart` | Older clients retain their original wording |
| RP-03 offline cache | Time-limited aggregates, purge on logout | not built | proposed | none | — |
| RP-04 saved views and export | — | not built | proposed | none | — |
| RP-05 insights | Deterministic highlights | not built | proposed | none | — |

## 11. Limits and extension rules

- **New metrics** add a definition, a versioned formula and a coverage rule. A formula change bumps
  `formulaVersion`; old snapshots keep their version.
- **New sources** need their own schema id and an owner-approved import right. They map sign and basis once in a
  parser like `sales-export.ts`.
- **Never** sum money on the client. Never show a numeric zero without complete coverage. Never broaden a
  snapshot's scope from a cursor.
- **Schema changes** go into a new migration entry. Never edit version 1.


## 12. Connected release path

```mermaid
flowchart LR
    Picker["System file picker"] --> App["Flutter and Riverpod"]
    App --> Browser["System browser with PKCE"]
    Browser --> Issuer["Supabase Auth and configured IdP"]
    Browser --> App
    App -->|"HTTPS bearer and v1 API"| API["Node reporting API"]
    API -->|"Verify asymmetric keys and claims"| Issuer
    API -->|"Pinned transaction and current grants"| PG[("Private PostgreSQL")]
    Source["Authorized sales and returns export"] --> Picker
    IT["Loopback IT API"] --> SQLite[("Isolated SQLite file")]
    SQLite -->|"Verified copy into empty target"| PG
```

- The reporting API owns scope, publication, audit and report math. Native builds carry the issuer, public key, providers, callback scheme and API origin. The database URL and certificate key belong to the service. IT passwords and the connected issuer credential use different Keystore or Keychain keys. Token rotation keeps one login binding, which preserves the active import or report during a same-account refresh.
- PostgreSQL checks out one connection for the request. It sets business and actor context transaction-locally after authentication. Every query that reads or mutates business data checks scope in the domain module. The runtime role can read the required identity columns and mutate reporting tables. It cannot enroll identities, change schema or read legacy password hashes. The migration role applies the shared schema and owns the transfer. [Connection and transaction](../server/postgres.ts) · [Runtime grants](../deploy/postgres-roles.sql)
- The business row is the serialization point. A single version counter spans the business’s currencies, stores and import sources, so publishing each namespace uses the same lock order. The commit re-reads the immutable preview, checks current scope, reclassifies against committed facts and reconciles counts and currency totals before advancing the revision. Bounded queries fetch matching source keys and insert facts in chunks. A rollback leaves the batch, facts and business revision consistent. [Import](../server/ingest/imports.ts) · [Classifier](../server/ingest/classify.ts)
- The receipt alias persists a confirmed duplicate preview’s actor, file hash and original batch ID. Replaying after confirmation returns the same batch; it checks current permission and does not need the expiring preview. A legacy receipt preserved its existing preview key. Same bytes with changed coverage or returns declarations produce a conflict. [Schema](../server/migrate.ts)
- Snapshot metadata freezes a business revision and formula version, site, period and optional currency. Page cursors carry business date and stable fact row ID and are authenticated with the existing 32-byte database key. The copy preserves the key, snapshot IDs and row IDs, so an unexpired cursor works after a fresh authorized sign-in. The service checks role, grant, snapshot owner and expiry on each page. [Report and rows](../server/reporting/net-sales.ts) · [Cursor](../server/reporting/cursor.ts)
- The release uses the same API paths and string IDs as IT. In production any browser/provider email is ignored for authorization. A literal issuer and verified subject map to one existing person. Each request reads the current person status and role, then checks the relevant location grant. The sign-in and member creation endpoints are available in IT. Release enrollment runs through the operator’s verified binding. [Identity verifier](../server/identity/issuer.ts) · [Routes](../server/routes.ts)

```mermaid
sequenceDiagram
  actor Staff
  participant Flutter
  participant Issuer as Supabase Auth
  participant API as Reporting API
  participant DB as PostgreSQL
  Staff->>Flutter: Choose enabled provider
  Flutter->>Issuer: System browser and PKCE challenge
  Issuer-->>Flutter: App-specific callback with code
  Flutter->>Issuer: Exchange code with verifier
  Flutter->>API: GET /v1/scope with access token
  API->>DB: Read active issuer-subject binding and grants
  API-->>Flutter: Scope
  Flutter->>Flutter: Store refresh credential after access check
  Flutter->>API: Series or next page with current bearer
  API->>DB: Check grant and snapshot revision on pinned connection
  API-->>Flutter: Scoped amount or permitted rows
```

```mermaid
sequenceDiagram
  actor Operator
  participant Source as SQLite backup copy
  participant Target as Empty PostgreSQL book
  participant API
  Operator->>Source: Restore, verify and upgrade schema
  Operator->>Target: Apply schema with migration role
  Operator->>Target: Copy rows and key in one transaction
  Target-->>Operator: Counts, canonical hashes and per-store currency totals
  Operator->>API: Open with a fresh enrolled manager
  API->>Target: Check old snapshot and cursor
  Target-->>API: Historical rows at the original revision
  Operator->>API: Retry acknowledged file with original receipt key
  API-->>Operator: Original receipt after current grant check
```

## 13. Use cases and independent checks

The app has a session gate and one overview. The period bar and tune icon both open the filter sheet. Its date controls open native Material date dialogs. The owner can enter import through the **More actions** menu or the empty-book action. The import back arrow cancels the local preview. **View report** returns directly to the committed location and dates. **More actions** also offers refresh and sign-out. A drill-down opens a pushed screen with a load-more footer and a fresh-report action on expiry. There are no dashboard tabs.

| Actor and prerequisites | Screen or command path | Data and outcome | Independent check |
| --- | --- | --- | --- |
| Operator with an empty loopback book | **tools/operator.ts it-setup** or **bootstrap** with owner specification | One business, source, initial store and owner. Repeated bootstrap refuses an existing book. | Open the SQLite file with another connection and check IDs and grants. [Identity tests](../tests/identity.test.ts) |
| Release operator with verified pre-enrolled staff | **tools/postgres-transfer.ts link** with protected token proof and immutable staff ID | Active binding between issuer and subject and the person’s existing business role. No approval from profile metadata or email similarity. | A signed unknown subject with the owner’s email gets 403. Revoke the binding and a repeat import request gets 403. [PostgreSQL tests](../tests/postgres.test.ts) |
| Staff with current grant | Sign in → scope → overview. Resume, pull to refresh or menu refresh. | Reads current grants and default window. Expired connected sessions can rotate the secure refresh credential. Denial and sign-out purge the visible account. A response from the old sign-in cannot replace the new session. | Two delayed responses and two credentials on one device model. [Session tests](../test/session_test.dart) · [Provider callbacks](../test/native_auth_test.dart) |
| Owner with a source and file | Import → pick → preview → confirm or back | Picker cancellation stays on the form. Changed input invalidates the preview, including a late result after the location changes. Rejections list excluded source rows. Commit publishes a batch and returns the committed scope. | Assert no revision on preview, wait for a newer input before releasing the first request, and compare the receipt scope. [Import widget tests](../test/import_page_test.dart) · [Report tests](../tests/reporting.test.ts) |
| Owner with interrupted or repeated confirmation | Confirmation → **Check again** | An ambiguous write retries its original preview. Identical contents replay; declaration changes conflict. An unconfirmed expired preview requires a new review. A reconciliation failure keeps the previous revision. | Race two DB connections, delete an acknowledged duplicate’s preview, reopen storage and look up the receipt. [Concurrency tests](../tests/concurrency.test.ts) · [PostgreSQL tests](../tests/postgres.test.ts) |
| Manager with a store grant | Overview → chart or daily row → report filtered to the day and currency | Same service query with one business date and one currency. Filter sheet accepts date, store and currency, and Cancel preserves the current selection. | Compare the scoped response and table semantics after an out-of-order filter request. [Report state tests](../test/report_state_test.dart) · [Device test](../integration_test/report_flow_test.dart) |
| Manager or owner with a current snapshot | Overview → contributing records → load more | Keyset pagination reads visible facts at the selected revision. Disconnection keeps the same page request for retry. Expiry and denied reads clear existing rows. | Compare every returned ID across pages, revoke a grant and confirm a denied next page, then check historical rows after transfer. [Drill-down widget tests](../test/drilldown_test.dart) · [Recovery tests](../tests/recovery.test.ts) |
| Restricted viewer with a store grant | Sign in → aggregate report | Current location and currency filters apply. Import and drill-down actions are unavailable. A direct row request is denied, including for the viewer’s own snapshot. | Compare authorized aggregate points across two roles, then request contributing rows with the viewer identity. [HTTP tests](../tests/http.test.ts) |
| Operator after process restart or a recovery | Verify storage → start service → sign in again → open report or replay receipt | SQLite encrypted restore or database transfer retains facts, grants, receipts and historical snapshot identity. Local password-session digests are absent from a transferred release book. | Read through a fresh connection, compare per-currency sums and hashes, and send a signed historical cursor. [Transfer command](../tools/postgres-transfer.ts) · [Evidence](RELEASE-EVIDENCE.md) |

## 14. Trace a source line

Open [the synthetic fixture](../fixtures/synthetic/sales-export-s01-v1.csv) and follow **R2001 / L1**. Its store is **S01**, business date **2026-11-03**, currency **USD**, amount **−200 minor units** and original sale **D1001 / L1**. The text SKU is preserved. The supported schema accepts the signed return on the net merchandise basis and checks linkage to the existing sale. [CSV contract and parser](../server/ingest/sales-export.ts)

The classifier keys this line by the business, source, document and line. The versioned fact also records source revision 1. On confirmation the batch commits at business revision 1 and records completeness for the declared range, with November 6 blocked by relevant rejected lines. A report snapshot at that revision can see the return and USD +1,999 posted the same day. The daily table and chart read **USD 17.99**. The manager’s row page shows the negative record and original sale ID. A later source correction supersedes the old fact at a new business revision, so the old snapshot still reads the same contributing rows. [Snapshot query](../server/reporting/net-sales.ts) · [Minor-unit formatting](../lib/core/money.dart)

**Extension exercise.** Add a SKU beginning with two zeros and an EUR 300 line dated November 5 to a copy of the fixture. Use a fresh book, preserve the explicit coverage declaration and check that the preview lists a separate EUR 300 minor-unit total. After import, select EUR and November 5 in the table and verify one EUR 3.00 row whose drill-down preserves the SKU as text. Compare it with **SUM(net_minor)** grouped by currency and store, then repeat the same file to verify that the facts stay unchanged.
