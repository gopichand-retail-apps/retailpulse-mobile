# Test and acceptance

This page records the original RP-A slice. See [release evidence](RELEASE-EVIDENCE.md) for the newer import
and coverage checks, JDK 21 build, and current release status. Under schema 2, November 6 in the original
fixture is unknown because of its rejected rows. The fixture and scoped drill-down still reconcile to the
same accepted facts.

**Environment.** Windows 11 (10.0.26300); Node 24.15.0 (workspace copy); Flutter 3.50.1 (Dart 3.14.0, framework
`ae9b586f34`); JDK 17.0.19; Gradle 9.5.0; AGP 9.3.1; Kotlin 2.4.20.

**Revision.** Repository initialized on `main` with no commits (owner has not authorized commits). Results
describe the working tree on 2026-11-28.

## 1. Results (2026-11-28)

| Check | Command | Result |
| --- | --- | --- |
| Service types | `npm.cmd run typecheck` | passed |
| Service lint and format | `npm.cmd run lint`, `npm.cmd run format:check` | passed (34 files) |
| Service tests and coverage | `npm.cmd run coverage` | **passed**: 47 tests, 8 suites; lines 99.81%, branches 92.56%, functions 98.55% (gate 90/90/90) |
| Critical-module branches | same run | `classify.ts` 98.28%, `imports.ts` 97.50%, `net-sales.ts` 96.43%, `cursor.ts` 100%, `access.ts` 100%; **`sessions.ts` 91.67% is below the 95% critical-auth target** |
| Guard mutation checks | scratch script; exact bytes restored and verified by hash | 4 of 4 killed (revoked grant readable, stale preview commits, missing day reported as zero, viewer reads rows). Client: drill-down row clearing killed. |
| Client analysis | `flutter analyze` | passed, no issues |
| Client tests | `flutter test` | **passed**: 40 tests |
| Client line coverage | `flutter test --coverage` | **failed target**: 64.8% (857/1323) against a 90% goal. Uncovered: `import_page.dart`, `import_repository.dart` and `filter_sheet.dart` (0%), plus `session_store.dart` (platform adapter, device test only). |
| Device P0 | `tools\run-it.ps1` on `RetailPulse_RPA_API35` | **passed** on run `run-20261128-011414` (1 test, about 9 s on device) |
| Real-app cold launch and service restart | manual `adb` steps below | **passed** (emulator) |
| Secret scan | gitleaks 8.30.1 on the working tree (excluding dependencies, builds, `.local`, `.qa`) with a synthetic positive control | Control detected. One `generic-api-key` finding in `tests/http.test.ts:212`, triaged as a synthetic test passphrase and moved into the test credential set. Rescan: no leaks. Git history: none exists. |
| Release APK | `flutter build apk --release --target-platform android-x64` | **failed**: AGP `:file_selector_android:lintVitalAnalyzeRelease` crashed ("Unexpected failure during lint analysis"). Not bypassed. |

## 2. P0 reconciliation

The import file is `fixtures/synthetic/sales-export-s01-v1.csv`; its hand calculation is in
[`fixtures/synthetic/README.md`](../fixtures/synthetic/README.md).

| Value | Hand-calculated | DB facts after commit | Rendered for a second scoped session (device) |
| --- | --- | --- | --- |
| USD net, period 2026-11-02 to 2026-11-06 | 6049 (5 lines) | 6049 (5 lines) | `USD 60.49`, `5 contributing lines` |
| CAD net | 4200 (1 line) | 4200 (1 line) | `CAD 42.00`; row label `2026-11-05: CAD 42.00, 1 contributing line, Complete` |
| Day values, USD | 3500 / 1799 / 0 / 750 / 0 | 3500 / 1799 / (no facts) / 750 / (no facts), coverage complete | Rows `USD 35.00`, `USD 17.99`, `USD 0.00` (11-04 verified zero) |
| Preview | 6 accepted, 1 duplicate, 2 rejected (rows 9, 10) | `counts_json` identical; revision 1 | `6 new · 0 corrections · 1 already imported · 2 rejected` and both rejection reasons |
| Drill-down | 6 lines; return R2001 −200 of D1001/L1 | 6 current facts | Six rows. The accessibility labels sum to USD 60.49 and CAD 42.00. |

Request trail on the service, from `.local/it/run-20261128-011414/service.log`:

1. Owner: sign-in 201, scope, series, preview 200, commit 201, scope, series, sign-out 204.
2. Manager: sign-in 201, scope, series, rows 200, sign-out 204.

The test also checks that the secure-storage token is null after each sign-out.

## 3. Real-app cold launch (emulator, debug build)

1. Installed `app-debug.apk` (`RP_API_BASE=http://127.0.0.1:47321`, debug-only `adb reverse`) and launched it.
   The sign-in screen appeared (`.qa/screenshots/10-cold-start-signin.png`).
2. Signed in as the S01 manager with `adb input`. The overview showed USD 60.49
   (`11-manager-overview.png`).
3. Stopped the service and started a new process on the same database file, then force-stopped the app
   (`pidof` returned none) and cold-launched it. The new service received **no sign-in**, only `GET /v1/scope`
   and `GET …/series`. The token was restored from secure storage and the same committed values were displayed
   (`12-cold-launch-after-service-restart.png`).
4. Opened drill-down. The six rows rendered (`14-manager-drilldown.png`). The Android accessibility tree
   (`uiautomator dump`) exposes each table row and drill-down row as one sentence, and the drill-down action as a
   labeled clickable node.

The screenshots stay in the git-ignored `.qa/screenshots/` folder (synthetic data only).

## 4. Requirement-to-test table

| Requirement | Test |
| --- | --- |
| Sale 1000 + return −200 = 800; other currency separate | `tests/reporting.test.ts` › "a sale of 1000 and its return of -200…" |
| Missing ≠ zero; total withheld | reporting › "uncovered days are missing…"; `test/overview_test.dart` › "missing days read as unknown…"; client parser rejects a missing day with a value |
| Returns feed missing → partial | reporting › "a covered export without returns is partial…" |
| Repeated import is a no-op | reporting › "re-importing the same file…"; concurrency › "a repeated commit…" |
| Late correction with lineage; old snapshot unchanged | reporting › "a later revision corrects a line…" |
| Failed reconciliation keeps last snapshot | reporting › "a commit whose facts do not reconcile…" |
| Overlapping commits on separate connections | `tests/concurrency.test.ts` (worker threads at a shared-memory barrier) |
| Cross-location denial; viewer has no rows; revocation | reporting › scoped reads; `tests/http.test.ts` › denies…; `test/drilldown_test.dart` |
| Drill-down cursor integrity and expiry | reporting › "drill-down rejects tampered cursors…" |
| Canceled filter cannot override newer result | `test/report_state_test.dart` |
| Sign-out purges token and scope | `test/session_test.dart`; device P0 |
| Host/Origin, body limits, rate limit, sanitized 500 | `tests/http.test.ts` |
| Accessible table; large text without horizontal scroll | `test/overview_test.dart`; device accessibility dump |
| Content contract parity, placeholders, right-to-left | `test/copy_test.dart` |
| Local midnight across DST | Not applicable to `sales_export.v1`, which supplies business dates (compared as dates, `server/dates.ts`). Instant-based sources need a test when added. |
| Offline cache expiry and logout purge of cached aggregates | not built (RP-B1) |
| CSV export accuracy | not built (RP-B3) |
| Profile-mode performance trace | not run (needs physical device, RP-D1) |
