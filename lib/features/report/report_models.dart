import '../../core/json.dart';

/// Day coverage from the service. `missing` means unknown, never zero.
enum Coverage {
  complete,
  partial,
  missing;

  static Coverage parse(String value, String field) => switch (value) {
    'complete' => Coverage.complete,
    'partial' => Coverage.partial,
    'missing' => Coverage.missing,
    _ => throw MalformedResponse(field),
  };
}

class SeriesPoint {
  const SeriesPoint({
    required this.start,
    required this.coverage,
    required this.valueMinor,
    required this.contributors,
  });

  /// Business-local date (YYYY-MM-DD) that opens this day.
  final String start;
  final Coverage coverage;

  /// Verified net for complete days, observed net for nonzero partial days.
  /// Null when there is no amount to show.
  final int? valueMinor;
  final int contributors;

  factory SeriesPoint.fromJson(JsonMap json) {
    final legacyCoverage = Coverage.parse(json.string('coverage'), 'coverage');
    final value = json.optionalInteger('valueMinor');
    if ((legacyCoverage == Coverage.missing) != (value == null) || (legacyCoverage == Coverage.partial && value == 0)) {
      throw const MalformedResponse('valueMinor');
    }
    final contributors = json.integer('contributors');
    final expectedCoverage = legacyCoverage == Coverage.missing && contributors > 0 ? Coverage.partial : legacyCoverage;
    final wireCoverage = json.optionalString('observationCoverage');
    final coverage = wireCoverage == null ? expectedCoverage : Coverage.parse(wireCoverage, 'observationCoverage');
    if (coverage != expectedCoverage) throw const MalformedResponse('observationCoverage');
    return SeriesPoint(
      start: json.localDate('start'),
      coverage: coverage,
      valueMinor: value,
      contributors: contributors,
    );
  }
}

class CurrencySeries {
  const CurrencySeries({
    required this.currency,
    required this.totalMinor,
    required this.contributors,
    required this.points,
  });

  final String currency;

  /// Null when a daily amount is unknown or a zero total lacks full coverage.
  final int? totalMinor;
  final int contributors;
  final List<SeriesPoint> points;

  factory CurrencySeries.fromJson(JsonMap json) => CurrencySeries(
    currency: json.string('currency'),
    totalMinor: json.optionalInteger('totalMinor'),
    contributors: json.integer('contributors'),
    points: json.list('points', SeriesPoint.fromJson),
  );
}

class ReportLocation {
  const ReportLocation({
    required this.id,
    required this.code,
    required this.name,
    required this.timeZone,
    required this.currency,
  });

  final String id;
  final String code;
  final String name;
  final String timeZone;
  final String currency;

  factory ReportLocation.fromJson(JsonMap json) => ReportLocation(
    id: json.string('id'),
    code: json.string('code'),
    name: json.string('name'),
    timeZone: json.string('timeZone'),
    currency: json.string('currency'),
  );
}

class Watermark {
  const Watermark({
    required this.sourceName,
    required this.earliestImportFrom,
    required this.latestImportToExclusive,
    required this.lastIngestAt,
  });

  final String sourceName;

  /// Location-wide bounds of this source's imported file ranges. Gaps can occur.
  final String earliestImportFrom;
  final String latestImportToExclusive;
  final DateTime lastIngestAt;

  factory Watermark.fromJson(JsonMap json) => Watermark(
    sourceName: json.string('sourceName'),
    earliestImportFrom: json.localDate('coveredFrom'),
    latestImportToExclusive: json.localDate('coveredToExclusive'),
    lastIngestAt: json.instant('lastIngestAt'),
  );
}

/// One immutable net-sales snapshot. Drill-down pages refer to [snapshotId].
class NetSalesSeries {
  const NetSalesSeries({
    required this.snapshotId,
    required this.formulaVersion,
    required this.revision,
    required this.location,
    required this.fromLocal,
    required this.toLocalExclusive,
    required this.completeness,
    required this.missingDays,
    required this.partialDays,
    required this.currencies,
    required this.watermarks,
    required this.detailAllowed,
    required this.generatedAt,
    required this.expiresAt,
  });

  final String snapshotId;
  final int formulaVersion;
  final int revision;
  final ReportLocation location;
  final String fromLocal;
  final String toLocalExclusive;
  final Coverage completeness;
  final int missingDays;
  final int partialDays;
  final List<CurrencySeries> currencies;
  final List<Watermark> watermarks;
  final bool detailAllowed;
  final DateTime generatedAt;
  final DateTime expiresAt;

  factory NetSalesSeries.fromJson(Object? body) {
    final json = JsonMap.of(body, 'series');
    if (json.string('metric') != 'net_sales') {
      throw const MalformedResponse('metric');
    }
    final coverage = json.object('coverage');
    return NetSalesSeries(
      snapshotId: json.string('snapshotId'),
      formulaVersion: json.integer('formulaVersion'),
      revision: json.integer('revision'),
      location: ReportLocation.fromJson(json.object('location')),
      fromLocal: json.localDate('fromLocal'),
      toLocalExclusive: json.localDate('toLocalExclusive'),
      completeness: Coverage.parse(json.string('completeness'), 'completeness'),
      missingDays: coverage.integer('missingDays'),
      partialDays: coverage.integer('partialDays'),
      currencies: json.list('currencies', CurrencySeries.fromJson),
      watermarks: json.list('sourceWatermarks', Watermark.fromJson),
      detailAllowed: json.boolean('detailAllowed'),
      generatedAt: json.instant('generatedAt'),
      expiresAt: json.instant('expiresAt'),
    );
  }
}

class DrillRow {
  const DrillRow({
    required this.id,
    required this.businessDate,
    required this.currency,
    required this.isReturn,
    required this.documentRef,
    required this.documentRevision,
    required this.lineRef,
    required this.sku,
    required this.netMinor,
    required this.originalLine,
  });

  final int id;
  final String businessDate;
  final String currency;
  final bool isReturn;
  final String documentRef;
  final int documentRevision;
  final String lineRef;
  final String sku;
  final int netMinor;

  /// `document/line` of the sale a return reverses.
  final String? originalLine;

  factory DrillRow.fromJson(JsonMap json) {
    final kind = json.string('kind');
    if (kind != 'sale' && kind != 'return') throw const MalformedResponse('kind');
    final originalDocument = json.optionalString('originalDocumentRef');
    final originalLine = json.optionalString('originalLineRef');
    return DrillRow(
      id: json.integer('id'),
      businessDate: json.localDate('businessDate'),
      currency: json.string('currency'),
      isReturn: kind == 'return',
      documentRef: json.string('documentRef'),
      documentRevision: json.integer('documentRevision'),
      lineRef: json.string('lineRef'),
      sku: json.string('sku'),
      netMinor: json.integer('netMinor'),
      originalLine: originalDocument == null || originalLine == null ? null : '$originalDocument/$originalLine',
    );
  }
}

class RowsPage {
  const RowsPage({required this.rows, required this.nextCursor});

  final List<DrillRow> rows;
  final String? nextCursor;

  factory RowsPage.fromJson(Object? body) {
    final json = JsonMap.of(body, 'rows');
    return RowsPage(rows: json.list('rows', DrillRow.fromJson), nextCursor: json.optionalString('nextCursor'));
  }
}
