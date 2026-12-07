# Native build and release evidence

## December 5, 2026 · Clean README captures and database parity re-run

**Revision and environment.** Branch `implement/retailpulse-connected-reporting` at reviewed `557b1fa5f42e66a13028e2f4baefb5dd493eedd5`, with a clean tree before the documentation edits. `git fetch origin` left `origin/main` at `303a83d54624988f242e6199c9d7bad4256a2439`, an ancestor of the branch, so there was nothing to incorporate and no reviewed item to skip. Windows 11, Node 24.15.0, Flutter 3.50.1, Dart 3.14.0, JDK 21.0.11+10, Gradle 9.5.0 and PostgreSQL 18.7. The earlier `RetailPulse_RPA_API35` definition was no longer on disk. A task-owned AVD with that name was recreated under `.local/shots/avds` from the installed `android-35/google_apis/x86_64` image with the Pixel 6 profile (1080 × 2400, 420 dpi). `adb -s emulator-5590 emu avd name` returned `RetailPulse_RPA_API35` before any operation. Task-owned loopback ports were 47362 (debug IT service), 47361 (HTTPS rehearsal service), 54891 (PostgreSQL) and 5590 (emulator). Every dataset was synthetic and incremental spend was $0. Only local tests and installed-emulator runs were performed. No hosted environment or Play track was used.

**Finding and cause.** All four README captures showed the Flutter debug ribbon. Counting red ribbon pixels in the top-right 260 × 260 region gave 4,239 (import-preview), 4,199 (mixed-week), 4,239 (daily-coverage) and 4,199 (contributing-records). Each replacement has 0. The cause is that `tools/run-it.ps1 -Capture` runs the integration test in a debug build. No image was cropped or retouched.

**Replacement method.** The captures come from a non-debug build driven through the normal UI, since the debug and profile builds cannot reach a loopback service without cleartext. A release x86_64 APK was built from a clean copy of the 95 tracked app inputs of this revision (input manifest SHA-256 `b58eca9e09fef8bbdcf3707f3bc5ec159f28aa9ceb32a7e269e2889037119be9`) with `flutter build apk --release --target-platform android-x64 --build-number 4 --dart-define=RP_API_BASE=https://localhost:47361 --dart-define=RP_REHEARSAL_CERT=<base64 public certificate>` and `RP_ANDROID_PROFILE=rehearsal`. The disposable V7 rehearsal identity supplied the package, certificate and signer. The lockfile was unchanged and the build took 133.9 s. The APK is 20,174,908 bytes, SHA-256 `4e5c182a9963ac380bd9a9213c43daa91eef425273572a9cdc45b1d363d2e23b`. `aapt2 dump badging` shows package `com.gopichandretailapps.retailpulse.rehearsal`, versionCode 4, target SDK 36 and no debuggable flag, and the installed package flags are `HAS_CODE ALLOW_CLEAR_USER_DATA`. `apksigner verify` reports the temporary rehearsal signer, SHA-256 `e855ada7cc7a10b90efbe78849b7568a24e260e89be65188c8e393bb450ebd7d`. It is a local emulator artifact and not a release candidate. A new SQLite book was served over HTTPS on 127.0.0.1:47361 with the V7 localhost certificate. The owner, a manager for Harbor Street and a restricted viewer for Harbor Street signed in with random credentials. `adb reverse` mapped only that port. Helper scripts are kept in the git-ignored `.local/shots/tools/` and are not part of the delivered change.

| Image | SHA-256 | Shows |
| --- | --- | --- |
| `import-preview.png` | `6fc8a3ff3d8dbd068bb5c7473e2f726732da815916baa256093968a2a6e9194d` | Harbor Street, November 2–6, coverage and returns declared. 6 new, 0 corrections, 1 already imported, 2 rejected. CAD 42.00 over 1 line and USD 60.49 over 5 lines. Rows 9 and 10 rejected. |
| `mixed-week.png` | `aee0f70e787589d909097c363ddf25e6056d0ab347f4108f9dcbf6ee15f5981c` | Owner view after **Confirm import** and **View report**. USD period total Unknown over 5 lines. November 2 is USD 35.00 and November 3 is USD 17.99. |
| `daily-coverage.png` | `0515f516479112d848052b0b12ac0ff32edbea317e2a69397da76866c73604f3` | Manager view. November 4 is a complete USD 0.00 with 0 lines, November 5 is USD 7.50, and November 6 is No data and Missing. The CAD card has its own Unknown total. |
| `contributing-records.png` | `1cbc09508731b2dc32527f51a1ed49a0d7f5bf72483d21d00ccdc5d06071d83d` | Manager full-week drill-down, revision 1, six lines. The USD lines sum to 60.49 and the CAD line is 42.00. |

Each image is 1,080 × 2,400. All four were inspected at the README display width of 360 px.

