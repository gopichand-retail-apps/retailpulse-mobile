# Native build and release evidence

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
| Hosted staging and PostgreSQL projection | Unverified. SQLite remains the local reference. See the app-local [migration and rollout proposal](INFRASTRUCTURE-AND-COST.md#hosted-projection-proposal). | Owner for provider, HTTPS origin, data and recovery objectives. Engineering for parity, recovery and staging checks after approval. |
| Android physical device | Unverified. Release installation and upgrade, platform file chooser, TalkBack, 200% text, profile trace and 16 KB runtime testing remain open. | Owner for test hardware and track access. Engineering for validation. |
| Play test track | Unverified. Permanent package ID, owner-held upload key, Play App Signing and versionCode history await owner approval. | Owner for Play identity and authorization. Engineering for manifest, SDK disclosure and pre-launch validation. |
| Production rollout | Unverified. Public policy and support URLs, Data safety, distribution and recovery approval remain open. No hosted resource or store upload was used. | Owner for rollout and operations. |
| iOS | Unverified. Build, signing and device validation require an eligible Mac and Apple tools. | Owner for hardware and signing access. |
