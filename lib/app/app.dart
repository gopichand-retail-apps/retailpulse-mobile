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
  const RetailPulseApp({super.key, this.configured = true, this.synthetic = false});

  /// False when this build has no permitted reporting service origin.
  final bool configured;
  final bool synthetic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    ref.listen(sessionProvider, (previous, next) {
      final prior = previous?.value;
      if (prior == null || !next.hasValue) return;
      final active = next.value;
      if (active == null || active.loginKey != prior.loginKey || !prior.scope.hasSameAccessAs(active.scope)) {
        _navigator.currentState?.popUntil((route) => route.isFirst);
      }
    });
    return MaterialApp(
      navigatorKey: _navigator,
      title: copy.text('app.title'),
      theme: buildTheme(RetailPulseTokens.light, Brightness.light),
      darkTheme: buildTheme(RetailPulseTokens.dark, Brightness.dark),
      home: configured ? _SessionGate(synthetic: synthetic) : const _Unconfigured(),
    );
  }
}

/// Signed out → sign-in; signed in → that person's overview, keyed by the
/// session so no widget state survives into another person's session.
class _SessionGate extends ConsumerWidget {
  const _SessionGate({required this.synthetic});

  final bool synthetic;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copy = ref.watch(copyProvider);
    return ref
        .watch(sessionProvider)
        .when(
          data: (session) => session == null
              ? SignInPage(synthetic: synthetic)
              : OverviewPage(key: ValueKey(session.loginKey), scope: session.scope),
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