| Gate | Command and result |
| --- | --- |
| Node, SQLite | `npm.cmd test` on Node 24.15.0 without PostgreSQL variables: 59 tests, 58 passed, 0 failed, 1 skipped, 71.6 s. The skipped test is the PostgreSQL parity test, so this run is not database evidence. `npm.cmd run typecheck` exited 0 and `npm.cmd run lint` checked 42 files with no fixes. |
| PostgreSQL parity | A new cluster at `.local/pg-parity-20261205` (PostgreSQL 18.7, 127.0.0.1:54891) held an empty `rp_parity` database with 0 user tables and a `retailpulse_runtime` login role without superuser, create-database or create-role rights. `node --test tests/postgres.test.ts` with `RETAILPULSE_PG_TEST_URL` and `RETAILPULSE_PG_TEST_RUNTIME_URL` passed: 1 test, 0 skipped, 3.7 s. It migrated to schema 4 and applied `deploy/postgres-roles.sql`. At the transfer the totals were CAD 4,200 over 1 line and USD 7,749 over 5 lines. The 5,000-row load took 221 ms to preview and 748 ms in total with 281 ms of Node CPU, and the reporting tables and indexes occupied 4,374,528 bytes. |
| Independent PostgreSQL read | A separate SQL client then read CAD 4,200 over 1 line and USD 92,749 over 5,009 lines, which is USD 7,749 plus the 85,000 load batch. It also read 5 batches, 1 receipt alias, 3 snapshots, 13 audit events and revision 5. As the runtime role, `DELETE FROM staff_identity`, `DROP TABLE sales_fact` and `UPDATE sales_fact SET net_minor = 0` were each refused with SQLSTATE 42501. |
| Flutter | `flutter analyze --no-pub` reported no issues. `flutter test --no-pub --coverage` passed 68 tests with 91.17% line coverage (1,560 of 1,711), identical to the recorded result. |
| Installed emulator, debug harness | `tools/run-it.ps1 -Serial emulator-5590 -Port 47362` exited 0 and reported all tests passed (30 s for the test, 161 s with the debug build and install) on run `run-20261205-133427`. The service log shows the owner's preview and commit (201), the manager's series and rows (200), the viewer's series with no rows request, and a second owner import. A read-only SQL check read CAD 4,200 over 1 line and USD 6,049 over 7 current lines, including the later November 9 offsetting pair that nets 0. It also read 2 batches, revision 2, and batch 1 counts of 6 accepted, 1 duplicate, 0 corrections and 2 rejected. |
| Installed emulator, release build | The owner entered November 2 and 6, switched on both declarations, picked `sales-export-s01-v1.csv` through Android DocumentsUI and previewed it. **Confirm import** showed **Import saved**, "Batch 148f39a8 · revision 1", and **View report** opened Harbor Street for November 2–6. The manager's USD row for November 2 showed 35.00 over 2 lines with complete coverage, and **View contributing records** from that filter listed D1001/L1 USD 10.00 and D1001/L2 USD 25.00. The restricted viewer saw the same daily values, no import action in the menu, and "Contributing records aren't available for your role." |
| Independent HTTPS reads | A separate client read the capture book. The manager and viewer series were identical. USD was 3,500, 1,799, 0, 750 and missing on November 6, and CAD was 0, 0, 0, 4,200 and missing. `detailAllowed` was true for the manager and false for the viewer. The manager's rows returned 200 with 6 lines summing to USD 6,049 and CAD 4,200, and the viewer's rows request returned 403 `DETAIL_FORBIDDEN`. The viewer requesting the ungranted Mill Road store received 404. SQL read the same USD 6,049 over 5 lines and CAD 4,200 over 1 line, batch `148f39a8…` at revision 1. |
| Documentation | A read-only checker resolved every relative link, image and heading fragment in the changed Markdown. Rendering at 360 px showed the amounts, dates and coverage labels legibly in all four images. |

**Smallest failing input.** The old `import-preview.png` is the smallest failing input. The ribbon check counts 4,239 red pixels in its top-right corner, and the same check returns 0 on the replacement.

**Not changed.** No application or service source changed, so the existing Node and Flutter results above apply to the unchanged code. The report warning reads "1 days have unknown sales. 0 days have imported sales…" in the app's authored copy. This pluralization is visible in `mixed-week.png` and was left unchanged. The earlier release gates for the RetailFlow feed, identity provider, disclosure policy, PostgreSQL hosting and recovery, and Android and iOS delivery are unchanged and remain in the prerequisite table of the December 4–5 entry below. This run adds no physical-device, ARM64, hosted-staging or Play-track evidence.

## December 4–5, 2026 · PostgreSQL and connected identity

**Revision and environment.** Implementation branch `implement/retailpulse-connected-reporting` is based on reviewed `e756a5dcf24f231e4600cd7d1cd17b888db7200f`. Fetched `origin/main` is `303a83d54624988f242e6199c9d7bad4256a2439` and is an ancestor. The delivered working tree extends that reviewed revision. Windows host, Node 24.15.0, Flutter 3.50.1, Dart 3.14, PostgreSQL 18.7 on 127.0.0.1:54783, JDK 21 and dedicated `RetailPulse_RPA_API35` x86_64 emulator. Local setup used synthetic books, isolated files, distinct database names and task-owned ports. Incremental spend was $0.

**Baseline.** With shell-default Node 22.13.1, `npm.cmd test` could not load TypeScript by default. Switching this work to the repo’s pinned Node restored the intended entry point. The reviewed Flutter baseline passed 56 tests. The first reproduced product failure used two acknowledged previews of the same extract, removed the second preview as expiry cleanup would, and retried it. Before schema 3, the retry returned `PREVIEW_UNAVAILABLE`. The retry now returns the original receipt from a durable, account-bound alias. Existing batch and preview IDs are preserved. Production schema 4 adds verified staff bindings.

| Gate | Command and result |
| --- | --- |
| Node and real storage parity | `npm.cmd run coverage` with `RETAILPULSE_PG_TEST_URL` and `RETAILPULSE_PG_TEST_RUNTIME_URL` on the isolated cluster passed 59 tests, 99.31% lines, 91.91% branches and 97.92% functions. `npm.cmd test` on SQLite passed 57 before the PostgreSQL suite was added. The PostgreSQL test is skipped when its dedicated test URL is absent. |
| Static checks | `npm.cmd run typecheck`, `npm.cmd run lint`, `npm.cmd run format:check`, `flutter analyze --no-pub` passed. |
| Flutter | `flutter test --no-pub --coverage --reporter expanded` passed 68 tests with 91.17% line coverage (1,560 of 1,711). Browser fixtures exercise Google, Azure, Apple and Facebook PKCE callback exchange, cancellation and a malformed callback. Session fixtures check expiry and refresh, deny purging for an old bearer, and block an old account’s delayed scope response from overwriting the new account. |
| Device | `tools/run-it.ps1 -Serial emulator-5590 -Port 47348 -Capture` passed against a fresh PostgreSQL IT book. The owner previewed and confirmed, a second manager session narrowed the USD table to November 2 and traced USD 35.00 to two lines, and a viewer saw the authorized aggregates. The later offsetting import showed unknown net and two contributing lines. The same device test passed on a fresh SQLite IT book with tools/run-it.ps1 -Serial emulator-5590 -Port 47350 -Capture. Earlier runs exposed test timing, matcher and semantics-handle cleanup errors. The final runs use row-specific matchers and confirm the import switches before submitting. The fixture injects the picked file. Production provider callback, physical accessibility, Android Play-track install and upgrade and iOS remain separate owner-side checks. |

**Fixture and independent results.** Harbor Street’s `sales_export.v1` file contains six accepted lines, one duplicate and two relevant rejected lines. It publishes USD 6,049 and CAD 4,200 minor units across accepted lines. Correcting **D1001/L1** from +1,000 to +2,700 independently increases USD by 1,700. The migrated revision has USD 7,749 and CAD 4,200. The cutover check matched hashes and counts for 7 versioned facts, 2 batches, 1 snapshot, 2 grants and the duplicate preview alias. Historical cursor page SHA-256 was `9dc501c2b3dbbc17a7b5a74e7c6a88a1f06e05bd8362730a62b365f3136962c9` in this synthetic run. Fresh JWT-authenticated manager and viewer sessions returned the same USD aggregate points, and the viewer’s row request was denied. The test showed two PostgreSQL backend PIDs, one inserted receipt, one replay and unchanged durable facts after a forced reconciliation failure. A restricted runtime connection could import but could not delete staff bindings. A signed unknown subject with matching owner email, wrong audience, expired token and revoked binding were denied.

