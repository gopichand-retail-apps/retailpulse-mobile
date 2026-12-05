import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/features/session/native_auth.dart';

const publicKey = 'sb_publishable_synthetic';
const origin = 'https://test.supabase.co';
const scheme = 'com.example.retailpulse.auth';

void main() {
  final config = AuthConfig.parse(origin, publicKey, scheme, 'google,azure,apple,facebook')!;

  for (final provider in config.providers) {
    test('$provider exchanges one callback with the verifier for its browser attempt', () async {
      String? challenge;
      final auth = SupabaseNativeAuth(
        config,
        browser: (url, callback) async {
          expect(url.path, '/auth/v1/authorize');
          expect(url.queryParameters['provider'], provider);
          expect(url.queryParameters['redirect_to'], callback.toString());
          expect(url.queryParameters['code_challenge_method'], 's256');
          challenge = url.queryParameters['code_challenge'];
          return callback.replace(queryParameters: {'code': 'provider-code'}).toString();
        },
        transport: () => MockClient((request) async {
          expect(request.url.path, '/auth/v1/token');
          expect(request.url.queryParameters['grant_type'], 'pkce');
          expect(request.headers['apikey'], publicKey);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['auth_code'], 'provider-code');
          final verifier = body['code_verifier'] as String;
          final expected = base64Url.encode(sha256.convert(utf8.encode(verifier)).bytes).replaceAll('=', '');
          expect(challenge, expected);
          return http.Response(
            '{"access_token":"access","refresh_token":"refresh","token_type":"bearer",'
            '"user":{"id":"example","app_metadata":{},"user_metadata":{},"aud":"authenticated","created_at":""}}',
            200,
          );
        }),
      );
      expect(await auth.signIn(provider), (access: 'access', refresh: 'refresh'));
    });
  }

  test('cancellation or an invalid callback never sends a token exchange', () async {
    http.Client transport() =>
        MockClient((_) async => throw StateError('A denied callback contacted the issuer.'));
    final cancelled = SupabaseNativeAuth(
      config,
      browser: (_, _) async => throw PlatformException(code: 'CANCELED'),
      transport: transport,
    );
    await expectLater(cancelled.signIn('google'), throwsA(isA<RequestCancelled>()));
    final invalid = SupabaseNativeAuth(
      config,
      browser: (_, _) async => '$scheme://unexpected?code=fake',
      transport: transport,
    );
    await expectLater(invalid.signIn('facebook'), throwsA(isA<ServiceRejected>()));
  });

  test('refresh preserves the new credential and sign-out revokes only the active issuer session', () async {
    final auth = SupabaseNativeAuth(
      config,
      transport: () => MockClient((request) async {
        if (request.url.path.endsWith('/logout')) {
          expect(request.headers['authorization'], 'Bearer rotated-access');
          expect(request.url.queryParameters['scope'], 'local');
          return http.Response('', 204);
        }
        expect(request.url.queryParameters['grant_type'], 'refresh_token');
        expect(jsonDecode(request.body), {'refresh_token': 'active-refresh'});
        return http.Response(
          '{"access_token":"rotated-access","refresh_token":"rotated-refresh","token_type":"bearer",'
          '"user":{"id":"example","app_metadata":{},"user_metadata":{},"aud":"authenticated","created_at":""}}',
          200,
        );
      }),
    );
    final tokens = await auth.refresh('active-refresh');
    expect(tokens, (access: 'rotated-access', refresh: 'rotated-refresh'));
    await auth.revoke(tokens.access);
  });

  test('the issuer can reject an expired refresh credential without exposing its body', () async {
    final auth = SupabaseNativeAuth(
      config,
      transport: () => MockClient(
        (_) async => http.Response('{"code":"refresh_token_not_found","msg":"credential revoked"}', 400),
      ),
    );
    await expectLater(
      auth.refresh('expired-refresh'),
      throwsA(isA<ServiceRejected>().having((error) => error.status, 'status', 400)),
    );
  });

  test('invalid issuer, secret key and unsupported provider fail closed', () {
    expect(AuthConfig.parse('https:bad', publicKey, scheme, 'google'), isNull);
    expect(AuthConfig.parse(origin, 'sb_secret_synthetic', scheme, 'google'), isNull);
    expect(AuthConfig.parse(origin, publicKey, scheme, 'microsoft'), isNull);
  });
}
