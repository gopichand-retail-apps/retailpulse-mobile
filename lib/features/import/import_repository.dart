import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/api_client.dart';
import '../../core/json.dart';
import '../../core/local_date.dart';
import '../session/session_controller.dart';

class ImportTotal {
  const ImportTotal({required this.currency, required this.lines, required this.netMinor});
  final String currency;
  final int lines;
  final int netMinor;

  factory ImportTotal.fromJson(JsonMap json) =>
      ImportTotal(currency: json.string('currency'), lines: json.integer('lines'), netMinor: json.integer('netMinor'));
}

class ImportRejection {
  const ImportRejection({required this.row, required this.reason});
  final int row;
  final String reason;

  factory ImportRejection.fromJson(JsonMap json) =>
      ImportRejection(row: json.integer('rowNumber'), reason: json.string('reason'));
}

typedef ImportConfirmation = ({
  String sourceId,
  String locationId,
  String fileSha256,
  String coverageFrom,
  String coverageToExclusive,
  bool completeCoverage,
  bool includesReturns,
});

ImportConfirmation _confirmation(JsonMap json) {
  final first = json.localDate('coverageFrom');
  final end = json.localDate('coverageToExclusive');
  final hash = json.string('fileSha256');
  final startDate = tryParseLocalDate(first);
  final endDate = tryParseLocalDate(end);
  if (startDate == null || endDate == null || !endDate.isAfter(startDate)) {
    throw const MalformedResponse('coverage');
  }
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
    throw const MalformedResponse('fileSha256');
  }
  return (
    sourceId: json.string('sourceId'),
    locationId: json.string('locationId'),
    fileSha256: hash,
    coverageFrom: first,
    coverageToExclusive: end,
    completeCoverage: json.boolean('completeCoverage'),
    includesReturns: json.boolean('includesReturns'),
  );
}

/// The file identity ignores a transport BOM and CRLF/CR line ending differences.
String normalizedExportSha256(String csv) {
  final normalized = csv.replaceFirst(RegExp(r'^\uFEFF'), '').replaceAll(RegExp(r'\r\n?'), '\n');
  return sha256.convert(utf8.encode(normalized)).toString();
}

class ImportPreview {
  const ImportPreview({
    required this.previewId,
    required this.confirmation,
    required this.accepted,
    required this.duplicates,
    required this.corrections,
    required this.rejected,
    required this.totals,
    required this.rejections,
    required this.rejectionsTruncated,
    required this.ignoredColumns,
    required this.alreadyImported,
  });

  final String previewId;
  final ImportConfirmation confirmation;
  final int accepted;
  final int duplicates;
  final int corrections;
  final int rejected;
  final List<ImportTotal> totals;
  final List<ImportRejection> rejections;
  final bool rejectionsTruncated;
  final List<String> ignoredColumns;
  final bool alreadyImported;

  factory ImportPreview.fromJson(Object? body) {
    final json = JsonMap.of(body, 'preview');
    final counts = json.object('counts');
    final ignored = json.raw['ignoredColumns'];
    return ImportPreview(
      previewId: json.string('previewId'),
      confirmation: _confirmation(json),
      accepted: counts.integer('accepted'),
      duplicates: counts.integer('duplicate'),
      corrections: counts.integer('correction'),
      rejected: counts.integer('rejected'),
      totals: json.list('totals', ImportTotal.fromJson),
      rejections: json.list('rejections', ImportRejection.fromJson),
      rejectionsTruncated: json.boolean('rejectionsTruncated'),
      ignoredColumns: ignored is List<Object?> ? ignored.whereType<String>().toList() : const [],
      alreadyImported: json.optionalString('alreadyImportedBatchId') != null,
    );
  }
}

class ImportReceipt {
  const ImportReceipt({
    required this.batchId,
    required this.previewId,
    required this.confirmation,
    required this.revision,
    required this.committedAt,
    required this.replayed,
  });
  final String batchId;
  final String previewId;
  final ImportConfirmation confirmation;
  final int revision;
  final DateTime committedAt;
  final bool replayed;

  factory ImportReceipt.fromJson(Object? body) {
    final json = JsonMap.of(body, 'receipt');
    return ImportReceipt(
      batchId: json.string('batchId'),
      previewId: json.string('previewId'),
      confirmation: _confirmation(json),
      revision: json.integer('revision'),
      committedAt: json.instant('committedAt'),
      replayed: json.boolean('replayed'),
    );
  }
}

/// Owner-only import commands. The service re-checks the role on each call.
class ImportRepository {
  ImportRepository(this._api, this._token);

  final ApiClient _api;
  final String? _token;

  Future<ImportPreview> preview({
    required String sourceId,
    required String locationId,
    required String csv,
    required bool includesReturns,
    required bool completeCoverage,
    String? coverageFrom,
    String? coverageToExclusive,
    Future<void>? abort,
  }) async {
    final body = await _api.send(
      'POST',
      '/v1/imports/previews',
      token: _token,
      body: {
        'sourceId': sourceId,
        'locationId': locationId,
        'csv': csv,
        'includesReturns': includesReturns,
        'completeCoverage': completeCoverage,
        'coverageFrom': ?coverageFrom,
        'coverageToExclusive': ?coverageToExclusive,
      },
      abort: abort,
    );
    final preview = _parse(() => ImportPreview.fromJson(body));
    final reviewed = preview.confirmation;
    if (reviewed !=
        (
          sourceId: sourceId,
          locationId: locationId,
          fileSha256: normalizedExportSha256(csv),
          coverageFrom: coverageFrom ?? reviewed.coverageFrom,
          coverageToExclusive: coverageToExclusive ?? reviewed.coverageToExclusive,
          completeCoverage: completeCoverage,
          includesReturns: includesReturns,
        )) {
      throw const ResponseMalformed();
    }
    return preview;
  }

  /// Safe to repeat: the service returns the original receipt for a preview
  /// that was already committed, so an unknown outcome can be re-checked.
  Future<ImportReceipt> commit(ImportPreview preview) async {
    final body = await _api.send(
      'POST',
      '/v1/imports/previews/${Uri.encodeComponent(preview.previewId)}/commit',
      token: _token,
    );
    final receipt = _parse(() => ImportReceipt.fromJson(body));
    if (receipt.confirmation != preview.confirmation || (!receipt.replayed && receipt.previewId != preview.previewId)) {
      throw const ResponseMalformed();
    }
    return receipt;
  }

  T _parse<T>(T Function() read) {
    try {
      return read();
    } on MalformedResponse {
      throw const ResponseMalformed();
    }
  }
}

final importRepositoryProvider = Provider<ImportRepository>(
  (ref) => ImportRepository(ref.watch(apiClientProvider), ref.watch(sessionTokenProvider)),
);
