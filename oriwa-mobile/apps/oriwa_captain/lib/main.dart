import 'dart:async';
import 'package:flutter/material.dart';
import 'package:oriwa_core/oriwa_core.dart';

Future<void> main() async {
  await initOriwa();
  runApp(const OriwaCaptainApp());
}

class OriwaCaptainApp extends StatelessWidget {
  const OriwaCaptainApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Captain',
        debugShowCheckedModeBanner: false,
        theme: oriwaTheme(),
        home: const OriwaAuthGate(
          appName: 'Oriwa Captain',
          tagline: 'Drive with Oriwa in Bushenyi–Ishaka.',
          child: CaptainBoot(),
        ),
      );
}

class CaptainBoot extends StatefulWidget {
  const CaptainBoot({super.key});
  @override
  State<CaptainBoot> createState() => _CaptainBootState();
}

class _CaptainBootState extends State<CaptainBoot> {
  final api = OriwaApi();
  CaptainProfile? me;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final c = await api.myCaptain();
      if (mounted) setState(() { me = c; loading = false; });
    } catch (_) {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (me == null) return RegisterCaptain(onDone: _load);
    return CaptainHome(captainId: me!.id);
  }
}

/// Driver onboarding: the KYC details Oriwa Host verifies before approval.
class RegisterCaptain extends StatefulWidget {
  const RegisterCaptain({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<RegisterCaptain> createState() => _RegisterCaptainState();
}

class _RegisterCaptainState extends State<RegisterCaptain> {
  final api = OriwaApi();
  final f = <String, TextEditingController>{
    for (final k in ['name', 'phone', 'plate', 'helmet', 'nin', 'stage', 'c1name', 'c1phone', 'c2name', 'c2phone'])
      k: TextEditingController(),
  };
  String product = 'boda';
  String permit = 'A';
  bool busy = false;
  String? error;

  Future<void> _submit() async {
    final missing = f.entries.where((e) => e.value.text.trim().isEmpty).map((e) => e.key).toList();
    if (missing.isNotEmpty) { setState(() => error = 'Please fill in every field.'); return; }
    setState(() { busy = true; error = null; });
    try {
      await api.registerCaptain(
        name: f['name']!.text.trim(), phone: f['phone']!.text.trim(), product: product,
        plate: f['plate']!.text.trim(), helmet: f['helmet']!.text.trim(), nin: f['nin']!.text.trim(),
        permitClass: permit, stage: f['stage']!.text.trim(),
        emergencyContacts: [
          {'name': f['c1name']!.text.trim(), 'phone': f['c1phone']!.text.trim()},
          {'name': f['c2name']!.text.trim(), 'phone': f['c2phone']!.text.trim()},
        ],
      );
      widget.onDone();
    } on OriwaException catch (e) {
      setState(() { error = e.message; busy = false; });
    }
  }

  Widget _field(String key, String label, {TextInputType? kb, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(controller: f[key], keyboardType: kb,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder())),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Become an Oriwa Captain'), backgroundColor: kBrand, foregroundColor: Colors.white,
            actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')]),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          const Text('Oriwa Host checks these details before you can go online.', style: TextStyle(fontSize: 15)),
          const SizedBox(height: 14),
          _field('name', 'Full name'),
          _field('phone', 'Phone (mobile money)', kb: TextInputType.phone, hint: '0772 123456'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'boda', label: Text('Boda'), icon: Icon(Icons.two_wheeler)),
              ButtonSegment(value: 'car', label: Text('Car'), icon: Icon(Icons.directions_car)),
            ],
            selected: {product},
            onSelectionChanged: (s) => setState(() { product = s.first; permit = product == 'boda' ? 'A' : 'B'; }),
          )),
          _field('plate', 'Number plate', hint: 'UFR 221K'),
          _field('helmet', product == 'boda' ? 'Helmet / stage ID number' : 'Driver ID badge', hint: 'ISH-012'),
          _field('nin', 'National ID number (NIN)'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: DropdownButtonFormField<String>(
            value: permit,
            decoration: const InputDecoration(labelText: 'Driving permit class', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'A', child: Text('Class A (motorcycle)')),
              DropdownMenuItem(value: 'B', child: Text('Class B (car)')),
            ],
            onChanged: (v) => setState(() => permit = v ?? permit),
          )),
          _field('stage', 'Stage / park', hint: 'Ishaka Taxi Park'),
          const SizedBox(height: 6),
          const Text('Emergency contacts', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          _field('c1name', 'Contact 1 name'), _field('c1phone', 'Contact 1 phone', kb: TextInputType.phone),
          _field('c2name', 'Contact 2 name'), _field('c2phone', 'Contact 2 phone', kb: TextInputType.phone),
          if (error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(error!, style: const TextStyle(color: kBad))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
              onPressed: busy ? null : _submit, child: Text(busy ? 'Sending…' : 'Submit for verification')),
        ]),
      );
}

