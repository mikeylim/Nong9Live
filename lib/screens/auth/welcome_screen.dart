import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../cloud/cloud_service.dart';
import '../../cloud/home_tip.dart';
import '../../cloud/home_tip_source.dart';
import '../../cloud/session.dart';
import '../../theme/app_theme.dart';

/// Turns auth errors into something a person can act on (null = stay quiet).
String? friendlyAuthError(Object e) {
  if (e is CrewException) return e.message;
  if (e is FirebaseAuthException) {
    return switch (e.code) {
      'popup-closed-by-user' || 'cancelled-popup-request' || 'web-context-canceled' || 'canceled' => null,
      'invalid-credential' ||
      'wrong-password' ||
      'user-not-found' ||
      'invalid-login-credentials' => 'Wrong username/email or password.',
      'email-already-in-use' => 'That username or email is taken. Sign in instead, or pick another.',
      'weak-password' => 'Use a password with at least 6 characters.',
      'invalid-email' => "That email address doesn't look right.",
      'network-request-failed' => 'No internet connection. Try again when you have signal.',
      'too-many-requests' => 'Too many tries. Wait a minute and try again.',
      'operation-not-allowed' || 'admin-restricted-operation' =>
        "This way of signing in isn't switched on yet (Firebase console → Authentication → Sign-in method).",
      _ => e.message ?? e.code,
    };
  }
  if (e is FirebaseException) {
    return switch (e.code) {
      'permission-denied' => "That didn't work: the invite code may be old. Ask your crew's admin for the current one.",
      'unavailable' => 'No connection right now. Try again when you have signal.',
      _ => e.message ?? e.code,
    };
  }
  return '$e';
}

class WelcomeScreen extends StatefulWidget {
  WelcomeScreen({super.key, required this.session, HomeTip? homeTip}) : homeTip = homeTip ?? currentHomeTip();
  final Session session;

  /// For iPhones on the website: add the icon before joining.
  final HomeTip? homeTip;

  @override
  State<WelcomeScreen> createState() => _WelcomeScreenState();
}

enum _Panel { none, account, guest }

class _WelcomeScreenState extends State<WelcomeScreen> {
  final _name = TextEditingController();
  final _login = TextEditingController();
  final _password = TextEditingController();
  final _guestName = TextEditingController();
  final _guestCode = TextEditingController();
  late _Panel _panel = widget.session.pendingJoinCode != null ? _Panel.guest : _Panel.none;
  bool _creating = false;
  bool _busy = false;
  String? _error;
  String? _info;

  Session get _session => widget.session;
  CloudService get _cloud => _session.cloud;

