import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:retailpulse/core/api_client.dart';

final base = Uri.parse('http://127.0.0.1:47320');

ApiClient clientFor(MockClientHandler handler, {Duration timeout = const Duration(seconds: 5)}) =>
    ApiClient(base: base, client: MockClient(handler), timeout: timeout);

void main() {
  test('sends bearer tokens and JSON bodies and decodes JSON objects', () async {
    late http.Request seen;
    final client = clientFor((request) async {
      seen = request;
      return http.Response('{"ok":true}', 201, headers: {'content-type': 'application/json'});
    });
    final body = await client.send(
      'POST',
      '/v1/imports/previews',
      token: 'token-value',
      body: {'csv': 'a,b'},
      query: {'x': '1'},
    );
    expect(body, {'ok': true});
    expect(seen.url.toString(), 'http://127.0.0.1:47320/v1/imports/previews?x=1');
    expect(seen.headers['authorization'], 'Bearer token-value');
    expect(jsonDecode(seen.body), {'csv': 'a,b'});
  });

  test('maps the error envelope to a typed rejection', () async {
    final client = clientFor(
      (_) async => http.Response(
        jsonEncode({
          'error': {
            'code': 'LOCATION_UNAVAILABLE',
            'message': 'The request was refused.',
            'correlationId': 'c-1',
            'fieldErrors': [
              {'field': 'locationId', 'reason': 'invalid'},
            ],
          },
        }),
        404,
      ),
    );
    await expectLater(
      client.send('GET', '/v1/scope'),
      throwsA(
        isA<ServiceRejected>()
            .having((f) => f.status, 'status', 404)
            .having((f) => f.code, 'code', 'LOCATION_UNAVAILABLE')
            .having((f) => f.correlationId, 'correlationId', 'c-1')
            .having((f) => f.fields, 'fields', ['locationId']),
      ),
    );
  });

  test('treats an unparseable or unexpected response as malformed', () async {
    final html = clientFor((_) async => http.Response('<html>', 502));
    await expectLater(html.send('GET', '/v1/scope'), throwsA(isA<ResponseMalformed>()));
    final array = clientFor((_) async => http.Response('[1]', 200));
    await expectLater(array.send('GET', '/v1/scope'), throwsA(isA<ResponseMalformed>()));
  });

  test('returns null for an empty success response', () async {
    final client = clientFor((_) async => http.Response('', 204));
    expect(await client.send('DELETE', '/v1/sessions/current', token: 't'), isNull);
  });

  test('distinguishes unreachable, timed out and cancelled requests', () async {
    final refused = clientFor((_) async => throw const SocketException('refused'));
    await expectLater(refused.send('GET', '/healthz'), throwsA(isA<ServiceUnreachable>()));

    final slow = clientFor(
      (_) => Completer<http.Response>().future,
      timeout: const Duration(milliseconds: 20),
    );
    await expectLater(slow.send('GET', '/healthz'), throwsA(isA<ServiceTimedOut>()));

    final abort = Completer<void>();
    final pending = clientFor((_) => Completer<http.Response>().future);
    final result = pending.send('GET', '/healthz', abort: abort.future);
    abort.complete();
    await expectLater(result, throwsA(isA<RequestCancelled>()));
  });
}
