import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/api_client.dart';
import '../../core/json.dart';
import '../report/report_state.dart';
import 'scope.dart';
import 'session_store.dart';

class Session {
  const Session({required this.token, required this.scope});
  final String token;
  final Scope scope;
}

final sessionStoreProvider = Provider<SessionStore>((ref) => SecureSessionStore());

/// Signed-in state. `null` means signed out; an error means the service could
/// not confirm a stored session (the token is kept so the person can retry).
class SessionController extends AsyncNotifier<Session?> {
  ApiClient get _api => ref.read(apiClientProvider);
  SessionStore get _store => ref.read(sessionStoreProvider);

  @override
  Future<Session?> build() async {
    final token = await _store.read();
    if (token == null) return null;
    try {
      return Session(token: token, scope: await _scope(token));
    } on ServiceRejected catch (failure) {
      if (failure.status != 401) rethrow;
      await _store.clear();
      return null;
    }
  }

  Future<Scope> _scope(String token) async {
    try {
      return Scope.fromJson(await _api.send('GET', '/v1/scope', token: token));
    } on MalformedResponse {
      throw const ResponseMalformed();
    }
  }

  /// Returns the failure to show beside the form, or null when signed in.
  Future<ApiFailure?> signIn(String login, String password) async {
    try {
      final body = JsonMap.of(
        await _api.send('POST', '/v1/sessions', body: {'login': login, 'password': password}),
        'session',
      );
      final token = body.string('token');
      final scope = await _scope(token);
      await _store.write(token);
      ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: token, scope: scope));
      return null;
    } on ApiFailure catch (failure) {
      return failure;
    } on MalformedResponse {
      return const ResponseMalformed();
    }
  }

  /// Re-reads permissions, e.g. after resume, so revoked locations disappear.
  Future<void> refreshScope() async {
    final current = state.value;
    if (current == null) return;
    try {
      state = AsyncData(Session(token: current.token, scope: await _scope(current.token)));
    } on ServiceRejected catch (failure) {
      if (failure.status == 401) await expire();
    } on ApiFailure {
      // Keep the confirmed scope; report screens show their own refresh errors.
    }
  }

  /// Local purge after the service rejected the token.
  Future<void> expire() async {
    await _store.clear();
    ref.invalidate(reportFilterProvider);
    state = const AsyncData(null);
  }

  /// Revokes the session on the service when reachable, then always purges
  /// the token and every scoped report state on this device.
  Future<void> signOut() async {
    final token = state.value?.token;
    if (token != null) {
      try {
        await _api.send('DELETE', '/v1/sessions/current', token: token);
      } on ApiFailure {
        // The local purge below still happens; the server session then expires on its own.
      }
    }
    await expire();
  }
}

final sessionProvider = AsyncNotifierProvider<SessionController, Session?>(SessionController.new);

final sessionTokenProvider = Provider<String?>((ref) => ref.watch(sessionProvider).value?.token);
