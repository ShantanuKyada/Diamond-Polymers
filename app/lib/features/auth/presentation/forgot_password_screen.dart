import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/config/app_config.dart';
import '../../../core/error/app_exception.dart';
import '../../../core/widgets/responsive.dart';
import '../data/auth_repository.dart';
import 'session_controller.dart';

/// A forgotten password: an emailed code, then a new password (A56).
///
/// A code rather than the usual link. A link has to find its way from the mail
/// app back into this one, and mail scanners open links, which uses them up.
class ForgotPasswordScreen extends ConsumerStatefulWidget {
  const ForgotPasswordScreen({super.key, this.email = ''});

  /// What was typed on the sign-in form.
  final String email;

  @override
  ConsumerState<ForgotPasswordScreen> createState() =>
      _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends ConsumerState<ForgotPasswordScreen> {
  /// Supabase sends one code a minute to the same person.
  static const _resendAfter = 60;

  final _formKey = GlobalKey<FormState>();
  late final _email = TextEditingController(text: widget.email.trim());
  final _code = TextEditingController();
  final _password = TextEditingController();
  late final AuthRepository _auth = ref.read(authRepositoryProvider);

  /// Where the code went, once it has been sent.
  String? _sentTo;

  /// The code that was accepted. It works once, so a password that is then
  /// refused must not send it again.
  String? _acceptedCode;

  bool _obscure = true;
  bool _busy = false;
  String? _error;
  Timer? _timer;
  int _wait = 0;

  @override
  void dispose() {
    _timer?.cancel();
    // An accepted code is a session. Left before a password was saved, it would
    // open the app the next time it starts.
    if (_acceptedCode != null) unawaited(_auth.signOut().catchError((_) {}));
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() work) async {
    if (_busy) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await work();
    } on AppException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _send() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _sendTo(_email.text.trim());
  }

  void _sendTo(String email) {
    _run(() async {
      await _auth.sendResetCode(email);
      if (!mounted) return;
      setState(() {
        _sentTo = email;
        _acceptedCode = null;
        _code.clear();
        _wait = _resendAfter;
      });
      _timer?.cancel();
      _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
        setState(() => _wait--);
        if (_wait <= 0) timer.cancel();
      });
    });
  }

  void _save() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    _run(() async {
      final code = _code.text.trim();
      if (code != _acceptedCode) {
        await _auth.acceptResetCode(email: _sentTo!, code: code);
        _acceptedCode = code;
      }
      await ref
          .read(sessionControllerProvider.notifier)
          .finishReset(_password.text);
      // Signed in: the router takes this screen away, and its session stays.
      _acceptedCode = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final sentTo = _sentTo;
    final theme = Theme.of(context);

    return Scaffold(
      appBar: AppBar(title: const Text('Forgot password')),
      body: PageBody(
        maxWidth: 468,
        child: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    sentTo == null
                        ? 'We will email you a code to set a new password.'
                        : 'If $sentTo has a login, a code is on its way. It '
                            'can take a minute. Look in Spam too.',
                    style: theme.textTheme.bodyLarge,
                  ),
                  if (AppConfig.demoMode && sentTo != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      'Demo: no email is sent. Any 6 digits will do.',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                  const SizedBox(height: 24),
                  ...sentTo == null ? _askForEmail() : _askForCode(),
                  if (_error != null) ...[
                    const SizedBox(height: 20),
                    AuthErrorBox(_error!),
                  ],
                  const SizedBox(height: 28),
                  FilledButton(
                    onPressed:
                        _busy ? null : (sentTo == null ? _send : _save),
                    child: _busy
                        ? const SizedBox(
                            height: 22,
                            width: 22,
                            child:
                                CircularProgressIndicator(strokeWidth: 2.5),
                          )
                        : Text(sentTo == null
                            ? 'Send code'
                            : 'Save and sign in'),
                  ),
                  if (sentTo != null) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _busy || _wait > 0
                          ? null
                          : () => _sendTo(sentTo),
                      child: Text(_wait > 0
                          ? 'Send a new code in $_wait s'
                          : 'Send a new code'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _askForEmail() => [
        TextFormField(
          key: const ValueKey('email'),
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          textInputAction: TextInputAction.done,
          autocorrect: false,
          enabled: !_busy,
          onFieldSubmitted: (_) => _send(),
          decoration: const InputDecoration(
            labelText: 'Email',
            prefixIcon: Icon(Icons.alternate_email_rounded),
          ),
          validator: (value) => (value ?? '').contains('@')
              ? null
              : 'Enter the email you sign in with',
        ),
      ];

  List<Widget> _askForCode() => [
        TextFormField(
          key: const ValueKey('code'),
          controller: _code,
          keyboardType: TextInputType.number,
          textInputAction: TextInputAction.next,
          autofillHints: const [AutofillHints.oneTimeCode],
          // How long a code is, 6 to 10, is a setting of the project.
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(10),
          ],
          enabled: !_busy,
          decoration: const InputDecoration(
            labelText: 'Code from the email',
            prefixIcon: Icon(Icons.pin_outlined),
          ),
          validator: (value) =>
              (value ?? '').length < 6 ? 'Enter the code from the email' : null,
        ),
        const SizedBox(height: 16),
        TextFormField(
          key: const ValueKey('password'),
          controller: _password,
          obscureText: _obscure,
          textInputAction: TextInputAction.done,
          enabled: !_busy,
          onFieldSubmitted: (_) => _save(),
          decoration: InputDecoration(
            labelText: 'New password',
            prefixIcon: const Icon(Icons.lock_outline_rounded),
            suffixIcon: IconButton(
              onPressed: () => setState(() => _obscure = !_obscure),
              icon: Icon(_obscure
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined),
              tooltip: _obscure ? 'Show password' : 'Hide password',
            ),
          ),
          validator: (value) => (value ?? '').length < 6
              ? 'Use at least 6 characters'
              : null,
        ),
      ];
}

/// Why signing in, or setting a new password, did not work.
class AuthErrorBox extends StatelessWidget {
  const AuthErrorBox(this.message, {super.key});

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            Icons.error_outline_rounded,
            size: 20,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}
