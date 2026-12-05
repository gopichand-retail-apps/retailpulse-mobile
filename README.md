# RetailPulse Mobile

RetailPulse helps a store manager explain a net sales number during a shift. The business owner imports a sales and returns extract. The manager checks coverage, compares days in one currency, and opens the exact records behind the number. A restricted viewer can see authorized totals and daily values. Contributing records require a manager or owner grant.

## Reconcile your first report

1. As an owner, open **More actions → Import sales export**. Choose the source and store. Set the business dates and declare full sales coverage and included returns only when the source guarantees them. Choose the CSV, then select **Preview import**.
2. Review the store, dates, currency totals and rejected rows. The sample contains six new lines, one duplicate and two rejected lines. Select **Confirm import**, then **View report**. After a connection error during confirmation, use **Check again** on the same preview to recover its receipt.
3. As a manager, open Harbor Street for November 2–6 using the period bar or filter icon. Read the **Daily values** table under the chart. Select a row, or select a chart day and choose **Filter report to this day and currency**. Selecting November 2 in USD narrows the report to two lines for USD 35.00.
4. Open **View contributing records**. For November 2 the two source lines are USD 10.00 and USD 25.00. Over the week, the November 3 amount is USD 17.99 because a USD 19.99 sale and a USD −2.00 return posted that day. CAD is shown on its own.

| What you see | How to use it |
| --- | --- |
| **Complete**, USD 0.00 | The source confirmed coverage. An empty day has zero lines. A sale and an equal return have two lines, so check those records before interpreting the zero. |
| **Partial coverage**, final net unknown | Some lines arrived. Even a USD +5.00 sale and USD −5.00 return leave the final net unknown while coverage is incomplete. |
| **Missing**, unknown | There is no usable observation for that day and currency. Ask for the complete or corrected extract before using the day to make a sales decision. |

## The same workflow on Android

<img src="docs/screenshots/import-preview.png" width="360" alt="Harbor Street import preview showing six new lines, one duplicate, two rejects, and separate CAD and USD totals.">

*The preview lets the owner review amounts and rejected records before publishing the batch.*

<img src="docs/screenshots/mixed-week.png" width="360" alt="Harbor Street report for November 2 to 6 with partial coverage, a USD trend and the Daily values table.">

*The mixed week shows USD 35.00 on November 2. Warnings above the trend identify the limits of the period total.*

<img src="docs/screenshots/daily-coverage.png" width="360" alt="Daily USD table showing a complete zero on November 4 and unknown sales on November 6.">

*Review daily coverage before comparing shifts.*

<img src="docs/screenshots/contributing-records.png" width="360" alt="Manager drill-down at revision one showing USD 10.00 and USD 25.00 source lines, followed by a return linked to its original sale.">

*The snapshot shows the source reference, business date, amount and revision for each permitted line.*

## Run the synthetic book

Use Node 24.15.0, Flutter 3.50.1, Android SDK, JDK 21 and the dedicated API 35 Android emulator. Set **JAVA_HOME** to an installed JDK 21 and put Node and Flutter on PATH. The script defaults to this workspace’s tool locations and accepts explicit paths. Verify the emulator serial before running.

```powershell
npm.cmd ci
flutter pub get --enforce-lockfile
adb devices
adb -s emulator-5590 emu avd name
powershell -ExecutionPolicy Bypass -File tools/run-it.ps1 -Serial emulator-5590 -Port 47321
```

The run creates a private synthetic book and random owner, manager and viewer credentials under **.local/it/run-…**. It starts the API, checks **/readyz**, maps the port to the emulator, runs the walkthrough, and closes its own listener. The walkthrough injects the sample file into the app’s import flow.

For a manual walkthrough, create a fresh path, then keep the API running in a separate shell while using the app. Open **credentials.json** from the new book in your editor and sign in with its synthetic owner. Copy the sample CSV into the dedicated emulator’s **Download** folder to exercise the file picker.

```powershell
$env:RETAILPULSE_ENV = 'it'
$env:RETAILPULSE_PORT = '47321'
$env:RETAILPULSE_DB = '.local/manual-harbor/reporting.sqlite'
node tools/operator.ts it-setup
node server/main.ts
```

```powershell
Invoke-RestMethod http://127.0.0.1:47321/readyz
adb -s emulator-5590 reverse tcp:47321 tcp:47321
adb -s emulator-5590 push fixtures/synthetic/sales-export-s01-v1.csv /sdcard/Download/
flutter run -d emulator-5590 --dart-define=RP_API_BASE=http://127.0.0.1:47321
```

## Services and data ownership

| Part | What it does | Where it runs |
| --- | --- | --- |
| Flutter | Import, report and scoped records. Stores the session credential in Android Keystore or iOS Keychain-backed storage. Report data stays in memory. | Phone or emulator, configured with **RP_API_BASE** |
| Node reporting API | Checks role and location, validates an extract, publishes immutable fact versions and serves a frozen report revision. **/healthz** checks the process and **/readyz** checks the schema. | An operator runs a loopback IT process or an approved HTTPS service |
| Reporting book | Stores extracted lines, coverage, receipts, grants, audit and snapshot metadata. | SQLite at **RETAILPULSE_DB** for local IT, or private PostgreSQL behind the HTTPS API via server-only **RETAILPULSE_PG_URL** |
| Supabase Auth | Issues the connected app’s session for staff enrolled by the operator. Enabled sign-in choices come from **RP_AUTH_PROVIDERS**. The API checks the configured **RETAILPULSE_AUTH_ISSUER** and looks up the person’s reporting grants. | Approved identity project, after provider setup |

Start the reporting book and API before using the app. If the service is unreachable, reopen or refresh after reconnecting. A disconnected device cannot confirm an import or load and authorize a report. The app has no persistent offline report cache.

The supported import is an owner-approved **sales_export.v1** CSV. RetailFlow remains the owner of its sales and returns. A connected feed requires a scoped, versioned extract with line IDs, business dates, return linkage and explicit completeness. Inventory, staffing and support metrics, saved views and report export are proposed. The best next improvement is a reconciled RetailFlow sales and returns feed. Its first check is a store manager matching a register close to an independently summed Pulse report, including a rejected day and a corrected line, with one fewer manual file step.

[Architecture and operating paths](docs/03-ARCHITECTURE.md) · [Release evidence and owner checks](docs/RELEASE-EVIDENCE.md) · [Data and API contracts](docs/04-DATA-AND-API-CONTRACTS.md) · [Deployment and recovery](docs/INFRASTRUCTURE-AND-COST.md)
