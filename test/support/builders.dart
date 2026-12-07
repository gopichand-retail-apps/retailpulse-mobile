import 'package:retailpulse/features/report/report_models.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/session/scope.dart';

/// Test-only builders for synthetic reporting values.
const s01 = ReportLocation(
  id: 'a6f3c7f4-7f7e-4a8d-8a39-2f0a7a1d9c10',
  code: 'S01',
  name: 'Harbor Street',
  timeZone: 'America/New_York',
  currency: 'USD',
);

ReportFilter filterFor({String from = '2026-11-02', String to = '2026-11-07'}) =>
    ReportFilter(locationId: s01.id, fromLocal: from, toLocalExclusive: to);

SeriesPoint point(String day, int? value, {Coverage? coverage, int contributors = 0}) => SeriesPoint(
  start: day,
  coverage: coverage ?? (value == null ? Coverage.missing : Coverage.complete),
  valueMinor: value,
  contributors: contributors,
);

NetSalesSeries seriesFor({
  String from = '2026-11-02',
  String to = '2026-11-07',
  List<CurrencySeries>? currencies,
  Coverage completeness = Coverage.complete,
  bool detailAllowed = true,
  int missingDays = 0,
  int partialDays = 0,
  List<Watermark>? watermarks,
}) => NetSalesSeries(
  snapshotId: 'snapshot-$from',
  formulaVersion: 1,
  revision: 1,
  location: s01,
  fromLocal: from,
  toLocalExclusive: to,
  completeness: completeness,
  missingDays: missingDays,
  partialDays: partialDays,
  currencies:
      currencies ??
      [
        CurrencySeries(
          currency: 'USD',
          totalMinor: 6049,
          contributors: 5,
          points: [
            point('2026-11-02', 3500, contributors: 2),
            point('2026-11-03', 1799, contributors: 2),
            point('2026-11-04', 0),
            point('2026-11-05', 750, contributors: 1),
            point('2026-11-06', 0),
          ],
        ),
      ],
  watermarks:
      watermarks ??
      [
        Watermark(
          sourceName: 'Register export',
          earliestImportFrom: '2026-11-02',
          latestImportToExclusive: '2026-11-07',
          lastIngestAt: DateTime.utc(2026, 11, 10, 15),
        ),
      ],
  detailAllowed: detailAllowed,
  generatedAt: DateTime.utc(2026, 11, 10, 15),
  expiresAt: DateTime.utc(2026, 11, 10, 15, 15),
);

Scope scopeWith({String? coverageFrom, String? coverageToExclusive, String role = 'location_manager'}) => Scope(
  personName: 'Synthetic Manager',
  role: role,
  businessName: 'Synthetic Tea Co',
  locations: [
    ScopeLocation(
      location: s01,
      coverageFrom: coverageFrom,
      coverageToExclusive: coverageToExclusive,
      lastIngestAt: coverageFrom == null ? null : DateTime.utc(2026, 11, 10, 15),
    ),
  ],
  sources: const [],
  canImport: role == 'owner',
  canDrill: role != 'restricted_viewer',
);
