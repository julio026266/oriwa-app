import 'dart:async';
import 'package:flutter/material.dart';
import 'package:oriwa_core/oriwa_core.dart';

import 'places.dart';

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
          brand: OriwaBrand.rides,
          tagline: 'Oriwa? — where are you? Boda, car and parcel delivery in Bushenyi–Ishaka.',
          child: RiderBoot(),
        ),
      );
}

const _soft = Color(0xFFF2F5F1);
const _line = Color(0xFFE1E6DF);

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
      if (mounted) setState(() { rider = r; loading = false; error = null; });
    } catch (e) {
      if (mounted) setState(() { error = "Can't reach Oriwa right now — check your connection."; loading = false; });
    }
  }

  Future<void> _register() async {
    if (_name.text.trim().isEmpty) return;
    if (_phone.text.replaceAll(RegExp(r'[^0-9]'), '').length < 9) {
      setState(() => error = 'Add your phone number so your captain can call you to confirm pickup.');
      return;
    }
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
    final r = rider;
    if (r != null) {
      return RiderShell(riderId: r['id'] as String, riderName: r['name'] as String, phone: r['phone'] as String?,
          onProfileChanged: _load);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Welcome to Oriwa Rides'), backgroundColor: kBrand, foregroundColor: Colors.white,
          actions: [IconButton(onPressed: api.signOut, icon: const Icon(Icons.logout), tooltip: 'Sign out')]),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        const Center(child: OriwaLogo(brand: OriwaBrand.rides, size: 54, onDark: false)),
        const SizedBox(height: 20),
        const Text('Tell captains who to look for.', style: TextStyle(fontSize: 16)),
        const SizedBox(height: 16),
        TextField(controller: _name, decoration: const InputDecoration(labelText: 'Your name', border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(controller: _phone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone', hintText: '0772 123456', prefixText: '🇺🇬 ',
                border: OutlineInputBorder())),
        if (error != null) Padding(padding: const EdgeInsets.only(top: 12), child: Text(error!, style: const TextStyle(color: kBad))),
        const SizedBox(height: 18),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
            onPressed: _register, child: const Text('Continue')),
      ]),
    );
  }
}

// =====================================================================
// Shell: Activity · Oriwa · My Account
// =====================================================================

class RiderShell extends StatefulWidget {
  const RiderShell({super.key, required this.riderId, required this.riderName, this.phone, required this.onProfileChanged});
  final String riderId, riderName;
  final String? phone;
  final Future<void> Function() onProfileChanged;
  @override
  State<RiderShell> createState() => _RiderShellState();
}

class _RiderShellState extends State<RiderShell> {
  final api = OriwaApi();
  int tab = 1;
  AppConfig? config;
  Trip? live;
  String? error;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final c = await api.appConfig('rides');
      final t = await api.myActiveRiderTrip(widget.riderId);
      if (mounted) setState(() { config = c; live = t; error = null; });
    } on OriwaException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = "Can't reach Oriwa right now — check your connection.");
    }
  }

  Future<void> book({String product = 'boda', String kind = 'ride', bool schedule = false, Trip? resume, bool special = false}) async {
    final c = config;
    if (c == null) return;
    await Navigator.of(context).push(MaterialPageRoute(builder: (_) => BookingPage(
      riderName: widget.riderName, config: c, product: product, kind: kind, scheduleFirst: schedule, resume: resume,
      special: special,
    )));
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final pages = [
      ActivityTab(riderId: widget.riderId, onBook: (p) => book(product: p), onOpen: (t) => book(product: t.product, resume: t)),
      HomeTab(name: widget.riderName, config: config, live: live, error: error, onRefresh: _refresh,
          onBook: book, onHelp: () => _openHelp(context)),
      AccountTab(name: widget.riderName, phone: widget.phone, config: config),
    ];
    return ExitGuard(appName: 'Oriwa Rides', child: Scaffold(
      backgroundColor: _soft,
      body: SafeArea(child: IndexedStack(index: tab, children: pages)),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        indicatorColor: kAccent.withValues(alpha: .25),
        onDestinationSelected: (i) { setState(() => tab = i); if (i == 1) _refresh(); },
        destinations: const [
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), selectedIcon: Icon(Icons.receipt_long), label: 'Activity'),
          NavigationDestination(icon: OriwaMark(brand: OriwaBrand.rides, size: 26), label: 'Oriwa'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: 'My Account'),
        ],
      ),
    ));
  }
}

void _openHelp(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const HelpPage(app: 'rides')));

String _greeting() {
  final h = DateTime.now().hour;
  return h < 12 ? 'Good morning' : h < 17 ? 'Good afternoon' : 'Good evening';
}

// ---------------------------------------------------------------- Home
class HomeTab extends StatelessWidget {
  const HomeTab({super.key, required this.name, required this.config, required this.live, required this.error,
      required this.onRefresh, required this.onBook, required this.onHelp});
  final String name;
  final AppConfig? config;
  final Trip? live;
  final String? error;
  final Future<void> Function() onRefresh;
  final Future<void> Function({String product, String kind, bool schedule, Trip? resume, bool special}) onBook;
  final VoidCallback onHelp;

  @override
  Widget build(BuildContext context) {
    final c = config;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Row(children: [
          const OriwaMark(brand: OriwaBrand.rides, size: 40),
          const SizedBox(width: 10),
          Expanded(child: Text('${_greeting()}, ${name.split(' ').first}!',
              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: kBrand))),
        ]),
        const SizedBox(height: 14),
        if (error != null && c == null) _notice(Icons.cloud_off, error!, kBad),
        if (live != null) _liveCard(live!),
        if (c != null && c.announcements.isNotEmpty) _Banners(items: c.announcements),
        if (c == null && error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
        if (c != null) ...[
          const SizedBox(height: 16),
          const Text('Our services', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
          const SizedBox(height: 10),
          GridView.count(
            crossAxisCount: 3, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: .86,
            children: [
              _Tile('Order a Boda', Icons.two_wheeler, on: c.serviceOn('boda'), onTap: () => onBook(product: 'boda')),
              _Tile('Order a Car', Icons.directions_car_filled, on: c.serviceOn('car'), onTap: () => onBook(product: 'car')),
              _Tile('Send a Parcel', Icons.inventory_2, on: c.deliveriesEnabled && c.serviceOn('boda'), badge: 'NEW',
                  onTap: () => onBook(product: 'boda', kind: 'delivery')),
              _Tile('Scheduled Trips', Icons.event_available, on: c.schedulingEnabled, badge: 'NEW',
                  onTap: () => onBook(product: c.serviceOn('boda') ? 'boda' : 'car', schedule: true)),
              _Tile('Oriwa Special', Icons.local_taxi, on: c.specialOn, badge: 'NEW',
                  onTap: () => onBook(product: 'car', special: true)),
              _Tile('Trucks & Moving', Icons.local_shipping, on: c.classes.any((x) => x.enabled && x.isTruck),
                  onTap: () => onBook(product: 'car', special: true)),
              _Tile('Help & Support', Icons.support_agent, on: true, onTap: onHelp),
              _Tile('Safety', Icons.health_and_safety, on: true, onTap: () => _safety(context)),
            ],
          ),
          const SizedBox(height: 16),
          _notice(Icons.verified_user, 'Every Oriwa captain is ID-checked, licensed and passes a daily safety check.', kGood),
        ],
      ]),
    );
  }

  Widget _liveCard(Trip t) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Material(
          color: kBrand, borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () => onBook(product: t.product, resume: t),
            child: Padding(padding: const EdgeInsets.all(14), child: Row(children: [
              const Icon(Icons.navigation, color: kAccent),
              const SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.status.label, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800)),
                Text('${t.pickupLabel ?? 'Pickup'} → ${t.dropoffLabel ?? 'Drop-off'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white70)),
              ])),
              const Icon(Icons.chevron_right, color: Colors.white),
            ])),
          ),
        ),
      );

  void _safety(BuildContext context) => showModalBottomSheet<void>(context: context, showDragHandle: true, builder: (ctx) =>
      const Padding(padding: EdgeInsets.fromLTRB(20, 0, 20, 28), child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Riding safely with Oriwa', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
        SizedBox(height: 10),
        Text('• Check the plate and helmet number in the app match your captain.\n'
            '• Always wear the passenger helmet your captain offers.\n'
            '• Your fare is fixed before you ride — no bargaining.\n'
            '• Something wrong? Use Help & Support and Oriwa Host will respond.'),
      ])));
}

