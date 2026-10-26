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
          brand: OriwaBrand.host,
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
  int tab = 0; // see _tabs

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
        backgroundColor: OriwaBrand.host.background, foregroundColor: Colors.white,
        titleSpacing: 8,
        title: Row(children: [
          const OriwaMark(brand: OriwaBrand.host, size: 34),
          const SizedBox(width: 8),
          Expanded(child: Text('Oriwa Host${s != null ? ' · ${s['market']}' : ''}', overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800))),
        ]),
        actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')],
      ),
      body: s == null ? _notReady() : RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(padding: const EdgeInsets.all(14), children: [
          _stats(Map<String, dynamic>.from(s['stats'] as Map)),
          const SizedBox(height: 12),
          _surge(Map<String, dynamic>.from(s['surge'] as Map)),
          const SizedBox(height: 12),
          SizedBox(height: 40, child: ListView(scrollDirection: Axis.horizontal, children: [
            for (var i = 0; i < _tabs.length; i++) Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(
                label: Text(_tabLabel(i, Map<String, dynamic>.from(s['stats'] as Map))),
                selected: tab == i, selectedColor: kAccent.withValues(alpha: .35),
                onSelected: (_) => setState(() => tab = i),
              ),
            ),
          ])),
          const SizedBox(height: 8),
          ..._tab(s),
        ]),
      ),
    );
  }

  static const _tabs = ['Trips', 'Captains', 'Riders', 'Services', 'Promos', 'Banners', 'Support', 'Rates'];

  String _tabLabel(int i, Map<String, dynamic> st) {
    final n = switch (i) {
      0 => (st['scheduled'] as num?) ?? 0,
      1 => (st['pending_kyc'] as num?) ?? 0,
      6 => (st['open_tickets'] as num?) ?? 0,
      _ => 0,
    };
    return n > 0 ? '${_tabs[i]} ($n)' : _tabs[i];
  }

  List<Map<String, dynamic>> _rows(dynamic v) =>
      [for (final e in (v as List?) ?? const []) Map<String, dynamic>.from(e as Map)];

  List<Widget> _tab(Map<String, dynamic> s) => switch (tab) {
        0 => [..._scheduled(_rows(s['scheduled'])), ..._trips(_rows(s['trips']))],
        1 => _captains(_rows(s['captains'])),
        2 => _riders(_rows(s['riders'])),
        3 => _services(_rows(s['rates']), Map<String, dynamic>.from((s['options'] as Map?) ?? const {})),
        4 => _promos(_rows(s['promos'])),
        5 => _banners(_rows(s['announcements'])),
        6 => _tickets(_rows(s['tickets'])),
        _ => _rates(_rows(s['rates'])),
      };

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
      const SizedBox(height: 8),
      Row(children: [
        stat('${st['scheduled'] ?? 0}', 'Scheduled'), const SizedBox(width: 8),
        stat('${st['riders'] ?? 0}', 'Riders'), const SizedBox(width: 8),
        stat(formatUgx((st['promo_cost_today'] as num?) ?? 0).replaceFirst('UGX ', ''), 'Promo cost today'),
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
            subtitle: Text('${t['kind'] == 'delivery' ? 'parcel · ' : ''}${t['product']} · '
                '${PaymentMethod.parse(t['payment_method'] as String?).label} · ${t['payment_status']}'
                '${(t['surge'] as num) > 1 ? ' · ${t['surge']}×' : ''}'
                '${t['promo_code'] != null ? ' · ${t['promo_code']} −${formatUgx((t['discount'] as num?) ?? 0)}' : ''}'
                ' · ${t['zone'] ?? ''}'),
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
            title: Text((r['label'] as String?) ?? ((r['product'] as String) == 'boda' ? 'Boda' : 'Car'),
                style: const TextStyle(fontWeight: FontWeight.w800)),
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

  // ------------------------------------------------------------ shared UI
  Widget _card(Widget child) => Card(
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
        child: child,
      );

  Widget _hint(String text) => Padding(padding: const EdgeInsets.all(8),
      child: Text(text, style: const TextStyle(color: Colors.black54, fontSize: 12)));

  Widget _addButton(String label, VoidCallback onTap) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(14)),
          onPressed: onTap, icon: const Icon(Icons.add), label: Text(label)),
      );

  String _when(dynamic iso) => iso == null ? '—' : formatWhen(DateTime.parse(iso as String).toLocal());

  /// A simple form dialog: returns the entered values keyed by label, or null.
  Future<Map<String, String>?> _form(String title, Map<String, String> fields,
      {Map<String, List<String>> choices = const {}, Map<String, bool> switches = const {}}) async {
    final c = {for (final e in fields.entries) e.key: TextEditingController(text: e.value)};
    final pick = {for (final e in choices.entries) e.key: (fields[e.key] ?? e.value.first)};
    final sw = Map<String, bool>.from(switches);
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        for (final k in fields.keys)
          if (choices.containsKey(k))
            DropdownButtonFormField<String>(
              value: pick[k], decoration: InputDecoration(labelText: k),
              items: [for (final o in choices[k]!) DropdownMenuItem(value: o, child: Text(o))],
              onChanged: (v) => set(() => pick[k] = v ?? pick[k]!),
            )
          else
            TextField(controller: c[k], decoration: InputDecoration(labelText: k),
                keyboardType: k.contains('UGX') || k.contains('%') || k.contains('uses') || k.contains('days') || k.contains('per rider')
                    ? TextInputType.number : TextInputType.text),
        for (final k in sw.keys) SwitchListTile(contentPadding: EdgeInsets.zero, title: Text(k), value: sw[k]!,
            onChanged: (v) => set(() => sw[k] = v)),
      ])),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    )));
    if (ok != true) return null;
    return {
      for (final k in fields.keys) k: choices.containsKey(k) ? pick[k]! : c[k]!.text.trim(),
      for (final k in sw.keys) k: sw[k]! ? 'yes' : 'no',
    };
  }

  int? _int(String? v) => v == null || v.isEmpty ? null : int.tryParse(v.replaceAll(',', ''));

  // ------------------------------------------------------------ scheduled bookings
  List<Widget> _scheduled(List<Map<String, dynamic>> rows) => rows.isEmpty ? const [] : [
        const Padding(padding: EdgeInsets.fromLTRB(4, 4, 4, 6),
            child: Text('Upcoming bookings', style: TextStyle(fontWeight: FontWeight.w800))),
        for (final t in rows) _card(ListTile(
          dense: true,
          leading: const Icon(Icons.event, color: kAccent),
          title: Text('${t['rider_name']} · ${t['pickup_label'] ?? '—'} → ${t['dropoff_label'] ?? '—'}', maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${_when(t['scheduled_for'])} · ${t['kind'] == 'delivery' ? 'parcel · ' : ''}${t['product']} · '
              '${PaymentMethod.parse(t['payment_method'] as String?).label}'),
          trailing: Text(formatUgx(((t['fare'] as num?) ?? 0) - ((t['discount'] as num?) ?? 0)),
              style: const TextStyle(fontWeight: FontWeight.w800)),
          onLongPress: () => _do(() => api.cancelTrip(t['id'] as String, 'cancelled by Oriwa Host'), 'Booking cancelled'),
        )),
        _hint('Bookings start finding a captain 10 minutes before pickup. Long-press to cancel.'),
        const Divider(),
      ];

  // ------------------------------------------------------------ riders
  List<Widget> _riders(List<Map<String, dynamic>> rows) => rows.isEmpty
      ? [_hint('No riders yet.')]
      : [for (final r in rows) _card(ListTile(
          title: Text('${r['name']}${r['blocked'] == true ? ' · suspended' : ''}',
              style: TextStyle(fontWeight: FontWeight.w800, color: r['blocked'] == true ? kBad : null)),
          subtitle: Text('${r['phone'] ?? 'no phone'} · ${r['completed']} trips · ${r['cancelled']} cancelled'
              '${r['blocked_reason'] != null ? '\nReason: ${r['blocked_reason']}' : ''}'),
          trailing: r['blocked'] == true
              ? OutlinedButton(onPressed: () => _do(() => api.adminSetRiderBlocked(r['id'] as String, false), '${r['name']} restored'),
                  child: const Text('Restore'))
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: kBad),
                  onPressed: () async {
                    final v = await _form('Suspend ${r['name']}', {'Reason': ''});
                    if (v != null) await _do(() => api.adminSetRiderBlocked(r['id'] as String, true, v['Reason']), '${r['name']} suspended');
                  },
                  child: const Text('Suspend')),
        ))];

  // ------------------------------------------------------------ services
  List<Widget> _services(List<Map<String, dynamic>> rates, Map<String, dynamic> o) => [
        for (final r in rates) _card(SwitchListTile(
          title: Text((r['label'] as String?) ?? r['product'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${r['tagline'] ?? ''}\n${r['enabled'] == false ? 'Riders see "Currently unavailable"' : 'Live for riders'}'),
          isThreeLine: true,
          value: r['enabled'] != false,
          onChanged: (v) => _do(() => api.adminSetService(r['product'] as String, enabled: v),
              v ? '${r['label']} switched on' : '${r['label']} switched off'),
          secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () async {
            final v = await _form('Edit ${r['product']} service', {'Name': (r['label'] as String?) ?? '', 'Tagline': (r['tagline'] as String?) ?? ''});
            if (v != null) await _do(() => api.adminSetService(r['product'] as String, label: v['Name'], tagline: v['Tagline']), 'Service updated');
          }),
        )),
        _card(SwitchListTile(
          title: const Text('Parcel delivery', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('By boda · delivery fee ${formatUgx((o['delivery_fee'] as num?) ?? 0)}'),
          value: o['deliveries_enabled'] == true,
          onChanged: (v) => _do(() => api.adminSetOptions(deliveries: v), v ? 'Deliveries on' : 'Deliveries paused'),
        )),
        _card(SwitchListTile(
          title: const Text('Scheduled trips', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: const Text('Riders book 20 minutes to 7 days ahead, no surge'),
          value: o['scheduling_enabled'] == true,
          onChanged: (v) => _do(() => api.adminSetOptions(scheduling: v), v ? 'Scheduling on' : 'Scheduling paused'),
        )),
        _card(ListTile(
          title: const Text('Delivery fee & support line', style: TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${formatUgx((o['delivery_fee'] as num?) ?? 0)} added to parcel fares · support ${o['support_phone'] ?? 'not set'}'),
          trailing: const Icon(Icons.edit),
          onTap: () async {
            final v = await _form('Delivery & support', {
              'Delivery fee (UGX)': '${o['delivery_fee'] ?? 0}', 'Support phone': (o['support_phone'] as String?) ?? '',
            });
            if (v == null) return;
            final fee = _int(v['Delivery fee (UGX)']);
            if (fee == null) { _snack('Delivery fee must be a whole number'); return; }
            await _do(() => api.adminSetOptions(deliveryFee: fee, supportPhone: v['Support phone']), 'Saved');
          },
        )),
        _hint('Switched-off services stay visible in Oriwa Rides as "Currently unavailable", like a closed stage.'),
      ];

  // ------------------------------------------------------------ promos
  List<Widget> _promos(List<Map<String, dynamic>> rows) => [
        _addButton('New promo code', () => _editPromo(null)),
        if (rows.isEmpty) _hint('No promo codes yet. Riders enter codes on the payment step; Oriwa pays the discount.'),
        for (final p in rows) _card(SwitchListTile(
          title: Text('${p['code']}', style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: .5)),
          subtitle: Text('${p['kind'] == 'percent' ? '${p['value']}% off' : '${formatUgx(p['value'] as num)} off'}'
              '${p['max_discount'] != null ? ' (max ${formatUgx(p['max_discount'] as num)})' : ''}'
              '${p['product'] != null ? ' · ${p['product']} only' : ''}'
              ' · ${p['per_rider']} per rider${p['max_uses'] != null ? ' · ${p['max_uses']} total' : ''}'
              '${p['expires_at'] != null ? ' · ends ${_when(p['expires_at'])}' : ''}'
              '\nUsed ${p['uses']}× · cost ${formatUgx((p['cost'] as num?) ?? 0)}'
              '${p['description'] != null ? ' · ${p['description']}' : ''}'),
          isThreeLine: true,
          value: p['active'] == true,
          onChanged: (v) => _do(() => api.adminSetPromoActive(p['code'] as String, v), v ? '${p['code']} on' : '${p['code']} off'),
          secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () => _editPromo(p)),
        )),
      ];

  Future<void> _editPromo(Map<String, dynamic>? p) async {
    final v = await _form(p == null ? 'New promo code' : 'Edit ${p['code']}', {
      'Code': (p?['code'] as String?) ?? 'ISHAKA20',
      'Type': p?['kind'] == 'flat' ? 'UGX off' : '% off',
      'Value (% or UGX)': '${p?['value'] ?? 20}',
      'Max discount UGX (optional)': p?['max_discount'] == null ? '' : '${p!['max_discount']}',
      'Service': (p?['product'] as String?) ?? 'any',
      'Max uses (optional)': p?['max_uses'] == null ? '' : '${p!['max_uses']}',
      'Uses per rider': '${p?['per_rider'] ?? 1}',
      'Ends in days (optional)': '',
      'Description': (p?['description'] as String?) ?? '',
    }, choices: {'Type': ['% off', 'UGX off'], 'Service': ['any', 'boda', 'car']});
    if (v == null) return;
    final value = _int(v['Value (% or UGX)']);
    if (value == null) { _snack('Enter a number for the value'); return; }
    final days = _int(v['Ends in days (optional)']);
    await _do(() => api.adminSavePromo(
          code: v['Code']!, kind: v['Type'] == 'UGX off' ? 'flat' : 'percent', value: value,
          maxDiscount: _int(v['Max discount UGX (optional)']),
          product: v['Service'] == 'any' ? null : v['Service'],
          maxUses: _int(v['Max uses (optional)']), perRider: _int(v['Uses per rider']) ?? 1,
          expiresAt: days == null ? (p?['expires_at'] == null ? null : DateTime.parse(p!['expires_at'] as String))
              : DateTime.now().add(Duration(days: days)),
          description: v['Description']!.isEmpty ? null : v['Description'],
          active: p == null ? true : p['active'] == true,
        ), 'Promo saved');
  }

  // ------------------------------------------------------------ banners
  List<Widget> _banners(List<Map<String, dynamic>> rows) => [
        _addButton('New banner', () => _editBanner(null)),
        if (rows.isEmpty) _hint('Banners appear on the Oriwa Rides home screen (and in Oriwa Captain for captain banners).'),
        for (final a in rows) _card(ListTile(
          leading: Icon(Icons.campaign, color: a['active'] == true ? kAccent : Colors.black26),
          title: Text(a['title'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${a['body'] ?? ''}\nFor ${a['audience']} · ${a['active'] == true ? 'showing' : 'hidden'}'
              '${a['ends_at'] != null ? ' · until ${_when(a['ends_at'])}' : ''}'),
          isThreeLine: true,
          onTap: () => _editBanner(a),
          trailing: IconButton(icon: const Icon(Icons.delete_outline, color: kBad),
              onPressed: () => _do(() => api.adminDeleteAnnouncement(a['id'] as String), 'Banner deleted')),
        )),
      ];

  Future<void> _editBanner(Map<String, dynamic>? a) async {
    final v = await _form(a == null ? 'New banner' : 'Edit banner', {
      'Title': (a?['title'] as String?) ?? '',
      'Message': (a?['body'] as String?) ?? '',
      'Show to': (a?['audience'] as String?) ?? 'riders',
      'Show for days (optional)': '',
    }, choices: {'Show to': ['riders', 'captains', 'all']}, switches: {'Showing': a == null || a['active'] == true});
    if (v == null) return;
    final days = _int(v['Show for days (optional)']);
    await _do(() => api.adminSaveAnnouncement(
          id: a?['id'] as String?, title: v['Title']!, body: v['Message']!.isEmpty ? null : v['Message'],
          audience: v['Show to']!, active: v['Showing'] == 'yes',
          endsAt: days == null ? (a?['ends_at'] == null ? null : DateTime.parse(a!['ends_at'] as String))
              : DateTime.now().add(Duration(days: days)),
        ), 'Banner saved');
  }

  // ------------------------------------------------------------ support
  List<Widget> _tickets(List<Map<String, dynamic>> rows) => rows.isEmpty
      ? [_hint('No help requests. Riders and captains send them from Help & Support.')]
      : [for (final k in rows) _card(Padding(padding: const EdgeInsets.all(12), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(k['subject'] as String, style: const TextStyle(fontWeight: FontWeight.w800))),
              Text(k['status'] as String, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                  color: k['status'] == 'open' ? kWarn : k['status'] == 'answered' ? kGood : Colors.black45)),
            ]),
            Text('${k['app'] == 'captain' ? 'Captain' : 'Rider'} ${k['name'] ?? ''} · ${k['contact'] ?? ''} · ${_when(k['created_at'])}'
                '${k['trip_id'] != null ? ' · about a trip' : ''}',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
            const SizedBox(height: 6),
            Text(k['body'] as String),
            if (k['reply'] != null) Padding(padding: const EdgeInsets.only(top: 6),
                child: Text('Reply: ${k['reply']}', style: const TextStyle(color: kBrand, fontWeight: FontWeight.w600))),
            if (k['status'] != 'closed') Align(alignment: Alignment.centerRight, child: TextButton.icon(
              icon: const Icon(Icons.reply), label: const Text('Reply'),
              onPressed: () async {
                final v = await _form('Reply to ${k['name'] ?? 'user'}', {'Reply': ''}, switches: {'Close request': false});
                if (v == null || v['Reply']!.isEmpty) return;
                await _do(() => api.adminReplyTicket(k['id'] as String, v['Reply']!, close: v['Close request'] == 'yes'), 'Reply sent');
              },
            )),
          ])))];
}
