# Data and API contracts

Source of truth: `server/migrate.ts` (schema), `server/ingest/sales-export.ts` (import format), `server/routes.ts`
(routes), `server/contracts.ts` (input shapes). This document describes them; the code wins on any difference.

## 1. Data model (schema version 4)

```mermaid
erDiagram
  business ||--o{ location : has
  business ||--o{ person : employs
  person ||--o{ location_grant : holds
  location ||--o{ location_grant : grants
  person ||--o{ session : signs_in_to_IT
  person ||--o| staff_identity : maps_to_issuer
  business ||--o{ data_source : enrolls
  data_source ||--o{ import_batch : delivers
  location ||--o{ import_batch : covers
  import_batch ||--o{ sales_fact : contains
  import_batch ||--o{ import_receipt_alias : replays
  person ||--o{ report_snapshot : queries
  business { text id PK; int current_revision }
  location { text id PK; text code; text time_zone; text currency }
  person { text id PK; text login UK; text role; text password_hash }
  import_batch { text id PK; text preview_id UK; text file_sha256; text coverage_from; text coverage_to_exclusive; int includes_returns; int revision }
  sales_fact { int id PK; text document_ref; int document_revision; text line_ref; text kind; text business_date; text currency; int net_minor; int revision; int superseded_revision }
  report_snapshot { text id PK; text person_id; text location_id; int revision; text expires_at }
```

**Storage-enforced invariants.**

- **Event uniqueness:** `UNIQUE (business_id, source_id, document_ref, line_ref, document_revision)`.
- **One current revision per logical line:** a partial unique index on
  `(business_id, source_id, document_ref, line_ref) WHERE superseded_revision IS NULL`.
- **Sign and basis:** a sale has `net_minor ≥ 0` and no original; a return has `net_minor ≤ 0` and both original
  references. Enforced by a `CHECK`.
- **Repeated file:** `UNIQUE (business_id, source_id, location_id, file_sha256)` on `import_batch`.
  New imports hash UTF-8 text after removing one leading BOM and folding CRLF/CR to LF. Trailing
  characters and all other content remain significant. Version 1 hashes stay in place and exact old bytes
  can still find their receipt via their original digest. Event uniqueness also protects facts when an
  older noncanonical file is re-encoded and its original digest can no longer be matched.
- **Repeated commit:** `UNIQUE (preview_id)`. A confirmed duplicate preview aliases the original batch and stays available to the same authorized actor after preview cleanup.
- **Revisions:** `UNIQUE (business_id, revision)`, and `superseded_revision > revision`.

**Visibility.** A fact is visible at revision R when `revision ≤ R` and `superseded_revision IS NULL OR > R`.
Coverage at R is derived from committed batches through R. For each overlapping source, the latest
explicit declaration or relevant rejection governs the day. A clean sparse follow-up preserves evidence
from an earlier declaration by that source. A source is verified only if it declared the full range,
included all returns, and has no unresolved rejected row affecting the day. A correctly dated rejected
row blocks its in-range date. If the date is unreliable, the whole batch range is blocked. Out-of-range
rejections leave the declared interval unaffected. A later clean declaration can verify a blocked date.

A day is complete when every source overlapping that day is verified. A currency's incomplete days can
show observed nonzero amounts, labeled partial. An incomplete day with no observed amount, or where the
observed amounts net to zero, returns unknown. Contributor counts and drill-down still include accepted facts.