Widget _notice(IconData icon, String text, Color color) => Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: color.withValues(alpha: .08), borderRadius: BorderRadius.circular(12)),
      child: Row(children: [
        Icon(icon, color: color, size: 20), const SizedBox(width: 10),
        Expanded(child: Text(text, style: TextStyle(color: color, fontWeight: FontWeight.w600))),
      ]),
    );

class _Banners extends StatefulWidget {
  const _Banners({required this.items});
  final List<({String id, String title, String? body})> items;
  @override
  State<_Banners> createState() => _BannersState();
}

class _BannersState extends State<_Banners> {
  int page = 0;
  @override
  Widget build(BuildContext context) => Column(children: [
        SizedBox(height: 118, child: PageView(
          onPageChanged: (i) => setState(() => page = i),
          children: [
            for (final a in widget.items) Container(
              margin: const EdgeInsets.symmetric(horizontal: 2),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                gradient: const LinearGradient(colors: [Color(0xFFFFF1D6), Color(0xFFFFD68A)]),
              ),
              child: Row(children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(a.title, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: kAccentInk)),
                  if (a.body != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text(a.body!, maxLines: 2,
                      overflow: TextOverflow.ellipsis, style: const TextStyle(color: kAccentInk))),
                ])),
                const OriwaMark(brand: OriwaBrand.rides, size: 54),
              ]),
            ),
          ],
        )),
        if (widget.items.length > 1) Padding(padding: const EdgeInsets.only(top: 6), child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [for (var i = 0; i < widget.items.length; i++) Container(
            width: i == page ? 16 : 6, height: 6, margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(color: i == page ? kAccent : _line, borderRadius: BorderRadius.circular(3)))],
        )),
      ]);
}

class _Tile extends StatelessWidget {
  const _Tile(this.label, this.icon, {required this.on, required this.onTap, this.badge});
  final String label;
  final IconData icon;
  final bool on;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) => Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: on ? onTap : () => ScaffoldMessenger.of(context)
              .showSnackBar(SnackBar(content: Text('$label is currently unavailable'))),
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), border: Border.all(color: _line)),
            child: Column(children: [
              if (badge != null && on) Container(
                width: double.infinity, padding: const EdgeInsets.symmetric(vertical: 2),
                decoration: const BoxDecoration(color: Color(0xFFBFE9D6), borderRadius: BorderRadius.vertical(top: Radius.circular(13))),
                child: Text(badge!, textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: kBrand))),
              Expanded(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                Container(
                  width: 50, height: 50,
                  decoration: BoxDecoration(color: on ? kAccent.withValues(alpha: .16) : _soft, shape: BoxShape.circle),
                  child: Icon(icon, color: on ? kBrand : Colors.black26, size: 28)),
                const SizedBox(height: 8),
                Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Text(label, textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: on ? kBrand : Colors.black38))),
                if (!on) const Text('Unavailable', style: TextStyle(fontSize: 10.5, color: Colors.black38)),
              ])),
            ]),
          ),
        ),
      );
}

// ---------------------------------------------------------------- Activity
class ActivityTab extends StatefulWidget {
  const ActivityTab({super.key, required this.riderId, required this.onBook, required this.onOpen});
  final String riderId;
  final void Function(String product) onBook;
  final void Function(Trip t) onOpen;
  @override
  State<ActivityTab> createState() => _ActivityTabState();
}

class _ActivityTabState extends State<ActivityTab> {
  final api = OriwaApi();
  List<Trip>? trips;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final t = await api.riderTrips(widget.riderId);
      if (mounted) setState(() => trips = t);
    } catch (_) {
      if (mounted) setState(() => trips ??= const []);
    }
  }

  @override
  Widget build(BuildContext context) {
    final all = trips;
    final history = all?.where((t) => !t.isUpcoming).toList() ?? const <Trip>[];
    final upcoming = all?.where((t) => t.isUpcoming).toList() ?? const <Trip>[];
    return DefaultTabController(
      length: 2,
      child: Column(children: [
        const Padding(padding: EdgeInsets.fromLTRB(16, 14, 16, 4), child: Align(alignment: Alignment.centerLeft,
            child: Text('Activity', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kBrand)))),
        const TabBar(labelColor: kBrand, indicatorColor: kAccent, tabs: [Tab(text: 'Rides history'), Tab(text: 'Scheduled trips')]),
        Expanded(child: all == null
            ? const Center(child: CircularProgressIndicator())
            : TabBarView(children: [_list(history, upcoming: false), _list(upcoming, upcoming: true)])),
      ]),
    );
  }

  Widget _list(List<Trip> items, {required bool upcoming}) => RefreshIndicator(
        onRefresh: _load,
        child: items.isEmpty
            ? ListView(padding: const EdgeInsets.all(28), children: [
                const SizedBox(height: 30),
                Icon(upcoming ? Icons.event_note : Icons.receipt_long, size: 64, color: _line),
                const SizedBox(height: 12),
                Text(upcoming ? 'No scheduled trips' : "You haven't taken any trips!", textAlign: TextAlign.center,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                const SizedBox(height: 4),
                Text(upcoming ? 'Book a boda or car up to 7 days ahead from Scheduled Trips.' : 'Your trip history will be available here. Book your first trip!',
                    textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54)),
                const SizedBox(height: 20),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(14)),
                  onPressed: () => widget.onBook('boda'), icon: const Icon(Icons.two_wheeler), label: const Text('Oriwa Boda trip')),
                const SizedBox(height: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(foregroundColor: kBrand, padding: const EdgeInsets.all(14)),
                  onPressed: () => widget.onBook('car'), icon: const Icon(Icons.directions_car), label: const Text('Oriwa Car trip')),
              ])
            : ListView.separated(
                padding: const EdgeInsets.all(12),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (_, i) => _row(items[i]),
              ),
      );

  Widget _row(Trip t) {
    final when = t.scheduledFor ?? t.requestedAt;
    final color = switch (t.status) {
      TripStatus.completed => kGood,
      TripStatus.cancelled || TripStatus.noCaptains => kBad,
      _ => kWarn,
    };
    return Material(
      color: Colors.white, borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: t.isLive ? () => widget.onOpen(t) : null,
        child: Padding(padding: const EdgeInsets.all(12), child: Row(children: [
          CircleAvatar(backgroundColor: _soft, child: Icon(
              t.isDelivery ? Icons.inventory_2 : t.product == 'car' ? Icons.directions_car : Icons.two_wheeler, color: kBrand)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('${t.pickupLabel ?? 'Pickup'} → ${t.dropoffLabel ?? 'Drop-off'}', maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w700)),
            Text('${when == null ? '' : formatWhen(when)} · ${t.paymentMethod.label}${t.discount > 0 ? ' · promo' : ''}',
                style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text(formatUgx(t.payable), style: const TextStyle(fontWeight: FontWeight.w800)),
            if (t.isUpcoming)
              InkWell(onTap: () => _cancel(t), child: const Padding(padding: EdgeInsets.only(top: 2),
                  child: Text('Cancel', style: TextStyle(color: kBad, fontWeight: FontWeight.w700, fontSize: 12))))
            else
              Text(t.status == TripStatus.requested ? 'scheduled' : t.status.label,
                  style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700)),
          ]),
        ])),
      ),
    );
  }

  Future<void> _cancel(Trip t) async {
    try {
      await api.cancelTrip(t.id, 'rider cancelled booking');
      _load();
    } on OriwaException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    }
  }
}

