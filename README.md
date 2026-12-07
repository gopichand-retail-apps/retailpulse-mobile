# RetailPulse Mobile

RetailPulse helps a store manager explain a net sales number during a shift. The business owner imports a sales and returns extract. The manager checks coverage, compares days in one currency, and opens the exact records behind the number. A restricted viewer can see authorized totals and daily values. Contributing records require a manager or owner grant.

## Reconcile your first report

1. As an owner, open **More actions → Import sales export**. Choose the source and store. Set the business dates and declare full sales coverage and included returns only when the source guarantees them. Choose the CSV, then select **Preview import**.
2. Review the store, dates, currency totals and rejected rows. The sample contains six new lines, one duplicate and two rejected lines. Select **Confirm import**. **Import saved** shows the batch receipt and report revision, and **View report** opens the store and dates you committed. If the connection fails during confirmation, the app says the import may have been saved. Use **Check again** on the same preview to recover its receipt. Importing the identical file again returns the original receipt and counts each line once.
3. As a manager, open Harbor Street for November 2–6 using the period bar or filter icon. Read the **Daily values** table under the chart. Select a row, or select a chart day and choose **Filter report to this day and currency**. Selecting November 2 in USD narrows the report to two lines for USD 35.00.
4. Open **View contributing records**. From the November 2 view, the two source lines are USD 10.00 and USD 25.00, which add up to the USD 35.00 you drilled into. From the full week, the screen lists all six lines. The November 3 amount is USD 17.99 because a USD 19.99 sale and a USD −2.00 return, linked to sale D1001/L1, posted that day. CAD 42.00 is listed on its own.
5. Sign in as a restricted viewer for the same store. The report shows the same totals and daily values. There is no contributing-records action, and the service denies a direct request for the rows.

| What you see | How to use it |
| --- | --- |
| **Complete**, USD 0.00 | The source confirmed coverage. An empty day has zero lines. A sale and an equal return have two lines, so check those records before interpreting the zero. |
| **Partial coverage**, final net unknown | Some lines arrived. In the synthetic book, a later file for November 9 without a full-coverage declaration holds a USD +5.00 sale and a USD −5.00 return. They offset, but the final net stays unknown while coverage is incomplete. |
| **Missing**, unknown | There is no usable observation for that day and currency. Ask for the complete or corrected extract before using the day to make a sales decision. |

## The same workflow on Android

These captures come from a release-mode build of the app on the dedicated Android 15 emulator, not a debug build. They use the synthetic Harbor Street book: the file **sales-export-s01-v1.csv**, business dates November 2–6, with USD and CAD.

<img src="docs/screenshots/import-preview.png" width="360" alt="Harbor Street import preview for November 2 to 6 with full sales coverage and all returns declared. It lists six new lines, no corrections, one already imported and two rejected, with CAD 42.00 across one line and USD 60.49 across five lines.">

*The owner reviews the declared coverage, both currency totals and both rejected rows before choosing **Confirm import**.*

<img src="docs/screenshots/mixed-week.png" width="360" alt="Harbor Street report for November 2 to 6 with a partial-coverage warning, an unknown USD period total over five contributing lines, a bar trend, and USD 35.00 and USD 17.99 on the first two days of the Daily values table.">

*November 2 is USD 35.00 and November 3 is USD 17.99. The period total stays **Unknown** because November 6 has no data. The warning above the trend states that limit.*

<img src="docs/screenshots/daily-coverage.png" width="360" alt="Daily USD values: November 4 is a complete USD 0.00 with no lines, November 5 is USD 7.50, and November 6 shows No data and Missing. The CAD section below has its own unknown period total.">

*A complete zero on November 4 is different from the missing day on November 6. CAD is reported separately from USD.*

<img src="docs/screenshots/contributing-records.png" width="360" alt="Manager drill-down at revision one listing six source lines: USD 10.00, USD 25.00, a USD 2.00 return of D1001/L1, USD 19.99, CAD 42.00 and USD 7.50.">

*The manager's full-week snapshot lists each permitted line with its source reference, business date, amount and revision. The USD lines add up to 60.49 and the CAD line is 42.00. A restricted viewer sees the totals but not this list.*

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
| Sales source | Owns the sales, returns and corrections. RetailPulse never edits or writes back to it. | RetailFlow or the owner’s register system. Today the owner exports a **sales_export.v1** CSV from it. |
| Flutter | Import, report and scoped records. Stores the session credential in Android Keystore or iOS Keychain-backed storage. Report data stays in memory. | Phone or emulator, configured with **RP_API_BASE** |
| Node reporting API | Checks role and location, validates an extract, publishes immutable fact versions, derives net sales and coverage, and serves a frozen report revision. The client never sums money. **/healthz** checks the process and **/readyz** checks the schema. | An operator runs a loopback IT process or an approved HTTPS service |
| Reporting book | Stores the imported fact versions, coverage declarations, receipts, grants, audit and snapshot metadata. The reported net, coverage and snapshots are derived from them and are not typed in. | SQLite at **RETAILPULSE_DB** for local IT, or private PostgreSQL behind the HTTPS API via server-only **RETAILPULSE_PG_URL** |
| Supabase Auth | Issues the connected app’s session for staff enrolled by the operator. Enabled sign-in choices come from **RP_AUTH_PROVIDERS**. The API checks the configured **RETAILPULSE_AUTH_ISSUER** and looks up the person’s reporting grants. | Approved identity project, after provider setup |

Start the reporting book and API before using the app. If the service is unreachable, reopen or refresh after reconnecting. A disconnected device cannot confirm an import or load and authorize a report. The app has no persistent offline report cache.

The supported import is an owner-approved **sales_export.v1** CSV. RetailFlow remains the owner of its sales and returns. A connected feed requires a scoped, versioned extract with line IDs, business dates, return linkage and explicit completeness. Inventory, staffing and support metrics, saved views and report export are proposed. The best next improvement is a reconciled RetailFlow sales and returns feed. Its first check is a store manager matching a register close to an independently summed Pulse report, including a rejected day and a corrected line, with one fewer manual file step.

## When an import or report does not go as expected

| Situation | What the app and service do | What to do |
| --- | --- | --- |
| A row is rejected, for example an amount that includes tax or a return whose original sale is unknown | The preview lists the row under **Rejected rows**. It is not imported, and it can leave its day unknown. | Correct the extract at its source and import the corrected file. |
| The connection drops while confirming | The app says the import may have been saved. | Select **Check again** on the same preview. The service returns the original receipt if the batch was saved. |
| The same file is imported again | The preview says the exact file was imported before. Confirming returns the original receipt and adds no lines. | Nothing. |
| The same file is sent with a different date range or coverage declaration | The service refuses it as a conflict. | Use the original settings to retrieve the receipt, or import a corrected file. |
| Imported data changed since the preview, or the preview expired | Confirm is refused. | Preview the file again. |
| A restricted viewer asks for contributing records | The action is absent, and the service denies a direct request for the rows. | Ask an owner for a manager grant on that store. |
| The service is unreachable | A disconnected device cannot confirm an import or load and authorize a report. There is no offline report cache. | Reconnect, then reopen or refresh. |

[Architecture and operating paths](docs/03-ARCHITECTURE.md) · [Release evidence and owner checks](docs/RELEASE-EVIDENCE.md) · [Data and API contracts](docs/04-DATA-AND-API-CONTRACTS.md) · [Deployment and recovery](docs/INFRASTRUCTURE-AND-COST.md)
