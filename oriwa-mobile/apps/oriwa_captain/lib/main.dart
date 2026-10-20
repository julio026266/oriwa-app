import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:oriwa_core/oriwa_core.dart';

const kBaseUrl = String.fromEnvironment('ORIWA_HOST', defaultValue: 'http://10.0.2.2:4000');
const kBrand = Color(0xFF0E4D3A);
const kAccent = Color(0xFFF5A623);
const kStart = LatLng(-0.5430, 30.1500); // Bushenyi–Ishaka corridor

void main() => runApp(const OriwaCaptainApp());

class OriwaCaptainApp extends StatelessWidget {
  const OriwaCaptainApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Captain',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: kBrand)),
        home: const CaptainHome(),
      );
}

class CaptainHome extends StatefulWidget {
  const CaptainHome({super.key});
  @override
  State<CaptainHome> createState() => _CaptainHomeState();
}

class _CaptainHomeState extends State<CaptainHome> {
  final client = OriwaClient(kBaseUrl);
  String? captainId;
  bool online = false;
  LatLng pos = kStart;
  RideOffer? offer;
  Trip? active;
  Timer? _countdown;
  int _msLeft = 0;
  final _subs = <StreamSubscription>[];

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    try {
      final c = await client.registerCaptain(name: 'You', product: 'boda', plate: 'UOR 001A');
      captainId = c['id'] as String;
      client.connectAsCaptain(captainId!);
      _subs.add(client.offers.listen((o) {
        if (active == null) {
          setState(() {
            offer = o;
            _msLeft = o.expiresInMs;
          });
          _startCountdown();
        }
      }));
      _subs.add(client.assigned.listen((t) => setState(() {
            active = t;
            offer = null;
          })));
      _subs.add(client.tripUpdates.listen((t) {
        if (active != null && t.id == active!.id) {
          setState(() => active = t.status == TripStatus.completed ? null : t);
        }
      }));
      setState(() {});
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Can't reach Oriwa right now — check your connection.")));
    }
  }

  void _startCountdown() {
    _countdown?.cancel();
    _countdown = Timer.periodic(const Duration(milliseconds: 200), (_) {
      setState(() => _msLeft -= 200);
      if (_msLeft <= 0 || offer == null) _countdown?.cancel();
    });
  }

  void _toggleOnline() {
    if (captainId == null) return;
    setState(() => online = !online);
    if (online) {
      client.goOnline(captainId!, pos.latitude, pos.longitude);
    } else {
      client.goOffline(captainId!);
    }
  }

  Future<void> _accept() async {
    if (offer == null) return;
    final ok = await client.acceptOffer(offer!.trip.id, captainId!);
    if (!ok && mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Offer no longer available')));
    _countdown?.cancel();
    setState(() => offer = null);
  }

  Future<void> _advance(TripStatus next) async {
    if (active == null) return;
    await client.advance(active!.id, captainId!, next);
  }

  @override
  void dispose() {
    _countdown?.cancel();
    for (final s in _subs) s.cancel();
    client.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(children: [
        FlutterMap(
          options: MapOptions(initialCenter: pos, initialZoom: 14),
          children: [
            TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'app.oriwa.captain'),
            MarkerLayer(markers: [
              Marker(
                point: pos,
                width: 34,
                height: 34,
                child: Container(
                  decoration: const BoxDecoration(color: kAccent, shape: BoxShape.circle),
                  child: const Icon(Icons.two_wheeler, color: Colors.white, size: 20),
                ),
              ),
            ]),
          ],
        ),
        Align(alignment: Alignment.bottomCenter, child: _sheet()),
      ]),
    );
  }

  Widget _sheet() {
    Widget body;
    if (offer != null) {
      body = _offerCard(offer!);
    } else if (active != null) {
      body = _activeCard(active!);
    } else {
      body = _idleCard();
    }
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, -6))],
      ),
      child: SafeArea(top: false, child: body),
    );
  }

  Widget _idleCard() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(online ? "You're online" : 'Ready to drive?',
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
        const SizedBox(height: 4),
        Text(online ? 'Waiting for the next nearby request…' : 'Go online to start receiving requests.',
            style: TextStyle(color: Colors.grey[600])),
        const SizedBox(height: 14),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: online ? Colors.grey.shade200 : kAccent, foregroundColor: online ? Colors.black87 : const Color(0xFF3A2A00), padding: const EdgeInsets.all(16)),
            onPressed: _toggleOnline,
            child: Text(online ? 'Go offline' : 'Go online'),
          ),
        ),
      ]);

  Widget _offerCard(RideOffer o) {
    final t = o.trip;
    final pct = (_msLeft / o.expiresInMs).clamp(0.0, 1.0);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text('New ${t.product} request', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        Text(formatUgx(t.fare), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: kBrand)),
      ]),
      const SizedBox(height: 6),
      Text('${t.km.toStringAsFixed(1)} km · ~${t.minutes} min · ${t.paymentMethod.toUpperCase()}${t.surge > 1 ? ' · surge ${t.surge}×' : ''}', style: TextStyle(color: Colors.grey[700])),
      const SizedBox(height: 10),
      ClipRRect(borderRadius: BorderRadius.circular(4), child: LinearProgressIndicator(value: pct, color: kAccent, backgroundColor: Colors.grey.shade200, minHeight: 6)),
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: OutlinedButton(onPressed: () => setState(() => offer = null), style: OutlinedButton.styleFrom(padding: const EdgeInsets.all(14)), child: const Text('Decline'))),
        const SizedBox(width: 10),
        Expanded(
          flex: 2,
          child: FilledButton(
            style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: const Color(0xFF3A2A00), padding: const EdgeInsets.all(14)),
            onPressed: _accept,
            child: const Text('Accept'),
          ),
        ),
      ]),
    ]);
  }

  Widget _activeCard(Trip t) {
    final (label, action, next) = switch (t.status) {
      TripStatus.accepted => ('Driving to pickup', "I've arrived", TripStatus.arrived),
      TripStatus.arrived => ('At pickup', 'Start trip', TripStatus.inProgress),
      TripStatus.inProgress => ('Trip in progress', 'Complete trip', TripStatus.completed),
      _ => (t.status.label, 'Continue', TripStatus.completed),
    };
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 6),
      Text('${t.status == TripStatus.inProgress ? t.dropoff.label : t.pickup.label ?? ''} · ${formatUgx(t.fare)}',
          style: TextStyle(color: Colors.grey[700])),
      const SizedBox(height: 14),
      SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
          onPressed: () => _advance(next),
          child: Text(action),
        ),
      ),
    ]);
  }
}
