import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/app/theme.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/core/copy.dart';
import 'package:retailpulse/features/import/file_source.dart';
import 'package:retailpulse/features/import/import_page.dart';
import 'package:retailpulse/features/import/import_repository.dart';
import 'package:retailpulse/features/report/report_models.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/session/scope.dart';

class _FilePicker implements ExportFileSource {
  int _picks = 0;

  @override
  Future<PickedExport?> pick() async {
    _picks++;
    return PickedExport(name: 'export-$_picks.csv', bytes: 3, text: 'export $_picks\r\n');
  }
}

const _scope = Scope(
  personName: 'Owner',
  role: 'owner',
  businessName: 'Synthetic Tea Co',
  locations: [
    ScopeLocation(
      location: ReportLocation(id: 'a', code: 'A', name: 'Store A', timeZone: 'UTC', currency: 'USD'),
      coverageFrom: null,
      coverageToExclusive: null,
      lastIngestAt: null,
    ),
    ScopeLocation(
      location: ReportLocation(id: 'b', code: 'B', name: 'Store B', timeZone: 'UTC', currency: 'USD'),
      coverageFrom: null,
      coverageToExclusive: null,
      lastIngestAt: null,
    ),
  ],
  sources: [
    DataSource(id: 'register', name: 'Register'),
    DataSource(id: 'online', name: 'Online'),
  ],
  canImport: true,
  canDrill: true,
);

Map<String, Object?> _previewData(http.Request request, String id) {
  final body = jsonDecode(request.body) as Map<String, Object?>;
  return {
    'previewId': id,
    'sourceId': body['sourceId'],
    'locationId': body['locationId'],
    'fileSha256': normalizedExportSha256(body['csv']! as String),
    'coverageFrom': body['coverageFrom'] ?? '2026-11-02',
    'coverageToExclusive': body['coverageToExclusive'] ?? '2026-11-05',
    'completeCoverage': body['completeCoverage'],
    'includesReturns': body['includesReturns'],
    'counts': {'accepted': 2, 'duplicate': 0, 'correction': 0, 'rejected': 0},
    'totals': <Object?>[],
    'rejections': <Object?>[],
    'rejectionsTruncated': false,
  };
}

Future<void> _open(
  WidgetTester tester,
  Future<http.Response> Function(http.Request) handle, {
  void Function(ReportFilter?)? onReport,
}) async {
  tester.view.physicalSize = const Size(840, 1460);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final copy = CopyCatalog.decode(File('public/retailpulse.model.json').readAsStringSync());
  final api = ApiClient(base: Uri.parse('http://127.0.0.1:47320'), client: MockClient(handle));
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        copyProvider.overrideWithValue(copy),
        exportFileSourceProvider.overrideWithValue(_FilePicker()),
        importRepositoryProvider.overrideWithValue(ImportRepository(api, 'synthetic')),
      ],
      child: MaterialApp(
        theme: buildTheme(RetailPulseTokens.light, Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                final filter = await Navigator.of(context)
                    .push<ReportFilter>(MaterialPageRoute(builder: (_) => const ImportPage(scope: _scope)));
                onReport?.call(filter);
              },
              child: const Text('Open import'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open import'));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Choose CSV file'));
  await tester.pumpAndSettle();
}

Future<void> _select(WidgetTester tester, String current, String next) async {
  await tester.tap(find.text(current));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
  await tester.tap(find.text(next).last);
  await tester.pump(const Duration(milliseconds: 500));
  await tester.pump(const Duration(milliseconds: 500));
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('ignores a late Store A preview and opens the committed Store B report', (tester) async {
    final late = Completer<void>();
    Map<String, Object?>? previewB;
    ReportFilter? report;
    final commits = <String>[];
    await _open(tester, (request) async {
      if (request.url.path.endsWith('/commit')) {
        commits.add(request.url.path);
        return http.Response(
          jsonEncode({
            ...previewB!,
            'batchId': 'batch-1234',
            'revision': 1,
            'replayed': false,
            'committedAt': '2026-11-10T00:00:00Z',
          }),
          201,
        );
      }
      final data = _previewData(request, 'preview-a');
      if (data['locationId'] == 'a') {
        await late.future;
        return http.Response(jsonEncode(data), 200);
      }
      previewB = {...data, 'previewId': 'preview-b'};
      return http.Response(jsonEncode(previewB), 200);
    }, onReport: (filter) => report = filter);

    await tester.tap(find.text('Preview import'));
    await tester.pump();
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    await _select(tester, 'Store A', 'Store B');
    expect(find.text('Confirm import'), findsNothing);
    await tester.tap(find.text('Preview import'));
    await tester.pumpAndSettle();
    expect(find.text('Store B · 2026-11-02 to 2026-11-04'), findsOneWidget);
    late.complete();
    await tester.pumpAndSettle();
    expect(find.text('Store A · 2026-11-02 to 2026-11-04'), findsNothing);

    await tester.tap(find.text('Confirm import'));
    await tester.pumpAndSettle();
    expect(commits, ['/v1/imports/previews/preview-b/commit']);
    await tester.tap(find.text('View report'));
    await tester.pumpAndSettle();
    expect(report, const ReportFilter(locationId: 'b', fromLocal: '2026-11-02', toLocalExclusive: '2026-11-05'));
  });

  testWidgets('edits to source, coverage, returns, dates or the file discard a rendered preview', (tester) async {
    await _open(tester, (request) async => http.Response(jsonEncode(_previewData(request, 'preview')), 200));
    Future<void> preview() async {
      await tester.tap(find.text('Preview import'));
      await tester.pumpAndSettle();
      expect(find.text('Confirm import'), findsOneWidget);
    }

    await preview();
    await _select(tester, 'Register', 'Online');
    expect(find.text('Confirm import'), findsNothing);
    await preview();
    await tester.tap(find.text('This export includes all returns in the range'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm import'), findsNothing);
    await preview();
    await tester.enterText(find.widgetWithText(TextField, 'From (YYYY-MM-DD)'), '2026-11-02');
    await tester.pumpAndSettle();
    expect(find.text('Confirm import'), findsNothing);
    await tester.enterText(find.widgetWithText(TextField, 'Through (YYYY-MM-DD)'), '2026-11-04');
    await preview();
    await tester.tap(find.text('Full sales coverage for this range'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm import'), findsNothing);
    await preview();
    await tester.tap(find.text('Choose CSV file'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm import'), findsNothing);
  });

  testWidgets('refuses a receipt for different content and checks again using the same preview', (tester) async {
    Map<String, Object?>? reviewed;
    final commits = <String>[];
    await _open(tester, (request) async {
      if (!request.url.path.endsWith('/commit')) {
        reviewed = _previewData(request, 'preview');
        return http.Response(jsonEncode(reviewed), 200);
      }
      commits.add(request.url.path);
      return http.Response(
        jsonEncode({
          ...reviewed!,
          if (commits.length == 1) 'fileSha256': '0' * 64,
          'batchId': 'batch-1234',
          'revision': 1,
          'replayed': commits.length > 1,
          'committedAt': '2026-11-10T00:00:00Z',
        }),
        200,
      );
    });
    await tester.tap(find.text('Preview import'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm import'));
    await tester.pumpAndSettle();
    expect(find.text('View report'), findsNothing);
    expect(
      tester
          .widget<SwitchListTile>(find.widgetWithText(SwitchListTile, 'Full sales coverage for this range'))
          .onChanged,
      isNull,
    );
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('View report'), findsOneWidget);
    expect(commits, List.filled(2, '/v1/imports/previews/preview/commit'));
  });
}
