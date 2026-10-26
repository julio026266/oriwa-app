import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:oriwa_core/oriwa_core.dart';

Future<void> main() async {
  await initOriwa();
  runApp(const OriwaRidesApp());
}

class OriwaRidesApp extends StatelessWidget {
  const OriwaRidesApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Rides',
        debugShowCheckedModeBanner: false,
        theme: oriwaTheme(),
        home: const OriwaAuthGate(
          appName: 'Oriwa Rides',
          tagline: 'Oriwa? — where are you? Boda & car rides in Bushenyi–Ishaka.',
          child: RiderBoot(),
        ),
      );
}

/// Loads the rider profile (or asks for one) before the main screen.
class RiderBoot extends StatefulWidget {
  const RiderBoot({super.key});
  @override
  State<RiderBoot> createState() => _RiderBootState();
}

class _RiderBootState extends State<RiderBoot> {
  final api = OriwaApi();
  Map<String, dynamic>? rider;
  bool loading = true;
  String? error;
  final _name = TextEditingController();
  final _phone = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await api.myRider();
      if (mounted) setState(() { rider = r; loading = false; });
    } catch (e) {
      if (mounted) setState(() { error = "Can't reach Oriwa right now — check your connection."; loading = false; });
    }
  }

  Future<void> _register() async {
    if (_name.text.trim().isEmpty) return;
    setState(() => loading = true);
    try {
      await api.registerRider(_name.text.trim(), _phone.text.trim().isEmpty ? null : _phone.text.trim());
      await _load();
    } on OriwaException catch (e) {
      if (mounted) setState(() { error = e.message; loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Scaffold(body: Center(child: CircularProgressIndicator()));
    if (rider != null) return RiderHome(riderId: rider!['id'] as String, riderName: rider!['name'] as String);
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to Oriwa Rides'), backgroundColor: kBrand, foregroundColor: Colors.white,
          actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')]),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Text('Tell captains who to look for.', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _phone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone (optional)', hintText: '0772 123456', border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: kBad))),
        const SizedBox(height: 18),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
            onPressed: _register, child: const Text('Continue')),
      ]),
    );
  }
}

class RiderHome extends StatefulWidget {
  const RiderHome({super.key, required this.riderId, required this.riderName});
  final String riderId, riderName;
  @override
  State<RiderHome> createState() => _RiderHomeState();
}

class _RiderHomeState extends State<RiderHome> {
  final api = OriwaApi();
  final map = MapController();

  LatLng pickup = const LatLng(kIshakaLat, kIshakaLng);
  String pickupLabel = 'Ishaka Town';
  LatLng? dropoff;
  String product = 'boda';
  PaymentMethod payment = PaymentMethod.cash;
  Quote? quote;
  bool busy = false;

  Trip? trip;
  CaptainProfile? captain;
  StreamSubscription<Trip?>? _tripSub;
  StreamSubscription<CaptainProfile?>? _capSub;
  Timer? _nudge;
  int stars = 0;

  @override
  void initState() {
    super.initState();
    _locate();
    _resume();
  }

  Future<void> _locate() async {
    final p = await currentLatLng();
    if (p != null && mounted) {
      setState(() { pickup = LatLng(p.lat, p.lng); pickupLabel = 'My location'; });
      try { map.move(pickup, 15); } catch (_) {}
      _refreshQuote();
    }
  }

  Future<void> _resume() async {
    final t = await api.myActiveRiderTrip(widget.riderId);
    if (t != null) _follow(t);
  }

  void _follow(Trip t) {
    setState(() { trip = t; stars = 0; });
    _tripSub?.cancel();
    _tripSub = api.watchTrip(t.id).listen((nt) {
      if (nt == null || !mounted) return;
      setState(() => trip = nt);
      if (nt.captainId != null && captain?.id != nt.captainId) _followCaptain(nt.captainId!);
      _nudge?.cancel();
      if (nt.status == TripStatus.dispatching) {
        _nudge = Timer.periodic(const Duration(seconds: 4), (_) => api.expireOffers());
      }
    });
  }

  void _followCaptain(String id) {
    _capSub?.cancel();
    _capSub = api.watchCaptain(id).listen((c) { if (mounted) setState(() => captain = c); });
  }

  Future<void> _refreshQuote() async {
    final d = dropoff;
    if (d == null) return;
    try {
      final q = await api.quote(product, pickup.latitude, pickup.longitude, d.latitude, d.longitude);
      if (mounted) setState(() => quote = q);
    } catch (_) {}
  }

