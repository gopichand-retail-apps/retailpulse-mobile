# RetailPulse mobile

No CI is configured yet, so there is no build badge. Status: **slice RP-A, synthetic local development only.**

RetailPulse is a store manager's reporting book. A business owner imports a sales and returns export. Managers
then read net merchandise sales for the locations they are allowed to see, and can trace every number to its
contributing source lines. Missing data is shown as unknown, never as zero.

| Part | Technology | Path |
| --- | --- | --- |
| Native client (Android, iOS) | Flutter 3.50.1, Dart 3.14, Riverpod 3.5, Material 3 | `lib/` |
| Reporting service | Node 24.15 ESM (TypeScript type stripping), `node:sqlite`, zod | `server/` |

Version 0.1.0. Android rehearsal builds and their verification are recorded in
[release evidence](docs/RELEASE-EVIDENCE.md). Play distribution requires owner-approved signing and HTTPS hosting.

## What works in slice RP-A

- **Single-use first-owner bootstrap** from a local operator tool. The owner then adds locations and
  location-manager or restricted-viewer accounts.
- **Sign-in** with Argon2id passwords. Bearer sessions expire after 12 hours, or 60 minutes idle. The token is kept
  in OS secure storage and purged on sign-out.
- **Owner import of `sales_export.v1` CSV files:** pick the file, preview it (accepted, duplicate, correction and
  rejected rows, per-currency totals, declared coverage), then confirm the same source, location, dates and file.
  Identical retries return the original receipt. A different declaration for that file returns a conflict.
  Corrections supersede earlier revisions, and failed reconciliation keeps the previous snapshot visible.
- **Net merchandise sales by business date and currency,** with complete, partial and missing coverage. The report
  shows a bar trend, an accessible daily table with the same points, freshness, and the formula version.
- **Drill-down to the contributing lines of an immutable snapshot,** through a signed cursor. Access is rechecked
  on every page.
- **Scope enforcement on the service:** managers read assigned locations only, restricted viewers read aggregates
  only, and cross-location reads return the same "unavailable" answer as unknown IDs.

Saved views, export, offline cache, translations and the inventory, order, support and workforce metrics are not
built yet. See the [backlog](docs/09-IMPLEMENTATION-BACKLOG.md) and [limitations](#limitations).

## Quick start (Windows, synthetic data)

Prerequisites: workspace Node 24.15.0, Flutter 3.50.1, Android SDK with the API 35 x86_64 image for
emulator tests, and an installed JDK 21. The preview build uses Microsoft OpenJDK 21.0.11+10.
Set `JAVA_HOME` to that JDK for the build shell. See [release evidence](docs/RELEASE-EVIDENCE.md) for the
clean ARM64 build procedure.

```powershell
npm.cmd ci                                    # service dependencies, frozen
Copy-Item .env.example .local\dev.env         # development profile (git-ignored)
node --env-file=.local/dev.env tools/operator.ts migrate
# Enroll the first owner once: a JSON spec (business, owner, first location, source) plus a password file.
node --env-file=.local/dev.env tools/operator.ts bootstrap .local\owner.json .local\owner-password.txt
npm.cmd run api                               # listens on 127.0.0.1:47320 only
```

Run the client on the dedicated emulator through an authorized loopback mapping:

```powershell
adb -s emulator-5590 reverse tcp:47320 tcp:47320
flutter run -d emulator-5590 --dart-define=RP_API_BASE=http://127.0.0.1:47320
```

Debug builds accept plain HTTP only to `127.0.0.1` or `localhost`. Every other build needs an HTTPS origin.
Without one, the app says that no reporting service is configured.

Android release builds require an explicit `RP_ANDROID_PROFILE`. See the
[packaging profiles](docs/RELEASE-EVIDENCE.md#packaging-and-promotion) and the
[HTTPS deployment and recovery runbook](docs/INFRASTRUCTURE-AND-COST.md#v7-deployment-on-an-owner-managed-linux-host).

## Checks

| Command | What it covers |
| --- | --- |
| `npm.cmd run typecheck` / `lint` / `format:check` | Strict TypeScript, Biome |
| `npm.cmd test` | Service: parser, import, reporting math, scopes, HTTP boundary, worker-thread concurrency |
| `npm.cmd run coverage` | The same suite with a gate of at least 90% lines, branches and functions |
| `flutter analyze` / `flutter test` | Client: copy contract, parsing, state races, session, widgets |
| `tools\run-it.ps1` | P0 on the `RetailPulse_RPA_API35` emulator against a fresh synthetic IT book |

Results with dates and environments are in [test and acceptance](docs/06-TEST-AND-ACCEPTANCE.md).

## Layout

```text
lib/app        composition, theme tokens, endpoint rule      server/identity   bootstrap, sessions, grants
lib/core       copy adapter, API client, JSON, money, dates  server/ingest     CSV reader, classify, import
lib/features   session, report, import                       server/reporting  net sales, snapshots, cursor
public/        retailpulse.model.json (all authored copy)    tests/            node:test suites
fixtures/      synthetic sales export + expected totals      tools/            operator, IT runner, fixture
integration_test/  device P0 flow                            docs/             architecture, evidence, ADRs
```

## Documentation

[Start here](docs/00-START-HERE.md) · [Architecture](docs/03-ARCHITECTURE.md) ·
[Data and API contracts](docs/04-DATA-AND-API-CONTRACTS.md) · [Tests](docs/06-TEST-AND-ACCEPTANCE.md) ·
[Progress](docs/10-PROGRESS-AND-HANDOFF.md) · [Release evidence](docs/RELEASE-EVIDENCE.md) ·
[Cost register](docs/INFRASTRUCTURE-AND-COST.md) · [Learning walkthrough](docs/learning/05-VERTICAL-SLICE-WALKTHROUGH.md)

## Limitations

- **Local and synthetic only.** No real business, employee or customer data. No HTTPS service is deployed, so the
  app is not ready for employee use.
- **iOS has not been built.** It needs an eligible Mac with Xcode. Source compatibility is not a build result.
- **Not yet verified:**
  - offline aggregate cache and logout purge of cached aggregates (no cache exists yet)
  - screen readers, physical devices, and profile-mode performance
- **Built for English only.** The copy adapter enforces locale parity and right-to-left direction, but only
  English text is authored.
- **Small-group withholding for restricted viewers** waits on an owner-approved disclosure threshold.
- **The service's rate limits are process-local.** It is a single-process, single-writer service.

Third-party packages keep their own licenses; see `pubspec.lock` and `package-lock.json`. The owner has not
chosen a project license.
