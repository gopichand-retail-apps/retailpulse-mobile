import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../features/report/overview_page.dart';
import '../features/session/session_controller.dart';
import '../features/session/sign_in_page.dart';
import '../shared/ui.dart';
import 'providers.dart';
import 'theme.dart';

final _navigator = GlobalKey<NavigatorState>();

class RetailPulseApp extends ConsumerWidget {
  const RetailPulseApp({super.key, this.configured = true});

  /// False when this build has no permitted reporting service origin.
  final bool configured;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    ref.listen(sessionProvider, (previous, next) {
      final signedOut = previous?.value != null && next.hasValue && next.value == null;
      if (signedOut) _navigator.currentState?.popUntil((route) => route.isFirst);
    });
    return MaterialApp(
      navigatorKey: _navigator,
      title: copy.text('app.title'),
      theme: buildTheme(RetailPulseTokens.light, Brightness.light),
      darkTheme: buildTheme(RetailPulseTokens.dark, Brightness.dark),
      home: configured ? const _SessionGate() : const _Unconfigured(),
    );
  }
}

/// Signed out → sign-in; signed in → that person's overview, keyed by the
/// session so no widget state survives into another person's session.
class _SessionGate extends ConsumerWidget {
  const _SessionGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    return ref
        .watch(sessionProvider)
        .when(
          data: (session) => session == null
              ? const SignInPage()
              : OverviewPage(key: ValueKey(session.token), scope: session.scope),
          error: (error, _) => Scaffold(
            appBar: AppBar(title: Text(copy.text('app.title'))),
            body: SafeArea(
              child: ErrorPanel(error: error, onRetry: () => ref.invalidate(sessionProvider)),
            ),
          ),
          loading: () => Scaffold(
            body: Center(
              child: Semantics(label: copy.text('app.loading'), child: const CircularProgressIndicator()),
            ),
          ),
        );
  }
}

class _Unconfigured extends ConsumerWidget {
  const _Unconfigured();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    return Scaffold(
      appBar: AppBar(title: Text(copy.text('app.title'))),
      body: SafeArea(
        child: Padding(padding: const EdgeInsets.all(Space.l), child: Text(copy.text('app.unconfigured'))),
      ),
    );
  }
}
