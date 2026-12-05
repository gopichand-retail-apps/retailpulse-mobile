import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/api_client.dart';
import '../../core/json.dart';
import '../report/report_state.dart';
import 'scope.dart';
import 'native_auth.dart';
import 'session_store.dart';

class Session {
  const Session({required this.token, required this.scope, this.binding});
  final String token;
  final Scope scope;
  final String? binding;
  String get loginKey => binding ?? token;
}

final sessionStoreProvider = Provider<SessionStore>((ref) => SecureSessionStore());

/// Signed-in state. `null` means signed out; an error means the service could
/// not confirm a stored session (the token is kept so the person can retry).
class SessionController extends AsyncNotifier<Session?> {
  int _generation = 0;
  int _scopeRequest = 0;
  // Platform storage calls can overlap even after their caller has signed out.
  // Run accepted changes in order so an older clear cannot erase a newer write.
  Future<void> _vaultChange = Future<void>.value();

  NativeAuth? get _native => ref.read(nativeAuthProvider);
  Future<void>? _renewing;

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
      final native = _native;
      final access = native == null ? token : await _rotate(native, token, generation);
      if (generation != _generation) return null;
      final scope = await _scope(api, access);
      return generation == _generation ? Session(token: access, scope: scope) : null;
    } on ServiceRejected catch (failure) {
      if (generation != _generation) return null;
      if (failure.status != 400 && failure.status != 401 && failure.status != 403) rethrow;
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
    if (_native != null || !state.hasValue || state.value != null) return const RequestCancelled();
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

  Future<String> _rotate(NativeAuth native, String refresh, int generation) async {
    final result = await native.refresh(refresh);
    if (generation != _generation) return result.access;
    final store = _store;
    await _changeVault(() async {
      if (generation == _generation) await store.write(result.refresh);
    });
    return result.access;
  }

  Future<ApiFailure?> signInWithProvider(String provider) async {
    final native = _native;
    if (native == null || !state.hasValue || state.value != null) return const RequestCancelled();
    final generation = ++_generation;
    AuthTokens? tokens;
    var accepted = false;
    try {
      tokens = await native.signIn(provider);
      if (generation != _generation) return const RequestCancelled();
      final scope = await _scope(_api, tokens.access);
      final refresh = tokens.refresh;
      final store = _store;
      await _changeVault(() async {
        if (generation == _generation) await store.write(refresh);
      });
      if (generation != _generation) return const RequestCancelled();
      ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: tokens.access, scope: scope));
      accepted = true;
      return null;
    } on ApiFailure catch (failure) {
      return failure;
    } finally {
      if (tokens != null && !accepted) await _revokeNative(native, tokens.access);
    }
  }

  /// Re-reads permissions. Returns whether this refresh may reload the report.
  Future<bool> refreshScope() async {
    final current = state.value;
    if (current == null) return false;
    if (_renewing != null) return false;
    final generation = _generation;
    final refreshRequest = ++_scopeRequest;
    bool isCurrent() =>
        generation == _generation && refreshRequest == _scopeRequest && state.value?.token == current.token;
    try {
      final scope = await _scope(_api, current.token);
      if (!isCurrent()) return false;
      if (!current.scope.hasSameAccessAs(scope)) ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: current.token, scope: scope, binding: current.loginKey));
      return true;
    } on ServiceRejected catch (failure) {
      if (isCurrent() && failure.code == 'ACCESS_NOT_PROVISIONED') {
        await signOut();
        return false;
      }
      if (failure.status == 401 && isCurrent()) {
        await expire(current.token);
        return state.value != null;
      }
      return isCurrent();
    } on ApiFailure {
      // Keep the confirmed scope; report screens show their own refresh errors.
      return isCurrent();
    }
  }

  Future<void> accessDenied(String token) async {
    if (state.value?.token == token) await signOut();
  }

  /// Local purge after the service rejected this session's token.
  Future<void> expire(String token) async {
    if (state.value?.token != token) return;
    final native = _native;
    if (native == null) return _purge();
    final existing = _renewing;
    if (existing != null) return existing;
    final pending = _renew(native, token);
    _renewing = pending;
    try {
      await pending;
    } finally {
      if (identical(_renewing, pending)) _renewing = null;
    }
  }

  Future<void> _renew(NativeAuth native, String token) async {
    final generation = ++_generation;
    bool current() => generation == _generation && state.value?.token == token;
    try {
      final refresh = await _store.read();
      if (!current()) return;
      if (refresh == null) {
        await _purge();
        return;
      }
      final access = await _rotate(native, refresh, generation);
      if (!current()) return;
      final scope = await _scope(_api, access);
      if (!current()) return;
      if (!state.value!.scope.hasSameAccessAs(scope)) ref.invalidate(reportFilterProvider);
      state = AsyncData(Session(token: access, scope: scope, binding: state.value!.loginKey));
    } on ServiceRejected catch (failure) {
      if (!current()) return;
      if (failure.status == 400 || failure.status == 401 || failure.status == 403) await _purge();
    } on ApiFailure {
      // Keep the refresh credential for a retry after connectivity returns.
    }
  }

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
    final native = _native;
    final cleared = _purge();
    if (token == null) return cleared;
    await Future.wait([cleared, native == null ? _revoke(api, token) : _revokeNative(native, token)]);
  }

  Future<void> _revokeNative(NativeAuth native, String token) async {
    try {
      await native.revoke(token);
    } on ApiFailure {
      // The secure-store credential is cleared independently of the network.
    }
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