// ---------------------------------------------------------------- Account
class AccountTab extends StatelessWidget {
  const AccountTab({super.key, required this.name, this.phone, this.config});
  final String name;
  final String? phone;
  final AppConfig? config;

  @override
  Widget build(BuildContext context) {
    final api = OriwaApi();
    Widget item(IconData i, String label, VoidCallback onTap, {String? trailing}) => ListTile(
          leading: Icon(i, color: kAccent), title: Text(label),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (trailing != null) Text(trailing, style: const TextStyle(color: kAccent, fontWeight: FontWeight.w700)),
            const Icon(Icons.chevron_right, color: Colors.black38),
          ]),
          onTap: onTap,
        );
    return ListView(padding: const EdgeInsets.all(16), children: [
      const Text('My Account', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kBrand)),
      const SizedBox(height: 12),
      Card(elevation: 0, color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _line)),
        child: ListTile(
          contentPadding: const EdgeInsets.all(14),
          leading: CircleAvatar(radius: 26, backgroundColor: kAccent.withValues(alpha: .2),
              child: Text(name.isEmpty ? '?' : name[0].toUpperCase(),
                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: kBrand))),
          title: Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 17)),
          subtitle: Text([if (phone != null) phone!, if (api.email != null) api.email!].join('\n')),
        )),
      const SizedBox(height: 12),
      Card(elevation: 0, color: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: _line)),
        child: Column(children: [
          item(Icons.payments_outlined, 'Payment methods', () => _paymentInfo(context)),
          item(Icons.local_offer_outlined, 'Promotions', () => _promoInfo(context)),
          item(Icons.support_agent, 'Help & Support', () => _openHelp(context)),
          item(Icons.health_and_safety_outlined, 'Safety', () => _text(context, 'Safety',
              'Every captain is verified by Oriwa Host (National ID, driving licence, vehicle photos) and passes a daily '
              'safety check (reflector jacket, helmet, spare passenger helmet). Match the plate and helmet number before you ride.')),
          item(Icons.description_outlined, 'Terms & Privacy', () => _text(context, 'Terms & Privacy',
              'Fares are set by Oriwa Host and shown before you book. Promo discounts are paid by Oriwa. Your name, phone and '
              'trip locations are used only to run your trips, keep you safe and settle payments. We never sell your data.')),
          item(Icons.info_outline, 'About', () => _text(context, 'About Oriwa',
              '"Oriwa?" means "where are you?". Oriwa Rides connects you with boda and car captains in '
              '${config?.market ?? 'Bushenyi–Ishaka'}.')),
        ])),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: const Color(0xFFE7F5EE), borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Become a Captain', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: kBrand)),
            SizedBox(height: 4),
            Text('Earn money on your schedule. Install Oriwa Captain and register with your ID, licence and vehicle photos.'),
          ])),
          const SizedBox(width: 8),
          const OriwaMark(brand: OriwaBrand.captain, size: 58),
        ]),
      ),
      const SizedBox(height: 16),
      OutlinedButton.icon(onPressed: api.signOut, icon: const Icon(Icons.logout), label: const Text('Sign out'),
          style: OutlinedButton.styleFrom(foregroundColor: kBad, padding: const EdgeInsets.all(14))),
      const SizedBox(height: 22),
      const Center(child: OriwaLogo(brand: OriwaBrand.rides, size: 34, onDark: false)),
      const SizedBox(height: 4),
      const Center(child: Text('Version 0.3.0', style: TextStyle(color: Colors.black45))),
    ]);
  }

  void _text(BuildContext context, String title, String body) => showDialog<void>(context: context, builder: (ctx) => AlertDialog(
        title: Text(title), content: Text(body),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))]));

  void _paymentInfo(BuildContext context) => _text(context, 'Payment methods',
      'Choose how to pay each time you order:\n\n• Cash — pay your captain at the end of the trip.\n'
      '• MTN MoMo — approve the prompt on your phone once your captain arrives.\n'
      '• Airtel Money — same as MoMo, on Airtel.');

  void _promoInfo(BuildContext context) => _text(context, 'Promotions',
      'Have a promo code? Enter it on the payment step when you order. The discount comes off your fare — '
      'Oriwa pays it, so your captain still earns the full amount.');
}

// =====================================================================
// Booking: pickup & where to → options & price → order → live trip
// =====================================================================

class BookingPage extends StatefulWidget {
  const BookingPage({super.key, required this.riderName, required this.config, required this.product,
      this.kind = 'ride', this.scheduleFirst = false, this.resume, this.special = false});
  final String riderName;
  final AppConfig config;
  final String product, kind;
  final bool scheduleFirst;
  /// Oriwa Special: choose a vehicle class (premium, van, trucks) and, optionally, the captain.
  final bool special;
  final Trip? resume;
  @override
  State<BookingPage> createState() => _BookingPageState();
}

enum _Field { pickup, dropoff }

class _BookingPageState extends State<BookingPage> {
  final api = OriwaApi();
  final map = OriwaMapController();

  // where
  GeoPoint pickup = const GeoPoint(kIshakaLat, kIshakaLng);
  String pickupLabel = 'Ishaka Town';
  GeoPoint? dropoff;
  String dropoffLabel = '';
  _Field editing = _Field.dropoff;
  bool searching = true;
  final _query = TextEditingController();
  late final _pickupCtl = TextEditingController(text: pickupLabel);
  final _dropCtl = TextEditingController();
  final _pickupFocus = FocusNode(), _dropFocus = FocusNode();
  late List<Place> results = _starter;
  Timer? _debounce;

  // special layer
  Map<String, int> classAvailable = {};
  List<ClassCaptain>? classCaps;
  String? chosenCaptain;

  /// Host-managed places (Kizinda, KIU, hotels…) first; launch towns if none are set.
  List<Place> get _starter => widget.config.places.isEmpty ? kStarterPlaces
      : [for (final p in widget.config.places) Place(p.name, p.area ?? 'Saved place', p.lat, p.lng)];

  // options
  late String product = widget.product;
  late String kind = widget.kind;
  List<ServiceQuote>? quotes;
  PaymentMethod payment = PaymentMethod.cash;
  DateTime? scheduledFor;
  ({String code, int discount, String? description})? promo;
  final _recName = TextEditingController();
  final _recPhone = TextEditingController();
  final _parcel = TextEditingController();
  bool busy = false;

  // trip
  Trip? trip;
  CaptainProfile? captain;
  StreamSubscription<Trip?>? _tripSub;
  StreamSubscription<CaptainProfile?>? _capSub;
  Timer? _nudge;
  int stars = 0;

