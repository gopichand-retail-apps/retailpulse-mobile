import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/session/session_controller.dart';
import 'package:retailpulse/features/session/session_store.dart';

import 'support/builders.dart';

class MemoryStore implements SessionStore {
  MemoryStore([this.token]);
  String? token;

  @override
  Future<String?> read() async => token;
  @override
  Future<void> write(String value) async => token = value;
  @override
  Future<void> clear() async => token = null;
}

final scopeBody = jsonEncode({
  'person': {'id': 'p', 'displayName': 'Synthetic Manager', 'role': 'location_manager'},
  'business': {'id': 'b', 'name': 'Synthetic Tea Co'},
  'locations': [
    {
      'id': s01.id,
      'code': 'S01',
      'name': 'Harbor Street',
      'timeZone': 'America/New_York',
      'currency': 'USD',
      'coverage': null,
    },
  ],
  'sources': <Object>[],
  'capabilities': {'import': false, 'detail': true},
});

ProviderContainer containerWith(MemoryStore store, MockClientHandler handler) => ProviderContainer.test(
  overrides: [
    sessionStoreProvider.overrideWithValue(store),
    apiClientProvider.overrideWithValue(
      ApiClient(base: Uri.parse('http://127.0.0.1:47320'), client: MockClient(handler)),
    ),
  ],
  retry: (_, _) => null,
);

void main() {
  test('restores a stored session and loads the scope', () async {
    final container = containerWith(MemoryStore('stored-token'), (request) async {
      expect(request.headers['authorization'], 'Bearer stored-token');
      return http.Response(scopeBody, 200);
    });
    final session = await container.read(sessionProvider.future);
    expect(session?.scope.personName, 'Synthetic Manager');
    expect(container.read(sessionTokenProvider), 'stored-token');
  });

  test('a rejected stored token is purged and the person signs in again', () async {
    final store = MemoryStore('expired-token');
    final container = containerWith(
      store,
      (_) async => http.Response('{"error":{"code":"UNAUTHENTICATED","correlationId":"c"}}', 401),
    );
    expect(await container.read(sessionProvider.future), isNull);
    expect(store.token, isNull);
  });

  test('an unreachable service keeps the token and reports the failure', () async {
    final store = MemoryStore('kept-token');
    final container = containerWith(store, (_) async => throw const SocketException('down'));
    await expectLater(container.read(sessionProvider.future), throwsA(isA<ServiceUnreachable>()));
    expect(store.token, 'kept-token');
  });

  test('sign-in stores the token only after the service accepts it', () async {
    final store = MemoryStore();
    var accept = false;
    final container = containerWith(store, (request) async {
      if (request.url.path == '/v1/sessions') {
        return accept
            ? http.Response('{"token":"new-token","expiresAt":"2026-11-11T03:00:00.000Z"}', 201)
            : http.Response('{"error":{"code":"INVALID_CREDENTIALS","correlationId":"c"}}', 401);
      }
      return http.Response(scopeBody, 200);
    });
    await container.read(sessionProvider.future);
    final controller = container.read(sessionProvider.notifier);
    final refused = await controller.signIn('manager.s01@retailpulse.test', 'wrong');
    expect(refused, isA<ServiceRejected>().having((f) => f.code, 'code', 'INVALID_CREDENTIALS'));
    expect(store.token, isNull);
    accept = true;
    expect(await controller.signIn('manager.s01@retailpulse.test', 'right'), isNull);
    expect(store.token, 'new-token');
    expect(container.read(sessionProvider).value?.scope.canDrill, isTrue);
  });

  test('sign-out purges the token and report scope even when the service is down', () async {
    final store = MemoryStore('stored-token');
    var online = true;
    final container = containerWith(store, (request) async {
      if (!online) throw const SocketException('down');
      return http.Response(scopeBody, 200);
    });
    await container.read(sessionProvider.future);
    container.read(reportFilterProvider.notifier).apply(filterFor());
    online = false;
    await container.read(sessionProvider.notifier).signOut();
    expect(store.token, isNull);
    expect(container.read(sessionProvider).value, isNull);
    expect(container.read(reportFilterProvider), isNull);
  });
}
