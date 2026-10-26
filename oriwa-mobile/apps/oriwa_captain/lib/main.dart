import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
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
          brand: OriwaBrand.captain,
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

// ======================================================================
// Registration (details) — photos follow on the home screen
// ======================================================================
class RegisterCaptain extends StatefulWidget {
  const RegisterCaptain({super.key, required this.onDone});
  final VoidCallback onDone;
  @override
  State<RegisterCaptain> createState() => _RegisterCaptainState();
}

class _RegisterCaptainState extends State<RegisterCaptain> {
  final api = OriwaApi();
  final f = <String, TextEditingController>{
    for (final k in ['name', 'phone', 'plate', 'helmet', 'nin', 'stage']) k: TextEditingController(),
  };
  final contacts = <({TextEditingController name, TextEditingController phone})>[
    (name: TextEditingController(), phone: TextEditingController()),
    (name: TextEditingController(), phone: TextEditingController()),
  ];
  String product = 'boda';
  String permit = 'A';
  bool busy = false;
  String? error;

  Future<void> _submit() async {
    final missing = f.values.any((c) => c.text.trim().isEmpty);
    final filled = contacts.where((c) => c.name.text.trim().isNotEmpty && c.phone.text.trim().isNotEmpty).toList();
    if (missing) { setState(() => error = 'Please fill in every field.'); return; }
    if (filled.length < 2) { setState(() => error = 'Add at least two emergency contacts with a name and phone number.'); return; }
    setState(() { busy = true; error = null; });
    try {
      await api.registerCaptain(
        name: f['name']!.text.trim(), phone: f['phone']!.text.trim(), product: product,
        plate: f['plate']!.text.trim(), helmet: f['helmet']!.text.trim(), nin: f['nin']!.text.trim(),
        permitClass: permit, stage: f['stage']!.text.trim(),
        emergencyContacts: [for (final c in filled) {'name': c.name.text.trim(), 'phone': c.phone.text.trim()}],
      );
      widget.onDone();
    } on OriwaException catch (e) {
      setState(() { error = e.message; busy = false; });
    }
  }

  Widget _field(TextEditingController c, String label, {TextInputType? kb, String? hint}) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: TextField(controller: c, keyboardType: kb,
            decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder())),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Become an Oriwa Captain'), backgroundColor: kBrand, foregroundColor: Colors.white,
            actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')]),
        body: ListView(padding: const EdgeInsets.all(18), children: [
          const Text('Step 1 of 2 — your details. Next you\'ll add photos of your licence, National ID and vehicle.',
              style: TextStyle(fontSize: 15)),
          const SizedBox(height: 14),
          _field(f['name']!, 'Full name'),
          _field(f['phone']!, 'Phone (mobile money)', kb: TextInputType.phone, hint: '0772 123456'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'boda', label: Text('Boda'), icon: Icon(Icons.two_wheeler)),
              ButtonSegment(value: 'car', label: Text('Car'), icon: Icon(Icons.directions_car)),
            ],
            selected: {product},
            onSelectionChanged: (s) => setState(() { product = s.first; permit = product == 'boda' ? 'A' : 'B'; }),
          )),
          _field(f['plate']!, 'Number plate', hint: 'UFR 221K'),
          _field(f['helmet']!, product == 'boda' ? 'Helmet / stage ID number' : 'Driver ID badge', hint: 'ISH-012'),
          _field(f['nin']!, 'National ID number (NIN)'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: DropdownButtonFormField<String>(
            value: permit,
            decoration: const InputDecoration(labelText: 'Driving permit class', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'A', child: Text('Class A (motorcycle)')),
              DropdownMenuItem(value: 'B', child: Text('Class B (car)')),
            ],
            onChanged: (v) => setState(() => permit = v ?? permit),
          )),
          _field(f['stage']!, 'Stage / park', hint: 'Ishaka Taxi Park'),
          const SizedBox(height: 6),
          const Text('Emergency contacts (at least two)', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 8),
          for (var i = 0; i < contacts.length; i++) Row(children: [
            Expanded(child: _field(contacts[i].name, 'Contact ${i + 1} name')),
            const SizedBox(width: 8),
            Expanded(child: _field(contacts[i].phone, 'Phone', kb: TextInputType.phone)),
            if (i >= 2) IconButton(
              icon: const Icon(Icons.close), tooltip: 'Remove',
              onPressed: () => setState(() => contacts.removeAt(i)),
            ),
          ]),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () => setState(() => contacts.add((name: TextEditingController(), phone: TextEditingController()))),
            icon: const Icon(Icons.add), label: const Text('Add another contact'),
          )),
          if (error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(error!, style: const TextStyle(color: kBad))),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
              onPressed: busy ? null : _submit, child: Text(busy ? 'Saving…' : 'Next: add photos')),
        ]),
      );
}

