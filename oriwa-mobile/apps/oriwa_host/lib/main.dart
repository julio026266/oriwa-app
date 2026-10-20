import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

/// Oriwa Host base URL (same backend as the Rides/Captain apps).
const kBaseUrl = String.fromEnvironment('ORIWA_HOST', defaultValue: 'http://10.0.2.2:4000');
const kBrand = Color(0xFF0E4D3A);
const kAccent = Color(0xFFF5A623);

void main() => runApp(const OriwaHostApp());

class OriwaHostApp extends StatelessWidget {
  const OriwaHostApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Host',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorScheme: ColorScheme.fromSeed(seedColor: kBrand)),
        home: const HostDashboard(),
      );
}

String ugx(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return 'UGX $b';
}

class HostDashboard extends StatefulWidget {
  const HostDashboard({super.key});
  @override
  State<HostDashboard> createState() => _HostDashboardState();
}

class _HostDashboardState extends State<HostDashboard> {
  Map<String, dynamic>? snap;
  String? error;
  Timer? _poll;
  int _tab = 0; // 0 trips, 1 fleet

  @override
  void initState() {
    super.initState();
    _tick();
    _poll = Timer.periodic(const Duration(milliseconds: 1500), (_) => _tick());
  }

  Future<void> _tick() async {
    try {
      final r = await http.get(Uri.parse('$kBaseUrl/admin/snapshot')).timeout(const Duration(seconds: 4));
      if (r.statusCode == 200 && mounted) setState(() { snap = jsonDecode(r.body); error = null; });
    } catch (_) {
      if (mounted) setState(() => error = "Can't reach Oriwa Host at $kBaseUrl");
    }
  }

  Future<void> _setSurge(dynamic v) async {
    try {
      await http.put(Uri.parse('$kBaseUrl/rates/surge'),
          headers: {'content-type': 'application/json'},
          body: jsonEncode({'surge': v}));
      _tick();
    } catch (_) {}
  }

  @override
  void dispose() { _poll?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final s = snap;
    return Scaffold(
      backgroundColor: const Color(0xFFF2F5F1),
      appBar: AppBar(
        backgroundColor: kBrand, foregroundColor: Colors.white,
        title: Row(children: [
          const Text('Oriwa Host', style: TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(width: 8),
          if (s != null) Text(s['origin'] ?? '', style: const TextStyle(fontSize: 12, color: Colors.white70)),
        ]),
      ),
      body: s == null
          ? Center(child: Text(error ?? 'Connecting to Oriwa Host…'))
          : RefreshIndicator(
              onRefresh: _tick,
              child: ListView(padding: const EdgeInsets.all(14), children: [
                if (error != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(error!, style: const TextStyle(color: Colors.red))),
                _stats(s['stats']),
                const SizedBox(height: 12),
                _surge(s['surge']),
                const SizedBox(height: 12),
                _tabs(),
                const SizedBox(height: 8),
                if (_tab == 0) ..._trips(s['trips'] as List) else ..._fleet(s['captains'] as List),
              ]),
            ),
    );
  }

  Widget _stats(Map st) => Row(children: [
        _stat('${st['online']}', 'Captains on'),
        const SizedBox(width: 8),
        _stat('${st['live']}', 'Active trips'),
        const SizedBox(width: 8),
        _stat(ugx(st['commission']).replaceFirst('UGX ', ''), 'Commission'),
      ]);

  Widget _stat(String v, String k) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE1E6DF))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(v, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            Text(k, style: const TextStyle(fontSize: 11, color: Colors.black54)),
          ]),
        ),
      );

  Widget _surge(Map su) {
    final manual = su['manual'];
    final cur = su['boda'];
    Widget chip(String label, dynamic v) {
      final sel = (v == null && manual == null) || (v != null && manual == v);
      return Expanded(
        child: GestureDetector(
          onTap: () => _setSurge(v),
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 3),
            padding: const EdgeInsets.symmetric(vertical: 10),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              color: sel ? kBrand : Colors.white,
              border: Border.all(color: sel ? kBrand : const Color(0xFFE1E6DF)),
            ),
            child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: sel ? Colors.white : Colors.black87)),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE1E6DF))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          const Text('Rate control · surge', style: TextStyle(fontWeight: FontWeight.w700)),
          Text('$cur× ${manual == null ? '(demand)' : '(forced)'}', style: const TextStyle(color: Colors.black54, fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 8),
        Row(children: [chip('Auto', null), chip('1.5×', 1.5), chip('2×', 2)]),
      ]),
    );
  }

  Widget _tabs() => Row(children: [
        _tabBtn('Trips', 0),
        const SizedBox(width: 8),
        _tabBtn('Fleet', 1),
      ]);
  Widget _tabBtn(String label, int i) {
    final sel = _tab == i;
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() => _tab = i),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 9),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(9),
            color: sel ? kBrand : Colors.white,
            border: Border.all(color: sel ? kBrand : const Color(0xFFE1E6DF)),
          ),
          child: Text(label, style: TextStyle(fontWeight: FontWeight.w700, color: sel ? Colors.white : Colors.black87)),
        ),
      ),
    );
  }

  List<Widget> _trips(List trips) => trips.isEmpty
      ? [const Padding(padding: EdgeInsets.all(16), child: Text('No trips yet.', style: TextStyle(color: Colors.black54)))]
      : trips.map((t) {
          final cap = t['captain'];
          final st = (t['status'] as String).replaceAll('_', ' ');
          return Card(
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
            child: ListTile(
              dense: true,
              title: Text('${t['pickup']['label'] ?? '—'} → ${t['dropoff']['label'] ?? '—'}', maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${t['product']} · ${(t['paymentMethod'] ?? 'cash').toString().toUpperCase()}'
                  '${(t['surge'] ?? 1) > 1 ? ' · ${t['surge']}×' : ''}${cap != null ? ' · ${cap['name']}' : ''}'),
              trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(ugx(t['fare']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
                Text(st, style: TextStyle(fontSize: 11, color: _color(t['status']))),
              ]),
            ),
          );
        }).toList();

  List<Widget> _fleet(List caps) => caps.map((c) {
        final st = (c['status'] as String).replaceAll('_', ' ');
        return Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
          child: ListTile(
            dense: true,
            leading: CircleAvatar(backgroundColor: kBrand, radius: 16, child: Text((c['name'] as String).isNotEmpty ? c['name'][0] : '?', style: const TextStyle(color: Colors.white, fontSize: 13))),
            title: Text(c['name'] ?? ''),
            subtitle: Text('${c['product']} · ${c['plate'] ?? ''}${c['helmet'] != null ? ' · ⛑ ${c['helmet']}' : ''} · ${ugx(c['wallet'] ?? 0)}'),
            trailing: Text(st, style: TextStyle(fontSize: 11, color: _color(c['status']), fontWeight: FontWeight.w700)),
          ),
        );
      }).toList();

  Color _color(String s) => switch (s) {
        'completed' => const Color(0xFF1F9D57),
        'cancelled' || 'no_captains' => const Color(0xFFD6453D),
        'dispatching' => const Color(0xFFB07D00),
        'offline' => Colors.black38,
        _ => kBrand,
      };
}
