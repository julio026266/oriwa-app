import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'branding.dart';
import 'config.dart';

/// Shows a sign-in / create-account screen until there is a session, then [child].
class OriwaAuthGate extends StatefulWidget {
  const OriwaAuthGate({super.key, required this.appName, required this.tagline, required this.child,
      this.brand = OriwaBrand.rides});
  final String appName;
  final String tagline;
  final Widget child;
  final OriwaBrand brand;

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
      _session == null ? _SignIn(appName: widget.appName, tagline: widget.tagline, brand: widget.brand) : widget.child;
}

class _SignIn extends StatefulWidget {
  const _SignIn({required this.appName, required this.tagline, required this.brand});
  final String appName, tagline;
  final OriwaBrand brand;
  @override
  State<_SignIn> createState() => _SignInState();
}

class _SignInState extends State<_SignIn> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  bool _creating = false, _busy = false, _agreed = false, _remember = true, _show = false;
  static const _vault = FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  /// "Remember me": email and password are kept in the phone's encrypted storage.
  Future<void> _loadSaved() async {
    try {
      final e = await _vault.read(key: 'oriwa_email');
      final p = await _vault.read(key: 'oriwa_password');
      if (!mounted) return;
      setState(() {
        if (e != null) _email.text = e;
        if (p != null) _password.text = p;
      });
    } catch (_) {}
  }

  Future<void> _saveOrForget(String email, String password) async {
    try {
      if (_remember) {
        await _vault.write(key: 'oriwa_email', value: email);
        await _vault.write(key: 'oriwa_password', value: password);
      } else {
        await _vault.delete(key: 'oriwa_email');
        await _vault.delete(key: 'oriwa_password');
      }
    } catch (_) {}
  }
  String? _message;

  Future<void> _submit() async {
    final auth = Supabase.instance.client.auth;
    final email = _email.text.trim();
    final password = _password.text;
    if (!email.contains('@') || password.length < 6) {
      setState(() => _message = 'Enter your email and a password of at least 6 characters.');
      return;
    }
    if (_creating && !_agreed) {
      setState(() => _message = 'Tick the box to agree to the Oriwa Terms and Privacy Policy.');
      return;
    }
    setState(() { _busy = true; _message = null; });
    try {
      if (_creating) {
        final res = await auth.signUp(email: email, password: password);
        if (res.session == null && mounted) {
          setState(() { _creating = false; _message = 'Account created. Confirm the link we emailed you, then sign in.'; });
        }
        if (res.session != null) await _saveOrForget(email, password);
      } else {
        await auth.signInWithPassword(email: email, password: password);
        await _saveOrForget(email, password);
      }
    } on AuthException catch (e) {
      if (mounted) setState(() => _message = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _showTerms() => showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: const Text('Oriwa Terms & Privacy'),
        content: const SingleChildScrollView(child: Text(
          'Oriwa connects riders with independent, verified captains in Bushenyi–Ishaka.\n\n'
          '• Fares are shown before you book and set by Oriwa Host; surge may apply when demand is high.\n'
          '• Pay by cash, MTN MoMo or Airtel Money. Promo discounts are paid by Oriwa.\n'
          '• Captains must pass ID, licence and vehicle checks and a daily safety check.\n'
          '• Riders and captains must treat each other with respect; Oriwa Host may suspend accounts that break these rules.\n\n'
          'Privacy: we use your name, phone and trip locations only to run your trips, keep you safe and settle payments. '
          'Captain ID photos are private to Oriwa Host. We never sell your data.')),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ));

  @override
  Widget build(BuildContext context) {
    final b = widget.brand;
    final dark = b != OriwaBrand.captain;
    final top = b.background;
    final bottom = Color.lerp(top, dark ? Colors.black : Colors.white, .18)!;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [top, bottom])),
        child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Center(child: OriwaLogo(brand: b, size: 64, onDark: dark)),
                const SizedBox(height: 14),
                Text(widget.tagline, textAlign: TextAlign.center,
                    style: TextStyle(color: dark ? const Color(0xFFBFE0D1) : kBrand, fontWeight: FontWeight.w600)),
                const SizedBox(height: 28),
                Card(
                  elevation: 6,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  child: Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Text(_creating ? 'Create your account' : 'Sign in',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                      const SizedBox(height: 14),
                      TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                          autofillHints: const [AutofillHints.email],
                          decoration: const InputDecoration(labelText: 'Email', border: OutlineInputBorder())),
                      const SizedBox(height: 10),
                      TextField(controller: _password, obscureText: !_show,
                          decoration: InputDecoration(labelText: 'Password', border: const OutlineInputBorder(),
                              suffixIcon: IconButton(icon: Icon(_show ? Icons.visibility_off : Icons.visibility),
                                  onPressed: () => setState(() => _show = !_show))),
                          onSubmitted: (_) => _submit()),
                      CheckboxListTile(
                        value: _remember, dense: true, contentPadding: EdgeInsets.zero, activeColor: kBrand,
                        controlAffinity: ListTileControlAffinity.leading,
                        title: const Text('Remember my email and password'),
                        onChanged: (v) => setState(() => _remember = v ?? true),
                      ),
                      if (_creating) Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Row(children: [
                          Checkbox(value: _agreed, activeColor: kBrand, onChanged: (v) => setState(() => _agreed = v ?? false)),
                          Expanded(child: GestureDetector(
                            onTap: _showTerms,
                            child: const Text.rich(TextSpan(text: 'I agree to the Oriwa ', children: [
                              TextSpan(text: 'Terms and Privacy Policy',
                                  style: TextStyle(color: kBrand2, fontWeight: FontWeight.w700, decoration: TextDecoration.underline)),
                            ])),
                          )),
                        ]),
                      ),
                      if (_message != null) Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: Text(_message!, style: const TextStyle(color: kBrand2, fontWeight: FontWeight.w600)),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(15),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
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
      )),
    );
  }
}
