import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:retailpulse/app/app.dart';
import 'package:retailpulse/app/providers.dart';
import 'package:retailpulse/core/api_client.dart';
import 'package:retailpulse/core/copy.dart';
import 'package:retailpulse/features/report/report_state.dart';
import 'package:retailpulse/features/session/session_controller.dart';
import 'package:retailpulse/features/session/native_auth.dart';

import 'report_models_test.dart' show seriesJson;
import 'session_test.dart' show FixtureNativeAuth, MemoryStore, scopeBody, unauthorized;

String scopeFor({required String business, required bool owner, bool noLocations = false}) {
  final scope = jsonDecode(scopeBody) as Map<String, Object?>;
  scope['person'] = {
    'id': owner ? 'owner' : 'viewer',
    'displayName': owner ? 'Synthetic Owner' : 'Synthetic Viewer',
    'role': owner ? 'owner' : 'restricted_viewer',
  };
  scope['business'] = {'id': business, 'name': business};
  scope['capabilities'] = {'import': owner, 'detail': owner};
  scope['sources'] = owner
      ? [
          {'id': 'source-a', 'name': 'Owner register export'},
        ]
      : [];
  if (noLocations) scope['locations'] = [];
  return jsonEncode(scope);
}

Future<ProviderContainer> pumpApp(
  WidgetTester tester,
  MemoryStore store,
  MockClientHandler handler, {
  NativeAuth? native,
}) async {
  final copy = CopyCatalog.decode(File('public/retailpulse.model.json').readAsStringSync());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        copyProvider.overrideWithValue(copy),
        if (native != null) nativeAuthProvider.overrideWithValue(native),
        sessionStoreProvider.overrideWithValue(store),
        seriesDebounceProvider.overrideWithValue(Duration.zero),
        apiClientProvider.overrideWithValue(
          ApiClient(base: Uri.parse('http://127.0.0.1:47320'), client: MockClient(handler)),
        ),
      ],
      retry: (_, _) => null,
      child: const RetailPulseApp(),
    ),
  );
  await tester.pumpAndSettle();
  return ProviderScope.containerOf(tester.element(find.byType(RetailPulseApp)));
}

Future<void> resumeApp(WidgetTester tester) async {
  for (final state in [
    AppLifecycleState.inactive,
    AppLifecycleState.hidden,
    AppLifecycleState.paused,
    AppLifecycleState.hidden,
    AppLifecycleState.inactive,
    AppLifecycleState.resumed,
  ]) {
    tester.binding.handleAppLifecycleStateChanged(state);
  }
  await tester.pump();
}

class _BrowserFixture extends FixtureNativeAuth {
  bool cancelled = true;

  @override
  Future<AuthTokens> signIn(String provider) async {
    if (cancelled) throw const RequestCancelled();
    return super.signIn(provider);
  }
}

