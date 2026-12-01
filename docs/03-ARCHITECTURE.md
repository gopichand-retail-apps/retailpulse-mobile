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
- The modernization contracts C-07 (sale/return posting) and C-09 (reporting read) are *proposed*. No
  cross-app feed exists.

**Chosen boundary.** This repository has its own small reporting service ([ADR 001](adr/001-reporting-service.md)).
It uses Node ESM, SQLite and one coordinated writer. It sits behind authentication, accepts only owner-imported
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
  subgraph Service["Reporting service · one instance per private volume"]
    Http["http.ts<br/>Host/Origin, limits, envelope"] --> Routes["routes.ts"]
    Routes --> Identity["identity/*"]
    Routes --> Ingest["ingest/*"]
    Routes --> Reporting["reporting/*"]
    Identity & Ingest & Reporting --> DB[("SQLite WAL<br/>one writer")]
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
| Single Node HTTPS service on a dedicated host | Managed PostgreSQL with a separate API or Worker | Keeps transaction, replay and snapshot behavior on the proven SQLite engine. Use a persistent private local volume. Linux staging, host capacity and renewal await field verification. |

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
  participant D as SQLite
  O->>S: POST /v1/imports/previews (csv, coverage)
  S->>D: classify against committed facts (read)
  S-->>O: counts, totals, rejections, previewId
  O->>S: POST /v1/imports/previews/{id}/commit
  S->>D: BEGIN IMMEDIATE · reclassify · insert batch + facts · reconcile totals · advance revision · COMMIT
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

- Deny by default. Only `/healthz`, `/readyz` and `POST /v1/sessions` are anonymous.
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
| Login, password | Configured reporting service | Sign-in | Person submits the form | Password is never stored on the device | n/a |
| Session token | Device secure storage | Stay signed in | Successful sign-in | Until sign-out or expiry (12 h absolute, 60 min idle) | Sign-out, 401, uninstall |
| Picked CSV contents | Configured reporting service | Preview and import | Owner picks a file and presses Preview | The raw file is parsed in memory. The normalized preview expires in 15 min and is removed opportunistically. Accepted lines remain as facts. | Owner-approved retention and data-request handling pending |

There is no analytics, telemetry, crash reporting or third-party egress.

Service backup uses a consistent online SQLite snapshot followed by authenticated AES-256-GCM encryption.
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
