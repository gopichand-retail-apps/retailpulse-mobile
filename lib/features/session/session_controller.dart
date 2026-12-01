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
  int _generation = 0;
  // Platform storage calls can overlap even after their caller has signed out.
  // Run accepted changes in order so an older clear cannot erase a newer write.
  Future<void> _vaultChange = Future<void>.value();

  ApiClient get _api => ref.read(apiClientProvider);
  SessionStore get _store => ref.read(sessionStoreProvider);

  @override
  Future<Session?> build() async {
    final generation = ++_generation;
    ref.onDispose(() => _generation++);
    final api = _api;
    final store = _store;
    await _vaultChange;
    if (generation != _generation) return null;
    final token = await store.read();
    if (generation != _generation || token == null) return null;
    try {
      final scope = await _scope(api, token);
      return generation == _generation ? Session(token: token, scope: scope) : null;
    } on ServiceRejected catch (failure) {
      if (generation != _generation) return null;
      if (failure.status != 401) rethrow;
      await _changeVault(store.clear);
      return null;
    }
  }

  Future<void> _changeVault(Future<void> Function() change) {
    final pending = _vaultChange.then((_) => change());
    _vaultChange = pending.then((_) {}, onError: (Object _, StackTrace _) {});
    return pending;
  }

  Future<Scope> _scope(ApiClient api, String token) async {
    try {
      return Scope.fromJson(await api.send('GET', '/v1/scope', token: token));
    } on MalformedResponse {
      throw const ResponseMalformed();
    }
  }

  /// Returns the failure to show beside the form, or null when signed in.
  Future<ApiFailure?> signIn(String login, String password) async {
    if (!state.hasValue || state.value != null) return const RequestCancelled();
    final generation = ++_generation;
    final api = _api;
    final store = _store;
    try {
      final body = JsonMap.of(
        await api.send('POST', '/v1/sessions', body: {'login': login, 'password': password}),
        'session',
      );
      final token = body.string('token');
      if (generation != _generation) return const RequestCancelled();
      final scope = await _scope(api, token);
      if (generation != _generation) return const RequestCancelled();
      await _changeVault(() async {
        if (generation == _generation) await store.write(token);
      });
      if (generation != _generation) return const RequestCancelled();
      ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: token, scope: scope));
      return null;
    } on ApiFailure catch (failure) {
      return failure;
    } on MalformedResponse {
      return const ResponseMalformed();
    }
  }

  /// Re-reads permissions. Returns whether this refresh may reload the report.
  Future<bool> refreshScope() async {
    final current = state.value;
    if (current == null) return false;
    final generation = ++_generation;
    bool isCurrent() => generation == _generation && state.value?.token == current.token;
    try {
      final scope = await _scope(_api, current.token);
      if (!isCurrent()) return false;
      if (!current.scope.hasSameAccessAs(scope)) ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: current.token, scope: scope));
      return true;
    } on ServiceRejected catch (failure) {
      if (failure.status == 401 && isCurrent()) {
        await expire(current.token);
        return false;
      }
      return isCurrent();
    } on ApiFailure {
      // Keep the confirmed scope; report screens show their own refresh errors.
      return isCurrent();
    }
  }

  /// Local purge after the service rejected this session's token.
  Future<void> expire(String token) => state.value?.token == token ? _purge() : Future<void>.value();

  Future<void> _purge() {
    _generation++;
    final cleared = _changeVault(_store.clear);
    ref.invalidate(reportFilterProvider);
    state = const AsyncData(null);
    return cleared;
  }

  /// Removes device access immediately and revokes only the originating token.
  Future<void> signOut() async {
    final token = state.value?.token;
    final api = _api;
    final cleared = _purge();
    if (token == null) return cleared;
    await Future.wait([cleared, _revoke(api, token)]);
  }

  Future<void> _revoke(ApiClient api, String token) async {
    try {
      await api.send('DELETE', '/v1/sessions/current', token: token);
    } on ApiFailure {
      // The device is already signed out. The service session expires on its own.
    }
  }
}

final sessionProvider = AsyncNotifierProvider<SessionController, Session?>(SessionController.new);

final sessionTokenProvider = Provider<String?>((ref) => ref.watch(sessionProvider).value?.token);
