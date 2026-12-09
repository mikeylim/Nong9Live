import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../../cloud/session.dart';
import '../../theme/app_theme.dart';

/// Turns auth errors into something a person can act on (null = stay quiet).
String? friendlyAuthError(Object e) {
  if (e is FirebaseAuthException) {
    return switch (e.code) {
      'popup-closed-by-user' || 'cancelled-popup-request' || 'web-context-canceled' || 'canceled' => null,
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'invalid-login-credentials' => 'Wrong email or password.',
      'email-already-in-use' => 'That email already has an account. Sign in instead.',
      'weak-password' => 'Use a password with at least 6 characters.',
      'invalid-email' => "That email address doesn't look right.",
      'network-request-failed' => 'No internet connection. Try again when you have signal.',
      'too-many-requests' => 'Too many tries. Wait a minute and try again.',
      'operation-not-allowed' => "This sign-in method isn't switched on yet (Firebase console → Authentication).",
      _ => e.message ?? e.code,
    };
  }
  return '$e';
}

class WelcomeScreen extends StatefulWidget {
  const WelcomeScreen({super.key, required this.session});
  final Session session;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _emailMode = false;
  bool _creating = false;
  bool _busy = false;
  String? _error;
  String? _info;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _error = null;
      _info = null;
    });
    try {
      await action();
    } catch (e) {
      final msg = friendlyAuthError(e);
      if (mounted && msg != null) setState(() => _error = msg);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _submitEmail() {
    final cloud = widget.session.cloud;
    if (_creating && _name.text.trim().isEmpty) {
      setState(() => _error = 'Add your name so your crew knows who you are.');
      return;
    }
    _run(
      () => _creating
          ? cloud.createAccount(_name.text, _email.text, _password.text)
          : cloud.signInWithEmail(_email.text, _password.text),
    );
  }

  @override
  Widget build(BuildContext context) {
    final invited = widget.session.pendingJoinCode != null;
    const muted = Colors.white70;
    return Theme(
      data: arenaTheme,
      child: Scaffold(
        backgroundColor: AppColors.court,
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Center(child: Text('🏀', style: TextStyle(fontSize: 72))),
                    const SizedBox(height: 8),
                    const Text(
                      'Nong9 Live',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: displayFont,
                        fontWeight: FontWeight.w900,
                        fontSize: 44,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(height: 6),
                    const Text(
                      "Your crew's games, stats and highlights, on everyone's phone.",
                      textAlign: TextAlign.center,
                      style: TextStyle(color: muted, fontSize: 16),
                    ),
                    if (invited) ...[
                      const SizedBox(height: 20),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: AppColors.orange.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: AppColors.orange.withValues(alpha: 0.6)),
                        ),
                        child: const Text(
                          "You've been invited to a crew. Sign in and you'll join right after.",
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                    const SizedBox(height: 28),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: const Color(0xFF1F1F1F),
                      ),
                      onPressed: _busy ? null : () => _run(widget.session.cloud.signInWithGoogle),
                      icon: const Text(
                        'G',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFF4285F4)),
                      ),
                      label: const Text('Continue with Google'),
                    ),
                    const SizedBox(height: 10),
                    if (!_emailMode)
                      OutlinedButton(
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                        onPressed: _busy ? null : () => setState(() => _emailMode = true),
                        child: const Text('Use email instead'),
                      )
                    else
                      _emailForm(),
                    if (_busy) ...[const SizedBox(height: 16), const Center(child: CircularProgressIndicator())],
                    if (_error != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _error!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Color(0xFFFF8A80)),
                      ),
                    ],
                    if (_info != null) ...[
                      const SizedBox(height: 14),
                      Text(
                        _info!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: AppColors.win),
                      ),
                    ],
                    const SizedBox(height: 28),
                    const Divider(color: Colors.white24),
                    const SizedBox(height: 8),
                    TextButton(
                      style: TextButton.styleFrom(foregroundColor: Colors.white),
                      onPressed: _busy ? null : widget.session.useLocal,
                      child: const Text('Use on this phone only'),
                    ),
                    const Text(
                      'No account needed. Stats stay on this device and nobody else sees them. '
                      'You can sign in later and bring them along.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Colors.white54, fontSize: 13),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emailForm() {
    return AutofillGroup(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          if (_creating) ...[
            TextField(
              controller: _name,
              textCapitalization: TextCapitalization.words,
              autofillHints: const [AutofillHints.name],
              decoration: const InputDecoration(hintText: 'Your name'),
            ),
            const SizedBox(height: 10),
          ],
          TextField(
            controller: _email,
            keyboardType: TextInputType.emailAddress,
            autofillHints: const [AutofillHints.email],
            decoration: const InputDecoration(hintText: 'Email'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: [_creating ? AutofillHints.newPassword : AutofillHints.password],
            decoration: const InputDecoration(hintText: 'Password'),
            onSubmitted: (_) => _submitEmail(),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _submitEmail, child: Text(_creating ? 'Create account' : 'Sign in')),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Colors.white70),
                onPressed: () => setState(() {
                  _creating = !_creating;
                  _error = null;
                }),
                child: Text(_creating ? 'I have an account' : 'Create an account'),
              ),
              if (!_creating)
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white70),
                  onPressed: () {
                    if (_email.text.trim().isEmpty) {
                      setState(() => _error = 'Type your email first.');
                      return;
                    }
                    _run(() async {
                      await widget.session.cloud.sendPasswordReset(_email.text);
                      if (mounted) setState(() => _info = 'Check your email for a reset link.');
                    });
                  },
                  child: const Text('Forgot password?'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