// ======================================================================
// Home
// ======================================================================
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
  Map<DocType, String> docs = {};
  List<Trip> offers = [];
  List<Trip> active = [];
  int openCount = 0;
  List<({String id, String title, String? body})> banners = const [];
  final _subs = <StreamSubscription>[];
  Timer? _gps, _tick, _board;
  DateTime _lastNudge = DateTime.fromMillisecondsSinceEpoch(0);
  bool jacket = false, helmet = false, spare = false, busy = false;
  DocType? uploading;

  @override
  void initState() {
    super.initState();
    _subs.add(api.watchCaptain(widget.captainId).listen((c) {
      if (!mounted) return;
      setState(() => me = c);
      _syncTimers();
    }));
    _subs.add(api.watchCaptainPrivate(widget.captainId).listen((p) { if (mounted) setState(() => priv = p); }));
    _subs.add(api.watchOffers(widget.captainId).listen((o) { if (mounted) setState(() => offers = o); }));
    _subs.add(api.watchCaptainTrips(widget.captainId).listen((t) { if (mounted) setState(() => active = t); }));
    _loadDocs();
    _loadBanners();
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

  Future<void> _loadDocs() async {
    try {
      final d = await api.myDocuments(widget.captainId);
      if (mounted) setState(() => docs = d);
    } catch (_) {}
  }

  Future<void> _loadBanners() async {
    try {
      final c = await api.appConfig('captain');
      if (mounted) setState(() => banners = c.announcements);
    } catch (_) {}
  }

  bool get _idle => me != null && me!.online && active.isEmpty && _offer == null;

  /// GPS every 5 s while online/on a trip; open-board count every 8 s while idle.
  void _syncTimers() {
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
    if (me != null && me!.online && _board == null) {
      _refreshBoardCount();
      _board = Timer.periodic(const Duration(seconds: 8), (_) => _refreshBoardCount());
    } else if (me == null || !me!.online) {
      _board?.cancel();
      _board = null;
      openCount = 0;
    }
  }

  Future<void> _refreshBoardCount() async {
    if (!_idle) return;
    try {
      final list = await api.openTrips();
      if (mounted) setState(() => openCount = list.length);
    } catch (_) {}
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

  Future<void> _addPhoto(DocType type) async {
    final source = await showModalBottomSheet<ImageSource>(context: context, builder: (ctx) => SafeArea(child: Wrap(children: [
      ListTile(leading: const Icon(Icons.photo_camera), title: const Text('Take a photo'), onTap: () => Navigator.pop(ctx, ImageSource.camera)),
      ListTile(leading: const Icon(Icons.photo_library), title: const Text('Choose from gallery'), onTap: () => Navigator.pop(ctx, ImageSource.gallery)),
    ])));
    if (source == null) return;
    final x = await ImagePicker().pickImage(source: source, maxWidth: 1600, imageQuality: 80);
    if (x == null) return;
    setState(() => uploading = type);
    try {
      final bytes = await x.readAsBytes();
      await api.uploadDocument(widget.captainId, type, bytes);
      await _loadDocs();
      _snack('${type.label} saved');
    } on OriwaException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => uploading = null);
    }
  }

  Future<void> _openBoard() async {
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => OpenRequestsPage(api: api)));
    _refreshBoardCount();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    _gps?.cancel(); _tick?.cancel(); _board?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = me;
    final missingDocs = DocType.values.where((d) => !docs.containsKey(d)).toList();
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kBrand, foregroundColor: Colors.white,
        titleSpacing: 8,
        title: Row(children: [
          const OriwaMark(brand: OriwaBrand.captain, size: 34),
          const SizedBox(width: 8),
          Expanded(child: Text(c == null ? 'Oriwa Captain' : c.name, overflow: TextOverflow.ellipsis)),
        ]),
        actions: [
          IconButton(icon: const Icon(Icons.support_agent), tooltip: 'Help & Support',
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpPage(app: 'captain')))),
          IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out'),
        ],
      ),
      body: c == null
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: () async { await _loadDocs(); await _loadBanners(); await _refreshBoardCount(); },
              child: ListView(padding: const EdgeInsets.all(16), children: [
                for (final b in banners) Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(14),
                      gradient: const LinearGradient(colors: [Color(0xFFFFF1D6), Color(0xFFFFD68A)])),
                  child: Row(children: [
                    const Icon(Icons.campaign, color: kAccentInk),
                    const SizedBox(width: 10),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(b.title, style: const TextStyle(fontWeight: FontWeight.w800, color: kAccentInk)),
                      if (b.body != null) Text(b.body!, style: const TextStyle(color: kAccentInk)),
                    ])),
                  ]),
                ),
                _statusCard(c),
                const SizedBox(height: 12),
                if (active.isNotEmpty) _activeCard(active.first)
                else if (_offer != null) _offerCard(_offer!)
                else if (missingDocs.isNotEmpty) _documentsCard(missingDocs, approved: c.approved)
                else if (!c.approved) _kycCard(c)
                else if (!c.online) _safetyCard()
                else _waitingCard(),
                const SizedBox(height: 12),
                _walletCard(),
                if (missingDocs.isEmpty && c.approved) ...[
                  const SizedBox(height: 12),
                  _documentsSummary(),
                ],
              ]),
            ),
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

  // ---------------------------------------------------------------- documents
  Widget _documentsCard(List<DocType> missing, {required bool approved}) => _card(
        border: approved ? null : kAccent,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(approved ? 'Add your documents' : 'Step 2 of 2 — photos',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(approved
              ? 'Oriwa Host now keeps these on file for every captain. Please add the missing ones.'
              : 'Oriwa Host checks these before approving you. Use clear, well-lit photos.',
              style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 10),
          for (final d in DocType.values) _docTile(d),
          if (missing.isEmpty) const Padding(
            padding: EdgeInsets.only(top: 8),
            child: Text('All photos added — waiting for Oriwa Host.', style: TextStyle(color: kGood, fontWeight: FontWeight.w700)),
          ),
        ]),
      );

  Widget _docTile(DocType d) {
    final has = docs.containsKey(d);
    final isUploading = uploading == d;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: CircleAvatar(
        backgroundColor: has ? kGood : const Color(0xFFE9EDE8),
        child: Icon(has ? Icons.check : Icons.photo_camera_outlined, color: has ? Colors.white : kBrand),
      ),
      title: Text(d.label, style: const TextStyle(fontWeight: FontWeight.w700)),
      subtitle: Text(has ? 'Added' : d.hint),
      trailing: isUploading
          ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
          : TextButton(onPressed: uploading != null ? null : () => _addPhoto(d), child: Text(has ? 'Retake' : 'Add')),
    );
  }

  Widget _documentsSummary() => _card(child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('My documents', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: const Text('Licence, National ID and vehicle photos on file'),
        children: [for (final d in DocType.values) _docTile(d)],
      ));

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
            ? 'Oriwa Host could not verify your details. Retake any unclear photo below, or visit the Oriwa office in Ishaka.'
            : 'Oriwa Host is checking your details and photos. This screen updates by itself once you are approved.',
            style: const TextStyle(color: Colors.black54)),
        if (c.kyc == 'rejected') ...[const SizedBox(height: 8), for (final d in DocType.values) _docTile(d)],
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

  Widget _waitingCard() => _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text("You're online", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        const SizedBox(height: 6),
        const Text('You\'re in the queue — the captain who has waited longest gets the next nearby request.',
            style: TextStyle(color: Colors.black54)),
        const SizedBox(height: 12),
        const LinearProgressIndicator(color: kBrand),
        const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: OutlinedButton.icon(
          style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14)),
          onPressed: _openBoard,
          icon: const Icon(Icons.list_alt),
          label: Text(openCount == 0 ? 'Open requests' : 'Open requests ($openCount waiting)'),
        )),
      ]));

  Widget _offerCard(Trip t) {
    final left = t.offerExpiresAt == null ? 12.0 : t.offerExpiresAt!.difference(DateTime.now()).inMilliseconds / 1000.0;
    return _card(border: kAccent, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(t.isDelivery ? 'New parcel delivery' : 'New ${t.product} request',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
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
      const SizedBox(height: 6),
      const Text('Declining or letting it run out moves you to the back of the queue.', style: TextStyle(color: Colors.black54, fontSize: 12)),
      const SizedBox(height: 10),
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
      if (t.isDelivery) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
          'Parcel for ${t.recipientName ?? '—'} · ${t.recipientPhone ?? ''}${t.parcelNote != null ? ' · ${t.parcelNote}' : ''}',
          style: const TextStyle(fontWeight: FontWeight.w700))),
      const SizedBox(height: 10),
      t.status == TripStatus.inProgress
          ? _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off')
          : _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
      if (t.paymentMethod == PaymentMethod.cash && t.status == TripStatus.inProgress) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(t.discount > 0
            ? 'Collect ${formatUgx(t.payable)} in cash — the rider used promo ${t.promoCode ?? ''}. '
              'Oriwa adds the ${formatUgx(t.discount)} discount to your float; 12% commission comes off it.'
            : 'Collect the fare in cash. 12% commission comes off your float.',
            style: const TextStyle(color: Colors.black54)),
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
}

