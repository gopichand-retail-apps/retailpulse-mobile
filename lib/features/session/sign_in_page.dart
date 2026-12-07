import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/api_client.dart';
import '../../shared/ui.dart';
import 'session_controller.dart';
import 'native_auth.dart';

/// Email and password sign-in. Autofill and paste stay enabled for password
/// managers. A refusal keeps what was typed and is announced to screen readers.
class SignInPage extends ConsumerStatefulWidget {
  const SignInPage({super.key, required this.synthetic});

  final bool synthetic;

  @override
  ConsumerState<SignInPage> createState() => _SignInPageState();
}

class _SignInPageState extends ConsumerState<SignInPage> {
  final _form = GlobalKey<FormState>();
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _loginFocus = FocusNode();
  final _passwordFocus = FocusNode();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _login.dispose();
    _password.dispose();
    _loginFocus.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    if (!_form.currentState!.validate()) {
      (_login.text.trim().isEmpty ? _loginFocus : _passwordFocus).requestFocus();
      return;
    }
    setState(() {
      _busy = true;
      _problem = null;
    });
    final failure = await ref.read(sessionProvider.notifier).signIn(_login.text.trim(), _password.text);
    if (!mounted) return;
    final copy = ref.read(copyProvider);
    setState(() {
      _busy = false;
      _problem = switch (failure) {
        null => null,
        ServiceRejected(code: 'INVALID_CREDENTIALS' || 'INVALID_INPUT') => copy.text('signIn.invalid'),
        final other => failureText(copy, other),
      };
    });
    if (failure != null) TextInput.finishAutofillContext(shouldSave: false);
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final native = ref.watch(nativeAuthProvider);
    if (native != null) return _ProviderSignIn(native: native);
    return Scaffold(
      appBar: AppBar(title: Text(copy.text('app.title'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: AutofillGroup(
              child: Form(
                key: _form,
                child: ListView(
                  padding: const EdgeInsets.all(Space.xl),
                  children: [
                    Semantics(
                      header: true,
                      child: Text(copy.text('signIn.title'), style: Theme.of(context).textTheme.titleLarge),
                    ),
                    const SizedBox(height: Space.s),
                    Text(copy.text('signIn.intro')),
                    const SizedBox(height: Space.xl),
                    TextFormField(
                      controller: _login,
                      focusNode: _loginFocus,
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      autofillHints: const [AutofillHints.username, AutofillHints.email],
                      decoration: InputDecoration(labelText: copy.text('signIn.login')),
                      validator: (value) =>
                          (value ?? '').trim().isEmpty ? copy.text('signIn.loginRequired') : null,
                      onFieldSubmitted: (_) => _passwordFocus.requestFocus(),
                    ),
                    const SizedBox(height: Space.m),
                    TextFormField(
                      controller: _password,
                      focusNode: _passwordFocus,
                      obscureText: true,
                      textInputAction: TextInputAction.done,
                      autofillHints: const [AutofillHints.password],
                      decoration: InputDecoration(labelText: copy.text('signIn.password')),
                      validator: (value) =>
                          (value ?? '').isEmpty ? copy.text('signIn.passwordRequired') : null,
                      onFieldSubmitted: (_) => _submit(),
                    ),
                    if (_problem != null)
                      Padding(
                        padding: const EdgeInsets.only(top: Space.l),
                        child: Semantics(
                          liveRegion: true,
                          child: Text(_problem!, style: TextStyle(color: context.tokens.error)),
                        ),
                      ),
                    const SizedBox(height: Space.xl),
                    FilledButton(onPressed: _busy ? null : _submit, child: Text(copy.text('signIn.submit'))),
                    if (_busy)
                      const Padding(
                        padding: EdgeInsets.only(top: Space.m),
                        child: LinearProgressIndicator(),
                      ),
                    if (widget.synthetic) ...[
                      const SizedBox(height: Space.xl),
                      Text(copy.text('app.environment'), style: TextStyle(color: context.tokens.muted)),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ProviderSignIn extends ConsumerStatefulWidget {
  const _ProviderSignIn({required this.native});
  final NativeAuth native;

  @override
  ConsumerState<_ProviderSignIn> createState() => _ProviderSignInState();
}

class _ProviderSignInState extends ConsumerState<_ProviderSignIn> {
  bool _busy = false;
  ApiFailure? _problem;

  Future<void> _signIn(String provider) async {
    setState(() {
      _busy = true;
      _problem = null;
    });
    final result = await ref.read(sessionProvider.notifier).signInWithProvider(provider);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _problem = result is RequestCancelled ? null : result;
    });
  }

  @override
  Widget build(BuildContext context) {
    final copy = ref.watch(copyProvider);
    final problem = _problem;
    return Scaffold(
      appBar: AppBar(title: Text(copy.text('app.title'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: ListView(
              padding: const EdgeInsets.all(Space.xl),
              children: [
                Semantics(
                  header: true,
                  child: Text(copy.text('signIn.title'), style: Theme.of(context).textTheme.titleLarge),
                ),
                const SizedBox(height: Space.s),
                Text(copy.text('signIn.providerIntro')),
                const SizedBox(height: Space.l),
                for (final provider in widget.native.providers)
                  FilledButton(
                    onPressed: _busy ? null : () => _signIn(provider),
                    child: Text(copy.text('signIn.$provider')),
                  ),
                if (_busy) const LinearProgressIndicator(),
                if (problem != null)
                  Semantics(
                    liveRegion: true,
                    child: Text(
                      problem is ServiceRejected && problem.code == 'ACCESS_NOT_PROVISIONED'
                          ? copy.text('signIn.notProvisioned')
                          : failureText(copy, problem),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
