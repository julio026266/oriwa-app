import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:oriwa_core/oriwa_core.dart';
import 'package:url_launcher/url_launcher.dart';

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
    return ExitGuard(appName: 'Oriwa Host', child: Scaffold(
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
    ));
  }

  static const _tabs = ['Live', 'Payments', 'Trips', 'Captains', 'Special', 'Riders', 'Stages', 'Places', 'Services', 'Promos', 'Banners', 'Support', 'Rates', 'Backup'];

  String _tabLabel(int i, Map<String, dynamic> st) {
    final n = switch (_tabs[i]) {
      'Live' => (st['live_trips'] as num?) ?? 0,
      'Payments' => (st['pending_payments'] as num?) ?? 0,
      'Trips' => (st['scheduled'] as num?) ?? 0,
      'Captains' => (st['pending_kyc'] as num?) ?? 0,
      'Special' => (st['pending_class'] as num?) ?? 0,
      'Support' => (st['open_tickets'] as num?) ?? 0,
      _ => 0,
    };
    return n > 0 ? '${_tabs[i]} ($n)' : _tabs[i];
  }

  List<Map<String, dynamic>> _rows(dynamic v) =>
      [for (final e in (v as List?) ?? const []) Map<String, dynamic>.from(e as Map)];

  List<Widget> _tab(Map<String, dynamic> s) => switch (_tabs[tab]) {
        'Live' => _live(_rows(s['links']), _rows(s['captains'])),
        'Payments' => _payments(_rows(s['deposits']), Map<String, dynamic>.from((s['options'] as Map?) ?? const {})),
        'Trips' => [..._scheduled(_rows(s['scheduled'])), ..._trips(_rows(s['trips']))],
        'Captains' => _captains(_rows(s['captains']), Map<String, dynamic>.from((s['captain_badges'] as Map?) ?? const {}),
            _rows(s['stages'])),
        'Stages' => _stages(_rows(s['stages'])),
        'Special' => _special(_rows(s['classes']), _rows(s['captains'])),
        'Riders' => _riders(_rows(s['riders'])),
        'Places' => _places(_rows(s['places'])),
        'Services' => [_dispatchCard(Map<String, dynamic>.from((s['options'] as Map?) ?? const {})),
              _floatsCard(Map<String, dynamic>.from((s['options'] as Map?) ?? const {})),
              ..._services(_rows(s['rates']), Map<String, dynamic>.from((s['options'] as Map?) ?? const {}))],
        'Promos' => _promos(_rows(s['promos'])),
        'Banners' => _banners(_rows(s['announcements'])),
        'Support' => _tickets(_rows(s['tickets'])),
        'Rates' => _rates(_rows(s['rates'])),
        _ => _backup(_rows(s['archive']), (s['archive_count'] as num?)?.toInt() ?? 0, _rows(s['deleted_profiles'])),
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

  static const _ended = ['completed', 'cancelled', 'no_captains'];

  List<Widget> _trips(List<Map<String, dynamic>> trips) => trips.isEmpty
      ? [const Padding(padding: EdgeInsets.all(20), child: Text('No trips on the dashboard.', style: TextStyle(color: Colors.black54)))]
      : [
        if (trips.any((t) => _ended.contains(t['status']))) Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(14)),
            onPressed: () => _clearTrips(null),
            icon: const Icon(Icons.cleaning_services),
            label: const Text('Clear finished trips (saved to Backup)'),
          ),
        ),
        _hint('Long-press a live trip to cancel it. Long-press a finished trip to move it to the backup.'),
        for (final t in trips) Card(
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
              if (t['estimated_fare'] != null && t['estimated_fare'] != t['fare'])
                Text('est. ${formatUgx(t['estimated_fare'] as num)}', style: const TextStyle(fontSize: 10, color: Colors.black45)),
              Text(t['open'] == true ? 'open on board' : (t['status'] as String).replaceAll('_', ' '),
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: _statusColor(t['status'] as String))),
            ]),
            leading: Icon(t['product'] == 'boda' ? Icons.two_wheeler : Icons.directions_car_filled,
                color: t['product'] == 'boda' ? kBrand2 : const Color(0xFF1565C0)),
            onLongPress: ['dispatching', 'accepted', 'arrived', 'in_progress'].contains(t['status'])
                ? () => _do(() => api.cancelTrip(t['id'] as String, 'cancelled by Oriwa Host'), 'Trip cancelled')
                : _ended.contains(t['status']) ? () => _clearTrips([t['id'] as String]) : null,
          ),
        )];

  List<Widget> _captains(List<Map<String, dynamic>> caps, Map<String, dynamic> badges, List<Map<String, dynamic>> stages) => caps.isEmpty
      ? [const Padding(padding: EdgeInsets.all(20), child: Text('No captains have registered yet.', style: TextStyle(color: Colors.black54)))]
      : [for (final c in caps) Card(
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11), side: const BorderSide(color: Color(0xFFE1E6DF))),
          child: Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _avatar(c),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                VerifiedName(c['name'] as String, verified: c['kyc'] == 'approved'),
                Row(children: [
                  Icon(c['product'] == 'boda' ? Icons.two_wheeler : (c['vehicle_class'] as String? ?? '').contains('truck')
                      ? Icons.local_shipping : Icons.directions_car_filled,
                      size: 16, color: c['product'] == 'boda' ? kBrand2 : const Color(0xFF1565C0)),
                  const SizedBox(width: 4),
                  Text(captainRole(c['product'] as String, c['vehicle_class'] as String?),
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
              ])),
              Text('${c['kyc']} · ${(c['status'] as String).replaceAll('_', ' ')}',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: _statusColor(c['kyc'] == 'approved' ? c['status'] as String : c['kyc'] as String))),
            ]),
            const SizedBox(height: 4),
            Text('${c['plate'] ?? ''}${c['product'] == 'boda' ? ' · helmet ${c['helmet'] ?? '—'}' : ''}', style: const TextStyle(color: Colors.black54)),
            Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: CaptainBadges(
              verified: c['kyc'] == 'approved',
              rating: ((c['rating'] as num?) ?? 5).toDouble(),
              trips: ((badges[c['id']] as Map?)?['trips'] as num?)?.toInt() ?? 0,
              stage: ((badges[c['id']] as Map?)?['stage'] as String?),
            )),
            Text('NIN ${c['nin'] ?? '—'} · permit ${c['permit_class'] ?? '—'}'
                '${(badges[c['id']] as Map?)?['stage'] == null ? ' · typed stage: ${c['stage'] ?? '—'}' : ''} · ${c['phone'] ?? ''}',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
            Text('Float ${formatUgx(c['wallet'] as num)}', style: const TextStyle(fontWeight: FontWeight.w700)),
            if (c['vehicle_make'] != null || c['vehicle_class'] != null) Text(
                '${[c['vehicle_color'], c['vehicle_make'], c['vehicle_model'], c['vehicle_year']].where((x) => x != null).join(' ')}'
                '${c['vehicle_class'] != null ? ' · ${c['vehicle_class']} (${c['class_status']})' : ''}'
                '${c['host_grade'] != null ? ' · grade ${c['host_grade']}/5' : ''}',
                style: const TextStyle(color: kBrand2, fontWeight: FontWeight.w600, fontSize: 12.5)),
            if ((c['emergency_contacts'] as List?)?.isNotEmpty ?? false) Text(
                'Emergency: ${[for (final e in (c['emergency_contacts'] as List)) '${e['name']} ${e['phone']}'].join(' · ')}',
                style: const TextStyle(color: Colors.black54, fontSize: 12)),
            const SizedBox(height: 6),
            Wrap(spacing: 6, runSpacing: 4, children: [
              for (final d in _needDocs(c)) Chip(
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
                onPressed: ((c['missing_documents'] as List?)?.isNotEmpty ?? false) ? null
                    : () => _do(() => api.adminSetKyc(c['id'] as String, 'approved'), '${c['name']} approved'),
                child: Text(((c['missing_documents'] as List?)?.isNotEmpty ?? false) ? 'Approve (photos missing)' : 'Approve')),
              if (c['kyc'] != 'rejected') OutlinedButton(
                onPressed: () => _do(() => api.adminSetKyc(c['id'] as String, 'rejected'), '${c['name']} rejected'),
                child: Text(c['kyc'] == 'approved' ? 'Suspend' : 'Reject')),
              OutlinedButton(onPressed: () => _addFloat(c), child: const Text('Add float')),
              OutlinedButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => CaptainProfilePage(api: api, captainId: c['id'] as String))),
                  icon: const Icon(Icons.reviews_outlined, size: 18), label: const Text('Profile & feedback')),
              if (stages.isNotEmpty) OutlinedButton.icon(onPressed: () => _setCaptainStage(c, stages),
                  icon: const Icon(Icons.place, size: 18), label: const Text('Set stage')),
              IconButton(tooltip: 'Call', icon: const Icon(Icons.call, color: kBrand), onPressed: () => callNumber(c['phone'] as String?)),
              IconButton(tooltip: 'Chat', icon: const Icon(Icons.chat_bubble_outline, color: kBrand),
                  onPressed: () => _chatWith(c['user_id'] as String?, 'captain', c['name'] as String, c['phone'] as String?)),
              IconButton(tooltip: 'Delete profile', icon: const Icon(Icons.delete_forever, color: kBad),
                  onPressed: () => _deleteCaptain(c)),
            ]),
          ])),
        )];

  bool _hasDoc(Map<String, dynamic> c, DocType d) => (c['documents'] as Map?)?.containsKey(d.wire) ?? false;
  int _docCount(Map<String, dynamic> c) => DocType.values.where((d) => _hasDoc(c, d)).length;
  List<DocType> _needDocs(Map<String, dynamic> c) {
    final req = (c['required_documents'] as List?)?.map((e) => DocType.parse(e as String)).whereType<DocType>().toList();
    return req ?? DocType.requiredFor(c['product'] as String, vehicleClass: c['vehicle_class'] as String?);
  }

  final _avatarUrls = <String, Future<String>>{};
  Widget _avatar(Map<String, dynamic> c, {double r = 22}) {
    final path = (c['documents'] as Map?)?['profile_photo'] as String?;
    final boda = c['product'] == 'boda';
    final fallback = CircleAvatar(radius: r, backgroundColor: boda ? kBrand2 : const Color(0xFF1565C0),
        child: Icon(boda ? Icons.two_wheeler : Icons.directions_car_filled, color: Colors.white, size: r));
    if (path == null) return fallback;
    final f = _avatarUrls.putIfAbsent(path, () => api.documentUrl(path));
    return FutureBuilder<String>(future: f, builder: (_, snap) => snap.hasData
        ? CircleAvatar(radius: r, backgroundImage: NetworkImage(snap.data!))
        : fallback);
  }

  /// Opens each uploaded photo through a 10-minute private link.
  Future<void> _showDocuments(Map<String, dynamic> c) async {
    final docs = Map<String, dynamic>.from((c['documents'] as Map?) ?? const {});
    final urls = <DocType, String>{};
    for (final d in _needDocs(c)) {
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
          for (final d in _needDocs(c)) Padding(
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
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            IconButton(tooltip: 'Call', icon: const Icon(Icons.call, color: kBrand), onPressed: () => callNumber(r['phone'] as String?)),
            IconButton(tooltip: 'Chat', icon: const Icon(Icons.chat_bubble_outline, color: kBrand),
                onPressed: () => _chatWith(r['user_id'] as String?, 'rides', r['name'] as String, r['phone'] as String?)),
            IconButton(tooltip: 'Delete profile', icon: const Icon(Icons.delete_forever, color: kBad),
                onPressed: () => _deleteRider(r)),
            r['blocked'] == true
              ? OutlinedButton(onPressed: () => _do(() => api.adminSetRiderBlocked(r['id'] as String, false), '${r['name']} restored'),
                  child: const Text('Restore'))
              : OutlinedButton(
                  style: OutlinedButton.styleFrom(foregroundColor: kBad),
                  onPressed: () async {
                    final v = await _form('Suspend ${r['name']}', {'Reason': ''});
                    if (v != null) await _do(() => api.adminSetRiderBlocked(r['id'] as String, true, v['Reason']), '${r['name']} suspended');
                  },
                  child: const Text('Suspend')),
          ]),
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
            Align(alignment: Alignment.centerRight, child: Wrap(spacing: 4, children: [
              if ((k['contact'] as String?)?.contains('@') == false)
                TextButton.icon(icon: const Icon(Icons.call), label: const Text('Call'),
                    onPressed: () => callNumber(k['contact'] as String?)),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: kBrand),
                icon: const Icon(Icons.chat_bubble_outline), label: const Text('Open chat'),
                onPressed: () async {
                  await Navigator.of(context).push(ChatPage.support(api: api, ticketId: k['id'] as String,
                      subject: k['subject'] as String, asHost: true, name: k['name'] as String?,
                      phone: (k['contact'] as String?)?.contains('@') == true ? null : k['contact'] as String?));
                  _refresh();
                },
              ),
              if (k['status'] != 'closed') TextButton(
                onPressed: () => _do(() => api.adminReplyTicket(k['id'] as String, 'Marked as solved by Oriwa Host.', close: true), 'Closed'),
                child: const Text('Close')),
            ])),
          ])))];

  // ------------------------------------------------------------ chat with anyone
  Future<void> _chatWith(String? userId, String app, String name, String? phone) async {
    if (userId == null) { _snack('No account linked'); return; }
    final v = await _form('Message $name', {'Subject': 'Oriwa support', 'Message': ''});
    if (v == null || (v['Message'] ?? '').isEmpty) return;
    try {
      final id = await api.adminStartChat(userId, app, v['Subject']!, v['Message']!);
      if (!mounted) return;
      await Navigator.of(context).push(ChatPage.support(api: api, ticketId: id, subject: v['Subject']!,
          asHost: true, name: name, phone: phone));
      _refresh();
    } on OriwaException catch (e) {
      _snack(e.message);
    }
  }

  // ------------------------------------------------------------ live dashboard
  final _liveMap = OriwaMapController();

  List<Widget> _live(List<Map<String, dynamic>> links, List<Map<String, dynamic>> caps) {
    double? d(dynamic v) => v == null ? null : (v as num).toDouble();
    final pins = <MapPin>[
      for (final c in caps)
        if (d(c['lat']) != null && (c['status'] == 'online' || c['status'] == 'on_trip'))
          MapPin('c-${c['id']}', GeoPoint(d(c['lat'])!, d(c['lng'])!), c['product'] == 'boda' ? PinKind.bike : PinKind.car,
              label: '${(c['name'] as String).split(' ').first}${c['status'] == 'on_trip' ? ' (busy)' : ''}'),
      for (final l in links)
        MapPin('p-${l['trip_id']}', GeoPoint(d(l['pickup_lat'])!, d(l['pickup_lng'])!), PinKind.rider,
            label: (l['rider_name'] as String).split(' ').first, onTap: () => _linkActions(l, caps)),
    ];
    final free = caps.where((c) => c['status'] == 'online' && c['active_trip'] == null).length;
    return [
      ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(height: 300, child: OriwaMap(
        center: const GeoPoint(kIshakaLat, kIshakaLng), zoom: 13, controller: _liveMap, pins: pins,
      ))),
      _hint('🏍 bike = boda riders, 🚗 car = car drivers (busy when on a trip), purple = passengers waiting or riding. '
          '$free captain${free == 1 ? '' : 's'} free right now. Tap a passenger to act.'),
      if (links.isEmpty) _hint('No live trips at the moment.'),
      for (final l in links) _card(Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${l['rider_name']}  ↔  ${l['captain_name'] ?? (l['offered_to'] != null ? 'offered to ${l['offered_to']}' : 'NO CAPTAIN YET')}',
                style: const TextStyle(fontWeight: FontWeight.w800))),
            Text((l['status'] as String).replaceAll('_', ' '), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                color: l['captain_name'] == null ? kWarn : kGood)),
          ]),
          Text('${l['pickup_label'] ?? 'Pickup'} → ${l['dropoff_label'] ?? 'Drop-off'} · ${formatUgx((l['fare'] as num) - ((l['discount'] as num?) ?? 0))}'
              '${l['vehicle_class'] != null ? ' · ${l['vehicle_class']}' : l['kind'] == 'delivery' ? ' · parcel' : ''}'
              '${l['assigned_by_host'] == true ? ' · allocated by Host' : ''}',
              style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
          Text('Passenger ${l['rider_phone'] ?? '—'}${l['captain_name'] != null ? ' · Captain ${l['captain_phone'] ?? '—'} · ${l['plate'] ?? ''}' : ''}',
              style: const TextStyle(fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 4, children: [
            FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk),
              onPressed: () => _allocate(l, caps),
              icon: const Icon(Icons.swap_horiz),
              label: Text(l['captain_name'] == null ? 'Allocate captain' : 'Re-allocate')),
            OutlinedButton.icon(onPressed: () => callNumber(l['rider_phone'] as String?),
                icon: const Icon(Icons.call), label: const Text('Passenger')),
            if (l['captain_name'] != null) OutlinedButton.icon(onPressed: () => callNumber(l['captain_phone'] as String?),
                icon: const Icon(Icons.call), label: const Text('Captain')),
            OutlinedButton.icon(onPressed: () => _chatWith(l['rider_user_id'] as String?, 'rides', l['rider_name'] as String, l['rider_phone'] as String?),
                icon: const Icon(Icons.chat_bubble_outline), label: const Text('Passenger')),
            if (l['captain_user_id'] != null) OutlinedButton.icon(
                onPressed: () => _chatWith(l['captain_user_id'] as String?, 'captain', l['captain_name'] as String, l['captain_phone'] as String?),
                icon: const Icon(Icons.chat_bubble_outline), label: const Text('Captain')),
            TextButton(onPressed: () => _liveMap.fit([GeoPoint(d(l['pickup_lat'])!, d(l['pickup_lng'])!),
                  if (d(l['captain_lat']) != null) GeoPoint(d(l['captain_lat'])!, d(l['captain_lng'])!)]),
                child: const Text('Show on map')),
            TextButton(onPressed: () => _do(() => api.cancelTrip(l['trip_id'] as String, 'cancelled by Oriwa Host'), 'Trip cancelled'),
                child: const Text('Cancel', style: TextStyle(color: kBad))),
          ]),
        ]))),
    ];
  }

  void _linkActions(Map<String, dynamic> l, List<Map<String, dynamic>> caps) => showModalBottomSheet<void>(
        context: context, showDragHandle: true,
        builder: (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text('${l['rider_name']} · ${l['pickup_label'] ?? ''}'),
              subtitle: Text(l['captain_name'] == null ? 'Waiting for a captain' : 'With ${l['captain_name']}')),
          ListTile(leading: const Icon(Icons.swap_horiz), title: Text(l['captain_name'] == null ? 'Allocate captain' : 'Re-allocate'),
              onTap: () { Navigator.pop(ctx); _allocate(l, caps); }),
          ListTile(leading: const Icon(Icons.call), title: const Text('Call passenger'),
              onTap: () { Navigator.pop(ctx); callNumber(l['rider_phone'] as String?); }),
        ])),
      );

  /// Pick a captain for a passenger: free, verified captains, nearest first.
  Future<void> _allocate(Map<String, dynamic> l, List<Map<String, dynamic>> caps) async {
    double? d(dynamic v) => v == null ? null : (v as num).toDouble();
    final pLat = d(l['pickup_lat'])!, pLng = d(l['pickup_lng'])!;
    double dist(Map<String, dynamic> c) {
      final la = d(c['lat']), ln = d(c['lng']);
      if (la == null || ln == null) return 1e9;
      final dx = (la - pLat) * 111.32, dy = (ln - pLng) * 111.32;
      return (dx * dx + dy * dy);
    }
    final options = caps.where((c) => c['kyc'] == 'approved' && c['active_trip'] == null && c['id'] != l['captain_id']).toList()
      ..sort((a, b) => dist(a).compareTo(dist(b)));
    final pick = await showDialog<Map<String, dynamic>>(context: context, builder: (ctx) => SimpleDialog(
      title: Text('Captain for ${l['rider_name']}'),
      children: [
        if (options.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('No free verified captains right now.')),
        for (final c in options) SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, c),
          child: ListTile(
            contentPadding: EdgeInsets.zero,
            leading: CircleAvatar(backgroundColor: c['status'] == 'online' ? kGood : Colors.black26,
                child: Icon(c['product'] == 'car' ? Icons.directions_car : Icons.two_wheeler, color: Colors.white, size: 18)),
            title: Text(c['name'] as String),
            subtitle: Text('${c['status']} · ${c['plate'] ?? ''}${c['vehicle_class'] != null ? ' · ${c['vehicle_class']}' : ''}'
                '${dist(c) < 1e8 ? ' · ${math.sqrt(dist(c)).toStringAsFixed(1)} km' : ''}'),
          ),
        ),
      ],
    ));
    if (pick == null) return;
    await _do(() => api.adminAssignTrip(l['trip_id'] as String, pick['id'] as String), '${pick['name']} allocated to ${l['rider_name']}');
  }

  // ------------------------------------------------------------ manual mobile money
  List<Widget> _payments(List<Map<String, dynamic>> rows, Map<String, dynamic> o) {
    final pending = rows.where((r) => r['status'] == 'pending').toList();
    final done = rows.where((r) => r['status'] != 'pending').toList();
    final mode = (o['momo_mode'] as String?) ?? 'manual';
    return [
      _card(ListTile(
        leading: const Icon(Icons.phone_android, color: kBrand),
        title: const Text("Oriwa's mobile money numbers", style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('MTN: ${o['mtn_number'] ?? 'not set'}\nAirtel: ${o['airtel_number'] ?? 'not set'}'
            '${o['momo_name'] != null ? '\nName: ${o['momo_name']}' : ''}\n'
            '${switch (mode) {
              'direct' => 'Mode: direct — MTN and Airtel send a PIN prompt to the payer\'s phone (needs MTN/Airtel API keys in Supabase).',
              'flutterwave' => 'Mode: Flutterwave — PIN prompts through Flutterwave.',
              _ => 'Mode: manual — captains and passengers send money here and type the SMS transaction ID.',
            }}'),
        isThreeLine: true,
        trailing: const Icon(Icons.edit),
        onTap: () async {
          final v = await _form("Oriwa's mobile money", {
            'MTN number': (o['mtn_number'] as String?) ?? '',
            'Airtel number': (o['airtel_number'] as String?) ?? '',
            'Registered name (as shown when sending)': (o['momo_name'] as String?) ?? '',
            'Mode': mode,
          }, choices: {'Mode': ['manual', 'direct', 'flutterwave']});
          if (v == null) return;
          await _do(() => api.adminSetMomo(mode: v['Mode'], mtn: v['MTN number'] ?? '', airtel: v['Airtel number'] ?? '',
              name: v['Registered name (as shown when sending)'] ?? ''), 'Mobile money numbers saved');
        },
      )),
      _hint('Before confirming, find the SMS on the Oriwa phone with the same transaction ID and amount. '
          'Confirming a top-up adds it to the captain\'s float straight away.'),
      Padding(padding: const EdgeInsets.fromLTRB(4, 8, 4, 6),
          child: Text('Waiting for you (${pending.length})', style: const TextStyle(fontWeight: FontWeight.w800))),
      if (pending.isEmpty) _hint('No payments waiting.'),
      for (final p in pending) _depositCard(p),
      if (done.isNotEmpty) const Padding(padding: EdgeInsets.fromLTRB(4, 14, 4, 6),
          child: Text('Last 14 days', style: TextStyle(fontWeight: FontWeight.w800))),
      for (final p in done) _depositCard(p),
    ];
  }

  Widget _depositCard(Map<String, dynamic> p) {
    final isTop = p['purpose'] == 'topup';
    final status = p['status'] as String;
    final who = isTop ? '${p['captain_name'] ?? 'Captain'} · float top-up' : '${p['rider_name'] ?? 'Passenger'} · trip fare';
    final color = switch (status) { 'successful' => kGood, 'failed' => kBad, _ => kWarn };
    return _card(Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(isTop ? (p['captain_product'] == 'car' ? Icons.directions_car : Icons.two_wheeler) : Icons.person, color: kBrand),
        const SizedBox(width: 8),
        Expanded(child: Text(who, style: const TextStyle(fontWeight: FontWeight.w800))),
        Text(formatUgx((p['amount'] as num?) ?? 0), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)),
      ]),
      const SizedBox(height: 4),
      SelectableText('${p['network'] == 'AIRTEL' ? 'Airtel' : 'MTN'} · ${p['txn_id'] != null ? 'transaction ID ${p['txn_id']}' : 'automatic PIN prompt'}',
          style: const TextStyle(fontWeight: FontWeight.w700)),
      Text('Sent from ${p['phone']}'
          '${isTop && p['captain_phone'] != null ? ' · captain ${p['captain_phone']}' : ''}'
          '${!isTop && p['rider_phone'] != null ? ' · passenger ${p['rider_phone']}' : ''}',
          style: const TextStyle(color: Colors.black54)),
      if (!isTop && p['pickup_label'] != null) Text('${p['pickup_label']} → ${p['dropoff_label']}'
          '${p['trip_captain_name'] != null ? ' · captain ${p['trip_captain_name']}' : ''}', style: const TextStyle(color: Colors.black54)),
      if (isTop && p['wallet_balance'] != null) Text('Float now ${formatUgx(p['wallet_balance'] as num)}', style: const TextStyle(color: Colors.black54)),
      Text('${_ago(p['created_at'])}${p['review_note'] != null ? ' · ${p['review_note']}' : ''}',
          style: const TextStyle(color: Colors.black45, fontSize: 12)),
      const SizedBox(height: 8),
      if (status == 'pending' && (p['provider'] ?? 'manual') != 'manual')
        const Text('Waiting for the payer to enter their PIN — confirms automatically', style: TextStyle(color: kWarn, fontWeight: FontWeight.w700))
      else if (status == 'pending') Row(children: [
        Expanded(child: OutlinedButton(
          style: OutlinedButton.styleFrom(foregroundColor: kBad),
          onPressed: () async {
            final v = await _form('Reject this payment?', {'Reason (the sender sees nothing else)': 'No matching SMS'});
            if (v == null) return;
            await _do(() => api.adminReviewPayment(p['id'] as String, false, v.values.first), 'Payment rejected');
          },
          child: const Text('Reject'))),
        const SizedBox(width: 10),
        Expanded(flex: 2, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kGood),
          onPressed: () => _do(() => api.adminReviewPayment(p['id'] as String, true), 
              isTop ? '${formatUgx((p['amount'] as num?) ?? 0)} added to ${p['captain_name']}' : 'Fare marked paid'),
          child: const Text('Confirm — money received'))),
      ]) else Text(status == 'successful' ? 'Confirmed' : 'Rejected', style: TextStyle(color: color, fontWeight: FontWeight.w800)),
    ])));
  }

  String _ago(dynamic iso) {
    final d = DateTime.tryParse('${iso ?? ''}');
    if (d == null) return '';
    final m = DateTime.now().difference(d.toLocal()).inMinutes;
    if (m < 1) return 'just now';
    if (m < 60) return '$m min ago';
    if (m < 60 * 24) return '${m ~/ 60} h ago';
    return '${m ~/ (60 * 24)} days ago';
  }

  // ------------------------------------------------------------ dispatch settings
  Widget _floatsCard(Map<String, dynamic> o) => _card(ListTile(
        title: const Text('Wallet minimums', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('Go online: boda ${formatUgx((o['min_online_boda'] as num?) ?? 1000)} · car ${formatUgx((o['min_online_car'] as num?) ?? 5000)}\n'
            'Cash trips: boda ${formatUgx((o['cash_min_boda'] as num?) ?? 1000)} · car ${formatUgx((o['cash_min_car'] as num?) ?? 5000)}\n'
            'A top-up that reaches the minimum puts a ready captain online automatically.'),
        isThreeLine: true,
        trailing: const Icon(Icons.edit),
        onTap: () async {
          final v = await _form('Wallet minimums (UGX)', {
            'Boda rider — go online': '${o['min_online_boda'] ?? 1000}',
            'Car driver — go online': '${o['min_online_car'] ?? 5000}',
            'Boda rider — cash trips': '${o['cash_min_boda'] ?? 1000}',
            'Car driver — cash trips': '${o['cash_min_car'] ?? 5000}',
          });
          if (v == null) return;
          await _do(() => api.adminSetFloats(minOnlineBoda: _int(v['Boda rider — go online']), minOnlineCar: _int(v['Car driver — go online']),
              cashMinBoda: _int(v['Boda rider — cash trips']), cashMinCar: _int(v['Car driver — cash trips'])), 'Minimums saved');
        },
      ));

  Widget _dispatchCard(Map<String, dynamic> o) => _card(ListTile(
        title: const Text('Dispatch rules', style: TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('Mode: ${switch (o['dispatch_mode']) {
              'nearest' => 'nearest free captain',
              'waiting' => 'longest-waiting captain',
              _ => 'nearest first, then longest waiting (balanced)',
            }}\nOffer time ${o['offer_seconds'] ?? 30} s · search radius ${((o['search_radius_m'] as num? ?? 4000) / 1000).toStringAsFixed(1)} km'
            ' · same-area band ${o['proximity_band_m'] ?? 500} m'),
        isThreeLine: true,
        trailing: const Icon(Icons.edit),
        onTap: () async {
          final v = await _form('Dispatch rules', {
            'Mode': (o['dispatch_mode'] as String?) ?? 'balanced',
            'Offer time (seconds)': '${o['offer_seconds'] ?? 30}',
            'Search radius (metres)': '${o['search_radius_m'] ?? 4000}',
            'Same-area band (metres)': '${o['proximity_band_m'] ?? 500}',
          }, choices: {'Mode': ['balanced', 'nearest', 'waiting']});
          if (v == null) return;
          await _do(() => api.adminSetDispatch(mode: v['Mode'], offerSeconds: _int(v['Offer time (seconds)']),
              radiusM: _int(v['Search radius (metres)']), bandM: _int(v['Same-area band (metres)'])), 'Dispatch rules saved');
        },
      ));

  // ------------------------------------------------------------ special layer
  List<Widget> _special(List<Map<String, dynamic>> classes, List<Map<String, dynamic>> caps) {
    final applicants = caps.where((c) => c['vehicle_class'] != null).toList()
      ..sort((a, b) => (a['class_status'] == 'pending' ? 0 : 1).compareTo(b['class_status'] == 'pending' ? 0 : 1));
    return [
      const Padding(padding: EdgeInsets.fromLTRB(4, 4, 4, 6),
          child: Text('Vehicle classes & rates', style: TextStyle(fontWeight: FontWeight.w800))),
      for (final v in classes) _card(SwitchListTile(
        title: Text('${v['label']}', style: const TextStyle(fontWeight: FontWeight.w800)),
        subtitle: Text('${v['description'] ?? ''}\nBase ${formatUgx(v['base'] as num)} · ${formatUgx(v['per_km'] as num)}/km · '
            '${formatUgx(v['per_min'] as num)}/min · min ${formatUgx(v['min_fare'] as num)}'
            '${v['serves_standard'] == true ? ' · also takes normal car trips' : ''}'),
        isThreeLine: true,
        value: v['enabled'] == true,
        onChanged: (on) => _saveClass(v, enabled: on),
        secondary: IconButton(icon: const Icon(Icons.edit), onPressed: () => _editClass(v)),
      )),
      _addButton('New vehicle class', () => _editClass(null)),
      const Padding(padding: EdgeInsets.fromLTRB(4, 12, 4, 6),
          child: Text('Special captains', style: TextStyle(fontWeight: FontWeight.w800))),
      if (applicants.isEmpty) _hint('Captains apply from Oriwa Captain → My vehicle. Truck drivers choose Truck when registering.'),
      for (final c in applicants) _card(Padding(padding: const EdgeInsets.all(12), child: Column(
        crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text('${c['name']} · ${c['vehicle_class']}', style: const TextStyle(fontWeight: FontWeight.w800))),
            Text('${c['class_status']}', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12,
                color: c['class_status'] == 'approved' ? kGood : c['class_status'] == 'rejected' ? kBad : kWarn)),
          ]),
          Text('${[c['vehicle_color'], c['vehicle_make'], c['vehicle_model'], c['vehicle_year']].where((x) => x != null).join(' ')}'
              ' · ${c['plate'] ?? ''}${c['capacity'] != null ? ' · ${c['capacity']}' : ''} · ★ ${c['rating']}'
              '${c['host_grade'] != null ? ' · grade ${c['host_grade']}/5' : ''} · KYC ${c['kyc']}',
              style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(onPressed: () => _showDocuments(c), icon: const Icon(Icons.photo_library_outlined, size: 18),
                label: const Text('ID, licence & car photos')),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: kGood),
              onPressed: () async {
                final v = await _form('Approve ${c['name']}', {'Oriwa grade (1–5)': '${c['host_grade'] ?? 4}'});
                if (v == null) return;
                await _do(() => api.adminSetClassStatus(c['id'] as String, 'approved', grade: _int(v['Oriwa grade (1–5)'])),
                    '${c['name']} approved for ${c['vehicle_class']}');
              },
              child: Text(c['class_status'] == 'approved' ? 'Change grade' : 'Approve & grade')),
            if (c['class_status'] != 'rejected') OutlinedButton(
                onPressed: () => _do(() => api.adminSetClassStatus(c['id'] as String, 'rejected'), '${c['name']} not approved'),
                child: Text(c['class_status'] == 'approved' ? 'Remove from class' : 'Reject')),
          ]),
        ]))),
    ];
  }

  Future<void> _saveClass(Map<String, dynamic> v, {bool? enabled}) => _do(() => api.adminSaveClass(
        code: v['code'] as String, label: v['label'] as String, description: v['description'] as String?,
        product: v['product'] as String, base: (v['base'] as num).toInt(), perKm: (v['per_km'] as num).toInt(),
        perMin: (v['per_min'] as num).toInt(), minFare: (v['min_fare'] as num).toInt(),
        enabled: enabled ?? v['enabled'] == true, servesStandard: v['serves_standard'] == true, sort: (v['sort'] as num?)?.toInt() ?? 0),
      enabled == null ? 'Class saved' : (enabled ? '${v['label']} on' : '${v['label']} off'));

  Future<void> _editClass(Map<String, dynamic>? v) async {
    final r = await _form(v == null ? 'New vehicle class' : 'Edit ${v['label']}', {
      'Code': (v?['code'] as String?) ?? 'pickup',
      'Name': (v?['label'] as String?) ?? '',
      'Description': (v?['description'] as String?) ?? '',
      'Base service': (v?['product'] as String?) ?? 'car',
      'Base fare UGX': '${v?['base'] ?? 5000}',
      'Per km UGX': '${v?['per_km'] ?? 1500}',
      'Per minute UGX': '${v?['per_min'] ?? 100}',
      'Minimum fare UGX': '${v?['min_fare'] ?? 8000}',
      'Order in list': '${v?['sort'] ?? 9}',
    }, choices: {'Base service': ['car', 'boda']},
       switches: {'Enabled': v == null || v['enabled'] == true, 'Also takes normal car trips': v?['serves_standard'] == true});
    if (r == null) return;
    final nums = [r['Base fare UGX'], r['Per km UGX'], r['Per minute UGX'], r['Minimum fare UGX']].map(_int).toList();
    if (nums.any((x) => x == null)) { _snack('Rates must be whole numbers'); return; }
    await _do(() => api.adminSaveClass(code: r['Code']!, label: r['Name']!, description: r['Description']!.isEmpty ? null : r['Description'],
        product: r['Base service']!, base: nums[0]!, perKm: nums[1]!, perMin: nums[2]!, minFare: nums[3]!,
        enabled: r['Enabled'] == 'yes', servesStandard: r['Also takes normal car trips'] == 'yes', sort: _int(r['Order in list']) ?? 0),
        'Class saved');
  }

  // ------------------------------------------------------------ stages
  List<Widget> _stages(List<Map<String, dynamic>> rows) => [
        _addButton('Add a stage (pin it on the map)', () => _editStage(null)),
        _hint('Captains pick their stage when they sign up (or later under Change stage). Riders see it on the '
            'captain card next to the verified tick.'),
        if (rows.isNotEmpty) Padding(padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6), child: Wrap(spacing: 8, children: [
          OriwaBadge(icon: Icons.place, label: '${rows.length} stages', color: kBrand),
          OriwaBadge(icon: Icons.two_wheeler, label: '${rows.fold<num>(0, (a, g) => a + ((g['captains'] as num?) ?? 0))} captains'),
          OriwaBadge(icon: Icons.verified, color: kGood,
              label: '${rows.fold<num>(0, (a, g) => a + ((g['verified'] as num?) ?? 0))} verified'),
        ])),
        for (final g in rows) _card(ListTile(
          leading: CircleAvatar(backgroundColor: g['active'] == true ? kBrand : Colors.black12,
              child: Text('${g['captains'] ?? 0}', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800))),
          title: Text(g['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${g['area'] ?? ''}${g['area'] == null ? '' : ' · '}'
              '${g['verified'] ?? 0} verified · ${g['online'] ?? 0} online now${g['active'] == true ? '' : ' · hidden'}'),
          onTap: () => _editStage(g),
          trailing: IconButton(icon: const Icon(Icons.delete_outline, color: kBad), tooltip: 'Delete stage',
              onPressed: () async {
                final n = (g['captains'] as num?) ?? 0;
                final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
                  title: Text('Delete ${g['name']}?'),
                  content: Text(n == 0 ? 'No captains use this stage.'
                      : '$n captain${n == 1 ? '' : 's'} will need to choose a new stage.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                    FilledButton(style: FilledButton.styleFrom(backgroundColor: kBad),
                        onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                  ],
                ));
                if (ok == true) await _do(() => api.adminDeleteStage(g['id'] as String), 'Stage deleted');
              }),
        )),
      ];

  Future<void> _editStage(Map<String, dynamic>? g) async {
    final name = TextEditingController(text: (g?['name'] as String?) ?? '');
    final area = TextEditingController(text: (g?['area'] as String?) ?? 'Ishaka');
    final sort = TextEditingController(text: '${g?['sort'] ?? 0}');
    GeoPoint? at = g == null ? null : GeoPoint((g['lat'] as num).toDouble(), (g['lng'] as num).toDouble());
    var active = g == null || g['active'] == true;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      insetPadding: const EdgeInsets.all(12),
      title: Text(g == null ? 'Add a stage' : 'Edit stage'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Stage name (e.g. Ishaka Taxi Park Stage)')),
        TextField(controller: area, decoration: const InputDecoration(labelText: 'Area')),
        TextField(controller: sort, keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Order in list (1 = top)')),
        const SizedBox(height: 10),
        Text(at == null ? 'Tap the map where the stage is' : 'Pinned: ${at!.lat.toStringAsFixed(5)}, ${at!.lng.toStringAsFixed(5)}',
            style: TextStyle(color: at == null ? kWarn : kGood, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(height: 300, child: OriwaMap(
          center: at ?? const GeoPoint(kIshakaLat, kIshakaLng), zoom: 15, tilt3d: false,
          pins: [if (at != null) MapPin('stage', at!, PinKind.place, label: name.text.isEmpty ? 'Stage' : name.text)],
          onTap: (p) => set(() => at = p),
        ))),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show to captains'), value: active,
            onChanged: (v) => set(() => active = v)),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    )));
    if (ok != true) return;
    final pt = at;
    if (pt == null) { _snack('Tap the map to pin the stage'); return; }
    await _do(() => api.adminSaveStage(id: g?['id'] as String?, name: name.text.trim(), area: area.text.trim(),
        lat: pt.lat, lng: pt.lng, active: active, sort: int.tryParse(sort.text.trim()) ?? 0), 'Stage saved');
  }

  Future<void> _setCaptainStage(Map<String, dynamic> c, List<Map<String, dynamic>> stages) async {
    final picked = await showDialog<String>(context: context, builder: (ctx) => SimpleDialog(
      title: Text('Stage for ${c['name']}'),
      children: [
        for (final g in stages) SimpleDialogOption(
          onPressed: () => Navigator.pop(ctx, g['id'] as String),
          child: Text('${g['name']}${g['area'] == null ? '' : ' · ${g['area']}'}${g['active'] == true ? '' : ' (hidden)'}'),
        ),
      ],
    ));
    if (picked == null) return;
    await _do(() => api.adminSetCaptainStage(c['id'] as String, picked), 'Stage set');
  }

  // ------------------------------------------------------------ places
  List<Widget> _places(List<Map<String, dynamic>> rows) => [
        _addButton('Add a place (search or pin on map)', () => _editPlace(null)),
        _hint('Places appear first in Oriwa Rides → Where to, and as pins on the rider map.'),
        for (final p in rows) _card(ListTile(
          leading: Icon(Icons.place, color: p['active'] == true ? kAccent : Colors.black26),
          title: Text(p['name'] as String, style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('${p['area'] ?? ''} · ${(p['lat'] as num).toStringAsFixed(5)}, ${(p['lng'] as num).toStringAsFixed(5)}'
              '${p['active'] == true ? '' : ' · hidden'}'),
          onTap: () => _editPlace(p),
          trailing: IconButton(icon: const Icon(Icons.delete_outline, color: kBad),
              onPressed: () => _do(() => api.adminDeletePlace(p['id'] as String), 'Place deleted')),
        )),
      ];

  Future<void> _editPlace(Map<String, dynamic>? p) async {
    final name = TextEditingController(text: (p?['name'] as String?) ?? '');
    final area = TextEditingController(text: (p?['area'] as String?) ?? 'Bushenyi');
    GeoPoint? at = p == null ? null : GeoPoint((p['lat'] as num).toDouble(), (p['lng'] as num).toDouble());
    var active = p == null || p['active'] == true;
    final ok = await showDialog<bool>(context: context, builder: (ctx) => StatefulBuilder(builder: (ctx, set) => AlertDialog(
      insetPadding: const EdgeInsets.all(12),
      title: Text(p == null ? 'Add a place' : 'Edit place'),
      content: SizedBox(width: 520, child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
        TextField(controller: name, decoration: const InputDecoration(labelText: 'Name (e.g. Kizinda, Lagos Berlin Hotel)')),
        TextField(controller: area, decoration: const InputDecoration(labelText: 'Area')),
        const SizedBox(height: 10),
        Text(at == null ? 'Tap the map where the place is' : 'Pinned: ${at!.lat.toStringAsFixed(5)}, ${at!.lng.toStringAsFixed(5)}',
            style: TextStyle(color: at == null ? kWarn : kGood, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        ClipRRect(borderRadius: BorderRadius.circular(12), child: SizedBox(height: 300, child: OriwaMap(
          center: at ?? const GeoPoint(kIshakaLat, kIshakaLng), zoom: 14, tilt3d: false,
          pins: [if (at != null) MapPin('new', at!, PinKind.place, label: name.text.isEmpty ? 'Here' : name.text)],
          onTap: (g) => set(() => at = g),
        ))),
        SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show to riders'), value: active,
            onChanged: (v) => set(() => active = v)),
      ]))),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
      ],
    )));
    if (ok != true) return;
    final pt = at;
    if (pt == null) { _snack('Tap the map to pin the place'); return; }
    await _do(() => api.adminSavePlace(id: p?['id'] as String?, name: name.text.trim(), area: area.text.trim(),
        lat: pt.lat, lng: pt.lng, active: active), 'Place saved');
  }


  // ------------------------------------------------------------ delete profiles
  Future<bool> _confirmDelete(String who, String what) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.warning_amber, color: kBad, size: 36),
      title: Text('Delete $who?'),
      content: Column(mainAxisSize: MainAxisSize.min, children: [
        Text(what),
        TextField(controller: reason, decoration: const InputDecoration(labelText: 'Reason (kept in the backup log)')),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: kBad), onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete')),
      ],
    ));
    _lastReason = reason.text.trim();
    return ok == true;
  }
  String _lastReason = '';

  Future<void> _deleteCaptain(Map<String, dynamic> c) async {
    if (!await _confirmDelete(c['name'] as String,
        'Their profile, photos and wallet are removed. Their trips move to the Backup tab. They can register again later.')) return;
    final paths = [for (final v in ((c['documents'] as Map?) ?? const {}).values) v as String];
    await _do(() => api.adminDeleteCaptain(c['id'] as String, paths, _lastReason.isEmpty ? null : _lastReason),
        '${c['name']} deleted');
  }

  Future<void> _deleteRider(Map<String, dynamic> r) async {
    if (!await _confirmDelete(r['name'] as String,
        'Their rider profile is removed and their trips move to the Backup tab. They can register again later.')) return;
    await _do(() => api.adminDeleteRider(r['id'] as String, _lastReason.isEmpty ? null : _lastReason), '${r['name']} deleted');
  }

  // ------------------------------------------------------------ archive + backups
  static const _csvCols = ['trip_id', 'status', 'product', 'vehicle_class', 'payment_method', 'fare', 'discount', 'commission',
    'rider_name', 'rider_phone', 'captain_name', 'captain_phone', 'pickup', 'dropoff', 'requested_at', 'completed_at'];

  String _csv(List<Map<String, dynamic>> rows) {
    String cell(dynamic v) {
      final s = (v ?? '').toString();
      return s.contains(RegExp('[",\n]')) ? '"${s.replaceAll('"', '""')}"' : s;
    }
    return [
      _csvCols.join(','),
      for (final r in rows) _csvCols.map((k) => cell(r[k] ?? r[k == 'pickup' ? 'pickup_label' : k == 'dropoff' ? 'dropoff_label' : k])).join(','),
    ].join('\n');
  }

  String _stamp() {
    final n = DateTime.now();
    String two(int x) => x.toString().padLeft(2, '0');
    return '${n.year}-${two(n.month)}-${two(n.day)}_${two(n.hour)}${two(n.minute)}';
  }

  /// Move finished trips off the dashboard into the archive, and save a CSV copy in the backup folder.
  Future<void> _clearTrips(List<String>? ids) async {
    final ok = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(
      title: Text(ids == null ? 'Clear all finished trips?' : 'Move this trip to the backup?'),
      content: const Text('They leave the dashboard but are kept in the Backup tab and saved as a CSV file in the backup folder.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
      ],
    ));
    if (ok != true) return;
    try {
      final rows = await api.adminArchiveTrips(ids: ids);
      if (rows.isNotEmpty) await api.uploadBackup('cleared_${_stamp()}.csv', _csv(rows));
      _snack('${rows.length} trip${rows.length == 1 ? '' : 's'} moved to the backup');
      _refresh();
      setState(() => _backups = null);
    } on OriwaException catch (e) {
      _snack(e.message);
    }
  }

  Future<void> _backupAll() async {
    try {
      final rows = await api.allArchivedTrips();
      await api.uploadBackup('full_archive_${_stamp()}.csv', _csv(rows));
      _snack('Saved ${rows.length} archived trips to the backup folder');
      setState(() => _backups = null);
    } on OriwaException catch (e) {
      _snack(e.message);
    } catch (_) {
      _snack('Backup failed — check your connection');
    }
  }

  Future<List<({String name, String? createdAt})>>? _backups;

  List<Widget> _backup(List<Map<String, dynamic>> archive, int count, List<Map<String, dynamic>> deleted) {
    _backups ??= api.listBackups();
    return [
      _card(Padding(padding: const EdgeInsets.all(12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.folder_zip, color: kAccent),
          const SizedBox(width: 8),
          const Expanded(child: Text('Backup folder', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          IconButton(icon: const Icon(Icons.refresh), onPressed: () => setState(() => _backups = api.listBackups())),
        ]),
        const Text('CSV files of cleared trips. Only Oriwa Host admins can open them. Open one to download or share it.',
            style: TextStyle(color: Colors.black54, fontSize: 12.5)),
        const SizedBox(height: 8),
        FilledButton.icon(
          style: FilledButton.styleFrom(backgroundColor: kBrand),
          onPressed: _backupAll, icon: const Icon(Icons.save_alt),
          label: Text('Save full archive now ($count trips)')),
        const SizedBox(height: 6),
        FutureBuilder<List<({String name, String? createdAt})>>(
          future: _backups,
          builder: (_, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
            }
            final files = (snap.data ?? const <({String name, String? createdAt})>[]).where((f) => f.name.endsWith('.csv')).toList();
            if (files.isEmpty) return const Text('No backup files yet.', style: TextStyle(color: Colors.black54));
            return Column(children: [
              for (final f in files) ListTile(
                dense: true, contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.description, color: kBrand),
                title: Text(f.name),
                subtitle: Text(f.createdAt ?? ''),
                trailing: const Icon(Icons.open_in_new),
                onTap: () async {
                  try {
                    final url = await api.backupUrl(f.name);
                    await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
                  } catch (_) { _snack('Could not open the file'); }
                },
              ),
            ]);
          },
        ),
      ]))),
      Padding(padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
          child: Text('Archived trips ($count)', style: const TextStyle(fontWeight: FontWeight.w800))),
      if (archive.isEmpty) _hint('Nothing archived yet. Use “Clear finished trips” on the Trips tab.'),
      for (final a in archive) _card(ListTile(
        dense: true,
        leading: Icon(a['product'] == 'boda' ? Icons.two_wheeler : Icons.directions_car_filled,
            color: a['product'] == 'boda' ? kBrand2 : const Color(0xFF1565C0)),
        title: Text('${a['rider_name'] ?? '—'} ↔ ${a['captain_name'] ?? 'no captain'}', maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text('${a['pickup_label'] ?? ''} → ${a['dropoff_label'] ?? ''} · ${_when(a['requested_at'])} · ${a['reason'] ?? ''}',
            maxLines: 2, overflow: TextOverflow.ellipsis),
        trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(formatUgx((a['fare'] as num?) ?? 0), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
          Text('${a['status']}', style: TextStyle(fontSize: 11, color: _statusColor(a['status'] as String? ?? ''))),
        ]),
      )),
      if (deleted.isNotEmpty) ...[
        const Padding(padding: EdgeInsets.fromLTRB(4, 12, 4, 6),
            child: Text('Deleted profiles', style: TextStyle(fontWeight: FontWeight.w800))),
        for (final d in deleted) _card(ListTile(
          dense: true,
          leading: Icon(d['kind'] == 'captain' ? Icons.badge : Icons.person, color: Colors.black45),
          title: Text('${d['name'] ?? '—'} · ${d['kind']}'),
          subtitle: Text('${d['phone'] ?? ''} · deleted ${_when(d['deleted_at'])}${d['reason'] != null ? ' · ${d['reason']}' : ''}'),
        )),
      ],
    ];
  }

}
