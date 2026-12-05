import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:gotrue/gotrue.dart' as auth;
import 'package:http/http.dart' as http;

import '../../core/api_client.dart';

const oauthProviders = {
  'google': auth.OAuthProvider.google,
  'azure': auth.OAuthProvider.azure,
  'apple': auth.OAuthProvider.apple,
  'facebook': auth.OAuthProvider.facebook,
};

class AuthConfig {
  const AuthConfig(this.issuer, this.key, this.callback, this.providers);

  final Uri issuer;
  final String key;
  final Uri callback;
  final List<String> providers;

  static AuthConfig? parse(String origin, String key, String scheme, String providerList) {
    final uri = Uri.tryParse(origin);
    final providers = providerList.split(',');
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        origin != uri.origin ||
        !RegExp(r'^[a-z0-9]+\.supabase\.co$').hasMatch(uri.host) ||
        !key.startsWith('sb_publishable_') ||
        !RegExp(r'^[a-z][a-z0-9.+-]+\.auth$').hasMatch(scheme) ||
        providers.toSet().length != providers.length ||
        providers.any((id) => !oauthProviders.containsKey(id))) {
      return null;
    }
    return AuthConfig(uri.replace(path: '/auth/v1'), key, Uri(scheme: scheme, host: 'callback'), providers);
  }
}

typedef AuthTokens = ({String access, String refresh});

abstract interface class NativeAuth {
  List<String> get providers;
  Future<AuthTokens> signIn(String provider);
  Future<AuthTokens> refresh(String refreshToken);
  Future<void> revoke(String accessToken);
}

final nativeAuthProvider = Provider<NativeAuth?>((ref) => null);

typedef BrowserAuth = Future<String> Function(Uri url, Uri callback);

Future<String> _systemBrowser(Uri url, Uri callback) =>
    FlutterWebAuth2.authenticate(url: url.toString(), callbackUrlScheme: callback.scheme);

class SupabaseNativeAuth implements NativeAuth {
  SupabaseNativeAuth(this.config, {this._browser = _systemBrowser, http.Client Function()? transport})
    : _transport = transport ?? http.Client.new;

  final AuthConfig config;
  final BrowserAuth _browser;
  final http.Client Function() _transport;

  @override
  List<String> get providers => config.providers;

  @override
  Future<AuthTokens> signIn(String provider) async {
    if (!providers.contains(provider)) throw const RequestCancelled();
    return _use((client) async {
      final url = await client.getOAuthSignInUrl(
        provider: oauthProviders[provider]!,
        redirectTo: config.callback.toString(),
        scopes: provider == 'azure' ? 'email' : null,
      );
      final raw = await _browser(Uri.parse(url.url), config.callback);
      final callback = Uri.tryParse(raw);
      final code = callback?.queryParameters['code'];
      if (callback == null ||
          callback.scheme != config.callback.scheme ||
          callback.host != config.callback.host ||
          callback.userInfo.isNotEmpty ||
          callback.hasPort ||
          callback.path != config.callback.path ||
          callback.hasFragment ||
          callback.queryParameters.containsKey('error') ||
          callback.queryParametersAll['code']?.length != 1 ||
          code == null ||
          code.isEmpty) {
        throw const ServiceRejected(status: 401, code: 'PROVIDER_CALLBACK_INVALID', correlationId: null);
      }
      final result = await client.exchangeCodeForSession(code).timeout(const Duration(seconds: 12));
      return _tokens(result.session);
    });
  }

  @override
  Future<AuthTokens> refresh(String refreshToken) => _use((client) async {
    final result = await client.refreshSession(refreshToken).timeout(const Duration(seconds: 12));
    return _tokens(result.session);
  });

  @override
  Future<void> revoke(String accessToken) => _use(
    (client) => client.admin
        .signOut(accessToken, scope: auth.SignOutScope.local)
        .timeout(const Duration(seconds: 12)),
  );

  AuthTokens _tokens(auth.Session? session) {
    final refresh = session?.refreshToken;
    if (session == null || refresh == null || refresh.isEmpty) throw const ResponseMalformed();
    return (access: session.accessToken, refresh: refresh);
  }

  Future<T> _use<T>(Future<T> Function(auth.GoTrueClient) work) async {
    final transport = _transport();
    final client = auth.GoTrueClient(
      url: config.issuer.toString(),
      headers: {'apikey': config.key},
      asyncStorage: _MemoryPkce(),
      httpClient: transport,
      autoRefreshToken: false,
    );
    try {
      return await work(client);
    } on PlatformException catch (failure) {
      if (failure.code == 'CANCELED') throw const RequestCancelled();
      throw const ServiceUnreachable();
    } on TimeoutException {
      throw const ServiceTimedOut();
    } on SocketException {
      throw const ServiceUnreachable();
    } on http.ClientException {
      throw const ServiceUnreachable();
    } on auth.AuthRetryableFetchException {
      throw const ServiceUnreachable();
    } on FormatException {
      throw const ResponseMalformed();
    } on auth.AuthException catch (failure) {
      final status = int.tryParse(failure.statusCode ?? '') ?? 401;
      throw ServiceRejected(status: status, code: 'PROVIDER_SIGN_IN_FAILED', correlationId: null);
    } finally {
      client.dispose();
      transport.close();
    }
  }
}

// Each browser attempt owns a verifier and drops it on close or cancellation.
class _MemoryPkce implements auth.GotrueAsyncStorage {
  final Map<String, String> _values = {};

  @override
  Future<String?> getItem({required String key}) async => _values[key];

  @override
  Future<void> setItem({required String key, required String value}) async => _values[key] = value;

  @override
  Future<void> removeItem({required String key}) async => _values.remove(key);
}
