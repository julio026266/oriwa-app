import 'dart:async';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'config.dart';

/// Shows a sign-in / create-account screen until there is a session, then [child].
class OriwaAuthGate extends StatefulWidget {
  const OriwaAuthGate({super.key, required this.appName, required this.tagline, required this.child});
  final String appName;
  final String tagline;
  final Widget child;

  @override
  State<OriwaAuthGate> createState() => _OriwaAuthGateState();
}

class _OriwaAuthGateState extends State<OriwaAuthGate> {
  late final StreamSubscription<AuthState> _sub;
  Session? _session = Supabase.instance.client.auth.currentSession;

  @override
  void initState() {
    super.initState();
    _sub = Supabase.instance.client.auth.onAuthStateChange.listen((s) {
      if (mounted) setState(() => _session = s.session);
    });
  }

  @override
  void dispose() {
    _sub.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      _session == null ? _SignIn(appName: widget.appName, tagline: widget.tagline) : widget.child;
}

class _SignIn extends StatefulWidget {
  const _SignIn({required this.appName, required this.tagline});
  final String appName, tagline;
  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false, _busy = false;
  String? _message;

  Future<void> _submit() async {
    final auth = Supabase.instance.client.auth;
    final email = _email.text.trim();
    final password = _password.text;
    if (!email.contains('@') || password.length < 6) {
      setState(() => _message = 'Enter your email and a password of at least 6 characters.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      if (_creating) {
        final res = await auth.signUp(email: email, password: password);
        if (res.session == null && mounted) {
          setState(() { _creating = false; _message = 'Account created. Confirm the link we emailed you, then sign in.'; });
        }
      } else {
        await auth.signInWithPassword(email: email, password: password);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: kBrand,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Icon(Icons.location_on, color: kAccent, size: 56),
                const SizedBox(height: 8),
                Text(widget.appName, textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(widget.tagline, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFFBFE0D1))),
                const SizedBox(height: 28),
                Card(
                  child: Padding(
                    padding: const EdgeInsets.all(18),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(_creating ? 'Create your account' : 'Sign in',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 14),
                      TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder())),
                      const SizedBox(height: 10),
                      TextField(controller: _password, obscureText: true,
                          decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
                          onSubmitted: (_) => _submit()),
                      if (_message != null) Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_message!, style: const TextStyle(color: kBrand2, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(15)),
                        onPressed: _busy ? null : _submit,
                        child: Text(_busy ? 'Please wait…' : (_creating ? 'Create account' : 'Sign in')),
                      ),
                      TextButton(
                        onPressed: _busy ? null : () => setState(() { _creating = !_creating; _message = null; }),
                        child: Text(_creating ? 'I already have an account' : 'New here? Create an account'),
                      ),
                    ]),
                  ),
                ),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
