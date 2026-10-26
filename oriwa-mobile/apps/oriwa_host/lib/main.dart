import 'dart:async';
import 'package:flutter/material.dart';
import 'package:oriwa_core/oriwa_core.dart';

Future<void> main() async {
  await initOriwa();
  runApp(const OriwaHostApp());
}

class OriwaHostApp extends StatelessWidget {
  const OriwaHostApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Oriwa Host',
        debugShowCheckedModeBanner: false,
        theme: oriwaTheme(),
        home: const OriwaAuthGate(
          appName: 'Oriwa Host',
          tagline: 'Operations centre — dispatch, rates, captains and settlements.',
          child: HostDashboard(),
        ),
      );
}

class HostDashboard extends StatefulWidget {
  const HostDashboard({super.key});
  @override
  State<HostDashboard> createState() => _HostDashboardState();
}

class _HostDashboardState extends State<HostDashboard> {
  final api = OriwaApi();
  Map<String, dynamic>? snap;
  String? error;
  Timer? _poll;
  int tab = 0; // 0 trips · 1 captains · 2 rates

  @override
  void initState() {
    super.initState();
    _refresh();
    _poll = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
  }

  Future<void> _refresh() async {
    try {
      final s = await api.adminSnapshot();
      if (mounted) setState(() { snap = s; error = null; });
    } on OriwaException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = "Can't reach Oriwa right now — check your connection.");
    }
  }

  Future<void> _do(Future<void> Function() f, String done) async {
    try {
      await f();
      _snack(done);
      _refresh();
    } on OriwaException catch (e) {
      _snack(e.message);
    }
  }

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = snap;
    return Scaffold(
      appBar: AppBar(
        backgroundColor: kBrand, foregroundColor: Colors.white,
        title: Text('Oriwa Host${s != null ? ' · ${s['market']}' : ''}', style: const TextStyle(fontWeight: FontWeight.w800)),
        actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')],
      ),
      body: s == null ? _notReady() : RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(padding: const EdgeInsets.all(14), children: [
          _stats(Map<String, dynamic>.from(s['stats'] as Map)),
          const SizedBox(height: 12),
          _surge(Map<String, dynamic>.from(s['surge'] as Map)),
          const SizedBox(height: 12),
          SegmentedButton<int>(
            segments: [
              const ButtonSegment(value: 0, label: Text('Trips')),
              ButtonSegment(value: 1, label: Text('Captains${(s['stats']['pending_kyc'] as num) > 0 ? ' (${s['stats']['pending_kyc']})' : ''}')),
              const ButtonSegment(value: 2, label: Text('Rates')),
            ],
            selected: {tab}, onSelectionChanged: (v) => setState(() => tab = v.first),
          ),
          const SizedBox(height: 8),
          if (tab == 0) ..._trips(List<Map<String, dynamic>>.from((s['trips'] as List).map((e) => Map<String, dynamic>.from(e as Map)))),
          if (tab == 1) ..._captains(List<Map<String, dynamic>>.from((s['captains'] as List).map((e) => Map<String, dynamic>.from(e as Map)))),
          if (tab == 2) ..._rates(List<Map<String, dynamic>>.from(((s['rates'] as List?) ?? const []).map((e) => Map<String, dynamic>.from(e as Map)))),
        ]),
      ),
    );
  }

  Widget _notReady() {
    final notAdmin = error?.contains('admins only') ?? false;
    return Center(child: Padding(padding: const EdgeInsets.all(24), child: Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(notAdmin ? Icons.lock_outline : Icons.cloud_off, size: 48, color: kBrand),
      const SizedBox(height: 12),
      Text(notAdmin ? 'This account is not an Oriwa Host admin' : (error ?? 'Connecting to Oriwa…'),
          textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      if (notAdmin) Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          'Ask the Oriwa owner to add ${api.email ?? 'your email'} as an admin in Supabase, then pull to refresh.',
          textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54))),
      const SizedBox(height: 12),
      OutlinedButton(onPressed: _refresh, child: const Text('Try again')),
    ])));
  }

  Widget _box(Widget child) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: const Color(0xFFE1E6DF))),
        child: child,
      );

  Widget _stats(Map<String, dynamic> st) {
    Widget stat(String v, String k) => Expanded(child: _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(v, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text(k, style: const TextStyle(fontSize: 11, color: Colors.black54)),
        ])));
    return Column(children: [
      Row(children: [
        stat('${st['captains_on']}', 'Captains on'), const SizedBox(width: 8),
        stat('${st['live_trips']}', 'Live trips'), const SizedBox(width: 8),
        stat('${st['pending_kyc']}', 'Awaiting KYC'),
      ]),
      const SizedBox(height: 8),
      Row(children: [
        stat('${st['open_requests'] ?? 0}', 'Open requests'), const SizedBox(width: 8),
        stat('${st['completed_today']}', 'Completed today'), const SizedBox(width: 8),
        stat(formatUgx(st['commission_today'] as num).replaceFirst('UGX ', ''), 'Commission today'),
      ]),
    ]);
  }

  Widget _surge(Map<String, dynamic> su) {
    final manual = su['manual'] == null ? null : (su['manual'] as num).toDouble();
    Widget opt(String label, double? v) {
      final sel = manual == v;
      return Expanded(child: Padding(padding: const EdgeInsets.symmetric(horizontal: 3), child: sel
          ? FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand), onPressed: null, child: Text(label))
          : OutlinedButton(onPressed: () => _do(() => api.adminSetSurge(v), v == null ? 'Surge set to automatic' : 'Surge forced to $label'), child: Text(label))));
    }
    return _box(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Expanded(child: Text('Rate control · surge', style: TextStyle(fontWeight: FontWeight.w800))),
        Text('boda ${su['boda']}× · car ${su['car']}×', style: const TextStyle(color: Colors.black54, fontWeight: FontWeight.w600)),
      ]),
      const SizedBox(height: 8),
      Row(children: [opt('Auto', null), opt('1.5×', 1.5), opt('2×', 2.0)]),
    ]));
  }

  Color _statusColor(String s) => switch (s) {
        'completed' || 'approved' || 'online' => kGood,
        'cancelled' || 'no_captains' || 'rejected' => kBad,
        'dispatching' || 'pending' => kWarn,
        'offline' => Colors.black38,
        _ => kBrand,
      };

  List<Widget> _trips(List<Map<String, dynamic>> trips) => trips.isEmpty
      ? [const Padding(padding: EdgeInsets.all(20), child: Text('No trips yet.', style: TextStyle(color: Colors.black54)))]
      : [for (final t in trips) Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
          child: ListTile(
            dense: true,
            title: Text('${t['rider_name']} · ${t['pickup_label'] ?? '—'} → ${t['dropoff_label'] ?? '—'}', maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text('${t['product']} · ${PaymentMethod.parse(t['payment_method'] as String?).label} · ${t['payment_status']}'
                '${(t['surge'] as num) > 1 ? ' · ${t['surge']}×' : ''} · ${t['zone'] ?? ''}'),
            trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
              Text(formatUgx(t['fare'] as num), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13)),
              Text(t['open'] == true ? 'open on board' : (t['status'] as String).replaceAll('_', ' '),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _statusColor(t['status'] as String))),
            ]),
            onLongPress: ['dispatching', 'accepted', 'arrived', 'in_progress'].contains(t['status'])
                ? () => _do(() => api.cancelTrip(t['id'] as String, 'cancelled by Oriwa Host'), 'Trip cancelled') : null,
          ),
        )];

  List<Widget> _captains(List<Map<String, dynamic>> caps) => caps.isEmpty
      ? [const Padding(padding: EdgeInsets.all(20), child: Text('No captains have registered yet.', style: TextStyle(color: Colors.black54)))]
      : [for (final c in caps) Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
          child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(c['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800))),
              Text('${c['kyc']} · ${(c['status'] as String).replaceAll('_', ' ')}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _statusColor(c['kyc'] == 'approved' ? c['status'] as String : c['kyc'] as String))),
            ]),
            const SizedBox(height: 4),
            Text('${c['product']} · ${c['plate'] ?? ''} · helmet ${c['helmet'] ?? '—'} · ★ ${c['rating']}', style: const TextStyle(color: Colors.black54)),
            Text('NIN ${c['nin'] ?? '—'} · permit ${c['permit_class'] ?? '—'} · ${c['stage'] ?? '—'} · ${c['phone'] ?? ''}',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
            Text('Float ${formatUgx(c['wallet'] as num)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if ((c['emergency_contacts'] as List?)?.isNotEmpty ?? false) Text(
                'Emergency: ${[for (final e in (c['emergency_contacts'] as List)) '${e['name']} ${e['phone']}'].join(' · ')}',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final d in DocType.values) Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(_hasDoc(c, d) ? Icons.check_circle : Icons.cancel,
                    size: 16, color: _hasDoc(c, d) ? kGood : kBad),
                label: Text(d.label, style: const TextStyle(fontSize: 11)),
              ),
            ]),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              if (_docCount(c) > 0) OutlinedButton.icon(
                onPressed: () => _showDocuments(c), icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('View documents')),
              if (c['kyc'] != 'approved') FilledButton(
                style: FilledButton.styleFrom(backgroundColor: kGood),
                onPressed: _docCount(c) < DocType.values.length ? null
                    : () => _do(() => api.adminSetKyc(c['id'] as String, 'approved'), '${c['name']} approved'),
                child: Text(_docCount(c) < DocType.values.length ? 'Approve (photos missing)' : 'Approve')),
              if (c['kyc'] != 'rejected') OutlinedButton(
                onPressed: () => _do(() => api.adminSetKyc(c['id'] as String, 'rejected'), '${c['name']} rejected'),
                child: Text(c['kyc'] == 'approved' ? 'Suspend' : 'Reject')),
              OutlinedButton(onPressed: () => _addFloat(c), child: const Text('Add float')),
            ]),
          ])),
        )];

  bool _hasDoc(Map<String, dynamic> c, DocType d) => (c['documents'] as Map?)?.containsKey(d.wire) ?? false;
  int _docCount(Map<String, dynamic> c) => DocType.values.where((d) => _hasDoc(c, d)).length;

  /// Opens each uploaded photo through a 10-minute private link.
  Future<void> _showDocuments(Map<String, dynamic> c) async {
    final docs = Map<String, dynamic>.from((c['documents'] as Map?) ?? const {});
    final urls = <DocType, String>{};
    for (final d in DocType.values) {
      final path = docs[d.wire];
      if (path == null) continue;
      try { urls[d] = await api.documentUrl(path as String); } catch (_) {}
    }
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (ctx) => Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text('${c['name']} — documents', style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('NIN ${c['nin'] ?? '—'} · permit ${c['permit_class'] ?? '—'} · ${c['plate'] ?? ''}'),
          trailing: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.pop(ctx)),
        ),
        Flexible(child: ListView(shrinkWrap: true, padding: const EdgeInsets.fromLTRB(12, 0, 12, 12), children: [
          for (final d in DocType.values) Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(d.label, style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              urls[d] == null
                  ? const Text('Not uploaded', style: TextStyle(color: kBad))
                  : ClipRRect(borderRadius: BorderRadius.circular(10), child: InteractiveViewer(
                      child: Image.network(urls[d]!, fit: BoxFit.contain,
                          loadingBuilder: (_, child, p) => p == null ? child
                              : const SizedBox(height: 160, child: Center(child: CircularProgressIndicator())),
                          errorBuilder: (_, __, ___) => const Text('Could not load this photo')))),
            ]),
          ),
        ])),
      ]),
    ));
  }

  Future<void> _addFloat(Map<String, dynamic> c) async {
    final amount = TextEditingController(text: '5000');
    final note = TextEditingController(text: 'Float paid in cash at the Oriwa office');
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('Add float for ${c['name']}'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: amount, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Amount (UGX, negative to deduct)')),
        TextField(controller: note, decoration: const InputDecoration(labelText: 'Note')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ));
    final a = int.tryParse(amount.text.replaceAll(',', '').trim());
    if (ok == true && a != null) {
      await _do(() => api.adminAdjustWallet(c['id'] as String, a, note.text.trim()), 'Float updated');
    }
  }

  List<Widget> _rates(List<Map<String, dynamic>> rates) => [
        for (final r in rates) Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
          child: ListTile(
            title: Text((r['product'] as String) == 'boda' ? 'Boda' : 'Car', style: const TextStyle(fontWeight: FontWeight.w800)),
            subtitle: Text('Base ${formatUgx(r['base'] as num)} · ${formatUgx(r['per_km'] as num)}/km · '
                '${formatUgx(r['per_min'] as num)}/min · minimum ${formatUgx(r['min_fare'] as num)}'),
            trailing: const Icon(Icons.edit),
            onTap: () => _editRates(r),
          ),
        ),
        const Padding(padding: EdgeInsets.all(8), child: Text(
            'Fare = base + per-km + per-minute, times surge, rounded to UGX 100, never below the minimum.',
            style: TextStyle(color: Colors.black54, fontSize: 12))),
      ];

  Future<void> _editRates(Map<String, dynamic> r) async {
    final c = {for (final k in ['base', 'per_km', 'per_min', 'min_fare']) k: TextEditingController(text: '${r[k]}')};
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text('${r['product']} rates (UGX)'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final e in c.entries) TextField(controller: e.value, keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: e.key.replaceAll('_', ' '))),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    ));
    if (ok != true) return;
    final v = {for (final e in c.entries) e.key: int.tryParse(e.value.text.trim())};
    if (v.values.any((x) => x == null)) { _snack('Rates must be whole numbers'); return; }
    await _do(() => api.adminSetRates(r['product'] as String, v['base']!, v['per_km']!, v['per_min']!, v['min_fare']!), 'Rates saved');
  }
}
