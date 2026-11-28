# RetailPulse progress and handoff

The owner approved the V3 design on 2026-11-24 and authorized implementation of the first vertical slice without
another design gate. This repository was created on 2026-11-28 as `Retail-Mobile-apps/RetailPulse-Mobile`. The
`-Mobile` suffix avoids confusion with archived APP-07 `RetailPulse/`, following the `ShopSenseAI-Mobile` naming.

Git was initialized on `main` with no commit and no remote, so there was no remote `main` to synchronize. Commits
need owner authorization. No other retail app or sibling mobile app was modified.

## Input provenance

| File | Bytes | SHA-256 |
| --- | ---: | --- |
| [Universal Application Agent Standard v2.6.2](handoff/AGENTS.md) | 69,680 | `ed3442d9bb56d176ccfb916477bd26950a78598ebdbbe1f8f6766be984136643` |
| [RetailPulse V3 specification](handoff/07_FLUTTER_RETAILPULSE.md) | 60,647 | `87f5658cbf1762a496dc799aac56cbe258a8c60805d6223eebe634b531e8e022` |
| Owner ZIP `RetailPulse-V3-Agent-Handoff.zip` | 50,048 | `5d598bc77789bcf90d26de461162741a6eeba6b1fc01dd45d55021fef8db4753` |

The task prompt named a "TeamFlow specification". That reads as template text: the attached ZIP and the
instruction "implement retailPulse" select RetailPulse, and TeamFlow was not touched.

## Slice RP-A: what is done

**Implemented and tested:**

- owner import of `sales_export.v1` with preview, dedupe, corrections, coverage and reconciliation
- net merchandise sales by business date and currency, with complete, partial and missing coverage
- scoped series and snapshot drill-down with a signed cursor
- three roles enforced on the service
- sign-in, a secure-storage session, and purge on sign-out
- accessible trend and table
- the stale-filter race guard

The device P0 flow passed on the emulator, and the three-way reconciliation agrees. See
[test and acceptance](06-TEST-AND-ACCEPTANCE.md).

## Decisions recorded during implementation

| Decision | Reason |
| --- | --- |
| Separate loopback service ([ADR 001](adr/001-reporting-service.md)) | APP-07 must not change; P0 needs server-enforced scope |
| Money shown with the ISO code | `intl` renders CAD as `$` in English, which is ambiguous next to USD (found by test) |
| Per-run IT books under `.local/it/run-*` | Existing IT books are never overwritten; every P0 run starts empty |
| `kotlin.incremental=false` (Android) | Cross-drive Kotlin incremental cache failure in a plugin build |
| No in-test screenshots | `takeScreenshot` hung on Android after route changes. Evidence uses `adb screencap` of the real build instead. |
| Canonical drill-down cursors | A non-canonical base64 encoding of the MAC was accepted; found by a test and fixed |

## Outstanding checks and decisions

| Item | Status | Needed from |
| --- | --- | --- |
| Client line coverage 64.8% (target 90%); `sessions.ts` branches 91.67% (critical target 95%) | failed target | Next slice: widget tests for import and filter, session branches |
| Release APK (AGP lint crash in `file_selector_android`) | failed, not bypassed | Diagnosis (see release evidence) |
| iOS build and run | blocked | Eligible Mac with Xcode |
| Physical Android, TalkBack and VoiceOver, 200% text, profile-mode performance | unverified | Owner device |
| Offline aggregate cache lifetime, small-group disclosure threshold, retention of imported facts | decision pending | Owner |
| HTTPS reporting service for any non-debug build | blocked (no approved $0 host) | Owner |
| Design reference comparison; wireframes; remaining spec documents | pending | Next documentation pass ([backlog](09-IMPLEMENTATION-BACKLOG.md#documentation)) |
| Spanish or other translations | pending | Owner chooses locales |

## Resume

1. Read the handoff files above.
2. Start the service: `npm.cmd run api` (development) or `tools\run-it.ps1` (P0).
3. Boot the emulator: `emulator -avd RetailPulse_RPA_API35 -port 5590`, then verify with `adb emu avd name`.
4. Next slice per the [backlog](09-IMPLEMENTATION-BACKLOG.md). Do not start another app in this repository.