  @override
  void initState() {
    super.initState();
    _pickupFocus.addListener(() {
      if (_pickupFocus.hasFocus) {
        setState(() { editing = _Field.pickup; results = _starter; });
        _pickupCtl.selection = TextSelection(baseOffset: 0, extentOffset: _pickupCtl.text.length);
      }
    });
    _dropFocus.addListener(() {
      if (_dropFocus.hasFocus) setState(() { editing = _Field.dropoff; results = _starter; });
    });
    if (widget.resume != null) {
      searching = false;
      _follow(widget.resume!);
    } else {
      _locate();
      if (!widget.scheduleFirst) {
        WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted && searching) _dropFocus.requestFocus(); });
      }
      if (widget.scheduleFirst) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _pickSchedule());
      }
    }
  }

  @override
  void dispose() {
    _tripSub?.cancel(); _capSub?.cancel(); _nudge?.cancel(); _debounce?.cancel();
    _pickupFocus.dispose(); _dropFocus.dispose();
    super.dispose();
  }

  void _snack(String m) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m))); }

  /// After the stars: an optional comment for the captain's profile, like CattleMart's buyer feedback.
  Future<String?> _askComment(int stars) async {
    final ctl = TextEditingController();
    final (label, color) = stars >= 4 ? ('Positive', kGood) : stars == 3 ? ('Neutral', kWarn) : ('Negative', kBad);
    return showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: Row(children: [
        Text('${'★' * stars}  ', style: const TextStyle(color: kAccent)),
        OriwaBadge(icon: Icons.feedback_outlined, label: label, color: color),
      ]),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Tell other riders about this trip (optional).'),
        const SizedBox(height: 10),
        TextField(controller: ctl, maxLength: 300, maxLines: 3, autofocus: true,
            decoration: const InputDecoration(border: OutlineInputBorder(),
                hintText: 'e.g. Polite captain, careful riding, arrived on time')),
        const Text('Your first name shows with your comment on the captain\'s profile.',
            style: TextStyle(color: Colors.black54, fontSize: 12)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Skip')),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand),
            onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Send feedback')),
      ],
    ));
  }

  // ------------------------------------------------------------ where
  Future<void> _locate() async {
    final p = await currentLatLng();
    if (p == null || !mounted) return;
    setState(() { pickup = GeoPoint(p.lat, p.lng); pickupLabel = 'Current location'; });
    if (!_pickupFocus.hasFocus) _pickupCtl.text = pickupLabel;
    try { map.move(pickup, 15); } catch (_) {}
    final n = await PlaceSearch.nameFor(p.lat, p.lng);
    if (n != null && mounted && pickupLabel == 'Current location') {
      setState(() => pickupLabel = 'Current location · $n');
      if (!_pickupFocus.hasFocus) _pickupCtl.text = pickupLabel;
    }
    _refreshQuotes();
  }

  void _onQuery(String q) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 600), () async {
      final term = q.trim().toLowerCase();
      final local = term.isEmpty ? _starter
          : _starter.where((p) => p.name.toLowerCase().contains(term) || p.detail.toLowerCase().contains(term)).toList();
      final remote = term.length < 3 ? const <Place>[] : await PlaceSearch.search(q);
      if (mounted) setState(() => results = [...local, ...remote.where((r) => !local.any((l) => l.name == r.name))]);
    });
  }

  void _choose(Place p) {
    setState(() {
      if (editing == _Field.pickup) {
        pickup = GeoPoint(p.lat, p.lng); pickupLabel = p.name; _pickupCtl.text = p.name;
        editing = _Field.dropoff;
      } else {
        dropoff = GeoPoint(p.lat, p.lng); dropoffLabel = p.name; _dropCtl.text = p.name;
      }
      _query.clear(); results = _starter;
      searching = dropoff == null;
    });
    FocusScope.of(context).unfocus();
    _fit();
    _refreshQuotes();
  }

  Future<void> _tapMap(GeoPoint p) async {
    if (trip != null) return;
    final f = searching ? editing : _Field.dropoff;
    setState(() {
      if (f == _Field.pickup) { pickup = p; pickupLabel = 'Pinned pickup'; _pickupCtl.text = pickupLabel; editing = _Field.dropoff; }
      else { dropoff = p; dropoffLabel = 'Pinned drop-off'; _dropCtl.text = dropoffLabel; }
      searching = dropoff == null;
    });
    _refreshQuotes();
    final n = await PlaceSearch.nameFor(p.lat, p.lng);
    if (n == null || !mounted) return;
    setState(() {
      if (f == _Field.pickup && pickup == p) { pickupLabel = n; _pickupCtl.text = n; }
      if (f == _Field.dropoff && dropoff == p) { dropoffLabel = n; _dropCtl.text = n; }
    });
  }

  void _fit() {
    final d = dropoff;
    try {
      if (d == null) { map.move(pickup, 15); return; }
      map.fit([pickup, d]);
    } catch (_) {}
  }

  // ------------------------------------------------------------ options
  Future<void> _refreshQuotes() async {
    final d = dropoff;
    if (d == null) return;
    try {
      final List<ServiceQuote> q;
      if (widget.special) {
        final cls = await api.quoteClasses(pickup.lat, pickup.lng, d.lat, d.lng);
        classAvailable = {for (final c in cls) c.code: c.available};
        q = [for (final c in cls) ServiceQuote(product: c.code, label: c.label, tagline: c.description,
            enabled: c.enabled, fare: c.fare, distanceM: c.distanceM, durationS: c.durationS, surge: 1)];
      } else {
        q = await api.quoteAll(pickup.lat, pickup.lng, d.lat, d.lng, kind: kind, scheduled: scheduledFor != null);
      }
      if (!mounted) return;
      setState(() {
        quotes = q;
        final sel = q.where((x) => x.product == product && x.enabled);
        if (sel.isEmpty) {
          final firstOn = q.where((x) => x.enabled);
          if (firstOn.isNotEmpty) product = firstOn.first.product;
        }
      });
      _recheckPromo();
      if (widget.special) _loadClassCaptains();
    } on OriwaException catch (e) {
      _snack(e.message);
    } catch (_) {}
  }

  ServiceQuote? get _selected {
    for (final q in quotes ?? const <ServiceQuote>[]) {
      if (q.product == product) return q;
    }
    return null;
  }

  /// Promo codes are checked against the base service (special classes run as car trips).
  String _promoProduct(ServiceQuote s) => widget.special ? 'car' : s.product;

  Future<void> _loadClassCaptains() async {
    final code = _selected?.product;
    if (code == null) return;
    setState(() { classCaps = null; chosenCaptain = null; });
    try {
      final list = await api.classCaptains(code, pickup.lat, pickup.lng);
      if (mounted && _selected?.product == code) setState(() => classCaps = list);
    } catch (_) {
      if (mounted) setState(() => classCaps = const []);
    }
  }

  Future<void> _recheckPromo() async {
    final p = promo, s = _selected;
    if (p == null || s == null) return;
    try {
      final r = await api.checkPromo(p.code, _promoProduct(s), s.fare);
      if (mounted) setState(() => promo = r);
    } on OriwaException catch (e) {
      if (mounted) setState(() => promo = null);
      _snack(e.message);
    }
  }

  Future<void> _pickSchedule() async {
    if (!widget.config.schedulingEnabled) { _snack('Scheduled trips are currently unavailable'); return; }
    final now = DateTime.now();
    final day = await showDatePicker(context: context, initialDate: now, firstDate: now,
        lastDate: now.add(const Duration(days: 7)), helpText: 'Pickup day');
    if (day == null || !mounted) return;
    final soon = now.add(const Duration(minutes: 30));
    final time = await showTimePicker(context: context, helpText: 'Pickup time',
        initialTime: TimeOfDay(hour: soon.hour, minute: soon.minute));
    if (time == null || !mounted) return;
    final at = DateTime(day.year, day.month, day.day, time.hour, time.minute);
    if (at.isBefore(now.add(const Duration(minutes: 20)))) {
      _snack('Schedule at least 20 minutes ahead, or book now');
      return;
    }
    setState(() => scheduledFor = at);
    _refreshQuotes();
  }

  Future<void> _paymentSheet() async {
    final code = TextEditingController(text: promo?.code ?? '');
    await showModalBottomSheet<void>(context: context, isScrollControlled: true, showDragHandle: true, builder: (ctx) =>
        StatefulBuilder(builder: (ctx, set) => Padding(
          padding: EdgeInsets.fromLTRB(18, 0, 18, MediaQuery.of(ctx).viewInsets.bottom + 24),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text('Payment options', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            for (final m in [PaymentMethod.cash, PaymentMethod.momo, PaymentMethod.airtel])
              RadioListTile<PaymentMethod>(
                value: m, groupValue: payment, activeColor: kGood, contentPadding: EdgeInsets.zero,
                secondary: Icon(m == PaymentMethod.cash ? Icons.payments : Icons.phone_android,
                    color: m == PaymentMethod.airtel ? kBad : m == PaymentMethod.momo ? kAccent : kGood),
                title: Text(m.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text(m == PaymentMethod.cash ? 'Pay your captain at the end' : 'Approve the prompt on your phone'),
                onChanged: (v) { setState(() => payment = v!); set(() {}); },
              ),
            const Divider(height: 28),
            const Text('Promotions', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: code, textCapitalization: TextCapitalization.characters,
                  decoration: const InputDecoration(hintText: 'Add promo code', prefixIcon: Icon(Icons.local_offer_outlined),
                      border: OutlineInputBorder()))),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
                onPressed: () async {
                  final s = _selected;
                  if (s == null || code.text.trim().isEmpty) return;
                  try {
                    final r = await api.checkPromo(code.text.trim(), _promoProduct(s), s.fare);
                    setState(() => promo = r);
                    set(() {});
                  } on OriwaException catch (e) {
                    if (ctx.mounted) ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(e.message)));
                  }
                },
                child: const Text('Apply'),
              ),
            ]),
            if (promo != null) Padding(padding: const EdgeInsets.only(top: 8), child: Row(children: [
              const Icon(Icons.check_circle, color: kGood, size: 18), const SizedBox(width: 6),
              Expanded(child: Text('${promo!.code}: −${formatUgx(promo!.discount)}${promo!.description != null ? ' · ${promo!.description}' : ''}',
                  style: const TextStyle(color: kGood, fontWeight: FontWeight.w700))),
              TextButton(onPressed: () { setState(() => promo = null); set(() {}); code.clear(); }, child: const Text('Remove')),
            ])),
            const SizedBox(height: 12),
            FilledButton(style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk,
                padding: const EdgeInsets.all(15)), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
          ]),
        )));
  }

  Future<void> _order() async {
    final d = dropoff, s = _selected;
    if (d == null || s == null) return;
    if (kind == 'delivery' && (_recName.text.trim().isEmpty || _recPhone.text.trim().isEmpty)) {
      _snack("Add the recipient's name and phone number");
      return;
    }
    setState(() => busy = true);
    try {
      final t = await api.requestTrip(
        product: widget.special ? 'car' : product, payment: payment, kind: kind,
        pickupLat: pickup.lat, pickupLng: pickup.lng, pickupLabel: pickupLabel,
        dropoffLat: d.lat, dropoffLng: d.lng, dropoffLabel: dropoffLabel.isEmpty ? 'Drop-off' : dropoffLabel,
        recipientName: kind == 'delivery' ? _recName.text.trim() : null,
        recipientPhone: kind == 'delivery' ? _recPhone.text.trim() : null,
        parcelNote: (kind == 'delivery' || widget.special) && _parcel.text.trim().isNotEmpty ? _parcel.text.trim() : null,
        scheduledFor: scheduledFor, promo: promo?.code,
        vehicleClass: widget.special ? product : null,
        preferredCaptainId: widget.special ? chosenCaptain : null,
      );
      if (t.isUpcoming) {
        if (!mounted) return;
        await showDialog<void>(context: context, builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.event_available, color: kGood, size: 40),
          title: const Text('Trip scheduled'),
          content: Text('Your ${s.label} is booked for ${formatWhen(t.scheduledFor!)}. We start finding your captain '
              '${widget.config.schedulingEnabled ? '10 minutes before' : 'before'} pickup. See it under Activity → Scheduled trips.'),
          actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
        ));
        if (mounted) Navigator.of(context).pop();
        return;
      }
      _follow(t);
    } on OriwaException catch (e) {
      _snack(e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  // ------------------------------------------------------------ trip
  void _follow(Trip t) {
    setState(() { trip = t; stars = 0; searching = false; });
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

  Future<void> _payMobileMoney(Trip t) async {
    var cfg = widget.config;
    try { cfg = await api.appConfig('rides'); } catch (_) {}
    if (!mounted) return;
    if (cfg.manualMomo) {
      final r = await askManualPayment(context, cfg, title: 'Pay ${formatUgx(t.payable)}',
          fixedAmount: t.payable, network: t.paymentMethod.network);
      if (r == null) return;
      try {
        await api.submitManualPayment(purpose: 'fare', network: r.network, phone: r.phone, txnId: r.txnId, tripId: t.id);
        _snack('Payment sent to Oriwa for checking. Thank you!');
      } on OriwaException catch (e) {
        _snack(e.message);
      }
      return;
    }
    final r = await askPromptPayment(context, title: 'Pay ${formatUgx(t.payable)}', fixedAmount: t.payable,
        network: t.paymentMethod.network);
    if (r == null || !mounted) return;
    try {
      final started = await api.payFare(t.id, r.network, r.phone);
      if (!mounted) return;
      final result = await waitForPayment(context, api, started);
      if (result == 'successful') _snack('Paid ${formatUgx(t.payable)}. Thank you!');
    } on OriwaException catch (e) {
      _snack(e.message);
    }
  }

  // ------------------------------------------------------------ UI
  @override
  Widget build(BuildContext context) {
    final t = trip;
    return Scaffold(
      body: Stack(children: [
        OriwaMap(
          center: pickup, zoom: 14, controller: map, onTap: (p) => _tapMap(p),
          padding: EdgeInsets.only(bottom: MediaQuery.of(context).size.height * .35),
          pins: _pins(),
          route: [if (_pick() != null && _drop() != null) ...[_pick()!, _drop()!]],
        ),
        SafeArea(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            CircleAvatar(backgroundColor: Colors.white, child: IconButton(
                icon: const Icon(Icons.arrow_back, color: kBrand), onPressed: () => Navigator.of(context).maybePop())),
            const Spacer(),
            if (t == null && !searching) _chip(dropoff == null ? 'Tap the map to set your drop-off' : 'Tap the map to move the drop-off'),
            if (t == null && searching) CircleAvatar(backgroundColor: Colors.white, child: IconButton(
                icon: const Icon(Icons.my_location, color: kBrand), tooltip: 'Use current location', onPressed: _locate)),
          ]),
        )),
        Align(alignment: Alignment.bottomCenter, child: _sheet()),
      ]),
    );
  }

  GeoPoint? _pick() => trip == null ? pickup : GeoPoint(trip!.pickupLat, trip!.pickupLng);
  GeoPoint? _drop() => trip == null ? dropoff : GeoPoint(trip!.dropoffLat, trip!.dropoffLng);

  List<MapPin> _pins() => [
        MapPin('pickup', _pick()!, PinKind.pickup, label: trip?.pickupLabel ?? pickupLabel),
        if (_drop() != null) MapPin('dropoff', _drop()!, PinKind.dropoff,
            label: trip?.dropoffLabel ?? (dropoffLabel.isEmpty ? 'Drop-off' : dropoffLabel)),
        if (captain?.lat != null)
          MapPin('captain', GeoPoint(captain!.lat!, captain!.lng!), PinKind.captain, label: captain!.name.split(' ').first),
        if (trip == null && searching)
          for (final p in widget.config.places)
            MapPin('place-${p.id}', GeoPoint(p.lat, p.lng), PinKind.place, label: p.name,
                onTap: () => _choose(Place(p.name, p.area ?? 'Saved place', p.lat, p.lng))),
      ];

  Widget _chip(String text) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(999),
            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3))]),
        child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
      );

  Widget _sheet() => Container(
        width: double.infinity,
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * (searching ? 0.78 : 0.66)),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        decoration: const BoxDecoration(color: Colors.white, borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
            boxShadow: [BoxShadow(color: Colors.black26, blurRadius: 20, offset: Offset(0, -6))]),
        child: SafeArea(top: false, child: Column(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 44, height: 4, margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(color: _line, borderRadius: BorderRadius.circular(2))),
          Flexible(child: SingleChildScrollView(child: trip != null ? _tripView(trip!) : searching ? _where() : _options())),
        ])),
      );

  // Pickup / Where to + suggestions
  Widget _where() => Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text(widget.special ? 'Oriwa Special — where to?' : kind == 'delivery' ? 'Send a parcel' : 'Pickup & drop-off',
            textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        _typed(_Field.pickup, 'Pick up', _pickupCtl, _pickupFocus, 'Current location or type a place'),
        const SizedBox(height: 8),
        _typed(_Field.dropoff, kind == 'delivery' ? 'Deliver to' : 'Where to', _dropCtl, _dropFocus,
            'Type a place, e.g. Kizinda, KIU, Bushenyi'),
        Row(children: [
          TextButton.icon(onPressed: () async {
            await _locate();
            if (mounted && editing == _Field.pickup) setState(() => editing = _Field.dropoff);
          }, icon: const Icon(Icons.my_location, size: 18), label: const Text('Use current location')),
          const Spacer(),
          TextButton.icon(onPressed: () { FocusScope.of(context).unfocus(); _snack(
              editing == _Field.pickup ? 'Tap the map to set your pickup' : 'Tap the map to set your drop-off'); },
              icon: const Icon(Icons.map_outlined, size: 18), label: const Text('Use map')),
        ]),
        const Divider(height: 1),
        for (final p in results) ListTile(
          dense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 4),
          title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w700, color: kBrand)),
          subtitle: Text(p.detail),
          trailing: const Icon(Icons.north_east, size: 18, color: Colors.black38),
          onTap: () => _choose(p),
        ),
        if (results.isEmpty) const Padding(padding: EdgeInsets.all(12),
            child: Text('No places found — try another name, or tap the map.', style: TextStyle(color: Colors.black54))),
        const Padding(padding: EdgeInsets.only(top: 6), child: Text('Search © OpenStreetMap contributors',
            textAlign: TextAlign.right, style: TextStyle(fontSize: 10, color: Colors.black38))),
      ]);

  /// Pickup / Where-to: type straight into the box; suggestions appear below.
  Widget _typed(_Field f, String label, TextEditingController c, FocusNode focus, String hint) {
    final active = editing == f;
    return Container(
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(12),
          color: active ? Colors.white : _soft,
          border: Border.all(color: active ? kAccent : _line, width: active ? 2 : 1)),
      child: Row(children: [
        Container(width: 88, padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text(label, style: TextStyle(fontWeight: FontWeight.w800, color: active ? kAccent : kBrand))),
        Container(width: 1, height: 44, color: _line),
        Expanded(child: TextField(
          controller: c, focusNode: focus, onChanged: _onQuery, textInputAction: TextInputAction.search,
          decoration: InputDecoration(hintText: hint, border: InputBorder.none, isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14)),
        )),
        if (c.text.isNotEmpty) IconButton(
          icon: const Icon(Icons.backspace_outlined, color: kAccent, size: 20), tooltip: 'Clear',
          onPressed: () { c.clear(); focus.requestFocus(); setState(() => results = _starter); },
        ),
      ]),
    );
  }

  // Estimated cost list + payment + order
  Widget _options() {
    final q = quotes;
    final s = _selected;
    final payable = s == null ? null : (s.fare - (promo?.discount ?? 0)).clamp(0, s.fare);
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      InkWell(onTap: () => setState(() => searching = true), child: Row(children: [
        const Icon(Icons.trip_origin, size: 16, color: kBrand), const SizedBox(width: 6),
        Expanded(child: Text('$pickupLabel → ${dropoffLabel.isEmpty ? 'Drop-off' : dropoffLabel}',
            maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700))),
        const Text('Edit', style: TextStyle(color: kAccent, fontWeight: FontWeight.w800)),
      ])),
      const SizedBox(height: 10),
      Row(children: [
        Expanded(child: Text(widget.special ? 'CHOOSE YOUR VEHICLE' : 'ESTIMATED COST', style: const TextStyle(fontSize: 12, letterSpacing: .8, color: Colors.black54, fontWeight: FontWeight.w700))),
        if (widget.config.schedulingEnabled) ActionChip(
          avatar: const Icon(Icons.schedule, size: 18, color: kBrand),
          label: Text(scheduledFor == null ? 'Now' : formatWhen(scheduledFor!)),
          onPressed: () async {
            if (scheduledFor == null) { await _pickSchedule(); }
            else { setState(() => scheduledFor = null); _refreshQuotes(); }
          },
        ),
      ]),
      const SizedBox(height: 6),
      if (q == null) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator())),
      if (q != null) for (final x in q) _optionRow(x),
      if (widget.special && s != null) ..._captainChooser(s),
      if (kind == 'delivery') ...[
        const SizedBox(height: 10),
        const Text('RECIPIENT', style: TextStyle(fontSize: 12, letterSpacing: .8, color: Colors.black54, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        TextField(controller: _recName, decoration: const InputDecoration(labelText: "Recipient's name", isDense: true, border: OutlineInputBorder())),
        const SizedBox(height: 8),
        TextField(controller: _recPhone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: "Recipient's phone", isDense: true, border: OutlineInputBorder())),
        const SizedBox(height: 8),
        TextField(controller: _parcel, decoration: const InputDecoration(labelText: 'What are you sending? (optional)', isDense: true, border: OutlineInputBorder())),
      ],
      const Divider(height: 22),
      InkWell(onTap: _paymentSheet, child: Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Row(children: [
        Icon(payment == PaymentMethod.cash ? Icons.payments : Icons.phone_android, color: kAccent),
        const SizedBox(width: 10),
        Expanded(child: Text('Paying with ${payment.label}${promo != null ? ' · ${promo!.code}' : ''}',
            style: const TextStyle(fontWeight: FontWeight.w600))),
        const Text('CHANGE', style: TextStyle(color: kBrand, fontWeight: FontWeight.w800)),
        const Icon(Icons.keyboard_arrow_down, color: kBrand),
      ]))),
      const SizedBox(height: 12),
      if (busy) const Padding(padding: EdgeInsets.only(bottom: 10), child: Column(children: [
        Text('Locking in your trip details…', style: TextStyle(fontWeight: FontWeight.w800)),
        SizedBox(height: 8),
        LinearProgressIndicator(color: kAccent),
      ])),
      FilledButton(
        style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(17),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
        onPressed: busy || s == null || !s.enabled ? null : _order,
        child: Text(s == null ? 'Choose a service'
            : scheduledFor != null ? 'SCHEDULE · ${formatUgx(payable!)}'
            : 'ORDER · ${formatUgx(payable!)}',
            style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: .5)),
      ),
    ]);
  }

  Widget _optionRow(ServiceQuote x) {
    final sel = x.product == product && x.enabled;
    final discount = sel && promo != null ? promo!.discount : 0;
    return InkWell(
      onTap: x.enabled ? () { setState(() => product = x.product); _recheckPromo(); if (widget.special) _loadClassCaptains(); } : null,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        decoration: BoxDecoration(
          color: sel ? const Color(0xFFEFF3EF) : Colors.white,
          border: Border(left: BorderSide(color: sel ? kBrand : _line, width: 5)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
        child: Row(children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(x.label, style: TextStyle(fontWeight: FontWeight.w800, color: x.enabled ? kBrand : Colors.black38)),
            if (!x.enabled) const Text('Currently unavailable', style: TextStyle(color: Colors.black38))
            else ...[
              Row(children: [
                Text(formatUgx(x.fare - discount), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                if (discount > 0) Padding(padding: const EdgeInsets.only(left: 8), child: Text(formatUgx(x.fare),
                    style: const TextStyle(color: Colors.black45, decoration: TextDecoration.lineThrough))),
                if (x.surge > 1) Padding(padding: const EdgeInsets.only(left: 8), child: Text('${x.surge}× busy',
                    style: const TextStyle(color: kWarn, fontWeight: FontWeight.w700, fontSize: 12))),
              ]),
              Text('${x.tagline ?? ''}${x.tagline != null ? ' · ' : ''}${(x.distanceM / 1000).toStringAsFixed(1)} km · ~${x.minutes} min'
                  '${widget.special ? ' · ${classAvailable[x.product] ?? 0} free nearby' : ''}',
                  style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
            ],
          ])),
          Icon(widget.special ? _classIcon(x.product)
              : x.product == 'car' ? Icons.directions_car_filled : kind == 'delivery' ? Icons.inventory_2 : Icons.two_wheeler,
              color: x.enabled ? kAccent : Colors.black26, size: 30),
        ]),
      ),
    );
  }

  IconData _classIcon(String code) => code.contains('big_truck') ? Icons.local_shipping
      : code.contains('truck') ? Icons.fire_truck : code.contains('van') ? Icons.airport_shuttle : Icons.local_taxi;

  /// Special layer: see each approved captain's car (outside + inside) and pick one, or take any.
  List<Widget> _captainChooser(ServiceQuote s) {
    final caps = classCaps;
    final truck = s.product.contains('truck');
    return [
      const SizedBox(height: 8),
      Text(truck ? 'CHOOSE A TRUCK (OPTIONAL)' : 'CHOOSE YOUR CAPTAIN (OPTIONAL)',
          style: const TextStyle(fontSize: 12, letterSpacing: .8, color: Colors.black54, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      if (caps == null) const Padding(padding: EdgeInsets.all(12), child: Center(child: CircularProgressIndicator()))
      else SizedBox(height: 228, child: ListView(scrollDirection: Axis.horizontal, children: [
        _capCard(null, selected: chosenCaptain == null),
        for (final c in caps) _capCard(c, selected: chosenCaptain == c.id),
      ])),
      if (truck) Padding(padding: const EdgeInsets.only(top: 8), child: TextField(controller: _parcel,
          decoration: const InputDecoration(labelText: 'What are you moving? (e.g. sofa, 20 bags of cement)',
              isDense: true, border: OutlineInputBorder()))),
    ];
  }

  Widget _capCard(ClassCaptain? c, {required bool selected}) => GestureDetector(
        onTap: () => setState(() => chosenCaptain = c?.id),
        child: Container(
          width: 170, margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(color: selected ? const Color(0xFFEFF3EF) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: selected ? kBrand : _line, width: selected ? 2 : 1)),
          child: c == null
              ? const Padding(padding: EdgeInsets.all(12), child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.flash_on, color: kAccent, size: 40),
                  SizedBox(height: 8),
                  Text('Any available', style: TextStyle(fontWeight: FontWeight.w800, color: kBrand)),
                  Text('Fastest pickup', style: TextStyle(color: Colors.black54, fontSize: 12)),
                ]))
              : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  ClipRRect(
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(13)),
                    child: SizedBox(height: 104, width: double.infinity, child: GestureDetector(
                      onTap: () => _showCar(c),
                      child: Stack(fit: StackFit.expand, children: [
                        _photo(c.photos['vehicle_outside']),
                        if (c.verified) const Positioned(right: 4, bottom: 4, child: OriwaStamp(size: 46)),
                      ]),
                    )),
                  ),
                  Padding(padding: const EdgeInsets.fromLTRB(10, 6, 10, 0), child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(c.car.isEmpty ? 'Vehicle' : c.car, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: kBrand)),
                      Row(children: [
                        Flexible(child: VerifiedName('${c.name} · ${c.plate ?? ''}', verified: c.verified,
                            style: const TextStyle(fontSize: 12), tickSize: 13)),
                      ]),
                      Text('★ ${c.rating.toStringAsFixed(1)} · ${CaptainBadges.tripsLabel(c.trips)}'
                          '${c.grade != null ? ' · grade ${c.grade}/5' : ''}',
                          maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: kWarn, fontWeight: FontWeight.w700)),
                      Text(_capMeta(c), maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: Colors.black54)),
                    ])),
                ]),
        ),
      );

  String _capMeta(ClassCaptain c) {
    final away = c.awayM == null ? '' : c.awayM! < 1000 ? '${c.awayM} m away' : '${(c.awayM! / 1000).toStringAsFixed(1)} km away';
    return [if (c.capacity != null) c.capacity!, if (away.isNotEmpty) away].join(' · ');
  }

  Widget _photo(String? path) => path == null
      ? Container(color: _soft, child: const Icon(Icons.directions_car, color: Colors.black26, size: 40))
      : FutureBuilder<String>(
          future: api.documentUrl(path),
          builder: (_, snap) => snap.hasData
              ? Image.network(snap.data!, fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Container(color: _soft, child: const Icon(Icons.broken_image, color: Colors.black26)))
              : Container(color: _soft),
        );

  void _showCar(ClassCaptain c) => showDialog<void>(context: context, builder: (ctx) => Dialog(
        insetPadding: const EdgeInsets.all(14),
        child: SingleChildScrollView(child: Padding(padding: const EdgeInsets.all(14), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(c.car, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            VerifiedName('${c.name} · ${c.plate ?? ''}${c.capacity != null ? ' · ${c.capacity}' : ''}',
                verified: c.verified, style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 6),
            CaptainBadges(verified: c.verified, rating: c.rating, trips: c.trips, stage: c.stage),
            const SizedBox(height: 10),
            const Text('Outside', style: TextStyle(fontWeight: FontWeight.w700)),
            ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(height: 200, width: double.infinity,
                child: Stack(fit: StackFit.expand, children: [
                  _photo(c.photos['vehicle_outside']),
                  if (c.verified) const Positioned(right: 8, bottom: 8, child: OriwaStamp(size: 76)),
                ]))),
            const SizedBox(height: 10),
            const Text('Inside', style: TextStyle(fontWeight: FontWeight.w700)),
            ClipRRect(borderRadius: BorderRadius.circular(10), child: SizedBox(height: 200, width: double.infinity,
                child: _photo(c.photos['vehicle_inside']))),
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: TextButton.icon(
              onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => CaptainProfilePage(api: api, captainId: c.id))),
              icon: const Icon(Icons.person_outline), label: const Text('Profile and rider feedback'))),
            Row(children: [
              Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))),
              const SizedBox(width: 8),
              Expanded(child: FilledButton(style: FilledButton.styleFrom(backgroundColor: kBrand),
                  onPressed: () { setState(() => chosenCaptain = c.id); Navigator.pop(ctx); }, child: const Text('Choose'))),
            ]),
          ]))),
      ));

  Widget _tripView(Trip t) {
    final c = captain;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(t.isDelivery && t.status == TripStatus.inProgress ? 'Parcel on the way' : t.status.label,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
      const SizedBox(height: 4),
      if (t.status == TripStatus.completed) Container(
        margin: const EdgeInsets.only(top: 6),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFE7F5EE), borderRadius: BorderRadius.circular(12)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Final cost ${formatUgx(t.payable)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: kBrand)),
          Text([
            if (t.finalDistanceM != null) '${(t.finalDistanceM! / 1000).toStringAsFixed(1)} km to where you got off',
            if (t.estimate != t.fare) 'estimate was ${formatUgx(t.estimate)}',
            if (t.discount > 0) 'promo −${formatUgx(t.discount)}',
            t.paymentMethod.label,
            if (t.paymentMethod.isMobileMoney) t.isPaid ? 'paid' : t.paymentStatus,
          ].join(' · '), style: const TextStyle(color: Colors.black54)),
        ]),
      )
      else Text('Estimated cost ${formatUgx(t.payable)} · ${t.paymentMethod.label}${t.discount > 0 ? ' · promo −${formatUgx(t.discount)}' : ''}'
          '${t.surge > 1 ? ' · surge ${t.surge}×' : ''} — final cost is set where you get off',
          style: TextStyle(color: Colors.grey[700], fontWeight: FontWeight.w600)),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text('${t.pickupLabel ?? 'Pickup'} → ${t.dropoffLabel ?? 'Drop-off'}',
          style: const TextStyle(color: Colors.black54))),
      if (t.isDelivery && t.recipientName != null) Text('To ${t.recipientName} · ${t.recipientPhone ?? ''}',
          style: const TextStyle(color: Colors.black54)),
      if (t.status == TripStatus.dispatching) ...[
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(
          t.offerCaptainId == null
              ? 'Your request is open to every Oriwa captain — the first to pick it takes your trip.'
              : 'Offering your trip to the next available captain…',
          style: TextStyle(color: Colors.grey[700]))),
        const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator(color: kAccent)),
      ],
      if (c != null && (!t.status.isOver || t.status == TripStatus.completed)) InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => CaptainProfilePage(api: api, captainId: c.id, tripId: t.status.isOver ? null : t.id))),
        child: Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: _soft, borderRadius: BorderRadius.circular(14)),
        child: Row(children: [
          CircleAvatar(backgroundColor: kBrand, child: Text(c.name.isEmpty ? '?' : c.name[0], style: const TextStyle(color: Colors.white))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            VerifiedName(c.name, verified: c.verified, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
            Text('${c.vehicleLabel.isNotEmpty ? '${c.vehicleLabel} · ' : ''}${c.plate ?? ''}'
                '${c.helmet != null && c.product == 'boda' ? ' · helmet ${c.helmet}' : ''}',
                style: TextStyle(color: Colors.grey[700], fontSize: 12.5)),
            const SizedBox(height: 5),
            CaptainBadges(verified: c.verified, rating: c.rating, trips: c.completedTrips, stage: c.stageName,
                safetyChecked: c.onTrip || c.online),
            if (t.assignedByHost) const Text('Allocated by Oriwa Host', style: TextStyle(color: kBrand2, fontSize: 12, fontWeight: FontWeight.w700)),
          ])),
          const Icon(Icons.chevron_right, color: Colors.black38),
        ]),
      )),
      if (c != null && !t.status.isOver) Container(
        margin: const EdgeInsets.only(top: 10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: const Color(0xFFEAF3FF), borderRadius: BorderRadius.circular(14),
            border: Border.all(color: kVerifiedBlue.withValues(alpha: 0.35))),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const VerifiedTick(size: 22, tooltip: false),
          const SizedBox(width: 10),
          Expanded(child: Text.rich(TextSpan(style: const TextStyle(height: 1.35, fontSize: 13.5), children: [
            const TextSpan(text: 'Safety tip: ', style: TextStyle(fontWeight: FontWeight.w800)),
            TextSpan(text: 'before you board, check the plate is ${c.plate ?? 'the one shown'}'
                '${c.helmet != null && c.product == 'boda' ? ' and the helmet number is ${c.helmet}' : ''}, '
                'and that the name has the blue tick. If anything is different, don\'t board. Tap Get help.'),
          ]))),
        ]),
      ),
      TripContactBar(api: api, trip: t, myRole: 'rider'),
      const SizedBox(height: 14),
      if (t.paymentMethod.isMobileMoney && !t.isPaid && t.paymentStatus == 'pending' && t.status == TripStatus.completed
          && widget.config.manualMomo)
        const Padding(padding: EdgeInsets.only(bottom: 10), child: Row(children: [
          Icon(Icons.hourglass_top, color: kWarn), SizedBox(width: 8),
          Expanded(child: Text('Payment received — Oriwa is checking it. This usually takes a few minutes.',
              style: TextStyle(color: kWarn, fontWeight: FontWeight.w700))),
        ]))
      else if (t.paymentMethod.isMobileMoney && !t.isPaid && t.payable > 0 && t.status == TripStatus.completed)
        Padding(padding: const EdgeInsets.only(bottom: 10), child: SizedBox(width: double.infinity, child: FilledButton(
          style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk, padding: const EdgeInsets.all(15)),
          onPressed: () => _payMobileMoney(t),
          child: Text('Pay final cost ${formatUgx(t.payable)} with ${t.paymentMethod.label}'),
        ))),
      if (t.status == TripStatus.completed) ...[
        const Text('How was your captain?', style: TextStyle(fontWeight: FontWeight.w700)),
        Row(children: [for (var i = 1; i <= 5; i++) IconButton(
          icon: Icon(i <= (t.riderRating ?? stars) ? Icons.star : Icons.star_border, color: kAccent, size: 32),
          onPressed: t.riderRating != null ? null : () async {
            setState(() => stars = i);
            final comment = await _askComment(i);
            try { await api.rateTrip(t.id, i, comment: comment); _snack('Thanks for rating $i★'); }
            on OriwaException catch (e) { _snack(e.message); }
          },
        )]),
      ],
      if (t.status.isOver) SizedBox(width: double.infinity, child: FilledButton(
        style: FilledButton.styleFrom(backgroundColor: kBrand, padding: const EdgeInsets.all(16)),
        onPressed: () => Navigator.of(context).maybePop(), child: const Text('Done'),
      )) else if (t.status != TripStatus.inProgress) SizedBox(width: double.infinity, child: OutlinedButton(
        style: OutlinedButton.styleFrom(foregroundColor: kBad, padding: const EdgeInsets.all(14)),
        onPressed: () async { try { await api.cancelTrip(t.id, 'rider cancelled'); } on OriwaException catch (e) { _snack(e.message); } },
        child: const Text('Cancel trip'),
      )),
      TextButton.icon(onPressed: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => HelpPage(app: 'rides', tripId: t.id))),
          icon: const Icon(Icons.support_agent), label: const Text('Get help with this trip')),
    ]);
  }
}

/// Ask for the mobile-money number to charge.
