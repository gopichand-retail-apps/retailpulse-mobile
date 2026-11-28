import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api_client.dart';
import '../../core/local_date.dart';
import '../session/scope.dart';
import 'report_models.dart';
import 'report_repository.dart';

/// The selected report scope. Immutable; equality drives provider rebuilds.
class ReportFilter {
  const ReportFilter({
    required this.locationId,
    required this.fromLocal,
    required this.toLocalExclusive,
    this.currency,
  });

  final String locationId;
  final String fromLocal;
  final String toLocalExclusive;
  final String? currency;

  @override
  bool operator ==(Object other) =>
      other is ReportFilter &&
      other.locationId == locationId &&
      other.fromLocal == fromLocal &&
      other.toLocalExclusive == toLocalExclusive &&
      other.currency == currency;

  @override
  int get hashCode => Object.hash(locationId, fromLocal, toLocalExclusive, currency);
}

const maxReportDays = 366;

/// First readable location; its latest committed coverage (at most 31 days),
/// otherwise the seven complete local days before today.
ReportFilter? defaultFilter(Scope scope, {required DateTime today}) {
  if (scope.locations.isEmpty) return null;
  final first = scope.locations.first;
  if (first.hasData) {
    final to = first.coverageToExclusive!;
    final earliest = addLocalDays(to, -31);
    final from = first.coverageFrom!.compareTo(earliest) > 0 ? first.coverageFrom! : earliest;
    return ReportFilter(locationId: first.location.id, fromLocal: from, toLocalExclusive: to);
  }
  final to = localDateOf(today);
  return ReportFilter(
    locationId: first.location.id,
    fromLocal: addLocalDays(to, -7),
    toLocalExclusive: to,
  );
}

class ReportFilterController extends Notifier<ReportFilter?> {
  @override
  ReportFilter? build() => null;

  void apply(ReportFilter filter) {
    final days = localDaysBetween(filter.fromLocal, filter.toLocalExclusive);
    if (days < 1 || days > maxReportDays) {
      throw ArgumentError.value(days, 'days', 'Report interval must be 1 to $maxReportDays days');
    }
    state = filter;
  }

  void ensureDefault(Scope scope, DateTime today) {
    final current = state;
    final stillReadable =
        current != null && scope.locations.any((entry) => entry.location.id == current.locationId);
    if (!stillReadable) state = defaultFilter(scope, today: today);
  }
}

final reportFilterProvider = NotifierProvider<ReportFilterController, ReportFilter?>(
  ReportFilterController.new,
);

/// Pause after a filter change before querying, so rapid edits send one request.
final seriesDebounceProvider = Provider<Duration>((ref) => const Duration(milliseconds: 250));

/// The visible series for the current filter. When the filter changes this
/// provider is rebuilt: the old request is aborted through [Ref.onDispose] and
/// Riverpod discards any late result, so an older response can never replace
/// the newer selection.
final seriesProvider = FutureProvider.autoDispose<NetSalesSeries?>((ref) async {
  final filter = ref.watch(reportFilterProvider);
  if (filter == null) return null;
  final abort = Completer<void>();
  ref.onDispose(() {
    if (!abort.isCompleted) abort.complete();
  });
  final debounce = ref.watch(seriesDebounceProvider);
  if (debounce > Duration.zero) await Future<void>.delayed(debounce);
  if (abort.isCompleted) throw const RequestCancelled();
  return ref.watch(reportRepositoryProvider).series(filter, abort: abort.future);
});
