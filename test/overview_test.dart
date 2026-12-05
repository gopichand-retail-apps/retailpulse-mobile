import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/app/theme.dart';
import 'package:retailpulse/core/copy.dart';
import 'package:retailpulse/features/report/overview_page.dart';
import 'package:retailpulse/features/report/report_models.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/report/trend_chart.dart';
import 'package:retailpulse/features/session/scope.dart';

import 'support/builders.dart';

final copy = CopyCatalog.decode(File('public/retailpulse.model.json').readAsStringSync());

Future<void> scrollTo(WidgetTester tester, Finder finder) =>
    tester.scrollUntilVisible(finder, 200, scrollable: find.byType(Scrollable).first);

Future<void> pumpOverview(
  WidgetTester tester, {
  required NetSalesSeries series,
  Scope? scope,
  Size size = const Size(400, 900),
  double textScale = 1,
}) async {
  tester.view.physicalSize = size * tester.view.devicePixelRatio;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        copyProvider.overrideWithValue(copy),
        clockProvider.overrideWithValue(() => DateTime(2026, 11, 28)),
        seriesProvider.overrideWith((ref) async => series),
      ],
      retry: (_, _) => null,
      child: MaterialApp(
        theme: buildTheme(RetailPulseTokens.light, Brightness.light),
        home: MediaQuery.withClampedTextScaling(
          minScaleFactor: textScale,
          maxScaleFactor: textScale,
          child: OverviewPage(
            scope: scope ?? scopeWith(coverageFrom: '2026-11-02', coverageToExclusive: '2026-11-07'),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('shows the reconciled total, verified zero days and the drill-down action', (tester) async {
    await pumpOverview(tester, series: seriesFor());
    expect(find.text('USD 60.49'), findsOneWidget);
    expect(find.text('Complete coverage'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-04: USD\s0\.00, 0 contributing lines, Complete')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-02: USD\s35\.00, 2 contributing lines, Complete')),
      findsOneWidget,
    );
    await scrollTo(tester, find.text('View contributing records'));
    expect(find.text('View contributing records'), findsOneWidget);
  });

  testWidgets('missing days read as unknown and withhold the total', (tester) async {
    final series = seriesFor(
      completeness: Coverage.partial,
      missingDays: 1,
      currencies: [
        CurrencySeries(
          currency: 'USD',
          totalMinor: null,
          contributors: 2,
          points: [point('2026-11-02', 3500, contributors: 2), point('2026-11-03', null)],
        ),
      ],
    );
    await pumpOverview(tester, series: series);
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.text('Partial coverage'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-03: No data, 0 contributing lines, Missing')),
      findsOneWidget,
    );
    expect(find.text('USD 0.00'), findsNothing);
  });

  testWidgets('source import bounds disclose possible gaps separately from the report range', (tester) async {
    await pumpOverview(
      tester,
      series: seriesFor(
        from: '2026-11-05',
        to: '2026-11-06',
        completeness: Coverage.missing,
        missingDays: 1,
        currencies: [
          CurrencySeries(
            currency: 'USD',
            totalMinor: null,
            contributors: 0,
            points: [point('2026-11-05', null)],
          ),
        ],
        watermarks: [
          Watermark(
            sourceName: 'Register export',
            earliestImportFrom: '2026-11-02',
            latestImportToExclusive: '2026-11-10',
            lastIngestAt: DateTime.utc(2026, 11, 13, 15),
          ),
          Watermark(
            sourceName: 'Second export',
            earliestImportFrom: '2026-11-12',
            latestImportToExclusive: '2026-11-13',
            lastIngestAt: DateTime.utc(2026, 11, 13, 16),
          ),
        ],
      ),
    );
    expect(find.textContaining('Harbor Street'), findsWidgets);
    expect(find.text('No data for this period'), findsOneWidget);
    final bounds = find.text(
      'Imported date ranges for Harbor Street start as early as 2026-11-02 and end as late as 2026-11-09. '
      'Dates between imports may be missing.',
    );
    await scrollTo(tester, bounds);
    expect(bounds, findsOneWidget);
    expect(find.textContaining('Last import from Register export'), findsOneWidget);
    final second = find.textContaining('as late as 2026-11-12. Dates between imports may be missing.');
    await scrollTo(tester, second);
    expect(second, findsOneWidget);
    expect(find.textContaining('Last import from Second export'), findsOneWidget);
  });

  testWidgets('chart and table distinguish an unknown final net from missing data and verified zero', (
    tester,
  ) async {
    await pumpOverview(
      tester,
      size: const Size(900, 1100),
      series: seriesFor(
        completeness: Coverage.partial,
        partialDays: 2,
        missingDays: 1,
        currencies: [
          CurrencySeries(
            currency: 'USD',
            totalMinor: null,
            contributors: 5,
            points: [
              point('2026-11-02', null, coverage: Coverage.partial, contributors: 2),
              point('2026-11-03', 0, contributors: 2),
              point('2026-11-04', 0),
              point('2026-11-05', null),
              point('2026-11-06', 125, coverage: Coverage.partial, contributors: 1),
            ],
          ),
        ],
      ),
    );
    expect(find.text('Unknown'), findsOneWidget);
    expect(find.textContaining('2 days have imported sales or returns'), findsOneWidget);
    expect(
      find.bySemanticsLabel('2026-11-02: Final net unknown, 2 contributing lines, Partial coverage'),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-03: USD\s0\.00, 2 contributing lines, Complete')),
      findsOneWidget,
    );
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-04: USD\s0\.00, 0 contributing lines, Complete')),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel('2026-11-05: No data, 0 contributing lines, Missing'), findsOneWidget);
    expect(
      find.bySemanticsLabel(RegExp(r'^2026-11-06: USD\s1\.25 observed, 1 contributing line, Partial')),
      findsOneWidget,
    );
    final chart = find.descendant(
      of: find.byType(TrendChart),
      matching: find.byKey(const ValueKey("daily-sales-plot")),
    );
    final box = tester.getRect(chart);
    await tester.tapAt(Offset(box.left + box.width / 10, box.center.dy));
    await tester.pump();
    expect(find.text('Selected 2026-11-02: Final net unknown, Partial coverage'), findsOneWidget);
    Focus.of(tester.element(chart)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.textContaining(RegExp(r'^Selected 2026-11-03: USD\s0\.00, Complete')), findsOneWidget);
  });

  testWidgets('the accessible daily row narrows the query to its date and currency', (tester) async {
    await pumpOverview(tester, series: seriesFor());
    final overview = tester.element(find.byType(OverviewPage));
    final container = ProviderScope.containerOf(overview);
    final november2 = RegExp(r'^2026-11-02: USD\s35\.00');
    await scrollTo(tester, find.bySemanticsLabel(november2));
    tester.semantics.tap(find.semantics.byLabel(november2));
    await tester.pumpAndSettle();
    expect(
      container.read(reportFilterProvider),
      ReportFilter(
        locationId: s01.id,
        fromLocal: '2026-11-02',
        toLocalExclusive: '2026-11-03',
        currency: 'USD',
      ),
    );
  });

  testWidgets('names a nonzero partial period total as observed', (tester) async {
    await pumpOverview(
      tester,
      series: seriesFor(
        from: '2026-11-06',
        to: '2026-11-07',
        completeness: Coverage.partial,
        partialDays: 1,
        currencies: [
          CurrencySeries(
            currency: 'USD',
            totalMinor: 125,
            contributors: 1,
            points: [point('2026-11-06', 125, coverage: Coverage.partial, contributors: 1)],
          ),
        ],
      ),
    );
    expect(find.textContaining(RegExp(r'^USD\s1\.25 observed$')), findsWidgets);
    expect(find.text('Unknown'), findsNothing);
  });

  testWidgets('separates currencies into their own sections', (tester) async {
    final series = seriesFor(
      currencies: [
        CurrencySeries(
          currency: 'USD',
          totalMinor: 6049,
          contributors: 5,
          points: [point('2026-11-05', 750)],
        ),
        CurrencySeries(
          currency: 'CAD',
          totalMinor: 4200,
          contributors: 1,
          points: [point('2026-11-05', 4200)],
        ),
      ],
    );
    await pumpOverview(tester, series: series, size: const Size(1000, 1400));
    expect(find.text('Net merchandise sales · USD'), findsOneWidget);
    await scrollTo(tester, find.text('Net merchandise sales · CAD'));
    expect(find.text('Net merchandise sales · CAD'), findsOneWidget);
    expect(find.text('CAD 42.00'), findsWidgets);
  });

  testWidgets('a restricted viewer sees aggregates without a drill-down action', (tester) async {
    await pumpOverview(
      tester,
      series: seriesFor(detailAllowed: false),
      scope: scopeWith(
        coverageFrom: '2026-11-02',
        coverageToExclusive: '2026-11-07',
        role: 'restricted_viewer',
      ),
    );
    expect(find.text('USD 60.49'), findsOneWidget);
    await scrollTo(tester, find.text("Contributing records aren't available for your role."));
    expect(find.text("Contributing records aren't available for your role."), findsOneWidget);
    expect(find.text('View contributing records', skipOffstage: false), findsNothing);
  });

  testWidgets('an owner without imported data is offered the import action', (tester) async {
    await pumpOverview(
      tester,
      series: seriesFor(completeness: Coverage.missing),
      scope: scopeWith(role: 'owner'),
    );
    expect(find.textContaining('No sales export has been imported for Harbor Street'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, 'Import sales export'), findsOneWidget);
  });

  testWidgets('large text collapses the table into labeled rows without overflow', (tester) async {
    await pumpOverview(tester, series: seriesFor(), size: const Size(320, 900), textScale: 2);
    expect(tester.takeException(), isNull);
    expect(find.text('Date'), findsNothing, reason: 'compact rows replace the column header');
    final row = find.bySemanticsLabel(RegExp(r'^2026-11-05: USD\s7\.50'));
    await scrollTo(tester, row);
    expect(row, findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