  Future<void> _request() async {
    final d = dropoff;
    if (d == null) return;
    setState(() => busy = true);
    try {
      final t = await api.requestTrip(
        product: product, payment: payment,
        pickupLat: pickup.latitude, pickupLng: pickup.longitude, pickupLabel: pickupLabel,
        dropoffLat: d.latitude, dropoffLng: d.longitude, dropoffLabel: 'Drop-off',
      );
      _follow(t);
    } on OriwaException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _reset() {
    _tripSub?.cancel(); _capSub?.cancel(); _nudge?.cancel();
    setState(() { trip = null; captain = null; dropoff = null; quote = null; stars = 0; });
  }

  Future<void> _payMobileMoney(Trip t) async {
    final phone = await _askPhone(context, 'Pay ${formatUgx(t.fare)} with ${t.paymentMethod.label}');
    if (phone == null) return;
    try {
      _snack(await api.payFare(t.id, t.paymentMethod.network, phone));
    } on OriwaException catch (e) {
      _snack(e.message);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    _tripSub?.cancel(); _capSub?.cancel(); _nudge?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = trip;
    return Scaffold(
      body: Stack(children: [
        FlutterMap(
          mapController: map,
          options: MapOptions(
            initialCenter: pickup, initialZoom: 14,
            onTap: t == null ? (_, p) { setState(() => dropoff = p); _refreshQuote(); } : null,
          ),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'app.oriwa.oriwa_rides'),
            MarkerLayer(markers: _markers()),
          ],
        ),
        SafeArea(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            _chip(t == null ? 'Pickup: $pickupLabel' : t.status.label),
            const Spacer(),
            CircleAvatar(backgroundColor: Colors.white, child: IconButton(
                icon: const Icon(Icons.logout, color: kBrand), tooltip: 'Sign out', onPressed: api.signOut)),
          ]),
        )),
        Align(alignment: Alignment.bottomCenter, child: _sheet()),
      ]),
    );
  }

  List<Marker> _markers() => [
        Marker(point: t0(), width: 24, height: 24, child: _dot(kBrand)),
        if (_drop() != null) Marker(point: _drop()!, width: 30, height: 30, child: const Icon(Icons.place, color: kAccent, size: 30)),
        if (captain?.lat != null)
          Marker(point: LatLng(captain!.lat!, captain!.lng!), width: 36, height: 36, child: Container(
            decoration: const BoxDecoration(color: kBrand, shape: BoxShape.circle),
            child: Icon(captain!.product == 'car' ? Icons.directions_car : Icons.two_wheeler, color: Colors.white, size: 20),
          )),
      ];

  LatLng t0() => trip == null ? pickup : LatLng(trip!.pickupLat, trip!.pickupLng);
  LatLng? _drop() => trip == null ? dropoff : LatLng(trip!.dropoffLat, trip!.dropoffLng);

  Widget _dot(Color c) => Container(decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)));

  Widget _chip(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3))]),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
      );

  Widget _sheet() => Container(
        width: double.infinity,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.62),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, -6))]),
        child: SafeArea(top: false, child: SingleChildScrollView(child: trip == null ? _form() : _tripView(trip!))),
      );

  Widget _form() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Where to, ${widget.riderName.split(' ').first}?', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(dropoff == null ? 'Tap the map to set your drop-off.' : 'Drop-off set — choose your ride.',
            style: TextStyle(color: Colors.grey[700])),
        const SizedBox(height: 12),
        Row(children: [
          _option('Boda', Icons.two_wheeler, product == 'boda', () { setState(() => product = 'boda'); _refreshQuote(); }),
          const SizedBox(width: 10),
          _option('Car', Icons.directions_car, product == 'car', () { setState(() => product = 'car'); _refreshQuote(); }),
        ]),
        const SizedBox(height: 12),
        const Text('PAYMENT', style: TextStyle(fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w700, color: Colors.black54)),
        const SizedBox(height: 6),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final m in [PaymentMethod.cash, PaymentMethod.momo, PaymentMethod.airtel])
            ChoiceChip(label: Text(m.label), selected: payment == m, onSelected: (_) => setState(() => payment = m)),
        ]),
        if (quote != null && quote!.surge > 1) Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('Busy right now — surge ${quote!.surge}×', style: const TextStyle(color: kWarn, fontWeight: FontWeight.w700)),
        ),
        const SizedBox(height: 14),
        SizedBox(width: double.infinity, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
          onPressed: dropoff == null || busy ? null : _request,
          child: Text(dropoff == null ? 'Set a drop-off first'
              : busy ? 'Requesting…'
              : 'Request $product${quote != null ? ' · ${formatUgx(quote!.fare)} · ${quote!.minutes} min' : ''}'),
        )),
      ]);

  Widget _option(String label, IconData icon, bool sel, VoidCallback onTap) => Expanded(child: InkWell(
        onTap: onTap, borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(14),
              border: Border.all(color: sel ? kBrand : Colors.grey.shade300, width: 1.5),
              color: sel ? kBrand.withValues(alpha: .06) : Colors.grey.shade50),
          child: Row(children: [Icon(icon, color: kBrand), const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700))]),
        ),
      ));

  Widget _tripView(Trip t) {
    final c = captain;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t.status.label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('${formatUgx(t.fare)} · ${t.paymentMethod.label}${t.surge > 1 ? ' · surge ${t.surge}×' : ''}'
          '${t.paymentMethod.isMobileMoney ? ' · ${t.isPaid ? 'paid' : t.paymentStatus}' : ''}',
          style: TextStyle(color: Colors.grey[700], fontWeight: FontWeight.w600)),
      if (t.status == TripStatus.dispatching) ...[
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          t.offerCaptainId == null
              ? 'Your request is open to every Oriwa captain — the first to pick it takes your trip.'
              : 'Offering your trip to the next available captain…',
          style: TextStyle(color: Colors.grey[700]))),
        const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(color: kAccent)),
      ],
      if (c != null && (!t.status.isOver || t.status == TripStatus.completed)) Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Row(children: [
          CircleAvatar(backgroundColor: kBrand, child: Text(c.name.isEmpty ? '?' : c.name[0], style: const TextStyle(color: Colors.white))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(c.name, style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${c.plate ?? ''}${c.helmet != null ? ' · helmet ${c.helmet}' : ''} · ★ ${c.rating.toStringAsFixed(1)}',
                style: TextStyle(color: Colors.grey[700], fontSize: 12.5)),
          ])),
        ]),
      ),
      const SizedBox(height: 14),
      if (t.paymentMethod.isMobileMoney && !t.isPaid &&
          (t.status == TripStatus.arrived || t.status == TripStatus.inProgress || t.status == TripStatus.completed))
        Padding(padding: const EdgeInsets.only(bottom: 10), child: SizedBox(width: double.infinity, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(15)),
          onPressed: () => _payMobileMoney(t),
          child: Text('Pay ${formatUgx(t.fare)} with ${t.paymentMethod.label}'),
        ))),
      if (t.status == TripStatus.completed) ...[
        const Text('How was your captain?', style: TextStyle(fontWeight: FontWeight.w700)),
        Row(children: [for (var i = 1; i <= 5; i++) IconButton(
          icon: Icon(i <= (t.riderRating ?? stars) ? Icons.star : Icons.star_border, color: kAccent, size: 32),
          onPressed: t.riderRating != null ? null : () async {
            setState(() => stars = i);
            try { await api.rateTrip(t.id, i); _snack('Thanks for rating $i★'); } on OriwaException catch (e) { _snack(e.message); }
          },
        )]),
      ],
      if (t.status.isOver) SizedBox(width: double.infinity, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
        onPressed: _reset, child: const Text('Book another ride'),
      )) else if (t.status != TripStatus.inProgress) SizedBox(width: double.infinity, child: OutlinedButton(
        style: OutlinedButton.styleFrom(foregroundColor: kBad, padding: const EdgeInsets.all(14)),
        onPressed: () async { try { await api.cancelTrip(t.id, 'rider cancelled'); } on OriwaException catch (e) { _snack(e.message); } },
        child: const Text('Cancel trip'),
      )),
    ]);
  }
}

/// Ask for the mobile-money number to charge.
Future<String?> _askPhone(BuildContext context, String title) {
  final c = TextEditingController();
  return showDialog<String>(context: context, builder: (ctx) => AlertDialog(
    title: Text(title),
    content: TextField(controller: c, keyboardType: TextInputType.phone, autofocus: true,
        decoration: const InputDecoration(labelText: 'Mobile money number', hintText: '0772 123456')),
    actions: [
      TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
      FilledButton(onPressed: () => Navigator.pop(ctx, c.text.trim()), child: const Text('Send prompt')),
    ],
  ));
}