class CaptainHome extends StatefulWidget {
  const CaptainHome({super.key, required this.captainId});
  final String captainId;
  @override
  State<CaptainHome> createState() => _CaptainHomeState();
}

class _CaptainHomeState extends State<CaptainHome> {
  final api = OriwaApi();
  CaptainProfile? me;
  CaptainPrivate? priv;
  List<Trip> offers = [];
  List<Trip> active = [];
  final _subs = <StreamSubscription>[];
  Timer? _gps, _tick;
  DateTime _lastNudge = DateTime.fromMillisecondsSinceEpoch(0);
  bool jacket = false, helmet = false, spare = false, busy = false;

  @override
  void initState() {
    super.initState();
    _subs.add(api.watchCaptain(widget.captainId).listen((c) {
      if (!mounted) return;
      setState(() => me = c);
      _syncGps();
    }));
    _subs.add(api.watchCaptainPrivate(widget.captainId).listen((p) { if (mounted) setState(() => priv = p); }));
    _subs.add(api.watchOffers(widget.captainId).listen((o) { if (mounted) setState(() => offers = o); }));
    _subs.add(api.watchCaptainTrips(widget.captainId).listen((t) { if (mounted) setState(() => active = t); }));
    // Redraw the offer countdown, and nudge rotation when an offer runs out.
    _tick = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!mounted) return;
      final now = DateTime.now();
      final stale = offers.any((o) => o.offerExpiresAt != null && o.offerExpiresAt!.isBefore(now));
      if (stale && now.difference(_lastNudge).inSeconds >= 4) {
        _lastNudge = now;
        api.expireOffers();
      }
      if (offers.isNotEmpty) setState(() {});
    });
  }

  /// Share GPS every 5 s while online or on a trip.
  void _syncGps() {
    final on = me != null && (me!.online || me!.onTrip);
    if (on && _gps == null) {
      _gps = Timer.periodic(const Duration(seconds: 5), (_) async {
        final p = await currentLatLng();
        if (p != null) { try { await api.updateLocation(p.lat, p.lng); } catch (_) {} }
      });
    } else if (!on) {
      _gps?.cancel();
      _gps = null;
    }
  }

  Trip? get _offer {
    final now = DateTime.now();
    for (final o in offers) {
      if (o.offerExpiresAt == null || o.offerExpiresAt!.isAfter(now)) return o;
    }
    return null;
  }

  Future<void> _run(Future<void> Function() f, [String? done]) async {
    setState(() => busy = true);
    try {
      await f();
      if (done != null) _snack(done);
    } on OriwaException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _goOnline() => _run(() async {
        final p = await currentLatLng();
        if (p == null) throw OriwaException('Turn on location so riders can find you.');
        await api.setStatus('online', lat: p.lat, lng: p.lng);
      }, "You're online");

  Future<void> _topUp() async {
    final r = await _askTopUp(context, priv?.phone);
    if (r == null) return;
    await _run(() async => _snack(await api.topUp(r.amount, r.network, r.phone)));
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    _gps?.cancel(); _tick?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = me;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kBrand, foregroundColor: Colors.white,
        title: Text(c == null ? 'Oriwa Captain' : c.name),
        actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')],
      ),
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : ListView(padding: const EdgeInsets.all(16), children: [
              _statusCard(c),
              const SizedBox(height: 12),
              _walletCard(),
              const SizedBox(height: 12),
              if (active.isNotEmpty) _activeCard(active.first)
              else if (_offer != null) _offerCard(_offer!)
              else if (!c.approved) _kycCard(c)
              else if (!c.online) _safetyCard()
              else _waitingCard(),
            ]),
    );
  }

  Widget _card({required Widget child, Color? border}) => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
            border: Border.all(color: border ?? const Color(0xFFE1E6DF), width: border == null ? 1 : 2)),
        child: child,
      );

  Widget _statusCard(CaptainProfile c) {
    final color = c.onTrip ? kAccent : c.online ? kGood : Colors.black38;
    final label = c.onTrip ? 'On a trip' : c.online ? 'Online' : 'Offline';
    return _card(child: Row(children: [
      CircleAvatar(radius: 7, backgroundColor: color),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text('${c.product} · ${c.plate ?? ''}${c.helmet != null ? ' · ${c.helmet}' : ''} · ★ ${c.rating.toStringAsFixed(1)}',
            style: const TextStyle(color: Colors.black54)),
      ])),
      if (c.online && active.isEmpty)
        OutlinedButton(onPressed: busy ? null : () => _run(() => api.setStatus('offline'), "You're offline"), child: const Text('Go offline')),
    ]));
  }

  Widget _walletCard() {
    final w = priv?.wallet ?? 0;
    return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('WALLET FLOAT', style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: Colors.black54)),
          Text(formatUgx(w), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
        ])),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk),
            onPressed: busy ? null : _topUp, child: const Text('Top up')),
      ]),
      if (w < kWalletMinCash) const Padding(
        padding: EdgeInsets.only(top: 8),
        child: Text('Below UGX 5,000 — you get mobile-money rides only. Top up to take cash rides.',
            style: TextStyle(color: kWarn, fontWeight: FontWeight.w600)),
      ),
    ]));
  }

  Widget _kycCard(CaptainProfile c) => _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(c.kyc == 'rejected' ? 'Verification declined' : 'Waiting for verification',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        Text(c.kyc == 'rejected'
            ? 'Oriwa Host could not verify your details. Visit the Oriwa office in Ishaka with your National ID and permit.'
            : 'Oriwa Host is checking your National ID, permit and stage registration. This screen updates by itself once you are approved.',
            style: const TextStyle(color: Colors.black54)),
      ]));

  Widget _safetyCard() {
    final done = priv?.safetyDoneToday ?? false;
    Widget tick(String label, bool v, ValueChanged<bool> on) =>
        CheckboxListTile(value: v || done, onChanged: done ? null : (x) => on(x ?? false), title: Text(label),
            controlAffinity: ListTileControlAffinity.leading, contentPadding: EdgeInsets.zero, activeColor: kBrand);
    return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(done ? 'Safety check done for today' : 'Daily safety check', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      tick('Reflective jacket on', jacket, (v) => setState(() => jacket = v)),
      tick('Primary helmet secure', helmet, (v) => setState(() => helmet = v)),
      tick('Spare passenger helmet', spare, (v) => setState(() => spare = v)),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: done ? kBrand : kAccent, foregroundColor: done ? Colors.white : kAccentInk,
            padding: const EdgeInsets.all(16)),
        onPressed: busy ? null : done ? _goOnline
            : (jacket && helmet && spare) ? () => _run(() => api.safetyCheck(jacket: jacket, helmet: helmet, spareHelmet: spare), 'Safety check saved')
            : null,
        child: Text(done ? 'Go online' : 'Confirm safety check'),
      )),
    ]));
  }

  Widget _waitingCard() => _card(child: const Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text("You're online", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        SizedBox(height: 6),
        Text('Waiting for the next nearby request… Stay near Ishaka Town, KIU or Bushenyi Town for more trips.',
            style: TextStyle(color: Colors.black54)),
        SizedBox(height: 12),
        LinearProgressIndicator(color: kBrand),
      ]));

  Widget _offerCard(Trip t) {
    final left = t.offerExpiresAt == null ? 12.0 : t.offerExpiresAt!.difference(DateTime.now()).inMilliseconds / 1000.0;
    return _card(border: kAccent, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text('New ${t.product} request', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        Text(formatUgx(t.fare), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kBrand)),
      ]),
      const SizedBox(height: 4),
      Text('${t.km.toStringAsFixed(1)} km · ~${t.minutes} min · ${t.paymentMethod.label}${t.surge > 1 ? ' · surge ${t.surge}×' : ''}',
          style: const TextStyle(color: Colors.black54)),
      const SizedBox(height: 10),
      _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
      _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off'),
      const SizedBox(height: 10),
      ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(
          value: (left / 12).clamp(0.0, 1.0), color: kAccent, backgroundColor: const Color(0xFFE9EDE8), minHeight: 6)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: busy ? null : () => _run(() => api.declineTrip(t.id)), child: const Text('Decline'))),
        const SizedBox(width: 10),
        Expanded(flex: 2, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(14)),
          onPressed: busy ? null : () => _run(() => api.acceptTrip(t.id), 'Accepted — head to the pickup'),
          child: const Text('Accept'),
        )),
      ]),
    ]));
  }

  Widget _activeCard(Trip t) {
    final (title, action, next) = switch (t.status) {
      TripStatus.accepted => ('Driving to pickup', "I've arrived", TripStatus.arrived),
      TripStatus.arrived => ('At pickup — ${t.riderName}', 'Start trip', TripStatus.inProgress),
      _ => ('Trip in progress', 'Complete trip', TripStatus.completed),
    };
    return _card(border: kBrand, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('${t.riderName} · ${formatUgx(t.fare)} · ${t.paymentMethod.label}', style: const TextStyle(color: Colors.black54)),
      const SizedBox(height: 10),
      t.status == TripStatus.inProgress
          ? _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off')
          : _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
      if (t.paymentMethod == PaymentMethod.cash && t.status == TripStatus.inProgress) const Padding(
        padding: EdgeInsets.only(top: 6),
        child: Text('Collect the fare in cash. 12% commission comes off your float.', style: TextStyle(color: Colors.black54)),
      ),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
        onPressed: busy ? null : () => _run(() => api.advanceTrip(t.id, next),
            next == TripStatus.completed ? 'Trip complete · ${formatUgx(t.fare)}' : null),
        child: Text(action),
      )),
      if (t.status != TripStatus.inProgress) TextButton(
        onPressed: busy ? null : () => _run(() => api.cancelTrip(t.id, 'captain cancelled'), 'Trip cancelled'),
        child: const Text('Cancel trip', style: TextStyle(color: kBad)),
      ),
    ]));
  }

  Widget _place(IconData icon, Color color, String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [
          Icon(icon, color: color, size: 18), const SizedBox(width: 8),
          Text('$label: ', style: const TextStyle(color: Colors.black54)),
          Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
        ]),
      );
}

Future<({int amount, String network, String phone})?> _askTopUp(BuildContext context, String? phone) {
  final amount = TextEditingController(text: '5000');
  final ph = TextEditingController(text: phone ?? '');
  var network = 'MTN';
  return showDialog<({int amount, String network, String phone})>(context: context, builder: (ctx) => StatefulBuilder(
    builder: (ctx, set) => AlertDialog(
      title: const Text('Top up your float'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Amount (UGX)')),
        TextField(controller: ph, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile money number', hintText: '0772 123456')),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          segments: const [ButtonSegment(value: 'MTN', label: Text('MTN MoMo')), ButtonSegment(value: 'AIRTEL', label: Text('Airtel'))],
          selected: {network}, onSelectionChanged: (s) => set(() => network = s.first),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () {
          final a = int.tryParse(amount.text.replaceAll(',', '').trim());
          if (a == null) return;
          Navigator.pop(ctx, (amount: a, network: network, phone: ph.text.trim()));
        }, child: const Text('Send prompt')),
      ],
    ),
  ));
}
