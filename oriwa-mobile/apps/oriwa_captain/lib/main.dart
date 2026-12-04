import 'dart:async';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:oriwa_core/oriwa_core.dart';

import 'alert.dart';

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
  String product = 'boda';   // boda | car | truck
  String truckClass = 'small_truck';
  String permit = 'A';
  final make = TextEditingController(), model = TextEditingController(),
      color = TextEditingController(), capacity = TextEditingController();
  bool busy = false;
  String? error;
  List<Stage> stages = const [];
  String? stageId; // id from Host's list; '' = "not listed" (typed by hand); null = not chosen yet
  bool get _pickedStage => stageId != null && stageId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    api.appConfig('captain').then((c) { if (mounted) setState(() => stages = c.stages); }).catchError((_) {});
  }

  Future<void> _submit() async {
    if (stages.isNotEmpty && stageId == null) { setState(() => error = 'Choose your stage.'); return; }
    if (_pickedStage) f['stage']!.text = stages.firstWhere((g) => g.id == stageId).name;
    final missing = f.values.any((c) => c.text.trim().isEmpty);
    final filled = contacts.where((c) => c.name.text.trim().isNotEmpty && c.phone.text.trim().isNotEmpty).toList();
    if (missing) { setState(() => error = 'Please fill in every field.'); return; }
    if (filled.length < 2) { setState(() => error = 'Add at least two emergency contacts with a name and phone number.'); return; }
    if (product != 'boda' && (make.text.trim().isEmpty || model.text.trim().isEmpty)) {
      setState(() => error = 'Add your vehicle make and model.'); return;
    }
    setState(() { busy = true; error = null; });
    try {
      await api.registerCaptain(
        name: f['name']!.text.trim(), phone: f['phone']!.text.trim(), product: product == 'boda' ? 'boda' : 'car',
        plate: f['plate']!.text.trim(), helmet: f['helmet']!.text.trim(), nin: f['nin']!.text.trim(),
        permitClass: permit, stage: f['stage']!.text.trim(),
        emergencyContacts: [for (final c in filled) {'name': c.name.text.trim(), 'phone': c.phone.text.trim()}],
      );
      if (_pickedStage) await api.setMyStage(stageId!);
      if (make.text.trim().isNotEmpty && model.text.trim().isNotEmpty) {
        await api.applyClass(code: product == 'truck' ? truckClass : null, make: make.text.trim(), model: model.text.trim(),
            color: color.text.trim().isEmpty ? null : color.text.trim(),
            capacity: capacity.text.trim().isEmpty ? null : capacity.text.trim());
      }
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
          const Text('Step 1 of 2 — your details. Next you\'ll add your profile photo, licence and National ID '
              '(car and truck drivers also add vehicle photos).',
              style: TextStyle(fontSize: 15)),
          const SizedBox(height: 14),
          _field(f['name']!, 'Full name'),
          _field(f['phone']!, 'Phone (mobile money)', kb: TextInputType.phone, hint: '0772 123456'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'boda', label: Text('Boda rider'), icon: Icon(Icons.two_wheeler)),
              ButtonSegment(value: 'car', label: Text('Car driver'), icon: Icon(Icons.directions_car)),
              ButtonSegment(value: 'truck', label: Text('Truck'), icon: Icon(Icons.local_shipping)),
            ],
            selected: {product},
            onSelectionChanged: (s) => setState(() {
              product = s.first;
              permit = product == 'boda' ? 'A' : product == 'car' ? 'B' : 'CM';
            }),
          )),
          if (product == 'truck') Padding(padding: const EdgeInsets.only(bottom: 10), child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'small_truck', label: Text('Small truck')),
              ButtonSegment(value: 'big_truck', label: Text('Big truck')),
            ],
            selected: {truckClass},
            onSelectionChanged: (s) => setState(() { truckClass = s.first; permit = truckClass == 'big_truck' ? 'CH' : 'CM'; }),
          )),
          if (product != 'boda') ...[
            Row(children: [
              Expanded(child: _field(make, 'Make', hint: product == 'truck' ? 'Isuzu' : 'Toyota')),
              const SizedBox(width: 8),
              Expanded(child: _field(model, 'Model', hint: product == 'truck' ? 'Elf' : 'Premio')),
            ]),
            Row(children: [
              Expanded(child: _field(color, 'Colour', hint: 'White')),
              const SizedBox(width: 8),
              Expanded(child: _field(capacity, product == 'truck' ? 'Load capacity' : 'Seats', hint: product == 'truck' ? '3 tonnes' : '4 seats')),
            ]),
            if (product == 'truck') const Padding(padding: EdgeInsets.only(bottom: 10), child: Text(
                'Trucks join Oriwa Special. Oriwa Host checks your photos, approves you and sets your grade.',
                style: TextStyle(color: Colors.black54))),
          ],
          _field(f['plate']!, 'Number plate', hint: 'UFR 221K'),
          _field(f['helmet']!, product == 'boda' ? 'Helmet / stage ID number' : 'Driver ID badge', hint: 'ISH-012'),
          _field(f['nin']!, 'National ID number (NIN)'),
          Padding(padding: const EdgeInsets.only(bottom: 10), child: DropdownButtonFormField<String>(
            value: permit,
            decoration: const InputDecoration(labelText: 'Driving permit class', border: OutlineInputBorder()),
            items: const [
              DropdownMenuItem(value: 'A', child: Text('Class A (motorcycle)')),
              DropdownMenuItem(value: 'B', child: Text('Class B (car)')),
              DropdownMenuItem(value: 'C', child: Text('Class C (light truck)')),
              DropdownMenuItem(value: 'CM', child: Text('Class CM (medium truck)')),
              DropdownMenuItem(value: 'CH', child: Text('Class CH (heavy truck)')),
              DropdownMenuItem(value: 'DL', child: Text('Class DL (minibus / van)')),
            ],
            onChanged: (v) => setState(() => permit = v ?? permit),
          )),
          if (stages.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 10), child: DropdownButtonFormField<String>(
            value: stageId,
            hint: const Text('Choose your stage'),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Your stage / park', border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.place, color: kBrand)),
            items: [
              for (final g in stages) DropdownMenuItem(value: g.id,
                  child: Text(g.area == null ? g.name : '${g.name} · ${g.area}', overflow: TextOverflow.ellipsis)),
              const DropdownMenuItem(value: '', child: Text('My stage is not listed')),
            ],
            onChanged: (v) => setState(() { stageId = v; if (v == '') f['stage']!.clear(); }),
          )),
          if (stages.isEmpty || stageId == '')
            _field(f['stage']!, stages.isEmpty ? 'Stage / park' : 'Type your stage name', hint: 'Ishaka Taxi Park'),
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
  List<OpenTrip> openList = const [];
  String? avatarUrl;
  List<({String id, String title, String? body})> banners = const [];
  AppConfig? cfg;
  int offerSeconds = 30, boardRefresh = 30;
  final alert = OfferAlert();
  final _seenOffers = <String>{};
  final mapCtl = OriwaMapController();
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
    _subs.add(api.watchOffers(widget.captainId).listen((o) {
      if (!mounted) return;
      final fresh = o.where((t) => !_seenOffers.contains(t.id)).toList();
      _seenOffers.addAll(o.map((t) => t.id));
      setState(() => offers = o);
      if (fresh.isNotEmpty) alert.ring();   // engine-start sound + vibration
    }));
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
      final photo = d[DocType.profilePhoto];
      if (photo != null) {
        final url = await api.documentUrl(photo);
        if (mounted) setState(() => avatarUrl = url);
      }
    } catch (_) {}
  }

  Future<void> _loadBanners() async {
    try {
      final c = await api.appConfig('captain');
      if (mounted) {
        setState(() { cfg = c; banners = c.announcements; offerSeconds = c.offerSeconds; boardRefresh = c.boardRefreshS; });
      }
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
      _board = Timer.periodic(Duration(seconds: boardRefresh), (_) => _refreshBoardCount());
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
      if (mounted) setState(() { openCount = list.length; openList = list; });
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
    AppConfig? c = cfg;
    try { c = await api.appConfig('captain'); if (mounted) setState(() => cfg = c); } catch (_) {}
    if (!mounted) return;
    if (c == null || c.manualMomo) {
      final need = me == null ? 5000 : (c?.minOnline(me!.product) ?? 5000);
      final r = await askManualPayment(context, c ?? const AppConfig(market: '', deliveriesEnabled: false,
              schedulingEnabled: false, deliveryFee: 0, services: [], announcements: []),
          title: 'Top up your float', suggestedAmount: need < 5000 ? 5000 : need, phone: priv?.phone);
      if (r == null) return;
      await _run(() => api.submitManualPayment(purpose: 'topup', network: r.network, phone: r.phone, txnId: r.txnId, amount: r.amount),
          'Top-up sent to Oriwa for checking. Your float goes up as soon as it is confirmed.');
      return;
    }
    final want = me == null ? 5000 : c.minOnline(me!.product);
    final r = await askPromptPayment(context, title: 'Top up your float',
        suggestedAmount: want < 5000 ? 5000 : want, phone: priv?.phone);
    if (r == null || !mounted) return;
    PaymentStart? started;
    await _run(() async => started = await api.topUp(r.amount, r.network, r.phone));
    if (started == null || !mounted) return;
    final result = await waitForPayment(context, api, started!);
    if (result == 'successful') _snack('Float topped up with ${formatUgx(r.amount)}');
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
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => OpenRequestsPage(api: api,
        refreshSeconds: boardRefresh, me: me, classes: cfg?.classes ?? const [])));
    _refreshBoardCount();
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    for (final s in _subs) { s.cancel(); }
    _gps?.cancel(); _tick?.cancel(); _board?.cancel();
    alert.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = me;
    final needDocs = c == null ? DocType.values : DocType.requiredFor(c.product, vehicleClass: c.vehicleClass);
    final missingDocs = needDocs.where((d) => !docs.containsKey(d)).toList();
    return ExitGuard(appName: 'Oriwa Captain', child: Scaffold(
      appBar: AppBar(
        backgroundColor: kBrand, foregroundColor: Colors.white,
        titleSpacing: 8,
        title: Row(children: [
          avatarUrl == null
              ? const OriwaMark(brand: OriwaBrand.captain, size: 34)
              : CircleAvatar(radius: 18, backgroundColor: kAccent, backgroundImage: NetworkImage(avatarUrl!)),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            c == null ? const Text('Oriwa Captain') : VerifiedName(c.name, verified: c.verified,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: Colors.white), tickSize: 17),
            if (c != null) Text(captainRole(c.product, c.vehicleClass),
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ])),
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
                else if (missingDocs.isNotEmpty) _documentsCard(needDocs, missingDocs, approved: c.approved)
                else if (!c.approved) _kycCard(c)
                else if (!c.online) _safetyCard()
                else _waitingCard(),
                const SizedBox(height: 12),
                _walletCard(),
                if (c.approved && (c.product != 'boda' || c.vehicleClass != null)) ...[const SizedBox(height: 12), _vehicleCard(c)],
                if (missingDocs.isEmpty && c.approved) ...[
                  const SizedBox(height: 12),
                  _documentsSummary(needDocs),
                ],
              ]),
            ),
    ));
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
      Stack(clipBehavior: Clip.none, children: [
        CircleAvatar(radius: 22, backgroundColor: c.product == 'boda' ? kBrand2 : const Color(0xFF1565C0),
            child: Icon(c.product == 'boda' ? Icons.two_wheeler : (c.vehicleClass ?? '').contains('truck')
                ? Icons.local_shipping : Icons.directions_car_filled, color: Colors.white)),
        Positioned(right: -2, bottom: -2, child: CircleAvatar(radius: 7, backgroundColor: Colors.white,
            child: CircleAvatar(radius: 5, backgroundColor: color))),
      ]),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('$label · ${captainRole(c.product, c.vehicleClass)}', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        Text('${c.plate ?? ''}${c.helmet != null && c.product == 'boda' ? ' · ${c.helmet}' : ''}',
            style: const TextStyle(color: Colors.black54)),
        const SizedBox(height: 6),
        CaptainBadges(verified: c.verified, rating: c.rating, trips: c.completedTrips, stage: c.stageName,
            safetyChecked: c.online || c.onTrip),
        if ((cfg?.stages.isNotEmpty ?? false) && active.isEmpty) Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
          onPressed: busy ? null : () => _pickStage(c),
          icon: const Icon(Icons.edit_location_alt, size: 18),
          label: Text(c.stageName == null ? 'Choose your stage' : 'Change stage'),
        )),
        Align(alignment: Alignment.centerLeft, child: TextButton.icon(
          style: TextButton.styleFrom(padding: EdgeInsets.zero, visualDensity: VisualDensity.compact),
          onPressed: () => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CaptainProfilePage(api: api, captainId: c.id))),
          icon: const Icon(Icons.reviews_outlined, size: 18),
          label: const Text('My profile and rider feedback'),
        )),
      ])),
      if (c.online && active.isEmpty)
        OutlinedButton(onPressed: busy ? null : () => _run(() => api.setStatus('offline'), "You're offline"), child: const Text('Go offline')),
    ]));
  }

  Future<void> _pickStage(CaptainProfile c) async {
    final list = cfg?.stages ?? const <Stage>[];
    final picked = await showModalBottomSheet<Stage>(context: context, showDragHandle: true, builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Your stage', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        for (final g in list) ListTile(
          leading: Icon(Icons.place, color: g.id == c.stageId ? kGood : kBrand),
          title: Text(g.name, style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: g.area == null ? null : Text(g.area!),
          trailing: g.id == c.stageId ? const Icon(Icons.check, color: kGood) : null,
          onTap: () => Navigator.pop(ctx, g),
        ),
      ]),
    ));
    if (picked == null || picked.id == c.stageId) return;
    await _run(() => api.setMyStage(picked.id), 'Stage set to ${picked.name}');
  }

  // ---------------------------------------------------------------- documents
  Widget _documentsCard(List<DocType> needDocs, List<DocType> missing, {required bool approved}) => _card(
        border: approved ? null : kAccent,
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(approved ? 'Add your documents' : 'Step 2 of 2 — photos',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text(approved
              ? 'Oriwa Host now keeps these on file for every captain. Please add the missing ones.'
              : 'Oriwa Host checks these before approving you. Use clear, well-lit photos.'
                '${needDocs.length == 3 ? ' Boda riders don\'t need bike photos — just you, your licence and ID.' : ''}',
              style: const TextStyle(color: Colors.black54)),
          const SizedBox(height: 10),
          for (final d in needDocs) _docTile(d),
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

  Widget _documentsSummary(List<DocType> needDocs) => _card(child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('My documents', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('${needDocs.map((d) => d.label).join(', ')} on file'),
        children: [for (final d in needDocs) _docTile(d)],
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
      Builder(builder: (_) {
        final product = me?.product ?? 'boda';
        final need = cfg?.minOnline(product) ?? (product == 'boda' ? 1000 : 5000);
        return Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(w < need
              ? 'Top up to at least ${formatUgx(need)} to go online — once you reach it you go online automatically '
                '(after today\'s safety check).'
              : '${captainRole(product)}s need ${formatUgx(need)} to stay online and take cash trips.',
              style: TextStyle(color: w < need ? kWarn : Colors.black54, fontWeight: FontWeight.w600)),
        );
      }),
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
        if (c.kyc == 'rejected') ...[const SizedBox(height: 8),
          for (final d in DocType.requiredFor(c.product, vehicleClass: c.vehicleClass)) _docTile(d)],
      ]));

  Widget _safetyCard() {
    final done = priv?.safetyDoneToday ?? false;
    Widget tick(String label, bool v, ValueChanged<bool> on) =>
        CheckboxListTile(value: v || done, onChanged: done ? null : (x) => on(x ?? false), title: Text(label),
            controlAffinity: ListTileControlAffinity.leading, contentPadding: EdgeInsets.zero, activeColor: kBrand);
    final boda = (me?.product ?? 'boda') == 'boda';
    return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(done ? 'Safety check done for today' : 'Daily safety check', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      tick(boda ? 'Reflective jacket on' : 'Seatbelts working for every seat', jacket, (v) => setState(() => jacket = v)),
      tick(boda ? 'Primary helmet secure' : 'Lights, brakes and tyres checked', helmet, (v) => setState(() => helmet = v)),
      tick(boda ? 'Spare passenger helmet' : 'Valid insurance sticker and documents in the car', spare, (v) => setState(() => spare = v)),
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
        const SizedBox(height: 8),
        _nearbyRequests(),
        const SizedBox(height: 6),
        const Text('Requests go to the nearest free captains first; among captains equally close, whoever has waited longest gets it.',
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

  /// Passengers waiting for this captain's kind of vehicle (boda requests for boda riders,
  /// car requests for car drivers), refreshed every 30 seconds.
  Widget _nearbyRequests() {
    final boda = (me?.product ?? 'boda') == 'boda';
    final title = (me?.vehicleClass ?? '').contains('truck') ? 'Truck orders waiting'
        : boda ? 'Boda requests near you' : 'Car requests near you';
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: const Color(0xFFF2F5F1), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(boda ? Icons.two_wheeler : Icons.directions_car_filled, color: kBrand, size: 20),
          const SizedBox(width: 6),
          Expanded(child: Text('$title (${openList.length})', style: const TextStyle(fontWeight: FontWeight.w800))),
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.refresh, size: 20), onPressed: _refreshBoardCount),
        ]),
        if (openList.isEmpty) const Text('No passengers waiting right now. New requests also ring your phone.',
            style: TextStyle(color: Colors.black54, fontSize: 12.5)),
        for (final t in openList.take(5)) Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(children: [
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('${t.pickupLabel ?? 'Pickup'} → ${t.dropoffLabel ?? 'Drop-off'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${formatUgx(t.fare)} · ${t.paymentMethod.label} · ${t.awayLabel} · ${t.waitingLabel}',
                  style: const TextStyle(color: Colors.black54, fontSize: 12)),
            ])),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, visualDensity: VisualDensity.compact),
              onPressed: busy ? null : () => _run(() => api.claimTrip(t.id), 'Passenger picked — head to the pickup'),
              child: const Text('Pick'),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _offerCard(Trip t) {
    final total = offerSeconds.toDouble();
    final left = t.offerExpiresAt == null ? total : t.offerExpiresAt!.difference(DateTime.now()).inMilliseconds / 1000.0;
    final me0 = me;
    return _card(border: kAccent, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: Text(t.isDelivery ? 'New parcel delivery' : t.vehicleClass != null ? 'New ${_classLabel(t.vehicleClass)} order'
            : 'New ${t.product} request',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
        Text(formatUgx(t.fare), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kBrand)),
      ]),
      const SizedBox(height: 4),
      Text('${t.km.toStringAsFixed(1)} km · ~${t.minutes} min · ${t.paymentMethod.label}${t.surge > 1 ? ' · surge ${t.surge}×' : ''}',
          style: const TextStyle(color: Colors.black54)),
      const SizedBox(height: 10),
      _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
      _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off'),
      if (t.parcelNote != null) Padding(padding: const EdgeInsets.only(top: 2), child: Text('Load: ${t.parcelNote}',
          style: const TextStyle(fontWeight: FontWeight.w700))),
      const SizedBox(height: 8),
      _tripMap(t, me0, height: 160),
      const SizedBox(height: 10),
      ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(
          value: (left / total).clamp(0.0, 1.0), color: kAccent, backgroundColor: const Color(0xFFE9EDE8), minHeight: 8)),
      const SizedBox(height: 6),
      Text('${left.clamp(0, total).ceil()} s to accept · declining or letting it run out moves you to the back of the queue.',
          style: const TextStyle(color: Colors.black54, fontSize: 12)),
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

  /// Complete the trip at the passenger's real drop-off point and show the final fare.
  Future<void> _complete(Trip t) async {
    setState(() => busy = true);
    try {
      final p = await currentLatLng();
      final done = await api.advanceTrip(t.id, TripStatus.completed, lat: p?.lat, lng: p?.lng);
      if (!mounted) return;
      await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.check_circle, color: kGood, size: 44),
        title: Text('Final fare ${formatUgx(done.fare)}'),
        content: Text([
          if (done.finalDistanceM != null) '${(done.finalDistanceM! / 1000).toStringAsFixed(1)} km to the drop-off point.',
          if (done.estimate != done.fare) 'Estimate at booking was ${formatUgx(done.estimate)}.',
          done.paymentMethod == PaymentMethod.cash
              ? 'Collect ${formatUgx(done.payable)} in cash.'
              : 'The passenger pays ${formatUgx(done.payable)} by ${done.paymentMethod.label}.',
        ].join('\n')),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ));
    } on OriwaException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  String _classLabel(String? code) {
    for (final c in cfg?.classes ?? const <VehicleClass>[]) {
      if (c.code == code) return c.label;
    }
    return (code ?? '').replaceAll('_', ' ');
  }

  /// Where am I, where is the passenger, where are they going.
  Widget _tripMap(Trip t, CaptainProfile? c, {double height = 200}) {
    final pick = GeoPoint(t.pickupLat, t.pickupLng), drop = GeoPoint(t.dropoffLat, t.dropoffLng);
    final mePt = c?.lat == null ? null : GeoPoint(c!.lat!, c.lng!);
    final toPickup = t.status != TripStatus.inProgress;
    final pts = [if (mePt != null) mePt, pick, drop];
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(height: height, child: OriwaMap(
        key: ValueKey('map-${t.id}-${t.status.name}'),
        center: mePt ?? pick, zoom: 14, controller: mapCtl,
        pins: [
          if (mePt != null) MapPin('me', mePt, PinKind.captain, label: 'You'),
          MapPin('pickup', pick, PinKind.rider, label: t.pickupLabel ?? 'Passenger'),
          MapPin('drop', drop, PinKind.dropoff, label: t.dropoffLabel ?? 'Drop-off'),
        ],
        route: [if (mePt != null && toPickup) mePt, pick, drop],
        onTap: (_) => mapCtl.fit(pts),
      )),
    );
  }

  Widget _vehicleCard(CaptainProfile c) {
    final st = c.classStatus;
    final cls = c.vehicleClass == null ? null : _classLabel(c.vehicleClass);
    return _card(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Icon(Icons.local_taxi, color: kAccent),
        const SizedBox(width: 8),
        const Expanded(child: Text('My vehicle & Oriwa Special', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
        if (c.hostGrade != null) Text('Grade ${c.hostGrade}/5', style: const TextStyle(color: kWarn, fontWeight: FontWeight.w800)),
      ]),
      const SizedBox(height: 6),
      Text(c.vehicleLabel.isEmpty ? 'Add your vehicle make and model.' : '${c.vehicleLabel}${c.capacity != null ? ' · ${c.capacity}' : ''}'),
      Text(switch (st) {
        'approved' => '$cls — approved. You receive $cls orders${c.vehicleClass == 'premium' ? ' and normal car trips' : ''}.',
        'pending' => '$cls — waiting for Oriwa Host to check your photos.',
        'rejected' => '$cls — not approved. Update your vehicle photos or contact Oriwa Host.',
        _ => 'Standard ${c.product} trips. Apply for Premium, Van or Truck orders below.',
      }, style: TextStyle(color: st == 'approved' ? kGood : st == 'rejected' ? kBad : Colors.black54, fontWeight: FontWeight.w600)),
      const SizedBox(height: 8),
      OutlinedButton.icon(onPressed: () => _applyClass(c), icon: const Icon(Icons.edit),
          label: Text(st == 'none' ? 'Apply for Oriwa Special / Trucks' : 'Update vehicle')),
    ]));
  }

  Future<void> _applyClass(CaptainProfile c) async {
    final classes = (cfg?.classes ?? const <VehicleClass>[]).where((x) => x.enabled).toList();
    String? code = c.vehicleClass;
    final mk = TextEditingController(text: c.vehicleMake ?? ''), md = TextEditingController(text: c.vehicleModel ?? ''),
        co = TextEditingController(text: c.vehicleColor ?? ''), yr = TextEditingController(text: c.vehicleYear?.toString() ?? ''),
        ca = TextEditingController(text: c.capacity ?? '');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: const Text('My vehicle'),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        DropdownButtonFormField<String?>(
          value: code, decoration: const InputDecoration(labelText: 'Oriwa Special class'),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text('None — standard ${c.product} trips')),
            for (final x in classes) DropdownMenuItem<String?>(value: x.code, child: Text(x.label)),
          ],
          onChanged: (v) => set(() => code = v),
        ),
        TextField(controller: mk, decoration: const InputDecoration(labelText: 'Make (e.g. Toyota, Isuzu)')),
        TextField(controller: md, decoration: const InputDecoration(labelText: 'Model (e.g. Premio, Elf)')),
        TextField(controller: co, decoration: const InputDecoration(labelText: 'Colour')),
        TextField(controller: yr, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Year')),
        TextField(controller: ca, decoration: const InputDecoration(labelText: 'Seats or load capacity')),
        const SizedBox(height: 8),
        const Text('Riders see your outside and inside vehicle photos when choosing a special captain. Oriwa Host approves and grades you.',
            style: TextStyle(fontSize: 12, color: Colors.black54)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    )));
    if (ok != true) return;
    await _run(() => api.applyClass(code: code, make: mk.text.trim(), model: md.text.trim(),
        color: co.text.trim().isEmpty ? null : co.text.trim(), year: int.tryParse(yr.text.trim()),
        capacity: ca.text.trim().isEmpty ? null : ca.text.trim()),
        code == null ? 'Vehicle saved' : 'Sent to Oriwa Host for approval');
  }

  Widget _activeCard(Trip t) {
    final (title, action, next) = switch (t.status) {
      TripStatus.accepted => ('Driving to pickup', "I've arrived", TripStatus.arrived),
      TripStatus.arrived => ('At pickup — ${t.riderName}', 'Start trip', TripStatus.inProgress),
      _ => ('Trip in progress', 'Complete trip', TripStatus.completed),
    };
    final toPickup = t.status != TripStatus.inProgress;
    final target = toPickup ? GeoPoint(t.pickupLat, t.pickupLng) : GeoPoint(t.dropoffLat, t.dropoffLng);
    return _card(border: kBrand, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('${t.riderName} · estimated ${formatUgx(t.fare)} · ${t.paymentMethod.label}', style: const TextStyle(color: Colors.black54)),
      if (t.status == TripStatus.inProgress) const Text('The final fare is worked out from where the passenger gets off.',
          style: TextStyle(color: Colors.black54, fontSize: 12)),
      if (t.assignedByHost) const Text('Allocated to you by Oriwa Host', style: TextStyle(color: kBrand2, fontWeight: FontWeight.w700)),
      if (t.vehicleClass != null) Text('${_classLabel(t.vehicleClass)}${t.parcelNote != null ? ' · ${t.parcelNote}' : ''}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      if (t.isDelivery) Padding(padding: const EdgeInsets.only(top: 4), child: Text(
          'Parcel for ${t.recipientName ?? '—'} · ${t.recipientPhone ?? ''}${t.parcelNote != null ? ' · ${t.parcelNote}' : ''}',
          style: const TextStyle(fontWeight: FontWeight.w700))),
      const SizedBox(height: 10),
      t.status == TripStatus.inProgress
          ? _place(Icons.place, kAccent, 'Drop-off', t.dropoffLabel ?? 'Drop-off')
          : _place(Icons.trip_origin, kBrand, 'Pickup', t.pickupLabel ?? 'Pickup'),
      const SizedBox(height: 8),
      _tripMap(t, me, height: 230),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: FilledButton.icon(
        style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(14)),
        onPressed: () => navigateTo(target.lat, target.lng),
        icon: const Icon(Icons.navigation),
        label: Text(toPickup ? 'Navigate to passenger (Google Maps)' : 'Navigate to drop-off (Google Maps)'),
      )),
      TripContactBar(api: api, trip: t, myRole: 'captain'),
      if (t.paymentMethod == PaymentMethod.cash && t.status == TripStatus.inProgress) Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(t.discount > 0
            ? 'Collect the final fare minus the ${formatUgx(t.discount)} promo (${t.promoCode ?? ''}) in cash. '
              'Oriwa adds the discount to your float; 12% commission comes off it.'
            : 'Collect the final fare in cash when you complete the trip. 12% commission comes off your float.',
            style: const TextStyle(color: Colors.black54)),
      ),
      const SizedBox(height: 12),
      SizedBox(width: double.infinity, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
        onPressed: busy ? null : () => next == TripStatus.completed ? _complete(t)
            : _run(() => api.advanceTrip(t.id, next)),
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
  const OpenRequestsPage({super.key, required this.api, this.refreshSeconds = 30, this.me, this.classes = const []});
  final OriwaApi api;
  final int refreshSeconds;
  final CaptainProfile? me;
  final List<VehicleClass> classes;
  @override
  State<OpenRequestsPage> createState() => _OpenRequestsPageState();
}