**Migrations.** Forward-only entries live in `server/migrate.ts`. Each runs once in one transaction and is recorded
in `schema_migrations`. Version 2 adds declaration and rejected-day evidence without changing IDs,
fact revisions, minor-unit amounts, or original receipts. Version 1 batches have no verified complete
coverage under the new rules. An uncommitted version 1 preview must be regenerated. A database newer
than the code is refused. Version 3 adds the duplicate receipt alias. Version 4 adds the operator-managed
issuer-subject binding. Before cutover, preserve the batch IDs, facts, grants, snapshot rows and cursor key
with [the PostgreSQL transfer](../tools/postgres-transfer.ts). For rollback after new writes, use the
[cutover and recovery runbook](INFRASTRUCTURE-AND-COST.md#cutover-and-recovery).

## 2. `sales_export.v1` import format

UTF-8 CSV with at most 1 MiB and 5,000 data rows. A leading byte-order mark is tolerated. Required header columns
can appear in any order; any other column is ignored and only its name is reported, never its values.

| Column | Rule |
| --- | --- |
| `document_id`, `line_id`, `sku` | `[A-Za-z0-9][A-Za-z0-9._:/-]{0,63}` (formula-like values are rejected) |
| `document_revision` | Integer 1–999999; a higher revision corrects the same document line |
| `line_type` | `sale` or `return` |
| `location_code` | Must equal the selected location's code |
| `business_date` | Real business-local calendar date `YYYY-MM-DD`, inside the declared coverage |
| `currency` | ISO 4217 code, upper case; a return must match its original's currency |
| `net_amount_minor` | Integer minor units after discounts, excluding tax and delivery; \|x\| ≤ 100,000,000,000; sale ≥ 0, return ≤ 0 |
| `amount_basis` | Must be `net_ex_tax`; anything else is rejected as `incompatible_basis` |
| `original_document_id`, `original_line_id` | Required for returns, empty for sales; must name a current sale line in the source or earlier in the file |

**Coverage.** The range is half-open and capped at 92 days. When both dates are omitted, the service
uses the span of valid dated rows. That span only provides a reporting window. To declare full sales
coverage, submit both dates and `completeCoverage: true`. The separate `includesReturns` flag declares
whether the export includes all returns within that window. A clean, verified day can show zero even
when the file has no rows for it. A header-only export requires explicit dates.

The preview ID binds the reviewing owner to source, store, dates, both declarations, normalized
file digest, and classification. Commit takes the ID alone, rechecks authority and classification, and
returns the receipt with the committed scope. A replay with matching file and declarations returns the
original receipt. The same normalized file within the same source and store with a changed declaration
returns 409 at preview or at commit if another preview committed first. The API checks owner role, business
ownership and location access. The client discards pending and displayed previews when any reviewed input changes.

**Classification**, in order:

1. outside coverage
2. same event earlier in the file (duplicate, or `duplicate_conflict`)
3. same line under another revision in the file (`duplicate_conflict`)
4. already recorded event (duplicate, or `changed_payload`)
5. older than the current revision (`stale_revision`)
6. return without a mappable original (`unmapped_original`) or in another currency
7. correction at another location (`location_mismatch`)
8. otherwise correction or new

## 3. REST routes

For connected release, the API checks signed Supabase Auth access tokens and resolves roles from active
staff bindings and grants. IT and HTTPS rehearsal use the local password routes. The session and member
creation routes return 404 in the connected profile. Provider logout is sent directly to the approved issuer.

Every response carries `Cache-Control: no-store` and an `X-Correlation-Id` header. Errors use one envelope:
`{"error":{"code","message","correlationId","fieldErrors?":[{"field","reason"}]}}`. Messages are generic; clients
localize by `code`.

| Method and path | Who | Request | Success |
| --- | --- | --- | --- |
| `GET /healthz` | anyone | — | 200 `{status}` |
| `GET /readyz` | anyone | — | 200 `{status, schemaVersion}`, 503 if schema missing |
| `POST /v1/sessions` | anyone | `{login, password}` | 201 `{token, expiresAt}` |
| `DELETE /v1/sessions/current` | signed in | — | 204 |
| `GET /v1/scope` | signed in | — | 200 person, business, readable locations with coverage, sources (owner), capabilities |
| `GET /v1/metrics` | signed in | — | 200 net-sales definition (formula version 1) |
| `POST /v1/locations` | owner | `{code, name, timeZone, currency}` | 201 `{id}` |
| `POST /v1/members` | owner | `{login, displayName, role, password, locationIds}` | 201 `{id}` |
| `DELETE /v1/members/{personId}/grants/{locationId}` | owner | — | 204 |
| `POST /v1/imports/previews` | owner | `{sourceId, locationId, csv, includesReturns, completeCoverage?, coverageFrom?, coverageToExclusive?}` | 200 preview (expires in 15 min) |
| `POST /v1/imports/previews/{id}/commit` | owner | no body | 201 receipt, or 200 original receipt (`replayed: true`) |
| `GET /v1/reports/net_sales/series` | signed in, readable location | `locationId, fromLocal, toLocalExclusive (≤ 366 days), currency?` | 200 series and `snapshotId` (expires in 15 min) |
| `GET /v1/reports/net_sales/rows` | owner or manager who owns the snapshot | `snapshotId, cursor?, limit (1–200, default 50)` | 200 `{rows, nextCursor}` |

**Error codes.**

| Status | Codes |
| --- | --- |
| 400 | `INVALID_JSON`, `INVALID_PATH`, `INVALID_CURSOR` |
| 401 | `UNAUTHENTICATED`, `INVALID_CREDENTIALS` |
| 403 | `ACCESS_NOT_PROVISIONED`, `HOST_REJECTED`, `ORIGIN_REJECTED`, `ROLE_FORBIDDEN`, `DETAIL_FORBIDDEN` |
| 404 | `ROUTE_UNAVAILABLE`, `LOCATION_UNAVAILABLE`, `SOURCE_UNAVAILABLE`, `PREVIEW_UNAVAILABLE`, `SNAPSHOT_UNAVAILABLE`, `GRANT_UNAVAILABLE` |
| 409 | `BOOTSTRAP_CLOSED`, `LOCATION_CODE_TAKEN`, `LOGIN_TAKEN`, `PREVIEW_STALE`, `IMPORT_DECLARATION_CONFLICT`, `REVISION_CONFLICT` |
| 410 | `PREVIEW_EXPIRED`, `SNAPSHOT_EXPIRED` |
| 413 | `BODY_TOO_LARGE`, `EXPORT_TOO_LARGE` |
| 415 | `UNSUPPORTED_MEDIA` |
| 422 | `INVALID_INPUT`, `EXPORT_HEADER_INVALID`, `EXPORT_MALFORMED`, `COVERAGE_REQUIRED`, `COVERAGE_INVALID`, `INTERVAL_INVALID`, `CURRENCY_INVALID`, `LIMIT_INVALID` |
| 429 | `RATE_LIMITED` (with `Retry-After`) |
| 500 | `RECONCILIATION_FAILED`, `INTERNAL` |
| 503 | `SERVICE_BUSY` (retryable), `SCHEMA_UNAVAILABLE` |

**Series response.**

- `points[].observationCoverage` describes the evidence for this currency and day. Complete days have a verified
  amount, including zero. Partial days have contributing facts and incomplete coverage. Their nonzero amounts
  are provisional and an offsetting partial day carries `valueMinor: null`. Missing days carry no facts and no
  amount. The period's top-level coverage counts apply to the selected currencies together.
- The legacy `points[].coverage` still pairs `missing` with `valueMinor: null` for installed v1 clients. Updated
  clients use `observationCoverage` and infer partial coverage from a positive `contributors` count on a legacy
  null point when the additive field is absent. The route, formula version, snapshots and SQLite schema are
  compatible in either client/server upgrade order.
- `totalMinor` is `null` when any daily amount is unknown or a partial period's observed net sums to zero.
  A nonzero total spanning partial days is an observed amount.
- `sourceWatermarks` list up to 20 sources at the selected location and snapshot revision, independently of the
  date and currency filters. `lastIngestAt` is the last batch commit timestamp for that source. The legacy keys
  `coveredFrom` and `coveredToExclusive` are the minimum imported start and maximum exclusive end. These
  endpoints can enclose gaps. The app displays the latter as an inclusive end date.
- The location's own currency always comes first; other currencies follow in alphabetical order.

An OpenAPI 3.1 file is not written yet (see the backlog).

## 4. Operator bootstrap spec

`tools/operator.ts bootstrap <spec.json> <password.txt>` takes this spec, with the password kept in its own file:

```json
{
  "businessName": "Synthetic Tea Co",
  "ownerLogin": "owner@retailpulse.test",
  "ownerName": "Synthetic Owner",
  "location": { "code": "S01", "name": "Harbor Street", "timeZone": "America/New_York", "currency": "USD" },
  "sourceName": "Register export"
}
```

Bootstrap runs once per database and is refused (`BOOTSTRAP_CLOSED`) once a business exists.

## 5. Mapping to the proposed platform contracts

| Contract | This slice |
| --- | --- |
| C-07 sale/return posting | `sales_export.v1` carries the C-07 fields: channel source, document and line IDs, location, business date, signed amounts, currency, and the original line reference for returns. No live feed exists. |
| C-09 reporting read | `series` and `rows` return aggregates, contributing counts, source watermarks and coverage, and recheck access on every drill-down page. Export is not yet built. |
