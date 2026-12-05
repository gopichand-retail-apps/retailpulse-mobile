import 'dart:async';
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
import 'package:retailpulse/features/session/native_auth.dart';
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

class DelayedClearStore extends MemoryStore {
  DelayedClearStore(super.token);

  final clearing = Completer<void>();
  final release = Completer<void>();

  @override
  Future<void> clear() async {
    clearing.complete();
    await release.future;
    await super.clear();
  }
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

class FixtureNativeAuth implements NativeAuth {
  final revoked = <String>[];
  bool offline = false;
  @override
  List<String> get providers => ['google', 'azure'];

  @override
  Future<AuthTokens> signIn(String provider) async => (access: provider, refresh: 'refresh-$provider');

  @override
  Future<AuthTokens> refresh(String refreshToken) async {
    if (offline) throw const ServiceUnreachable();
    return (access: 'renewed', refresh: 'rotated');
  }

  @override
  Future<void> revoke(String accessToken) async => revoked.add(accessToken);
}

void main() {
  test(
    'cold start retains an offline credential and purges it when the issuer subject loses access',
    () async {
      final store = MemoryStore('active-refresh');
      final auth = FixtureNativeAuth()..offline = true;
      var denied = false;
      final container = ProviderContainer.test(
        overrides: [
          sessionStoreProvider.overrideWithValue(store),
          nativeAuthProvider.overrideWithValue(auth),
          apiClientProvider.overrideWithValue(
            ApiClient(
              base: Uri.parse('http://127.0.0.1:47320'),
              client: MockClient((request) async {
                expect(request.headers['authorization'], 'Bearer renewed');
                if (denied) return http.Response('{"error":{"code":"ACCESS_NOT_PROVISIONED"}}', 403);
                return http.Response(scopeBody, 200);
              }),
            ),
          ),
        ],
        retry: (_, _) => null,
      );
      await expectLater(container.read(sessionProvider.future), throwsA(isA<ServiceUnreachable>()));
      expect(store.token, 'active-refresh');
      auth.offline = false;
      container.invalidate(sessionProvider);
      final active = await container.read(sessionProvider.future);
      expect(active?.token, 'renewed');
      expect(store.token, 'rotated');

      denied = true;
      expect(await container.read(sessionProvider.notifier).refreshScope(), false);
      expect(container.read(sessionProvider).value, isNull);
      expect(store.token, isNull);
      expect(auth.revoked, ['renewed']);
    },
  );
  test('a signed-out provider scope response cannot replace the next session or credential', () async {
    final store = MemoryStore();
    final auth = FixtureNativeAuth();
    final entered = Completer<void>();
    final delayed = Completer<http.Response>();
    final container = ProviderContainer.test(
      overrides: [
        sessionStoreProvider.overrideWithValue(store),
        nativeAuthProvider.overrideWithValue(auth),
        apiClientProvider.overrideWithValue(
          ApiClient(
            base: Uri.parse('http://127.0.0.1:47320'),
            client: MockClient((request) {
              if (request.headers['authorization'] == 'Bearer google') {
                entered.complete();
                return delayed.future;
              }
              return Future.value(http.Response(scopeBody, 200));
            }),
          ),
        ),
      ],
    );
    await container.read(sessionProvider.future);
    final controller = container.read(sessionProvider.notifier);
    final prior = controller.signInWithProvider('google');
    await entered.future;
    await controller.signOut();
    expect(await controller.signInWithProvider('azure'), isNull);
    delayed.complete(http.Response(scopeBody, 200));
    expect(await prior, isA<RequestCancelled>());
    expect(container.read(sessionProvider).value?.token, 'azure');
    expect(store.token, 'refresh-azure');
    expect(auth.revoked, ['google']);

    await controller.expire('azure');
    expect(container.read(sessionProvider).value?.token, 'renewed');
    expect(container.read(sessionProvider).value?.loginKey, 'azure');
    expect(store.token, 'rotated');
    await controller.accessDenied('azure');
    expect(store.token, 'rotated');
    await controller.accessDenied('renewed');
    expect(store.token, isNull);
    expect(container.read(sessionProvider).value, isNull);
  });
  test('sign-in serializes the vault write with sign-out and ignores late revocation', () async {
    final store = DelayedClearStore('token-a');
    final revocation = Completer<http.Response>();
    final bScopeRead = Completer<void>();
    final container = containerWith(store, (request) async {
      if (request.method == 'DELETE') {
        expect(request.headers['authorization'], 'Bearer token-a');
        return revocation.future;
      }
      if (request.method == 'POST') return http.Response('{"token":"token-b"}', 201);
      if (request.headers['authorization'] == 'Bearer token-b') bScopeRead.complete();
      return http.Response(scopeBody, 200);
    });
    await container.read(sessionProvider.future);
    final controller = container.read(sessionProvider.notifier);
    final signOut = controller.signOut();
    await store.clearing.future;
    expect(container.read(sessionProvider).value, isNull);
    final signIn = controller.signIn('new@retailpulse.test', 'synthetic');
    await bScopeRead.future;
    expect(store.token, 'token-a');
    store.release.complete();
    expect(await signIn, isNull);
    revocation.complete(http.Response('', 204));
    await signOut;
    expect(container.read(sessionProvider).value?.token, 'token-b');
    expect(store.token, 'token-b');
  });

  test('a replaced controller ignores a delayed denial for its stored session', () async {
    final store = MemoryStore('token-a');
    final delayed = Completer<http.Response>();
    var reads = 0;
    final container = containerWith(store, (_) async {
      return ++reads == 2 ? delayed.future : http.Response(scopeBody, 200);
    });
    await container.read(sessionProvider.future);
    final stale = container.read(sessionProvider.notifier).refreshScope();
    container.invalidate(sessionProvider);
    expect((await container.read(sessionProvider.future))?.token, 'token-a');
    delayed.complete(unauthorized());
    await stale;
    expect(container.read(sessionProvider).value?.token, 'token-a');
    expect(store.token, 'token-a');
  });

  test('late scope success cannot restore a signed-out session', () async {
    final store = MemoryStore('token-a');
    final delayed = Completer<http.Response>();
    var reads = 0;
    final container = containerWith(store, (request) async {
      if (request.method == 'DELETE') return http.Response('', 204);
      return ++reads == 1 ? http.Response(scopeBody, 200) : delayed.future;
    });
    await container.read(sessionProvider.future);
    final controller = container.read(sessionProvider.notifier);
    container.read(reportFilterProvider.notifier).apply(filterFor());
    final old = controller.refreshScope();
    await controller.signOut();
    delayed.complete(http.Response(scopeBody, 200));
    await old;
    expect(container.read(sessionProvider).value, isNull);
    expect(container.read(reportFilterProvider), isNull);
    expect(store.token, isNull);
  });

  test('denial from the latest scope request purges the matching token and selection', () async {
    final store = MemoryStore('token-a');
    var reads = 0;
    final container = containerWith(store, (request) async {
      expect(request.headers['authorization'], 'Bearer token-a');
      return ++reads == 1 ? http.Response(scopeBody, 200) : unauthorized();
    });
    await container.read(sessionProvider.future);
    container.read(reportFilterProvider.notifier).apply(filterFor());
    expect(await container.read(sessionProvider.notifier).refreshScope(), isFalse);
    expect(container.read(sessionProvider).value, isNull);
    expect(container.read(reportFilterProvider), isNull);
    expect(store.token, isNull);
  });

  for (final status in [200, 401]) {
    test('late scope status $status for A leaves B and B’s selection intact', () async {
      final store = MemoryStore('token-a');
      final delayed = Completer<http.Response>();
      var readsA = 0;
      final container = containerWith(store, (request) async {
        if (request.method == 'DELETE') return http.Response('', 204);
        if (request.method == 'POST') return http.Response('{"token":"token-b"}', 201);
        if (request.headers['authorization'] == 'Bearer token-a') {
          return ++readsA == 1 ? http.Response(scopeBody, 200) : delayed.future;
        }
        return http.Response(scopeBody.replaceAll('Synthetic Manager', 'Synthetic Viewer'), 200);
      });
      await container.read(sessionProvider.future);
      final controller = container.read(sessionProvider.notifier);
      final old = controller.refreshScope();
      await controller.signOut();
      expect(await controller.signIn('viewer@retailpulse.test', 'synthetic'), isNull);
      final selection = filterFor(from: '2026-11-09', to: '2026-11-10');
      container.read(reportFilterProvider.notifier).apply(selection);
      delayed.complete(status == 200 ? http.Response(scopeBody, status) : unauthorized());
      await old;
      expect(container.read(sessionProvider).value?.scope.personName, 'Synthetic Viewer');
      expect(container.read(reportFilterProvider), selection);
      expect(store.token, 'token-b');
    });
  }

  test('an older scope cannot restore a location grant after a newer refresh', () async {
    final delayed = Completer<http.Response>();
    var reads = 0;
    final narrower = (jsonDecode(scopeBody) as Map<String, Object?>)..['locations'] = <Object>[];
    final store = MemoryStore('stored-token');
    final container = containerWith(store, (_) async {
      return switch (++reads) {
        1 => http.Response(scopeBody, 200),
        2 => delayed.future,
        _ => http.Response(jsonEncode(narrower), 200),
      };
    });
    await container.read(sessionProvider.future);
    final controller = container.read(sessionProvider.notifier);
    container.read(reportFilterProvider.notifier).apply(filterFor());
    final old = controller.refreshScope();
    await controller.refreshScope();
    delayed.complete(http.Response(scopeBody, 200));
    await old;
    expect(container.read(sessionProvider).value?.scope.locations, isEmpty);
    expect(container.read(reportFilterProvider), isNull);
    expect(store.token, 'stored-token');
  });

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

http.Response unauthorized() =>
    http.Response('{"error":{"code":"UNAUTHENTICATED","correlationId":"c"}}', 401);