class _OpenRequestsPageState extends State<OpenRequestsPage> {
  String _cls(String? code) {
    for (final c in widget.classes) {
      if (c.code == code) return c.label;
    }
    return code ?? '';
  }

  /// Every waiting passenger on one map.
  Widget _boardMap() {
    final me = widget.me;
    final mePt = me?.lat == null ? null : GeoPoint(me!.lat!, me.lng!);
    final list = trips ?? const <OpenTrip>[];
    return ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(height: 220, child: OriwaMap(
      center: mePt ?? const GeoPoint(kIshakaLat, kIshakaLng), zoom: 13, tilt3d: false,
      pins: [
        if (mePt != null) MapPin('me', mePt, PinKind.captain, label: 'You'),
        for (final t in list) if (t.pickupLat != null)
          MapPin(t.id, GeoPoint(t.pickupLat!, t.pickupLng!), PinKind.rider, label: formatUgx(t.fare)),
      ],
    )));
  }

  List<OpenTrip>? trips;
  String? error;
  String? picking;
  Timer? _poll;
  DateTime? updated;

  @override
  void initState() {
    super.initState();
    _load();
    _poll = Timer.periodic(Duration(seconds: widget.refreshSeconds), (_) => _load());
  }

  Future<void> _load() async {
    try {
      final t = await widget.api.openTrips();
      if (mounted) setState(() { trips = t; error = null; updated = DateTime.now(); });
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
        appBar: AppBar(
          title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('All open requests'),
            Text(updated == null ? 'Loading…'
                : 'Updated ${updated!.hour.toString().padLeft(2, '0')}:${updated!.minute.toString().padLeft(2, '0')} · refreshes every ${widget.refreshSeconds} s',
                style: const TextStyle(fontSize: 12, color: Colors.white70)),
          ]),
          backgroundColor: kBrand, foregroundColor: Colors.white,
          actions: [IconButton(onPressed: _load, icon: const Icon(Icons.refresh), tooltip: 'Refresh now')],
        ),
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
                      itemCount: trips!.length + 1,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) {
                        if (i == 0) return _boardMap();
                        final t = trips![i - 1];
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: const Color(0xFFE1E6DF))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Row(children: [
                              Expanded(child: Text('${t.kind == 'delivery' ? 'Parcel · ' : ''}${t.vehicleClass != null ? '${_cls(t.vehicleClass)} · ' : ''}${t.awayLabel}${t.zone != null ? ' · ${t.zone}' : ''}',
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
