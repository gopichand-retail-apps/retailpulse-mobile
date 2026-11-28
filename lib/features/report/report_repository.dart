import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/api_client.dart';
import '../session/session_controller.dart';
import 'report_models.dart';
import 'report_state.dart';

/// Reads scoped reporting data. Aggregation happens on the service; the app
/// never downloads all contributing records to compute a total.
abstract interface class ReportRepository {
  Future<NetSalesSeries> series(ReportFilter filter, {Future<void>? abort});

  Future<RowsPage> rows(String snapshotId, {String? cursor, Future<void>? abort});
}

class HttpReportRepository implements ReportRepository {
  HttpReportRepository(this._api, this._token);

  final ApiClient _api;
  final String? _token;

  @override
  Future<NetSalesSeries> series(ReportFilter filter, {Future<void>? abort}) async {
    final body = await _api.send(
      'GET',
      '/v1/reports/net_sales/series',
      token: _token,
      abort: abort,
      query: {
        'locationId': filter.locationId,
        'fromLocal': filter.fromLocal,
        'toLocalExclusive': filter.toLocalExclusive,
        'currency': ?filter.currency,
      },
    );
    return NetSalesSeries.fromJson(body);
  }

  @override
  Future<RowsPage> rows(String snapshotId, {String? cursor, Future<void>? abort}) async {
    final body = await _api.send(
      'GET',
      '/v1/reports/net_sales/rows',
      token: _token,
      abort: abort,
      query: {'snapshotId': snapshotId, 'limit': '50', 'cursor': ?cursor},
    );
    return RowsPage.fromJson(body);
  }
}

final reportRepositoryProvider = Provider<ReportRepository>(
  (ref) => HttpReportRepository(ref.watch(apiClientProvider), ref.watch(sessionTokenProvider)),
);
