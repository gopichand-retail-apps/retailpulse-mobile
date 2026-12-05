import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

import 'app/app.dart';
import 'app/config.dart';
import 'app/providers.dart';
import 'core/api_client.dart';
import 'core/copy.dart';
import 'features/session/native_auth.dart';
import 'features/session/session_controller.dart';
import 'features/session/session_store.dart';

/// Composition root: authored copy, the configured service origin and the
/// HTTP transport are created once here and injected through Riverpod.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final CopyCatalog copy;
  try {
    copy = CopyCatalog.decode(
      await rootBundle.loadString('public/retailpulse.model.json'),
      preferred: [for (final locale in PlatformDispatcher.instance.locales) locale.toLanguageTag()],
    );
  } on CopyFormatException {
    // The bundled content contract is unreadable, so no authored copy exists.
    // This single fixed sentence is the documented exception to authored copy.
    runApp(const _BrokenBundle());
    return;
  }
  await initializeDateFormatting(copy.locale);
  final base = parseApiBase(const String.fromEnvironment('RP_API_BASE'), debug: kDebugMode);
  final synthetic = base?.host == 'localhost' || base?.host == '127.0.0.1';
  final oauth = AuthConfig.parse(
    const String.fromEnvironment('RP_AUTH_ORIGIN'),
    const String.fromEnvironment('RP_AUTH_PUBLISHABLE_KEY'),
    const String.fromEnvironment('RP_AUTH_CALLBACK_SCHEME'),
    const String.fromEnvironment('RP_AUTH_PROVIDERS'),
  );
  final connected = !synthetic && oauth != null;
  final configured = base != null && (synthetic || connected);
  runApp(
    ProviderScope(
      overrides: [
        copyProvider.overrideWithValue(copy),
        if (connected) nativeAuthProvider.overrideWithValue(SupabaseNativeAuth(oauth)),
        if (connected)
          sessionStoreProvider.overrideWithValue(
            SecureSessionStore(null, 'retailpulse.oauth.refresh.v1.${oauth.issuer.host}'),
          ),
        if (base != null)
          apiClientProvider.overrideWith(
            (ref) => ApiClient(
              base: base,
              client: _transport(base),
              onAccessDenied: (token) => unawaited(ref.read(sessionProvider.notifier).accessDenied(token)),
            ),
          ),
      ],
      retry: (_, _) => null,
      child: RetailPulseApp(configured: configured, synthetic: synthetic),
    ),
  );
}

http.Client _transport(Uri base) {
  const certificate = String.fromEnvironment('RP_REHEARSAL_CERT');
  if (certificate.isEmpty || base.scheme != 'https' || base.host != 'localhost') return http.Client();
  final context = SecurityContext(withTrustedRoots: false);
  context.setTrustedCertificatesBytes(base64Decode(certificate));
  return IOClient(HttpClient(context: context));
}

class _BrokenBundle extends StatelessWidget {
  const _BrokenBundle();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    home: Scaffold(
      body: Center(child: Text('RetailPulse could not load its text resources. Reinstall the app.')),
    ),
  );
}