  @override
  void dispose() {
    _name.dispose();
    _login.dispose();
    _password.dispose();
    _guestName.dispose();
    _guestCode.dispose();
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

  void _show(_Panel p) => setState(() {
    _panel = p;
    _error = null;
    _info = null;
  });

  void _submitAccount() {
    if (_creating && _name.text.trim().isEmpty) {
      setState(() => _error = 'Add your name so your crew knows who you are.');
      return;
    }
    if (_login.text.trim().isEmpty || _password.text.isEmpty) {
      setState(() => _error = 'Type your username (or email) and password.');
      return;
    }
    _run(
      () => _creating
          ? _cloud.createAccount(_name.text, _login.text, _password.text)
          : _cloud.signIn(_login.text, _password.text),
    );
  }

  void _joinAsGuest() {
    final code = _session.pendingJoinCode ?? CloudService.cleanCode(_guestCode.text);
    if (_guestName.text.trim().isEmpty) {
      setState(() => _error = 'Type your name so your crew knows who joined.');
      return;
    }
    if (code.length != 6) {
      setState(() => _error = 'Invite codes are 6 characters.');
      return;
    }
    _run(() => _session.joinAsGuest(_guestName.text, code));
  }

  @override
  Widget build(BuildContext context) {
    final invited = _session.pendingJoinCode != null;
    const muted = Colors.white70;
    final account = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: const Color(0xFF1F1F1F)),
          onPressed: _busy ? null : () => _run(_cloud.signInWithGoogle),
          icon: const Text(
            'G',
            style: TextStyle(fontWeight: FontWeight.w900, fontSize: 20, color: Color(0xFF4285F4)),
          ),
          label: const Text('Continue with Google'),
        ),
        const SizedBox(height: 10),
        if (_panel == _Panel.account)
          _accountForm()
        else
          OutlinedButton(
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            onPressed: _busy ? null : () => _show(_Panel.account),
            child: const Text('Sign in with username or email'),
          ),
      ],
    );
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
                    const SizedBox(height: 28),
                    if (invited) ...[
                      if (widget.homeTip case final tip?) ...[_HomeTipCard(tip), const SizedBox(height: 16)],
                      _guestCard(invited: true),
                      const SizedBox(height: 24),
                      const _OrDivider('Scorekeeper or admin? Sign in'),
                      const SizedBox(height: 16),
                      account,
                    ] else ...[
                      account,
                      const SizedBox(height: 10),
                      if (_panel == _Panel.guest)
                        _guestCard(invited: false)
                      else
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                          onPressed: _busy ? null : () => _show(_Panel.guest),
                          child: const Text('Got an invite code? Join as a guest'),
                        ),
                    ],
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
                      onPressed: _busy ? null : _session.useLocal,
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

  /// Name (+ code) and you're in, view only. No account or password.
  Widget _guestCard({required bool invited}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.orange.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: AppColors.orange.withValues(alpha: 0.6)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            invited ? "You've been invited to a crew!" : 'Join as a guest',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18),
          ),
          const SizedBox(height: 4),
          const Text(
            'Just your name: no email, no password. You can see all the games and stats.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white70),
          ),
          const SizedBox(height: 14),
          TextField(
            controller: _guestName,
            textCapitalization: TextCapitalization.words,
            autofillHints: const [AutofillHints.givenName],
            decoration: const InputDecoration(hintText: 'Your name'),
            onSubmitted: (_) => _joinAsGuest(),
          ),
          if (!invited) ...[
            const SizedBox(height: 10),
            TextField(
              controller: _guestCode,
              textCapitalization: TextCapitalization.characters,
              textAlign: TextAlign.center,
              maxLength: 6,
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[a-zA-Z0-9]'))],
              style: const TextStyle(
                fontFamily: displayFont,
                fontWeight: FontWeight.w800,
                fontSize: 22,
                letterSpacing: 6,
              ),
              decoration: const InputDecoration(hintText: 'INVITE CODE', counterText: ''),
              onSubmitted: (_) => _joinAsGuest(),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _joinAsGuest, child: const Text('Join crew')),
        ],
      ),
    );
  }

  Widget _accountForm() {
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
            controller: _login,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            autofillHints: const [AutofillHints.username, AutofillHints.email],
            decoration: InputDecoration(
              hintText: 'Username or email',
              helperText: _creating
                  ? 'A username like jay23 is fine. Use an email if you want password resets.'
                  : null,
              helperMaxLines: 2,
              helperStyle: const TextStyle(color: Colors.white54),
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            obscureText: true,
            autofillHints: [_creating ? AutofillHints.newPassword : AutofillHints.password],
            decoration: const InputDecoration(hintText: 'Password'),
            onSubmitted: (_) => _submitAccount(),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _busy ? null : _submitAccount, child: Text(_creating ? 'Create account' : 'Sign in')),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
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
                    if (_login.text.trim().isEmpty) {
                      setState(() => _error = 'Type your email first.');
                      return;
                    }
                    _run(() async {
                      await _cloud.sendPasswordReset(_login.text);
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

class _OrDivider extends StatelessWidget {
  const _OrDivider(this.label);
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const Expanded(child: Divider(color: Colors.white24)),
        Flexible(
          flex: 4,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white60, fontSize: 13),
            ),
          ),
        ),
        const Expanded(child: Divider(color: Colors.white24)),
      ],
    );
  }
}

class _HomeTipCard extends StatelessWidget {
  const _HomeTipCard(this.tip);
  final HomeTip tip;

  @override
  Widget build(BuildContext context) {
    final steps = switch (tip) {
      HomeTip.addToHome => const [
        // iOS 27 keeps Share in the page menu; iOS 26 had it there or behind ⋯, older ones in the toolbar.
        'Tap the lines icon at the left of the address bar, then Share. No lines icon? Look for Share or ⋯.',
        'Scroll down, tap Add to Home Screen, then Add.',
        'Open Nong9 Live from your home screen and join there.',
      ],
      HomeTip.openInSafari => const [
        'Open this page in Safari: look for ⋯, Share or a compass button.',
        'In Safari, tap the lines icon at the left of the address bar, then Share, then Add to Home Screen.',
        'Open Nong9 Live from your home screen and join there.',
      ],
    };
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.courtCard, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'On an iPhone? Do this first',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18),
          ),
          for (final (i, step) in steps.indexed) ...[
            const SizedBox(height: 8),
            Text('${i + 1}. $step', style: const TextStyle(color: Colors.white, fontSize: 15)),
          ],
          const SizedBox(height: 10),
          const Text(
            'Only want a quick look? Join below instead.',
            style: TextStyle(color: Colors.white70, fontSize: 14),
          ),
        ],
      ),
    );
  }
}
