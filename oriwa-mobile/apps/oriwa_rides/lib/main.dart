import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:oriwa_core/oriwa_core.dart';

/// Oriwa Host base URL.
///  - Android emulator -> http://10.0.2.2:4000
///  - iOS simulator / desktop -> http://localhost:4000
///  - physical device -> http://<your-computer-LAN-IP>:4000
const kBaseUrl = String.fromEnvironment('ORIWA_HOST', defaultValue: 'http://10.0.2.2:4000');

const kBrand = Color(0xFF0E4D3A);
const kAccent = Color(0xFFF5A623);
const kPickup = LatLng(-0.5440, 30.1375); // Ishaka Town, Bushenyi–Ishaka

void main() => runApp(const OriwaRidesApp());

class OriwaRidesApp extends StatelessWidget {
  const OriwaRidesApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Rides',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          useMaterial3: true,
          colorScheme: ColorScheme.fromSeed(seedColor: kBrand),
          fontFamily: 'Roboto',
        ),
        home: const RiderHome(),
      );
}

class RiderHome extends StatefulWidget {
  const RiderHome({super.key});
  @override
  State<RiderHome> createState() => _RiderHomeState();
}

class _RiderHomeState extends State<RiderHome> {
  final client = OriwaClient(kBaseUrl);
  final mapController = MapController();
  String? riderId;
  String product = 'boda';
  PaymentMethod payment = PaymentMethod.cash;
  LatLng pickup = kPickup;
  LatLng? dropoff;
  Trip? trip;
  LatLng? captainAt;
  int? quoteFare;
  final _subs = <StreamSubscription>[];

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    try {
      riderId = await client.registerRider(name: 'Demo Rider');
      client.connectAsRider(riderId!);
      _subs.add(client.tripUpdates.listen((t) {
        if (trip == null || t.id == trip!.id) setState(() => trip = t);
      }));
      _subs.add(client.captainLocations.listen((e) {
        if (trip != null && e.tripId == trip!.id) setState(() => captainAt = LatLng(e.lat, e.lng));
      }));
      setState(() {});
    } catch (e) {
      if (mounted) _snack("Can't reach Oriwa right now — check your connection.");
    }
  }

  Future<void> _refreshQuote() async {
    if (dropoff == null) return;
    try {
      final q = await client.quote(product, Place(pickup.latitude, pickup.longitude),
          Place(dropoff!.latitude, dropoff!.longitude));
      setState(() => quoteFare = q.fare);
    } catch (_) {}
  }

  Future<void> _request() async {
    if (riderId == null || dropoff == null) return;
    final t = await client.requestTrip(
      riderId: riderId!,
      product: product,
      pickup: Place(pickup.latitude, pickup.longitude, label: 'Ishaka Town'),
      dropoff: Place(dropoff!.latitude, dropoff!.longitude, label: 'Drop-off'),
      payment: payment,
    );
    setState(() => trip = t);
  }

  void _reset() => setState(() {
        trip = null;
        dropoff = null;
        captainAt = null;
        quoteFare = null;
      });

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    for (final s in _subs) s.cancel();
    client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        FlutterMap(
          mapController: mapController,
          options: MapOptions(
            initialCenter: pickup,
            initialZoom: 14,
            onTap: trip == null ? (_, p) => _onPickDrop(p) : null,
          ),
          children: [
            TileLayer(
              urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
              userAgentPackageName: 'app.oriwa.rider',
            ),
            MarkerLayer(markers: _markers()),
          ],
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: _statusChip(),
          ),
        ),
        Align(alignment: Alignment.bottomCenter, child: _sheet()),
      ]),
    );
  }

  void _onPickDrop(LatLng p) {
    setState(() => dropoff = p);
    _refreshQuote();
  }

  List<Marker> _markers() {
    final m = <Marker>[
      Marker(point: pickup, width: 24, height: 24, child: _dot(kBrand)),
      if (dropoff != null) Marker(point: dropoff!, width: 28, height: 28, child: const Icon(Icons.place, color: kAccent, size: 28)),
    ];
    if (captainAt != null) {
      m.add(Marker(
        point: captainAt!,
        width: 34,
        height: 34,
        child: Container(
          decoration: const BoxDecoration(color: kBrand, shape: BoxShape.circle),
          child: Icon(product == 'car' ? Icons.directions_car : Icons.two_wheeler, color: Colors.white, size: 20),
        ),
      ));
    }
    return m;
  }

  Widget _dot(Color c) => Container(
      decoration: BoxDecoration(color: c, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)));

  Widget _statusChip() {
    final text = trip?.status.label ?? (riderId == null ? 'Connecting…' : 'Pickup: Kampala Rd');
    return Container(
      margin: const EdgeInsets.all(12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999), boxShadow: const [
        BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3))
      ]),
      child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700)),
    );
  }

  Widget _sheet() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, -6))],
      ),
      child: SafeArea(top: false, child: trip == null ? _requestForm() : _tripView(trip!)),
    );
  }

  Widget _requestForm() {
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Where to?', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text(dropoff == null ? 'Tap the map to set your drop-off.' : 'Drop-off set.',
          style: TextStyle(color: Colors.grey[600])),
      const SizedBox(height: 12),
      Row(children: [
        _productChip('boda', 'Boda', Icons.two_wheeler),
        const SizedBox(width: 10),
        _productChip('car', 'Car', Icons.directions_car),
      ]),
      const SizedBox(height: 12),
      const Text('Payment', style: TextStyle(fontSize: 11, letterSpacing: 0.6, fontWeight: FontWeight.w700, color: Colors.grey)),
      const SizedBox(height: 6),
      Wrap(spacing: 8, runSpacing: 8, children: PaymentMethod.values.map(_payChip).toList()),
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
          onPressed: dropoff == null ? null : _request,
          child: Text(dropoff == null
              ? 'Set a drop-off first'
              : 'Request ${product == 'car' ? 'car' : 'boda'}${quoteFare != null ? ' · ${formatUgx(quoteFare!)}' : ''}'),
        ),
      ),
    ]);
  }

  Widget _payChip(PaymentMethod m) {
    final sel = payment == m;
    return InkWell(
      onTap: () => setState(() => payment = m),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: sel ? kBrand : Colors.grey.shade300, width: 1.5),
          color: sel ? kBrand.withOpacity(.06) : Colors.grey.shade50,
        ),
        child: Text(m.label, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: sel ? kBrand : Colors.black87)),
      ),
    );
  }

  Widget _productChip(String p, String label, IconData icon) {
    final sel = product == p;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() => product = p);
          _refreshQuote();
        },
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: sel ? kBrand : Colors.grey.shade300, width: 1.5),
            color: sel ? kBrand.withOpacity(.06) : Colors.grey.shade50,
          ),
          child: Row(children: [
            Icon(icon, color: kBrand),
            const SizedBox(width: 8),
            Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
          ]),
        ),
      ),
    );
  }

  Widget _tripView(Trip t) {
    final cap = t.captain;
    final done = t.status == TripStatus.completed;
    final dead = t.status == TripStatus.cancelled || t.status == TripStatus.noCaptains;
    final payLabel = PaymentMethod.values.firstWhere((p) => p.wire == t.paymentMethod, orElse: () => PaymentMethod.cash).label;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t.status.label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      Text('$payLabel${t.surge > 1 ? '  ·  surge ${t.surge}×' : ''}', style: TextStyle(color: Colors.grey[600], fontSize: 12.5, fontWeight: FontWeight.w600)),
      const SizedBox(height: 10),
      if (cap != null)
        Row(children: [
          CircleAvatar(backgroundColor: kBrand, child: Text(cap.name.isNotEmpty ? cap.name[0] : '?', style: const TextStyle(color: Colors.white))),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(cap.name, style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${cap.plate ?? ''}${cap.helmet != null ? ' · ⛑ ${cap.helmet}' : ''} · ★ ${cap.rating.toStringAsFixed(1)}',
                  style: TextStyle(color: Colors.grey[600], fontSize: 12)),
            ]),
          ),
          Text(formatUgx(t.fare), style: const TextStyle(fontWeight: FontWeight.w800)),
        ]),
      const SizedBox(height: 14),
      if (!done && !dead)
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            onPressed: () => client.cancelTrip(t.id),
            style: OutlinedButton.styleFrom(foregroundColor: Colors.red, padding: const EdgeInsets.all(14)),
            child: const Text('Cancel trip'),
          ),
        )
      else
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
            onPressed: _reset,
            child: const Text('Book another ride'),
          ),
        ),
    ]);
  }
}
