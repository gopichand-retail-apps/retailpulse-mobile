# Vertical-slice walkthrough: one number, from file to screen

**Audience.** Someone fluent in React Native and TypeScript and new to Flutter. Every reference below is a real
file and symbol in this repository. Labels: **implemented** (in this app), **exercise** (do it yourself),
**theory** (no code here).

## The path of "USD 60.49"

1. **Source line** (implemented). `fixtures/synthetic/sales-export-s01-v1.csv` row 2 says sale D1001/L1 is
   1000 minor units of USD on business date 2026-11-02.
2. **Parse once, at the boundary** (implemented). `parseSalesExport` in `server/ingest/sales-export.ts` maps the
   `net_ex_tax` basis and the sign rule a single time. Bad rows become `RowRejection`s with a reason code and are
   never echoed back.
3. **Classify against history** (implemented). `classify` in `server/ingest/classify.ts` decides
   new / correction / duplicate / rejected. It is deterministic, so `commitLocked` in `server/ingest/imports.ts`
   can re-run it inside `BEGIN IMMEDIATE` and refuse a stale preview.
4. **Commit atomically** (implemented). Facts, batch, reconciliation and `business.current_revision` change in one
   transaction (`transact` in `server/db.ts`).
5. **Aggregate on the server** (implemented). `netSalesSeries` in `server/reporting/net-sales.ts` sums visible
   facts per day and currency. A day nobody covered gets `valueMinor: null`, not 0.
6. **Validate at the client boundary** (implemented). `SeriesPoint.fromJson` in
   `lib/features/report/report_models.dart` throws `MalformedResponse` if a missing day carries a number.
7. **State** (implemented). `seriesProvider` in `lib/features/report/report_state.dart` watches
   `reportFilterProvider`. A new filter disposes the old computation; `ref.onDispose` aborts its HTTP request and
   Riverpod ignores its late result.
8. **Widgets** (implemented). `MetricSection` → `TrendChart` (a `CustomPainter`) plus `PointsTable`. Both describe
   each day with the same helpers, `pointValueText` and `coverageText`.

## React Native comparison

| Here | Closest RN idea | Where they differ |
| --- | --- | --- |
| `ConsumerWidget.build` | Function component render | `build` must be pure and may run often. Flutter rebuilds *widgets* (cheap descriptions); *elements* keep identity, and *render objects* do layout and paint. RN Fabric diffs a shadow tree and mounts host views. |
| `ref.watch(seriesProvider)` | `useQuery` from TanStack | The provider exists outside the widget tree, is shared, and is disposed when unwatched (`autoDispose`). Cancellation comes from `ref.onDispose`, not an `AbortController` in an effect cleanup. |
| `Notifier` (`ReportFilterController`) | `useReducer` plus context | Immutable state is replaced with `state = …`; equality (`ReportFilter.==`) decides whether dependents rebuild. |
| `LayoutBuilder` in `PointsTable` | `onLayout` or `useWindowDimensions` | Constraints flow **down** during layout and sizes flow **up**. The builder gets its parent's constraints synchronously, so there is no second render pass. |
| `Semantics(label:, excludeSemantics:)` | `accessibilityLabel` plus `accessible` | Flutter builds a separate semantics tree. We merged each table row into one sentence; the device `uiautomator` dump shows it. |
| Dart `Future` and event loop | JS promises and event loop | Same single-threaded model with microtasks. Dart **isolates** have no shared memory; an RN worker or JSI thread is a different mechanism. No isolate is used here, because there is no measured CPU hotspot (theory). |

## Exercises (solutions in the next document, still to be written)

1. **Stale response** (exercise). In `report_state.dart`, delete the `ref.onDispose` callback and run
   `flutter test test/report_state_test.dart`. Explain which assertion fails and why Riverpod still discards the
   late value. Accepted when you can predict the failing line before running.
2. **Zero versus unknown** (exercise). Add a day to `test/support/builders.dart` whose coverage is `partial` with
   value 0. Write a widget test asserting how it renders. Accepted when the test fails if `PointsTable` treats it
   as missing.
3. **Inspector** (exercise). Run the app, open DevTools → Widget Inspector, select a table row, and find its
   `Semantics` node. Record the label you see.

Official references: [Flutter architectural overview](https://docs.flutter.dev/resources/architectural-overview),
[app architecture guide](https://docs.flutter.dev/app-architecture/guide),
[state management](https://docs.flutter.dev/data-and-backend/state-mgmt/intro),
[testing](https://docs.flutter.dev/testing/overview).

Learner hours, self-assessment and checkpoint results are recorded separately from AI development; none are
recorded yet.