Widget _place(IconData icon, Color color, String label, String value) => Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        Icon(icon, color: color, size: 18), const SizedBox(width: 8),
        Text('$label: ', style: const TextStyle(color: Colors.black54)),
        Expanded(child: Text(value, style: const TextStyle(fontWeight: FontWeight.w700), overflow: TextOverflow.ellipsis)),
      ]),
    );

// ======================================================================
// Open requests board — pick a waiting passenger from anywhere
// ======================================================================
class OpenRequestsPage extends StatefulWidget {
  const OpenRequestsPage({super.key, required this.api});
  final OriwaApi api;
  @override
  State<OpenRequestsPage> createState() => _OpenRequestsPageState();
}

class _OpenRequestsPageState extends State<OpenRequestsPage> {
  List<OpenTrip>? trips;
  String? error;
  String? picking;
  Timer? _poll;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _load());
  }

  Future<void> _load() async {
    try {
      final t = await widget.api.openTrips();
      if (mounted) setState(() { trips = t; error = null; });
    } on OriwaException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = "Can't reach Oriwa right now — check your connection.");
    }
  }

  Future<void> _pick(OpenTrip t) async {
    setState(() => picking = t.id);
    try {
      await widget.api.claimTrip(t.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Passenger picked — head to the pickup')));
      Navigator.of(context).pop();
    } on OriwaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      _load();
    } finally {
      if (mounted) setState(() => picking = null);
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Open requests'), backgroundColor: kBrand, foregroundColor: Colors.white),
        body: RefreshIndicator(
          onRefresh: _load,
          child: trips == null
              ? ListView(children: [Padding(padding: const EdgeInsets.all(40),
                  child: Center(child: error != null ? Text(error!) : const CircularProgressIndicator()))])
              : trips!.isEmpty
                  ? ListView(padding: const EdgeInsets.all(24), children: const [
                      Icon(Icons.inbox_outlined, size: 48, color: Colors.black26),
                      SizedBox(height: 10),
                      Text('No passengers waiting right now.', textAlign: TextAlign.center, style: TextStyle(fontWeight: FontWeight.w700)),
                      SizedBox(height: 4),
                      Text('Requests nobody nearby has taken show up here — from anywhere in Bushenyi–Ishaka.',
                          textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
                    ])
                  : ListView.separated(
                      padding: const EdgeInsets.all(14),
                      itemCount: trips!.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        final t = trips![i];
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE1E6DF))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text('${t.kind == 'delivery' ? 'Parcel · ' : ''}${t.awayLabel}${t.zone != null ? ' · ${t.zone}' : ''}',
                                  style: const TextStyle(fontWeight: FontWeight.w800))),
                              Text(formatUgx(t.fare), style: const TextStyle(fontWeight: FontWeight.w800, color: kBrand, fontSize: 16)),
                            ]),
                            const SizedBox(height: 2),
                            Text('${(t.distanceM / 1000).toStringAsFixed(1)} km trip · ${t.paymentMethod.label} · ${t.waitingLabel}',
                                style: const TextStyle(color: Colors.black54)),
                            const SizedBox(height: 6),
                            _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
                            _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off'),
                            const SizedBox(height: 10),
                            SizedBox(width: double.infinity, child: FilledButton(
                              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(13)),
                              onPressed: picking != null ? null : () => _pick(t),
                              child: Text(picking == t.id ? 'Picking…' : 'Pick this passenger'),
                            )),
                          ]),
                        );
                      },
                    ),
        ),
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