void main() {
  setUpAll(() => initializeDateFormatting('en'));

  testWidgets('provider choices are configuration-driven and unprovisioned access stays signed out', (
    tester,
  ) async {
    final store = MemoryStore();
    final native = _BrowserFixture();
    var permitted = false;
    var requests = 0;
    await pumpApp(tester, store, (request) async {
      requests++;
      expect(request.headers['authorization'], 'Bearer google');
      if (request.url.path != '/v1/scope') return http.Response(jsonEncode(seriesJson()), 200);
      return permitted
          ? http.Response(scopeBody, 200)
          : http.Response('{"error":{"code":"ACCESS_NOT_PROVISIONED"}}', 403);
    }, native: native);

    final google = find.widgetWithText(FilledButton, 'Continue with Google');
    expect(google, findsOneWidget);
    expect(find.text('Continue with Microsoft'), findsOneWidget);
    expect(find.text('Continue with Apple'), findsNothing);
    expect(find.text('Continue with Facebook'), findsNothing);
    expect(find.byType(TextFormField), findsNothing);

    await tester.tap(google);
    await tester.pumpAndSettle();
    expect(requests, 0);
    expect(store.token, isNull);

    native.cancelled = false;
    await tester.tap(google);
    await tester.pumpAndSettle();
    expect(find.textContaining('This account has no reporting access'), findsOneWidget);
    expect(store.token, isNull);
    expect(native.revoked, ['google']);

    permitted = true;
    await tester.tap(google);
    await tester.pumpAndSettle();
    expect(find.text('Synthetic Tea Co'), findsOneWidget);
    expect(store.token, 'refresh-google');
  });

  testWidgets('signs in, keeps input on refusal and lands on the scoped overview', (tester) async {
    final store = MemoryStore();
    final copy = CopyCatalog.decode(File('public/retailpulse.model.json').readAsStringSync());
    final client = MockClient((request) async {
      if (request.url.path == '/v1/sessions') {
        final ok = request.body.contains('right-passphrase');
        return ok
            ? http.Response('{"token":"t-1","expiresAt":"2026-11-11T03:00:00.000Z"}', 201)
            : http.Response('{"error":{"code":"INVALID_CREDENTIALS","correlationId":"c-9"}}', 401);
      }
      if (request.url.path == '/v1/scope') return http.Response(scopeBody, 200);
      return http.Response('{"error":{"code":"ROUTE_UNAVAILABLE","correlationId":"c"}}', 404);
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          copyProvider.overrideWithValue(copy),
          sessionStoreProvider.overrideWithValue(store),
          seriesDebounceProvider.overrideWithValue(Duration.zero),
          apiClientProvider.overrideWithValue(
            ApiClient(base: Uri.parse('http://127.0.0.1:47320'), client: client),
          ),
        ],
        retry: (_, _) => null,
        child: const RetailPulseApp(),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your email.'), findsOneWidget);
    final loginField = find.widgetWithText(TextFormField, 'Email');
    expect(
      tester
          .widget<EditableText>(find.descendant(of: loginField, matching: find.byType(EditableText)))
          .focusNode
          .hasFocus,
      isTrue,
    );

    await tester.enterText(loginField, 'manager.s01@retailpulse.test');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'wrong-guess');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(find.text('Email or password is incorrect.'), findsOneWidget);
    expect(find.text('manager.s01@retailpulse.test'), findsOneWidget);
    expect(store.token, isNull);

    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'right-passphrase');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    expect(store.token, 't-1');
    expect(find.text('Synthetic Tea Co'), findsOneWidget);
  });

  testWidgets('an owner’s delayed resume denial cannot close the next account’s report filters', (
    tester,
  ) async {
    final store = MemoryStore('token-a');
    final delayed = Completer<http.Response>();
    var scopeReadsA = 0;
    final container = await pumpApp(tester, store, (request) async {
      if (request.method == 'DELETE') return http.Response('', 204);
      if (request.method == 'POST') return http.Response('{"token":"token-b"}', 201);
      final isA = request.headers['authorization'] == 'Bearer token-a';
      if (request.url.path == '/v1/scope') {
        if (isA && ++scopeReadsA > 1) return delayed.future;
        return http.Response(scopeFor(business: isA ? 'Business A' : 'Business B', owner: isA), 200);
      }
      return http.Response(jsonEncode(seriesJson()), 200);
    });
    expect(find.text('Business A'), findsOneWidget);
    await resumeApp(tester);
    expect(scopeReadsA, 2);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Import sales export'), findsWidgets);
    await tester.tap(find.text('Sign out'));
    await tester.pumpAndSettle();
    expect(store.token, isNull);

    await tester.enterText(find.widgetWithText(TextFormField, 'Email'), 'viewer@retailpulse.test');
    await tester.enterText(find.widgetWithText(TextFormField, 'Password'), 'synthetic-viewer-password');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    final selected = container.read(reportFilterProvider);
    expect(selected, isNotNull);
    await tester.tap(find.byTooltip('Change period, location or currency'));
    await tester.pumpAndSettle();
    delayed.complete(unauthorized());
    await tester.pumpAndSettle();

    expect(find.text('Report filters'), findsOneWidget);
    expect(store.token, 'token-b');
    expect(container.read(sessionProvider).value?.scope.canDrill, isFalse);
    expect(container.read(reportFilterProvider), selected);
    await tester.enterText(find.widgetWithText(TextFormField, 'From (YYYY-MM-DD)'), '2026-11-05');
    await tester.enterText(find.widgetWithText(TextFormField, 'Through (YYYY-MM-DD)'), '2026-11-09');
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(container.read(reportFilterProvider)?.fromLocal, '2026-11-05');
    expect(container.read(reportFilterProvider)?.toLocalExclusive, '2026-11-10');
    expect(find.text('Business B'), findsOneWidget);
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    expect(find.text('Import sales export'), findsNothing);
    expect(find.text('Business A'), findsNothing);
  });

  testWidgets('resume closes an open owner import when access changes', (tester) async {
    final store = MemoryStore('token-a');
    final delayed = Completer<http.Response>();
    var scopeReads = 0;
    final container = await pumpApp(tester, store, (request) async {
      if (request.url.path == '/v1/scope') {
        return ++scopeReads == 1
            ? http.Response(scopeFor(business: 'Business A', owner: true), 200)
            : delayed.future;
      }
      return http.Response(jsonEncode(seriesJson()), 200);
    });
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, 'Import sales export'));
    await tester.pumpAndSettle();
    expect(find.text('Owner register export'), findsOneWidget);
    await resumeApp(tester);
    expect(scopeReads, 2);
    delayed.complete(http.Response(scopeFor(business: 'Business A', owner: false, noLocations: true), 200));
    await tester.pumpAndSettle();

    expect(find.text('Owner register export'), findsNothing);
    expect(find.textContaining('No locations are assigned'), findsOneWidget);
    expect(container.read(reportFilterProvider), isNull);
    expect(container.read(sessionProvider).value?.scope.canImport, isFalse);
    expect(store.token, 'token-a');
  });
}
