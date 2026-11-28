import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:retailpulse/features/report/report_models.dart';
import 'package:retailpulse/features/report/report_repository.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/session/scope.dart';

import 'support/builders.dart';

class PendingCall {
  PendingCall(this.filter, this.abort);
  final ReportFilter filter;
  final Future<void>? abort;
  final completer = Completer<NetSalesSeries>();
  bool aborted = false;
}

class ControlledRepository implements ReportRepository {
  final calls = <PendingCall>[];

  @override
  Future<NetSalesSeries> series(ReportFilter filter, {Future<void>? abort}) {
    final call = PendingCall(filter, abort);
    unawaited(abort?.then((_) => call.aborted = true));
    calls.add(call);
    return call.completer.future;
  }

  @override
  Future<RowsPage> rows(String snapshotId, {String? cursor, Future<void>? abort}) =>
      throw UnimplementedError();
}

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  test('a newer filter cancels the older request and keeps its own result', () async {
    final repository = ControlledRepository();
    final container = ProviderContainer.test(
      overrides: [
        reportRepositoryProvider.overrideWithValue(repository),
        seriesDebounceProvider.overrideWithValue(Duration.zero),
      ],
      retry: (_, _) => null,
    );
    final states = <AsyncValue<NetSalesSeries?>>[];
    container.listen(seriesProvider, (_, next) => states.add(next), fireImmediately: true);
    final filters = container.read(reportFilterProvider.notifier);

    filters.apply(filterFor(from: '2026-11-01'));
    await settle();
    filters.apply(filterFor(from: '2026-11-02'));
    await settle();

    expect(repository.calls.map((c) => c.filter.fromLocal), ['2026-11-01', '2026-11-02']);
    expect(repository.calls.first.aborted, isTrue);
    expect(repository.calls.last.aborted, isFalse);

    repository.calls.last.completer.complete(seriesFor(from: '2026-11-02'));
    await settle();
    repository.calls.first.completer.complete(seriesFor(from: '2026-11-01'));
    await settle();

    expect(container.read(seriesProvider).value?.fromLocal, '2026-11-02');
    expect(
      states.where((s) => s.hasValue).map((s) => s.value?.fromLocal).whereType<String>(),
      isNot(contains('2026-11-01')),
    );
  });

  test('the default period follows the latest committed coverage, at most 31 days', () {
    final scope = scopeWith(coverageFrom: '2026-09-01', coverageToExclusive: '2026-11-07');
    final filter = defaultFilter(scope, today: DateTime(2026, 11, 28));
    expect(filter?.locationId, scope.locations.first.location.id);
    expect([filter?.fromLocal, filter?.toLocalExclusive], ['2026-10-07', '2026-11-07']);
  });

  test('without coverage the default is the last seven local days', () {
    final scope = scopeWith();
    final filter = defaultFilter(scope, today: DateTime(2026, 3, 9));
    expect([filter?.fromLocal, filter?.toLocalExclusive], ['2026-03-02', '2026-03-09']);
    expect(defaultFilter(const Scope.empty(), today: DateTime(2026, 3, 9)), isNull);
  });
}
