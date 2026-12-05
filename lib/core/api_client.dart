import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

/// Every way a service call can fail, as a closed set the UI must handle.
sealed class ApiFailure implements Exception {
  const ApiFailure();
}

/// The service answered with its error envelope.
final class ServiceRejected extends ApiFailure {
  const ServiceRejected({
    required this.status,
    required this.code,
    required this.correlationId,
    this.fields = const [],
  });
  final int status;
  final String code;
  final String? correlationId;
  final List<String> fields;

  @override
  String toString() => 'ServiceRejected($status, $code)';
}

final class ServiceUnreachable extends ApiFailure {
  const ServiceUnreachable();
}

/// No answer in time. For writes the outcome is unknown until reconciled.
final class ServiceTimedOut extends ApiFailure {
  const ServiceTimedOut();
}

final class ResponseMalformed extends ApiFailure {
  const ResponseMalformed();
}

/// A newer request replaced this one; its result must not be shown.
final class RequestCancelled extends ApiFailure {
  const RequestCancelled();
}

/// JSON transport for the RetailPulse reporting service.
class ApiClient {
  ApiClient({
    required this.base,
    required this.client,
    this.onAccessDenied,
    this.timeout = const Duration(seconds: 15),
  });

  final Uri base;
  final Duration timeout;
  final http.Client client;
  final void Function(String token)? onAccessDenied;

  Future<Object?> send(
    String method,
    String path, {
    String? token,
    Object? body,
    Map<String, String>? query,
    Future<void>? abort,
  }) async {
    final transportAbort = Completer<void>();
    void stopTransport() {
      if (!transportAbort.isCompleted) transportAbort.complete();
    }

    final uri = base.replace(path: path, queryParameters: query == null || query.isEmpty ? null : query);
    final request = http.AbortableRequest(method, uri, abortTrigger: transportAbort.future)
      ..headers['accept'] = 'application/json';
    if (token != null) request.headers['authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['content-type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    var cancelled = false;
    final cancelSignal = abort?.then<http.Response>((_) {
      cancelled = true;
      stopTransport();
      throw const RequestCancelled();
    });
    try {
      final response = client.send(request).then(http.Response.fromStream);
      final first = cancelSignal == null ? response : Future.any([response, cancelSignal]);
      return _decode(await first.timeout(timeout));
    } on ServiceRejected catch (failure) {
      if (token != null && failure.code == "ACCESS_NOT_PROVISIONED") onAccessDenied?.call(token);
      rethrow;
    } on TimeoutException {
      stopTransport();
      throw const ServiceTimedOut();
    } on http.RequestAbortedException {
      throw const RequestCancelled();
    } on SocketException {
      throw cancelled ? const RequestCancelled() : const ServiceUnreachable();
    } on http.ClientException {
      throw cancelled ? const RequestCancelled() : const ServiceUnreachable();
    }
  }

  Object? _decode(http.Response response) {
    final Object? decoded;
    try {
      decoded = response.body.isEmpty ? null : jsonDecode(response.body);
    } on FormatException {
      throw const ResponseMalformed();
    }
    final ok = response.statusCode >= 200 && response.statusCode < 300;
    if (ok && (decoded == null || decoded is Map<String, Object?>)) return decoded;
    final error = decoded is Map<String, Object?> ? decoded['error'] : null;
    if (!ok && error is Map<String, Object?> && error['code'] is String) {
      final fields = error['fieldErrors'];
      throw ServiceRejected(
        status: response.statusCode,
        code: error['code']! as String,
        correlationId: error['correlationId'] is String ? error['correlationId']! as String : null,
        fields: [
          if (fields is List<Object?>)
            for (final field in fields)
              if (field is Map<String, Object?> && field['field'] is String) field['field']! as String,
        ],
      );
    }
    throw const ResponseMalformed();
  }
}
