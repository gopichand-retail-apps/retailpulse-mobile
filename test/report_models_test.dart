import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/core/json.dart';
import 'package:retailpulse/features/report/report_models.dart';

Map<String, Object?> seriesJson({List<Map<String, Object?>>? usdPoints, Object? total = 1799}) => {
  'snapshotId': '0b0c3e5a-3c1b-4a40-9f19-3d8f0f5c2a11',
  'metric': 'net_sales',
  'formulaVersion': 1,
  'revision': 1,
  'location': {
    'id': 'a6f3c7f4-7f7e-4a8d-8a39-2f0a7a1d9c10',
    'code': 'S01',
    'name': 'Harbor Street',
    'timeZone': 'America/New_York',
    'currency': 'USD',
  },
  'fromLocal': '2026-11-03',
  'toLocalExclusive': '2026-11-05',
  'grain': 'day',
  'completeness': 'complete',
  'coverage': {'completeDays': 2, 'partialDays': 0, 'missingDays': 0},
  'currencies': [
    {
      'currency': 'USD',
      'totalMinor': total,
      'contributors': 2,
      'points':
          usdPoints ??
          [
            {'start': '2026-11-03', 'coverage': 'complete', 'valueMinor': 1799, 'contributors': 2},
            {'start': '2026-11-04', 'coverage': 'complete', 'valueMinor': 0, 'contributors': 0},
          ],
    },
  ],
  'sourceWatermarks': [
    {
      'sourceId': 'f1e2d3c4-b5a6-4789-9abc-def012345678',
      'sourceName': 'Register export',
      'coveredFrom': '2026-11-02',
      'coveredToExclusive': '2026-11-07',
      'lastIngestAt': '2026-11-10T15:00:00.000Z',
    },
  ],
  'detailAllowed': true,
  'generatedAt': '2026-11-10T15:00:00.000Z',
  'expiresAt': '2026-11-10T15:15:00.000Z',
};

void main() {
  test('parses a scoped series with verified zero days', () {
    final series = NetSalesSeries.fromJson(seriesJson());
    expect(series.location.code, 'S01');
    expect(series.completeness, Coverage.complete);
    final usd = series.currencies.single;
    expect(usd.totalMinor, 1799);
    expect(usd.points.map((p) => p.valueMinor), [1799, 0]);
    expect(series.watermarks.single.latestImportToExclusive, '2026-11-07');
    expect(series.expiresAt, DateTime.utc(2026, 11, 10, 15, 15));
  });

  test('refuses a missing day that carries a number', () {
    final json = seriesJson(
      usdPoints: [
        {'start': '2026-11-03', 'coverage': 'missing', 'valueMinor': 0, 'contributors': 0},
      ],
    );
    expect(() => NetSalesSeries.fromJson(json), throwsA(isA<MalformedResponse>()));
  });

  test('decodes offsetting facts with the new field and on an older service', () {
    final legacy = {'start': '2026-11-03', 'coverage': 'missing', 'valueMinor': null, 'contributors': 2};
    for (final point in [
      legacy,
      {...legacy, 'observationCoverage': 'partial'},
    ]) {
      final usd = NetSalesSeries.fromJson(seriesJson(usdPoints: [point], total: null)).currencies.single;
      expect(usd.points.single.coverage, Coverage.partial);
      expect(usd.points.single.contributors, 2);
      expect(usd.points.single.valueMinor, isNull);
      expect(usd.totalMinor, isNull);
    }
    expect(
      () => NetSalesSeries.fromJson(
        seriesJson(
          usdPoints: [
            {...legacy, 'observationCoverage': 'missing'},
          ],
        ),
      ),
      throwsA(isA<MalformedResponse>()),
    );
  });

  test('refuses a covered day without a value and non-integer money', () {
    final noValue = seriesJson(
      usdPoints: [
        {'start': '2026-11-03', 'coverage': 'complete', 'valueMinor': null, 'contributors': 0},
      ],
    );
    expect(() => NetSalesSeries.fromJson(noValue), throwsA(isA<MalformedResponse>()));
    expect(() => NetSalesSeries.fromJson(seriesJson(total: 17.99)), throwsA(isA<MalformedResponse>()));
    expect(() => NetSalesSeries.fromJson('text'), throwsA(isA<MalformedResponse>()));
  });

  test('parses a drill-down page and its cursor', () {
    final page = RowsPage.fromJson({
      'snapshotId': '0b0c3e5a-3c1b-4a40-9f19-3d8f0f5c2a11',
      'rows': [
        {
          'id': 3,
          'businessDate': '2026-11-03',
          'currency': 'USD',
          'kind': 'return',
          'documentRef': 'R2001',
          'documentRevision': 1,
          'lineRef': 'L1',
          'sku': 'SKU-TEA-01',
          'netMinor': -200,
          'originalDocumentRef': 'D1001',
          'originalLineRef': 'L1',
          'batchId': '9d9f2b8e-1c2d-4e5f-8a9b-0c1d2e3f4a5b',
        },
      ],
      'nextCursor': null,
    });
    expect(page.rows.single.isReturn, isTrue);
    expect(page.rows.single.netMinor, -200);
    expect(page.rows.single.originalLine, 'D1001/L1');
    expect(page.nextCursor, isNull);
  });
}
