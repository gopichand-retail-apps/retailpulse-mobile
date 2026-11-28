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

import 'session_test.dart' show MemoryStore, scopeBody;

void main() {
  setUpAll(() => initializeDateFormatting('en'));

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
          apiClientProvider.overrideWithValue(ApiClient(base: Uri.parse('http://127.0.0.1:47320'), client: client)),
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
      tester.widget<EditableText>(find.descendant(of: loginField, matching: find.byType(EditableText))).focusNode.hasFocus,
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
}
