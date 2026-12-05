import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:retailpulse/app/app.dart';
import 'package:retailpulse/app/config.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/core/copy.dart';
import 'package:retailpulse/features/import/file_source.dart';
import 'package:retailpulse/features/report/metric_section.dart';
import 'package:retailpulse/features/session/session_controller.dart';
import 'package:retailpulse/features/session/session_store.dart';

import 'generated/fixture_s01.dart';

/// P0 against the synthetic IT service through an authorized `adb reverse`
/// mapping. Credentials are random per IT book and passed with --dart-define.
const apiBase = String.fromEnvironment('RP_API_BASE');
const ownerPassword = String.fromEnvironment('RP_IT_OWNER_PASSWORD');
const managerPassword = String.fromEnvironment('RP_IT_MANAGER_PASSWORD');
const viewerPassword = String.fromEnvironment('RP_IT_VIEWER_PASSWORD');

/// Stands in for the system document picker, which a test cannot operate.
class FixtureFileSource implements ExportFileSource {
  String name = 'sales-export-s01-v1.csv';
  String csv = salesExportS01;

  @override
  Future<PickedExport?> pick() => readBoundedExport(name, Stream.value(utf8.encode(csv)));
}

Future<void> pumpUntil(
  WidgetTester tester,
  Finder finder, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (finder.evaluate().isEmpty) {
    if (DateTime.now().isAfter(deadline)) {
      throw TestFailure('Timed out waiting for $finder');
    }
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> scrollTo(WidgetTester tester, Finder finder) =>
    tester.scrollUntilVisible(finder, 250, scrollable: find.byType(Scrollable).first);

Finder rowLabel(String pattern) => find.byWidgetPredicate(
  (widget) =>
      widget is Semantics &&
      widget.properties.label != null &&
      RegExp(pattern).hasMatch(widget.properties.label!),
  description: 'report row matching $pattern',
);

Future<void> expectRow(WidgetTester tester, String pattern, {String currency = "USD"}) async {
  await tester.pumpAndSettle();
  final row = find.descendant(
    of: find.byWidgetPredicate((widget) => widget is MetricSection && widget.series.currency == currency),
    matching: rowLabel(pattern),
  );
  try {
    await scrollTo(tester, row);
  } on StateError {
    final labels = tester
        .widgetList<Semantics>(find.byType(Semantics))
        .map((w) => w.properties.label)
        .whereType<String>()
        .where((label) => label.startsWith('2026-'));
    throw TestFailure('Missing $pattern. Daily labels: ${labels.toList()}');
  }
  expect(row, findsOneWidget);
}

Future<void> signIn(WidgetTester tester, String login, String password) async {
  await pumpUntil(tester, find.widgetWithText(TextFormField, 'Email'));
  await tester.enterText(find.widgetWithText(TextFormField, 'Email'), login);
  await tester.enterText(find.widgetWithText(TextFormField, 'Password'), password);
  await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
}

Future<void> signOut(WidgetTester tester) async {
  await tester.tap(find.byTooltip('More actions'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Sign out'));
  await pumpUntil(tester, find.widgetWithText(FilledButton, 'Sign in'));
}

Future<void> capture(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  if (!const bool.fromEnvironment('RP_IT_CAPTURE')) return;
  final marker = File('${Directory.systemTemp.path}/retailpulse-it-capture');
  await marker.writeAsString(name, flush: true);
  try {
    debugPrint('RETAILPULSE_CAPTURE $name ${marker.path}');
    await Future<void>.delayed(const Duration(seconds: 12));
  } finally {
    await marker.delete();
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('P0: owner import reconciles in a second scoped session', (tester) async {
    expect(ownerPassword, isNotEmpty, reason: 'run through tools/run-it.ps1');
    await initializeDateFormatting('en');
    final copy = CopyCatalog.decode(await rootBundle.loadString('public/retailpulse.model.json'));
    final store = SecureSessionStore();
    final files = FixtureFileSource();
    await store.clear();
    final base = parseApiBase(apiBase, debug: true)!;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          copyProvider.overrideWithValue(copy),
          sessionStoreProvider.overrideWithValue(store),
          exportFileSourceProvider.overrideWithValue(files),
          apiClientProvider.overrideWithValue(ApiClient(base: base, client: http.Client())),
        ],
        retry: (_, _) => null,
        child: const RetailPulseApp(),
      ),
    );

    // Owner: empty book, then import with preview.
    await signIn(tester, 'owner@retailpulse.test', ownerPassword);
    await pumpUntil(tester, find.textContaining('No sales export has been imported for Harbor Street'));
    await tester.tap(find.widgetWithText(FilledButton, 'Import sales export'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'From (YYYY-MM-DD)'), '2026-11-02');
    await tester.enterText(find.widgetWithText(TextField, 'Through (YYYY-MM-DD)'), '2026-11-06');
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    for (final label in [
      'Full sales coverage for this range',
      'This export includes all returns in the range',
    ]) {
      final tile = find.widgetWithText(SwitchListTile, label);
      await scrollTo(tester, tile);
      await tester.pumpAndSettle();
      await tester.tap(find.descendant(of: tile, matching: find.byType(Switch)));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(tile).value, isTrue, reason: label);
    }
    await scrollTo(tester, find.text('Choose CSV file'));
    await tester.tap(find.text('Choose CSV file'));
    await tester.pumpAndSettle();
    await pumpUntil(tester, find.textContaining('sales-export-s01-v1.csv'));
    await scrollTo(tester, find.text('Preview import'));
    await tester.tap(find.text('Preview import'));
    final preview = find.text('6 new · 0 corrections · 1 already imported · 2 rejected');
    await tester.pump(const Duration(milliseconds: 500));
    await scrollTo(tester, preview);
    expect(find.text('USD: USD 60.49 across 5 lines'), findsOneWidget);
    expect(find.text('CAD: CAD 42.00 across 1 line'), findsOneWidget);
    await scrollTo(tester, find.text('Row 10: original sale line not found'));
    expect(find.text('Row 9: amount includes tax or delivery'), findsOneWidget);

    await scrollTo(tester, find.text('Confirm import'));
    await capture(tester, 'import-preview');
    await tester.tap(find.text('Confirm import'));
    await pumpUntil(tester, find.text('Import saved'));
    await scrollTo(tester, find.text('View report'));
    await tester.tap(find.text('View report'));
    final partialSummary = find.textContaining('have unknown sales.');
    await pumpUntil(tester, partialSummary);
    expect(find.text('Unknown'), findsWidgets);
    await capture(tester, 'mixed-week');
    await expectRow(tester, r'^2026-11-04: USD\s0\.00, 0 contributing lines, Complete');
    await signOut(tester);
    expect(await store.read(), isNull, reason: 'sign-out purges the stored token');

    // Second scoped session: location manager for S01 only.
    await signIn(tester, 'manager.s01@retailpulse.test', managerPassword);
    await pumpUntil(tester, partialSummary);
    expect(find.text('Harbor Street · 2026-11-02 to 2026-11-06'), findsOneWidget);
    await expectRow(tester, r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete');
    await expectRow(tester, r'^2026-11-03: USD\s17\.99, 2 contributing lines, Complete');
    await expectRow(tester, r'^2026-11-06:.*0 contributing lines');
    await tester.ensureVisible(rowLabel(r'^2026-11-04: USD'));
    await capture(tester, 'daily-coverage');
    await scrollTo(tester, find.text('Net merchandise sales · CAD'));
    await expectRow(tester, r'^2026-11-05: CAD\s42\.00, 1 contributing line, Complete', currency: 'CAD');
    await scrollTo(tester, find.text('View contributing records'));
    await tester.tap(find.text('View contributing records'));
    await pumpUntil(tester, find.text('D1001 / L1 · SKU-TEA-01'));
    await capture(tester, 'contributing-records');
    for (final line in [
      'D1001 / L2 · SKU-MUG-02',
      'R2001 / L1 · SKU-TEA-01',
      'D1002 / L1 · SKU-POT-03',
      'D1003 / L1 · SKU-TEA-01',
      'D1004 / L1 · SKU-MUG-02',
    ]) {
      await scrollTo(tester, find.text(line));
    }
    expect(find.text('Return of D1001/L1 · 2026-11-03 · rev 1', skipOffstage: false), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final day = rowLabel(r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete');
    await tester.scrollUntilVisible(day, -250, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(day);
    await tester.pumpAndSettle();
    tester.semantics.tap(
      find.semantics.byLabel(RegExp(r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete')),
    );
    await pumpUntil(tester, find.text('Harbor Street · 2026-11-02 to 2026-11-02'));
    await expectRow(tester, r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete');
    expect(rowLabel(r'^2026-11-03: USD'), findsNothing);
    expect(find.text('Net merchandise sales · CAD'), findsNothing);
    await signOut(tester);
    expect(await store.read(), isNull);

    await signIn(tester, 'viewer.s01@retailpulse.test', viewerPassword);
    await pumpUntil(tester, partialSummary);
    await expectRow(tester, r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete');
    expect(find.text('View contributing records'), findsNothing);
    await signOut(tester);

    // Owner: add a later, incomplete file whose two USD lines offset.
    files.name = 'offsetting-s01.csv';
    files.csv = [
      salesExportS01.split('\n').first,
      'D1101,1,L1,sale,S01,2026-11-09,SKU-TEA-01,USD,500,net_ex_tax,,',
      'R1101,1,L1,return,S01,2026-11-09,SKU-TEA-01,USD,-500,net_ex_tax,D1101,L1',
    ].join('\n');
    await signIn(tester, 'owner@retailpulse.test', ownerPassword);
    await pumpUntil(tester, find.byTooltip('More actions'));
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Import sales export'));
    await tester.pumpAndSettle();
    await scrollTo(tester, find.text('Choose CSV file'));
    await tester.tap(find.text('Choose CSV file'));
    await pumpUntil(tester, find.textContaining('offsetting-s01.csv'));
    await scrollTo(tester, find.text('Preview import'));
    await tester.tap(find.text('Preview import'));
    await tester.pump(const Duration(milliseconds: 500));
    await scrollTo(tester, find.text('2 new · 0 corrections · 0 already imported · 0 rejected'));
    await scrollTo(tester, find.text('Confirm import'));
    await tester.tap(find.text('Confirm import'));
    await pumpUntil(tester, find.text('Import saved'));
    await scrollTo(tester, find.text('View report'));
    await tester.tap(find.text('View report'));
    await pumpUntil(tester, find.text('Harbor Street · 2026-11-09 to 2026-11-09'));
    await expectRow(tester, r'^2026-11-09: Final net unknown, 2 contributing lines, Partial coverage');
    await scrollTo(tester, find.text('Unknown'));
    expect(find.text('Unknown'), findsOneWidget);
    final importBounds = find.textContaining(
      'end as late as 2026-11-09. Dates between imports may be missing.',
    );
    await scrollTo(tester, importBounds);
    expect(importBounds, findsOneWidget);
    await signOut(tester);
    expect(await store.read(), isNull);
  });
}
