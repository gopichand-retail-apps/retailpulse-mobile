import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/app/theme.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/core/copy.dart';
import 'package:retailpulse/features/report/drilldown_page.dart';
import 'package:retailpulse/features/report/report_models.dart';
import 'package:retailpulse/features/report/report_repository.dart';
import 'package:retailpulse/features/report/report_state.dart';

import 'support/builders.dart';

DrillRow row(int id, String document, int netMinor) => DrillRow(
  id: id,
  businessDate: '2026-11-02',
  currency: 'USD',
  isReturn: false,
  documentRef: document,
  documentRevision: 1,
  lineRef: 'L1',
  sku: 'SKU-A',
  netMinor: netMinor,
  originalLine: null,
);

/// Serves scripted pages: each call returns or throws the next scripted outcome.
class ScriptedRepository implements ReportRepository {
  ScriptedRepository(this.outcomes);
  final List<Object> outcomes;
  final cursors = <String?>[];

  @override
  Future<RowsPage> rows(String snapshotId, {String? cursor, Future<void>? abort}) async {
    cursors.add(cursor);
    final next = outcomes.removeAt(0);
    if (next is RowsPage) return next;
    throw next;
  }

  @override
  Future<NetSalesSeries> series(ReportFilter filter, {Future<void>? abort}) => throw UnimplementedError();
}

Future<void> pumpDrill(WidgetTester tester, ScriptedRepository repository) async {
  final copy = CopyCatalog.decode(File('public/retailpulse.model.json').readAsStringSync());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [copyProvider.overrideWithValue(copy), reportRepositoryProvider.overrideWithValue(repository)],
      retry: (_, _) => null,
      child: MaterialApp(
        theme: buildTheme(RetailPulseTokens.light, Brightness.light),
        home: DrillDownPage(report: seriesFor()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('pages with the server cursor and appends rows in order', (tester) async {
    final repository = ScriptedRepository([
      RowsPage(rows: [row(1, 'D1', 1000)], nextCursor: 'c1'),
      RowsPage(rows: [row(2, 'D2', 2500)], nextCursor: null),
    ]);
    await pumpDrill(tester, repository);
    expect(find.text('D1 / L1 · SKU-A'), findsOneWidget);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repository.cursors, [null, 'c1']);
    expect(find.text('D2 / L1 · SKU-A'), findsOneWidget);
    expect(find.text('Load more'), findsNothing);
  });

  testWidgets('an expired snapshot clears shown rows and offers a fresh report', (tester) async {
    final repository = ScriptedRepository([
      RowsPage(rows: [row(1, 'D1', 1000)], nextCursor: 'c1'),
      const ServiceRejected(status: 410, code: 'SNAPSHOT_EXPIRED', correlationId: 'c'),
    ]);
    await pumpDrill(tester, repository);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('D1 / L1 · SKU-A'), findsNothing, reason: 'rows must not outlive the snapshot');
    expect(find.text('This report snapshot expired. Refresh the report to view its records.'), findsOneWidget);
    expect(find.text('Back to a fresh report'), findsOneWidget);
  });

  testWidgets('revoked access clears rows already shown', (tester) async {
    final revoked = ScriptedRepository([
      RowsPage(rows: [row(1, 'D1', 1000)], nextCursor: 'c1'),
      const ServiceRejected(status: 404, code: 'LOCATION_UNAVAILABLE', correlationId: 'c'),
    ]);
    await pumpDrill(tester, revoked);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('D1 / L1 · SKU-A'), findsNothing);
    expect(find.text("This location isn't available to you any more."), findsOneWidget);
  });

  testWidgets('a network failure keeps rows and offers retry', (tester) async {
    final offline = ScriptedRepository([
      RowsPage(rows: [row(1, 'D1', 1000)], nextCursor: 'c1'),
      const ServiceUnreachable(),
    ]);
    await pumpDrill(tester, offline);
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(find.text('D1 / L1 · SKU-A'), findsOneWidget);
    expect(find.text('Try again'), findsOneWidget);
  });
}