`+500 + (−500) = 0` in USD minor units. The complete offset pair returned final zero and two contributing lines. The partial offset pair returned unknown net and two contributing lines. An uncovered empty day returned unknown net and zero contributing lines. The 5,000-row boundary load independently reconciled to **85,000 USD minor units**. Local elapsed time was 557 ms for the preview and 1451 ms for preview plus commit. Node user plus system CPU was 515 ms. Total reporting table and index footprint after the test was 4,374,528 bytes. This is loopback capacity evidence. Hosted wake-up latency, statement scheduling under a busy hour across apps, quota behavior and network egress still need measurement. The forecast and rollback sequence are in [Infrastructure and cost](INFRASTRUCTURE-AND-COST.md#connected-release-deployment).

| Remaining prerequisite | Owner and observable acceptance |
| --- | --- |
| RetailFlow production feed | RetailFlow owns the source. The reviewed sales list and single-sale detail expose scoped receipts and amounts. The authorized export contract still needs immutable document and line versions, business date per store, currency and minor-unit merchandise values, linked approved returns and explicit completeness. Provide a versioned authorized extract and reconcile one known register close with a later correction before enabling a feed. Keep the owner-selected CSV flow available. |
| Identity project and provider validation | Identity operator pre-enrolls staff, controls the verified link, disables public and anonymous sign-up, approves provider registrations and tests callbacks and cancellation for the enabled providers on physical devices. Prove an unprovisioned user gains no user row or app grant and revocation stops the next privileged request or replay. |
| Disclosure and retention | Business owner approves restricted-aggregate disclosure, including small groups and filter differencing, and confirms retention/deletion and support contacts. Verify a restricted viewer cannot infer withheld groups from adjacent periods before production. |
| PostgreSQL hosting and recovery | Operations owner confirms eligible free capacity, TLS, credentials, secret custody and backup destination. Stage with the runtime grants, restore an encrypted PostgreSQL backup to a clean authorized target and compare old receipts, exact totals and time to reopen. No hosted staging or track run was performed. |
| Android and iOS | Owner approves app ID, signing custody and the intended distribution and test track. Physical ARM64 install and upgrade, 16 KB runtime, provider callbacks, file picker and accessibility require field evidence. iOS requires Mac/Xcode build and physical-device check. |

After stopping and restarting the task-owned PostgreSQL cluster with `pg_ctl -D .local/connected-pg`, an independent SQL read of the emulator book returned CAD 4,200 over 1 line and USD 6,049 over 7 lines, including the signed offset pair. The persisted filter snapshot recorded USD, November 2 to November 3 exclusive and revision 1. The server log recorded readiness 143 ms after the PostgreSQL start message. This measures a clean local process reopen.

### Promotion status

| Stage | Status |
| --- | --- |
| Local | Node, Flutter, PostgreSQL parity and Android emulator checks passed. Test books contain synthetic records. |
| Hosted staging | Awaiting owner-approved service, database and issuer provisioning, actual free-plan headroom and a protected restore. |
| Play test track | Awaiting registered permanent app ID, Play App Signing, protected upload signer and install/upgrade evidence. |
| Production | Awaiting the producer agreement where a feed is used, disclosure policy, retention and support, and field verification. |

### Android ARM64 preview

Built from a clean app-input copy with JDK 21 and `RP_ANDROID_PROFILE=preview` using
`flutter build appbundle --release --target-platform android-arm64`.
[Local bundle](../.local/connected-arm64/build/app/outputs/bundle/release/app-release.aab) ·
[Build input manifest](../.local/connected-arm64/inputs.sha256)

| Inspection | Result |
| --- | --- |
| AAB bytes and SHA-256 | 18,546,159 bytes, `cdbbb36ca2647902b80f9d74e2c0b94cf9d443dfe3e36499aa538667617986c1` |
| Input manifest SHA-256 | `3c7c4f12b9b13c566fd8e5cad040a2c07c8c328439746d1b09b38f7eadffd4bd` |
| Bundletool 1.18.3 validate and dump manifest | Package `com.gopichandretailapps.retailpulse.dev`, versionCode 1, minSdk 24 and targetSdk 36. Backup disabled and cleartext disabled. INTERNET plus AndroidX signature-only receiver permission. Browser callback restricted to the package-specific scheme and callback host. |
| NDK 28.2.13676358 ELF inspection and bundle configuration | ARM64 only, `PAGE_ALIGNMENT_16K`. All LOAD segments in libapp and libflutter align to 64 KiB and all libdartjni segments align to 16 KiB. |
| SDK inventory | Flutter app and engine, file selector, secure storage, GoTrue Auth transport, Flutter Web Auth 2 with AndroidX Browser and supporting AndroidX libraries. The Flutter and npm lockfiles record versions. |
| JDK 21 jarsigner and keytool | Signature verified with the existing Android Debug signer. SHA-256 fingerprint `AD:DE:D3:51:38:B7:CF:0C:0F:13:2D:91:C2:62:E6:7B:F2:A7:65:26:3C:73:DC:1D:1D:02:70:96:EB:B5:C7:3F`. Self-signed and untimestamped. |
| Device status | The x86_64 emulator installs the debug integration APK. The ARM64 bundle is a debug-signed preview with no production origin. Release install, real ARM64 16 KB execution, track upgrade, and provider callback require owner-controlled hardware and release configuration. |

## V7 release inputs and Play handoff (2026-11-29)

The selected checkout is RetailPulse Mobile. Fetched `origin/main` at
`303a83d54624988f242e6199c9d7bad4256a2439` and verified it was already an ancestor of
`fix/retailpulse-session-and-report-coverage`. The pre-existing V6 edits in 20 tracked files were present
and carried forward. Baseline verification passed 54 server and 56 Flutter tests. The reviewed universal
standard v2.6.2 and its repository copy are 69,680 bytes and both hash to
`ed3442d9bb56d176ccfb916477bd26950a78598ebdbbe1f8f6766be984136643`.
The approved V3 handoff is 60,647 bytes and hashes to
`87f5658cbf1762a496dc799aac56cbe258a8c60805d6223eebe634b531e8e022`.

### Packaging and promotion

- Debug uses the existing loopback path. Set `RP_ANDROID_PROFILE=preview` explicitly for a debug-signed
  release-mode preview. Its development ID remains `com.gopichandretailapps.retailpulse.dev`.
- For the disposable rehearsal, set `RP_ANDROID_PROFILE=rehearsal`, the rehearsal package ID, the localhost
  HTTPS origin with its port, and the temporary signing identity. A base64-encoded public trust certificate is
  passed to `RP_REHEARSAL_CERT` if the origin uses an isolated CA.
- For Play, set `RP_ANDROID_PROFILE=store`, `RP_ANDROID_APP_ID` and `RP_ANDROID_API_ORIGIN` to the approved
  permanent package and trusted HTTPS DNS origin. Set `RP_ANDROID_PREVIOUS_VERSION_CODE` from the highest
  versionCode in the app’s Play history (0 only for a new record). Supply `RP_ANDROID_KEYSTORE`,
  `RP_ANDROID_KEY_ALIAS`, `RP_ANDROID_STORE_PASSWORD`, `RP_ANDROID_KEY_PASSWORD` and the approved upload
  certificate `RP_ANDROID_SIGNER_SHA256` through protected local environment configuration. Keep signing
  material and passwords outside version control.
- From a clean source checkpoint, run `flutter pub get --enforce-lockfile`, then
  `flutter build appbundle --release --target-platform android-arm64 --build-number <next> --dart-define=RP_API_BASE=<approved-origin>`.
  Confirm the output manifest, effective versionCode, signer fingerprint, every native ABI and 16 KB alignment,
  bundletool validation and final SHA-256. The build checks the effective Dart define and certificate from the
  selected keystore. Compare the AAB with the Play app record before upload. Play signs delivered APKs with
  the app-signing identity, which can differ from the upload identity.
- Play requires API 36 for new apps and updates in the standard phone distribution path and 16 KB support for
  apps in scope. Confirm the criteria on the specific app record before submission.
  [Target API](https://support.google.com/googleplay/android-developer/answer/11926878)
  [Page sizes](https://developer.android.com/guide/practices/page-sizes)
  [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)

### Local service and initial device bundle

| Check | Observed result |
| --- | --- |
| Store build refusal | In the isolated Android checkout, `gradlew.bat --offline bundleRelease --dry-run -Pdart-defines=<encoded inputs>` failed at configuration for missing origin, loopback origin, mismatched API define, rehearsal certificate, reused versionCode and missing keystore. |
| `npm.cmd run coverage` with Node 24.15.0 | 56/56 passed. Server coverage 99.82% lines, 92.63% branches and 98.65% functions. Config, HTTP and sessions branch coverage remains below the 95% critical target. The independent process rehearsal exercises HTTPS startup. |
| Owner and viewer workflow over HTTPS | `node --env-file=.local/v7/service.env server/serve.ts` served port 47337. Owner bootstrap used `tools/operator.ts bootstrap`. An authenticated owner created the restricted viewer through `POST /v1/members`. Unapproved HTTP Host and browser Origin were refused. |
| Repeat import and verify the report | Synthetic register dates November 2–6 and November 9. Repeating the November 9 file returned the original receipt with one effect. Revision 2 had eight facts, with USD 6049 and CAD 4200 minor units. The November 9 USD +500/−500 pair had two contributors, partial evidence and unknown final net. The watermark was November 2 through November 9 with a gap. |
| Encrypted backup and recovery | `tools/operator.ts backup` completed in 29.678 s and `restore` in 14.336 s as measured end to end under concurrent local builds. The encrypted artifact was 163,876 bytes. Reopened the restored book through HTTPS on port 47338 independently of the original on 47337. Revision, receipt, totals and access matched at the snapshot checkpoint. A fresh sign-in succeeded, the viewer could read its aggregate, drill-down returned 403, the ungranted store returned 404 and the signed-out token returned 401. The regression also verifies historical cursor continuation, wrong-key and corrupt-backup rejection, and no overwrite of an existing book. Production recovery objectives and larger workloads remain to be measured. |
| Initial ARM64 build and bundletool 1.18.3 | Build tree `a3d47184b3e55be1b0f9b3021db778d02d6d1cc0`. The AAB is 18,265,864 bytes, SHA-256 `0b8224c4ac105ed99c41be5a772f4359a48c2e1b4ed51e954eed8147a4365852`. Disposable package `com.gopichandretailapps.retailpulse.rehearsal`, version `0.1.0+2`, min SDK 24, compile and target SDK 36. The embedded API origin was `https://localhost:47337`. |
| Permissions, signature and native libraries | `bundletool validate`, `dump manifest`, `dump config`, `jarsigner -verify` and `keytool -printcert -jarfile` passed. Manifest requests INTERNET and AndroidX’s signature-protected non-exported receiver permission. Cleartext and OS backups are disabled. Temporary signer SHA-256 `E8:55:AD:A7:CC:7A:10:B9:0E:FB:E7:88:49:B7:56:8A:24:E2:60:E8:9B:E6:51:88:C8:E3:93:BB:45:0E:BD:7D`. The three AArch64 libraries are `libapp.so`, `libdartjni.so` and `libflutter.so`. Their ELF LOAD segments align to 64 KB, 16 KB and 64 KB respectively, and the bundle requests `PAGE_ALIGNMENT_16K`. The bundletool-generated APK passed `zipalign -c -P 16 -v 4` and matched the AAB signer. |
| Initial 16 KB launch | Isolated `RetailPulse_RPA_API36_16K`, Google APIs x86_64 system image r7 and emulator 36.6.11. `getconf PAGE_SIZE` returned 16384. The signed APK installed, reported `primaryCpuAbi=arm64-v8a`, and rendered the sign-in screen through native-bridge translation. |

The normal Flutter suite passed 56/56 again on the final source, including late-session responses and import
preview invalidation. `flutter analyze --no-pub`, server type checking, Biome lint and formatting, and
`git diff --check` passed. The V7 copy now tells the owner when the selected CSV is sent and displays the
synthetic-data notice only on the debug or localhost rehearsal path.

### Final local Android rehearsal

- [ARM64 AAB](../.local/v7/final-android/build/app/outputs/bundle/release/app-release.aab), 18,265,236 bytes.
  SHA-256 `744d38210acdfc099e7a685e8afbee48889a30a0dff4d4bbb4aa04924c5a17b7`.
  Effective package `com.gopichandretailapps.retailpulse.rehearsal`, version `0.1.0+3`, API 24 minimum
  and API 36 target. The app embeds `https://localhost:47337` and its public test certificate.
- Built from the native inputs at Git tree `9e7c58c3124dfc26dd0207782fb744b0529196e9`, using an alternate
  index to capture the V6 and V7 working files. [Source checkpoint](../.local/v7/final-source.zip) SHA-256
  `b6ab21541804c3f0aee59fa00c4991176ef00248952c233df601c91efa9ed296`. The Flutter lockfile was unchanged.
  The checkpoint omits local secrets and generated artifacts. The later evidence updates are in the working tree.
- Windows 11, Flutter 3.50.1, Dart 3.14.0, JDK 21.0.11+10, Gradle 9.5.0, AGP 9.3.1, Kotlin 2.4.20.
  With the rehearsal environment, the build command was
  `flutter build appbundle --release --target-platform android-arm64 --build-number 3 --dart-define=RP_API_BASE=https://localhost:47337 --dart-define=RP_REHEARSAL_CERT=<base64-public-cert>`.
  The first attempt at the earlier build encountered a shared Flutter SDK Kotlin cache error. A retry built
  successfully, and the final build ran in a fresh Android source mirror.
- Bundletool 1.18.3 validated the final AAB and generated an installable APK. Archive and APK signatures
  matched the same temporary signer recorded above. Jarsigner reported self-signing, no timestamp, certificate
  expiry on December 29, 2026, and a JarInputStream entry-order warning alongside successful archive
  verification. The production build needs its own upload certificate and approved trust chain at the server.
- Final Android permissions, backup flags, the ARM64-only library inventory and native alignment matched
  the initial rehearsal. Zipalign verified the final APK at 16 KB and LLVM objdump verified every final
  ELF LOAD segment. The shipped dependencies include Flutter, Dart JNI 1.2.1,
  `file_selector_android` 0.5.2+11, `flutter_secure_storage` 11.2.0, Dart HTTP 1.6.0 and AndroidX libraries.
  The dependency inspection found no analytics, advertising, or crash-reporting SDK.
- In the API 36 emulator at 16 KB, `adb install -r` accepted the versionCode 2 → 3 update and the
  initial install time remained unchanged. The updated ARM64 release app signed in and displayed the
  scoped report over TLS. Emulator input timeouts affected earlier runs. The packaged test used Android
  accessibility actions to enter the synthetic credentials and activate the normal sign-in form.
- The owner picked `mobile-offset.csv` through Android DocumentsUI and submitted it twice through the
  packaged app. The first confirmation returned 201 and the repeat returned 200 with the original receipt.
  Revision 3 contained three batches and ten facts. November 16 kept the USD +500/−500 pair as two
  contributing lines with partial evidence and unknown final net. The source date bounds were November 2
  through November 16 and the uncovered days stayed unknown.
- After the on-device import, backup and restore took 1.511 s and 2.581 s at the measured synthetic size.
  The original and isolated books matched on batch and fact IDs, source and store IDs, revisions, dates
  and grants. The database had CAD 4200 minor units across one current fact and USD 6049 across nine.
  Revision 3 reconciled over HTTPS again with fresh sign-in, after starting the service on the restored
  database. It preserved the report values, owner drill-down and restricted-viewer denials.
- The release app resumed its signed-in report after process force-stop. Removing the test port mapping
  reproduced the connection error. Restoring the mapping and using the on-screen retry reopened the report.
  The owner signed out and the viewer signed in and read the aggregate with no import action. A local
  proxy held the viewer's scope denial through sign-out. The delayed response left the app on sign-in.
  Flutter widget tests separately prove that late responses cannot alter a subsequent session.
- The report summary and chart semantics remained available at Android font scale 2.0. TalkBack bound
  while the app was foregrounded. Speech, gesture navigation, clipping across all screens and physical
  accessibility remain unverified. Update acceptance verified the same package and signer, the original
  install time and the new version. Preservation of an existing signed-in session across the versioned
  update remains a physical-track check.

### Listing, disclosures and review access

The suggested short description is “Review imported sales and returns for your assigned stores.”

| Listing claim | Implemented user journey |
| --- | --- |
| View reports for assigned stores | Sign in as enrolled staff, select an authorized location, dates and currency, and open the chart or accessible data table. |
| Understand what an imported file covers | An owner selects a supported register CSV, reviews accepted and rejected lines, confirms and opens the committed report. The report shows source dates and gaps. |
| Inspect allowed source lines | An owner or manager with the current store grant opens contributing records. A restricted viewer can read the approved aggregate. |

The listing scope is imported net merchandise sales on a connected service for enrolled business staff.
Screenshots should use synthetic records from the approved build. Use a dedicated reviewer account and synthetic
book on an approved reachable endpoint. Give reviewers credentials through Play Console App access and provide
the import fixture if the owner flow is part of review. Scope the audience and content-rating answers to the
actual workforce distribution. Confirm public versus managed private delivery, and any account-specific tester
requirements, in Play Console. [Testing requirements](https://support.google.com/googleplay/android-developer/answer/14151465)

`deploy/public/index.html` is the draft public privacy and support material. Before publishing, add the
operator’s contact details, the approved retention and deletion process and a public HTTPS destination.
The mobile app uses Flutter, the system document picker, HTTP and OS-backed secure storage. There are no ad,
analytics or crash-reporting integrations in the source dependency set.

| Data safety input | Actual flow to review |
| --- | --- |
| Personal information | Login email and account identifier go to the authorized service as part of sign-in. The service retains enrolled identity and hashes the password. |
| Files and business record content | An owner-selected CSV goes to the service on Preview. Normalized business facts and import receipts persist. CSVs can carry additional fields if operators disregard the approved export format. Confirm the accepted production export schema and business policy before submitting categories. |
| Device and security | Session token is stored in Android Keystore-backed storage and sent over HTTPS for app functionality. Android app backups are disabled. Service logs and audits support operational and access review. |
| Sharing, collection and deletion | Qualify any third-party operator or downstream use before answering. The app UI accepts administrator-issued accounts. Confirm the account creation and deletion policy for the selected Play distribution and answer the data deletion questions for the actual service. |

[Data safety](https://support.google.com/googleplay/android-developer/answer/10787469)
[Account deletion](https://support.google.com/googleplay/android-developer/answer/13327111)

### Decisions before external delivery

| Gate | Owner decision or evidence needed |
| --- | --- |
| Identity | Approve the permanent Android package ID and record the highest Play versionCode. Confirm the protected upload certificate and separate Play app-signing certificate. |
| Reporting service | Approve the Linux host, HTTPS and support URLs, retention, backup location and operator. Verify staging load, recovery objectives, account recovery and restricted aggregate disclosure. Use an authorized ordinary network for device checks. |
| Distribution | Review the draft data disclosures and public material. Approve the internal-track upload and designate reviewer/test accounts. Verify fresh installation, update, Android accessibility and workflow on physical ARM64 hardware. |
| Release | Reconcile pilot imports and access before expanding the track. Pause on reconciliation, grant, outage or spending failures. |

## V6 session scope and report coverage (2026-11-29)

The supplied V6 review targets RetailPulse Mobile. The checkout started clean on `main`.
`git pull --ff-only origin main` reported up to date. The reviewed revision and fetched `origin/main` were
both `303a83d54624988f242e6199c9d7bad4256a2439`. Both were checked as ancestors of
`fix/retailpulse-session-and-report-coverage` before edits. The results describe the branch working tree.
The 147-file source digest is `73baa5082dcf86f447b93bbdbfcfa40b673e2c1c70081a63ce079928612cf191`.
It uses the SHA-256 procedure and file selection documented below.

| Finding | Baseline and correction | Verified result |
| --- | --- | --- |
| RP1. Scope response arrives after the session changed | Held scope requests reproduced A returning after logout, replacing B, clearing B's vault on a late 401 and restoring an older wider grant. Scope writes now require the current generation and token. Sign-out starts the local purge immediately and serializes vault changes. Access changes close child routes and clear selection. | Controller tests cover delayed successes and denials, current denial, reversed refreshes, disposal and a blocked vault clear. Flutter lifecycle tests keep B's report and filters available after A's denial and remove a previously open import after access changes. |
| RP2. Offsetting sale and return labeled missing | Two contributors and a null amount reproduced the old missing label. The series now reports observation coverage independently of the amount. The chart and table label incomplete offsets as final net unknown and nonzero partial amounts as observed. | The synthetic USD matrix verifies a partial offset, complete offset, empty complete day, empty unverified day and partial +125. A second SQLite connection reads the original +500 and linked −500 at the existing snapshot revision. Client tests check decoding on both service versions, details and labels, chart selection and total availability. |
| RP3. Freshness implies coverage through a gap | The old minimum and maximum import dates were displayed as continuous coverage. The overview now separates each source's latest import time from the earliest and latest imported dates and discloses gaps. | November 2 and 9 yield USD 500 and 900. November 5 and 14 each yield unknown. A second source on November 12 yields USD 250 and retains its own timestamp and bounds. Widget tests show both source labels, inclusive endpoints and the report period separately. |

The earlier preview binding, deduplication, sparse coverage and scoped drill-down checks remain in the test
suites. SQLite schema 2, fact and snapshot identifiers, the net-sales formula version and the existing API
fields are compatible with prior installations. The new `observationCoverage` field is additive. The updated
app infers partial coverage from contributor counts when reading an older service. Existing app builds keep
their original labels until upgraded. The [series contract](04-DATA-AND-API-CONTRACTS.md#3-rest-routes)
describes both deploy orders.

**Local environment.** Windows 11 build 26300 and PowerShell, workspace Node 24.15.0, Flutter 3.50.1
(`ae9b586f34`), Dart 3.14.0, Microsoft OpenJDK 21.0.11+10, Gradle 9.5.0, AGP 9.3.1 and Kotlin 2.4.20.
Node tests use isolated temporary SQLite files. Android IT uses a synthetic book on `127.0.0.1:47327` and
the verified Pixel 6 emulator profile `RetailPulse_RPA_API35` on `emulator-5592` (API 35, x86_64,
1080 × 2400). The integration test injects the synthetic CSV where the platform picker normally returns a file.

| Check | Command | Result |
| --- | --- | --- |
| Baseline failures | `flutter test --no-pub --concurrency=1 --reporter expanded test/session_test.dart test/overview_test.dart` and `node --test --test-name-pattern='offsetting facts' tests/reporting.test.ts` before implementation | Four stale-session assertions and the source wording check failed on the reviewed Flutter tree. SQLite returned two contributors, a null amount and the legacy missing label. |
| Static and dependency checks | `npm.cmd run typecheck`, `npm.cmd run lint`, `npm.cmd run format:check`, `flutter pub get --enforce-lockfile`, `flutter analyze --no-pub`, `git diff --check` | Passed. Flutter's lockfile digest was unchanged. |
| Node coverage | `npm.cmd run coverage` | 54/54. Lines 99.82%, branches 93.31%, functions 98.64%. Net-sales branches 98.55%. The existing server sessions module remains at 91.67% branches against the 95% critical target. Statements and changed-code branch coverage were unmeasured. |
| Flutter coverage | `flutter test --no-pub --coverage --concurrency=1 --reporter expanded` | 56/56. Lines 90.49% (1360/1503). Changed executable lines 92.35% (157/170), measured by intersecting Git diff line ranges with LCOV line entries. Session controller lines 95.89%. Flutter branches, functions and statements were unmeasured. |
| Connected Android | `tools\run-it.ps1 -Serial emulator-5592 -Port 47327` | Passed on `run-20261129-111248`. The original fixture reconciled to six manager drill-down rows. The owner added a later offsetting import and saw an unknown final net, two contributors and a gap disclosure. Secure storage was empty after sign-out. The test took 26 seconds on the emulator after the build and install. |
| SQLite reopen | Read-only `node:sqlite` reopen of `.local/it/run-20261129-111248/reporting.sqlite` after the service stopped. Ran `PRAGMA quick_check`, `PRAGMA foreign_key_check` and read revision, facts and batches. | Integrity passed. Revision 2 preserved the +500 sale and linked −500 return on November 9. All current facts sum to USD 6049 across seven lines and CAD 4200 across one line. The November 9 batch carries incomplete coverage. |

The first two extended device runs exposed an unstable assertion after import. The post-import route now
checks scope before applying the committed filter and reuses the filter-triggered report load. The device
assertion scrolls to the relevant row before checking the total. The full suite and extended device run
passed with these changes.

### V6 Android preview

The local [ARM64 AAB](../.local/v6-android-preview-20261129-104210/build/app/outputs/bundle/release/app-release.aab)
was built with `flutter build appbundle --release --target-platform android-arm64` in an isolated source
mirror. The 94 Android inputs match the branch and hash to
`68201f18aafe7d55a1fa68ecf1aa91da77fd6d2eb4a247e2d800487b3da79451`. The bundle is
18,261,419 bytes with SHA-256 `f42ac5889452c953692f3963a9ae6c1341988fb40bc921714c5a6763f8c1a343`.

| Check | Command | Result |
| --- | --- | --- |
| Bundle and manifest | Bundletool 1.18.3 `validate --bundle=app-release.aab` and `dump manifest --bundle=app-release.aab` | Passed. Development package `com.gopichandretailapps.retailpulse.dev`, version 0.1.0, versionCode 1, compile and target SDK 36, min SDK 24. Requests INTERNET and the AndroidX non-exported receiver permission. Backup and cleartext are disabled. |
| Signer | JDK 21 `jarsigner -verify app-release.aab` and `keytool -printcert -jarfile app-release.aab` | Archive signature verified. Android Debug signer, SHA-256 certificate fingerprint `AD:DE:D3:51:38:B7:CF:0C:0F:13:2D:91:C2:62:E6:7B:F2:A7:65:26:3C:73:DC:1D:1D:02:70:96:EB:B5:C7:3F`. Jarsigner reported self-signing and no timestamp. |
| ABI and alignment | Bundletool `dump config --bundle=app-release.aab` and NDK 28.2.13676358 `llvm-objdump -p` for every library | `PAGE_ALIGNMENT_16K`. All three libraries are ARM64 and their ELF LOAD segments are aligned to at least 16 KB. ARM64 runtime and 16 KB device operation remain unverified. |

The separate x86_64 emulator test APK was 118,480,618 bytes with SHA-256
`bb78ec17f16e2fdd75f080edd1300b24e3a176b7be04a4076b94ddae897ef135`. It contains per-run synthetic test
configuration. The AAB was built without those test settings.

**Changed files.** `lib/app/app.dart`, `lib/features/session/{scope,session_controller}.dart`,
`lib/features/report/{overview_page,report_models,metric_section,trend_chart}.dart`, `lib/shared/ui.dart`,
`public/retailpulse.model.json`, `server/reporting/net-sales.ts`,
`test/{app_flow,overview,report_models,session}_test.dart`, `test/support/builders.dart`,
`tests/reporting.test.ts`, `integration_test/report_flow_test.dart`,
`docs/03-ARCHITECTURE.md`, `docs/04-DATA-AND-API-CONTRACTS.md` and `docs/RELEASE-EVIDENCE.md`.

For a local rollback, either side can return to the previous build without altering the database. Review the
new labels and repeat the synthetic two-account and import journeys before any staged rollout. Hosting,
physical Android, Play test track, iOS and production remain separate release gates below. Local verification
incurred $0 incremental spend.

## Import and coverage hardening (2026-11-28)

The work stays in RetailPulse Mobile. The checkout had an unborn `main`, 164 untracked source and
documentation files, and no remote. No Git revision was available to pull. The baseline digest was
`204d0a019e2d76190e3eb072046af13fd7ec90994ce1791a36c8075fc7555ff7` (SHA-256 of sorted,
LF-separated lines containing each nonignored file's lowercase SHA-256, two spaces and Git-relative path).
The source digest for this run is recorded below. No commit or push was made.

The verified source digest is `01b76dfd0600b911f30898477a53c1d24a1f4fe03ed722c2eea3788f8291b899`.
It uses the same digest procedure over 147 nonignored files selected by
`git ls-files --cached --others --exclude-standard -- .metadata analysis_options.yaml pubspec.yaml pubspec.lock lib public android ios package.json package-lock.json tsconfig.json biome.json server test tests integration_test fixtures tools`.
The 94 Android mirror inputs selected by `.metadata analysis_options.yaml pubspec.yaml pubspec.lock lib public android ios`
matched the working tree and hashed to `81f1d9fd000a346b40eb386e6ab265dc31ce3933bf2082b705afc9cf8a5ce361`.

**Local environment.** Windows 11 build 26300, PowerShell, workspace Node 24.15.0, Flutter 3.50.1
(`ae9b586f34`), Dart 3.14.0, Microsoft OpenJDK 21.0.11+10, Gradle 9.5.0, AGP 9.3.1 and Kotlin 2.4.20.
HTTP tests bind ephemeral 127.0.0.1 ports and use temporary SQLite files. Device IT uses a fresh synthetic
book on 127.0.0.1:47321.

| Check | Command | Observation |
| --- | --- | --- |
| Baseline fault | `node --test --test-name-pattern='sparse export' tests/reporting.test.ts` before the fix | Failed as expected. Monday and Wednesday were imported and the empty Tuesday came back as 0. |
| Static checks | `npm.cmd run typecheck`, `npm.cmd run lint`, `npm.cmd run format:check`, `flutter analyze --no-pub` | Passed. |
| Frozen Flutter dependencies | `flutter pub get --enforce-lockfile` | Passed. The already locked SHA-256 implementation is now a direct client dependency. |
| Service tests | `npm.cmd run coverage` | 52 passed, including HTTP reopen, two-connection commits and the version 1 migration. Lines 99.82%, branches 93.14%, functions 98.64%. Statements and changed-code coverage were not measured. Imports and net-sales branches were 96.77% and 98.59%. The pre-existing session branch result of 91.67% is below the 95% critical-auth target. |
| Mobile tests | `flutter test --no-pub --coverage --reporter expanded` | 43 passed. Client line coverage 78.82% (1113/1412) is below 90%. Branch, function, statement and changed-code coverage were not measured. |
| Emulator IT | `tools\run-it.ps1 -Serial emulator-5592` on verified `RetailPulse_RPA_API35` (Android 15, API 35, x86_64) | Run `run-20261128-113213` passed after replacing a test finder that called `.first` before a match existed. The owner committed the reviewed file, the manager reread the same scoped snapshot, and drill-down returned all six contributing facts. The test injects the fixture in place of the platform chooser. |

**Synthetic reconciliation.** The S01 fixture contains six accepted facts, one duplicate and two rejected
rows. The fact totals remain USD 6049 and CAD 4200 minor units. With both coverage declarations enabled,
November 4 is a verified zero and November 6 is unknown because both rejected rows fall there.
The November 2–5 report reconciles to the accepted totals by currency. The broader range withholds the
period totals. The sparse Monday/Wednesday fixture leaves Tuesday unknown. A different declaration for the
same normalized file returns 409. Repeating an identical preview or using a BOM/line-ending variant returns
the first receipt without incrementing facts. A separate-connection SQLite race commits one declaration
and refuses the other. Schema 2 applied to a synthetic version 1 book retains facts, IDs, revisions and
raw-digest replay, and requires a new preview for pending version 1 reviews.

### Android preview build

Gradle's app-local daemon criteria select installed JDK 21. The Java and Kotlin compilation targets
remain 17. The original JDK 17 lint failure occurred in the file chooser plugin's lint task.
With JDK 21, the first ARM64 attempt using `--no-pub` failed Java compilation because the generated
Android registrant still referenced the dev-only integration-test plugin. In a fresh source copy with
no generated Android files, run Flutter's release command with its default pub step to regenerate the
registrant. Verify that the lockfile digest is unchanged. Keep lint enabled. [Gradle daemon JVM criteria](https://docs.gradle.org/9.5.0/userguide/gradle_daemon.html)

```powershell
$env:JAVA_HOME = 'C:\path\to\jdk-21.0.11+10'
$env:ANDROID_HOME = 'C:\path\to\android-sdk'
$env:ANDROID_SDK_ROOT = $env:ANDROID_HOME
$env:Path = "$env:JAVA_HOME\bin;$env:Path"
$lockBefore = (Get-FileHash pubspec.lock).Hash
flutter build appbundle --release --target-platform android-arm64
if ($LASTEXITCODE -ne 0) { exit $LASTEXITCODE }
if ((Get-FileHash pubspec.lock).Hash -ne $lockBefore) { throw 'Lockfile changed' }
```

The first successful build still packaged transitive Dart JNI libraries for other ABIs. That would advertise
architectures without a corresponding Flutter app binary. The build now filters native libraries to
`arm64-v8a` when Flutter requests the ARM64-only target. The rebuilt [local preview AAB](../.local/android-preview-a0c622bc/build/app/outputs/bundle/release/app-release.aab)
is 18,250,562 bytes with SHA-256 `b0a44b7aa327608ac7bf63ccfc1713e25399851acd5fb034446460f62e3541b4`.

| Artifact check | Command | Observation |
| --- | --- | --- |
| Bundle and manifest | Bundletool 1.18.3 `validate --bundle=app-release.aab`, `dump manifest --bundle=app-release.aab` | Passed. Package `com.gopichandretailapps.retailpulse.dev`, versionName `0.1.0`, versionCode `1`, compile/target 36, minSdk 24. The only requested permissions are INTERNET and the AndroidX signature-level non-exported receiver permission. Backup and cleartext are disabled. Backup exclusion and network security resources are referenced in the manifest. |
| Signing | JDK 21 `jarsigner -verify app-release.aab` and `keytool -printcert -jarfile app-release.aab` | Archive signature verified. The signer is **Android Debug**, fingerprint `AD:DE:D3:51:38:B7:CF:0C:0F:13:2D:91:C2:62:E6:7B:F2:A7:65:26:3C:73:DC:1D:1D:02:70:96:EB:B5:C7:3F`. The tool reported self-signing, no timestamp and a streaming-reader warning. This is a local preview. |
| ARM64 and 16 KB static checks | Bundletool `dump config --bundle=app-release.aab`, NDK 28.2.13676358 `llvm-objdump -p` on each bundled library | Passed. The bundle specifies `PAGE_ALIGNMENT_16K`. Only ARM64 libraries are present. All LOAD segments meet 16 KB alignment (`libapp.so` and `libflutter.so` at `2**16`, `libdartjni.so` at `2**14`). |
| Plugin registration | Inspect generated Android registrant after the release build | The file chooser and secure storage plugins are registered. The development integration-test plugin is absent. |

## Original RP-A preview evidence

| Target | Configuration | Historical result (2026-11-28) |
| --- | --- | --- |
| Android emulator | `RetailPulse_RPA_API35`: Pixel 6 profile, Android 15 / API 35, x86_64, 1080 × 2400, `google_apis` image, serial `emulator-5590` | Debug app and integration test ran |
| Android debug APK | `flutter build apk --debug --target-platform android-x64 --dart-define=RP_API_BASE=http://127.0.0.1:47321` | Built: 84,258,015 bytes, SHA-256 `75c131e914477da9d1274debcbbe1d7e79d9cceab2ad733b939572e3ccba0b55`. Built before the final drill-down text-style edit. |
| Android release APK | `flutter build apk --release --target-platform android-x64` | **Failed:** AGP lint crashed in third-party `file_selector_android` (`lintVitalAnalyzeRelease`). The merged release manifest was generated before the failure and was inspected. |
| iOS | Flutter Runner project generated | **Blocked:** no Mac with Xcode. Not compiled; no simulator or device result. |

**Merged release manifest** (`build/app/intermediates/merged_manifest/release/…`):

- package `com.gopichandretailapps.retailpulse.dev`
- `allowBackup="false"`, with legacy `fullBackupContent` and Android 12+ `dataExtractionRules` excluding every
  domain for cloud backup and device transfer
- `usesCleartextTraffic="false"`, and a network-security config permitting no cleartext
- permissions: `INTERNET`, plus the AndroidX non-exported receiver permission. No storage, camera or location
  permission.

The debug overlay allows cleartext only to `127.0.0.1` and `localhost`, for the authorized `adb reverse` mapping.

**Identity and signing.** The application ID is the development identity `com.gopichandretailapps.retailpulse.dev`.
Before any signed delivery, the permanent ID, namespace ownership, owner-held release key and upgrade history
must be confirmed. Release builds currently use the Android debug key, labeled as a local preview only. No key is
created or stored here.

**Icon and splash.** The Android icon is an original vector (`res/drawable/retailpulse_icon.xml`); the splash uses
the paper color in light and dark. The iOS app icon is still Flutter's template asset: an original iOS icon set is
pending.

## Open release gates

| Gate | Status | Owner |
| --- | --- | --- |
| Hosted staging | Unverified. The V7 deployment candidate retains SQLite. See the [host, recovery and rollout runbook](INFRASTRUCTURE-AND-COST.md#v7-deployment-on-an-owner-managed-linux-host). | Owner for host, HTTPS origin, data and recovery objectives. Engineering for staging checks after approval. |
| Android physical device | Unverified. Release installation and upgrade, platform file chooser, TalkBack, 200% text, profile trace and 16 KB runtime testing remain open. | Owner for test hardware and track access. Engineering for validation. |
| Play test track | Unverified. Permanent package ID, owner-held upload key, Play App Signing and versionCode history await owner approval. | Owner for Play identity and authorization. Engineering for manifest, SDK disclosure and pre-launch validation. |
| Production rollout | Unverified. Public policy and support URLs, Data safety, distribution and recovery approval remain open. No hosted resource or store upload was used. | Owner for rollout and operations. |
| iOS | Unverified. Build, signing and device validation require an eligible Mac and Apple tools. | Owner for hardware and signing access. |
