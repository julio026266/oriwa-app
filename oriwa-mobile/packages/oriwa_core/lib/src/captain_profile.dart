import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'badges.dart';
import 'config.dart';
import 'oriwa_api.dart';
import 'oriwa_map.dart' show callNumber;

const _kPage = Color(0xFFF2F5F1);

/// A captain's profile page, laid out like CattleMart's seller page: a big initials avatar with the
/// verified tick, Call and WhatsApp buttons (only while a trip is on), stage, vehicle, the
/// "Verified by Oriwa" panel and feedback from riders (Positive / Neutral / Negative).
class CaptainProfilePage extends StatefulWidget {
  const CaptainProfilePage({super.key, required this.api, required this.captainId, this.tripId});
  final OriwaApi api;
  final String captainId;

  /// When set and the trip is on, the page shows the captain's phone with Call and WhatsApp.
  final String? tripId;

  @override
  State<CaptainProfilePage> createState() => _CaptainProfilePageState();
}

class _CaptainProfilePageState extends State<CaptainProfilePage> {
  Map<String, dynamic>? p;
  String? phone, error, photoUrl;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await widget.api.captainProfile(widget.captainId);
      if (!mounted) return;
      setState(() => p = r);
      final path = ((r['photos'] as Map?) ?? const {})['vehicle_outside'] as String?;
      if (path != null) {
        widget.api.documentUrl(path).then((u) { if (mounted) setState(() => photoUrl = u); }).catchError((_) {});
      }
      if (widget.tripId != null) {
        widget.api.tripContact(widget.tripId!).then((c) {
          if (mounted) setState(() => phone = c['phone'] as String?);
        }).catchError((_) {});
      }
    } on OriwaException catch (e) {
      if (mounted) setState(() => error = e.message);
    } catch (_) {
      if (mounted) setState(() => error = 'Could not load this profile. Check your connection.');
    }
  }

  Future<void> _whatsApp() async {
    var n = (phone ?? '').replaceAll(RegExp(r'[^0-9]'), '');
    if (n.startsWith('0')) n = '256${n.substring(1)}';
    await launchUrl(Uri.parse('https://wa.me/$n'), mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final d = p;
    return Scaffold(
      backgroundColor: _kPage,
      appBar: AppBar(title: const Text('Captain profile')),
      body: error != null
          ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(error!, textAlign: TextAlign.center)))
          : d == null
              ? const Center(child: CircularProgressIndicator())
              : RefreshIndicator(onRefresh: _load, child: ListView(padding: const EdgeInsets.all(16), children: [
                  _header(d),
                  const SizedBox(height: 14),
                  _details(d),
                  const SizedBox(height: 14),
                  if (d['verified'] == true) ...[
                    VerifiedInfoBox(verifiedAt: DateTime.tryParse('${d['verified_at'] ?? ''}')),
                    const SizedBox(height: 14),
                  ],
                  _feedback(d),
                ])),
    );
  }

  Widget _card(Widget child) => Container(
        width: double.infinity,
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24),
            boxShadow: const [BoxShadow(color: Color(0x0F000000), blurRadius: 10, offset: Offset(0, 3))]),
        child: child,
      );

  Widget _header(Map<String, dynamic> d) {
    final rating = ((d['rating'] as num?) ?? 5).toDouble();
    final trips = ((d['trips'] as num?) ?? 0).toInt();
    final since = DateTime.tryParse('${d['since'] ?? ''}');
    return _card(Column(children: [
      Stack(clipBehavior: Clip.none, children: [
        CircleAvatar(radius: 56, backgroundColor: kBrand,
            child: Text('${d['initials'] ?? '?'}',
                style: const TextStyle(color: Colors.white, fontSize: 40, fontWeight: FontWeight.w900))),
        if (d['online'] == true) Positioned(right: 4, bottom: 4, child: Container(width: 22, height: 22,
            decoration: BoxDecoration(color: kGood, shape: BoxShape.circle, border: Border.all(color: Colors.white, width: 3)))),
      ]),
      const SizedBox(height: 12),
      VerifiedName('${d['name']}', verified: d['verified'] == true,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800), tickSize: 26),
      const SizedBox(height: 4),
      Text(d['product'] == 'boda' ? 'Boda captain' : 'Car captain', style: const TextStyle(color: kBrand2, fontWeight: FontWeight.w700)),
      const SizedBox(height: 14),
      Row(children: [
        _stat('★ ${rating.toStringAsFixed(1)}', 'rating'),
        _stat(trips < 5 ? 'New' : '$trips', trips < 5 ? 'captain' : 'trips'),
        _stat(since == null ? '—' : '${_month(since.month)} ${since.year}', 'with Oriwa'),
      ]),
      const SizedBox(height: 10),
      CaptainBadges(verified: d['verified'] == true, rating: rating, trips: trips, stage: d['stage'] as String?,
          safetyChecked: d['online'] == true),
    ]));
  }

  Widget _stat(String big, String small) => Expanded(child: Column(children: [
        Text(big, style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900)),
        Text(small, style: const TextStyle(color: Colors.black54, fontSize: 12.5)),
      ]));

  static String _month(int m) => const ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'][m - 1];

  Widget _details(Map<String, dynamic> d) => _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (phone != null) ...[
          _row(Icons.phone_outlined, 'Phone', phone!),
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: kAccent, foregroundColor: kAccentInk,
                  padding: const EdgeInsets.symmetric(vertical: 15), shape: const StadiumBorder()),
              onPressed: () => callNumber(phone), icon: const Icon(Icons.call), label: const Text('Call',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
            const SizedBox(width: 10),
            Expanded(child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: const Color(0xFF3D6B26),
                  padding: const EdgeInsets.symmetric(vertical: 15), shape: const StadiumBorder()),
              onPressed: _whatsApp, icon: const Icon(Icons.chat), label: const Text('WhatsApp',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
          ]),
          const SizedBox(height: 16),
        ],
        if (d['stage'] != null) _row(Icons.place_outlined, 'Stage', '${d['stage']}'),
        _row(d['product'] == 'boda' ? Icons.two_wheeler : Icons.directions_car_outlined, 'Vehicle',
            [d['vehicle'], d['plate'], if (d['product'] == 'boda' && d['helmet'] != null) 'helmet ${d['helmet']}']
                .where((x) => x != null && '$x'.isNotEmpty).join(' · ')),
        if (photoUrl != null) Padding(padding: const EdgeInsets.only(top: 6), child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: Stack(children: [
            AspectRatio(aspectRatio: 16 / 10, child: Image.network(photoUrl!, fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => Container(color: Colors.black12))),
            if (d['class_approved'] == true || d['verified'] == true)
              const Positioned(right: 10, bottom: 10, child: OriwaStamp(size: 84)),
          ]),
        )),
        if (phone == null) const Padding(padding: EdgeInsets.only(top: 8), child: Text(
            'The captain\'s phone shows here once they accept your trip.',
            style: TextStyle(color: Colors.black54, fontSize: 12.5))),
      ]));

  Widget _row(IconData icon, String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: kBrand, size: 26),
          const SizedBox(width: 14),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: const TextStyle(color: kBrand2, fontSize: 13, fontWeight: FontWeight.w600)),
            Text(value.isEmpty ? '—' : value, style: const TextStyle(fontSize: 16.5)),
          ])),
        ]),
      );

  Widget _feedback(Map<String, dynamic> d) {
    final list = [for (final f in (d['feedback'] as List? ?? const [])) Map<String, dynamic>.from(f as Map)];
    return _card(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Feedback from riders', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      const SizedBox(height: 10),
      Row(children: [
        _sentiment('Positive', d['positive'], kGood),
        const SizedBox(width: 8),
        _sentiment('Neutral', d['neutral'], kWarn),
        const SizedBox(width: 8),
        _sentiment('Negative', d['negative'], kBad),
      ]),
      const SizedBox(height: 8),
      if (list.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 10),
          child: Text('No feedback yet.', style: TextStyle(color: Colors.black54))),
      for (final f in list) _feedbackTile(f),
    ]));
  }

  Widget _sentiment(String label, Object? n, Color color) => Expanded(child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(color: color.withValues(alpha: 0.10), borderRadius: BorderRadius.circular(14),
            border: Border.all(color: color.withValues(alpha: 0.35))),
        child: Column(children: [
          Text('${(n as num?) ?? 0}', style: TextStyle(color: color, fontSize: 20, fontWeight: FontWeight.w900)),
          Text(label, style: TextStyle(color: color, fontSize: 12.5, fontWeight: FontWeight.w700)),
        ]),
      ));

  Widget _feedbackTile(Map<String, dynamic> f) {
    final stars = ((f['stars'] as num?) ?? 0).toInt();
    final at = DateTime.tryParse('${f['at'] ?? ''}')?.toLocal();
    final (label, color) = stars >= 4 ? ('Positive', kGood) : stars == 3 ? ('Neutral', kWarn) : ('Negative', kBad);
    final who = '${f['who'] ?? 'Rider'}';
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: _kPage, borderRadius: BorderRadius.circular(16)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CircleAvatar(radius: 15, backgroundColor: kBrand2,
              child: Text(who.isEmpty ? 'R' : who[0].toUpperCase(),
                  style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w800))),
          const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(who, style: const TextStyle(fontWeight: FontWeight.w800)),
            if (at != null) Text('${at.day.toString().padLeft(2, '0')}/${at.month.toString().padLeft(2, '0')}/${at.year}',
                style: const TextStyle(color: Colors.black54, fontSize: 11.5)),
          ])),
          Text('★' * stars, style: const TextStyle(color: kAccent, fontSize: 14)),
          const SizedBox(width: 6),
          OriwaBadge(icon: stars >= 4 ? Icons.thumb_up_alt : stars == 3 ? Icons.thumbs_up_down : Icons.thumb_down_alt,
              label: label, color: color),
        ]),
        if ((f['comment'] as String?)?.isNotEmpty ?? false) Padding(padding: const EdgeInsets.only(top: 8),
            child: Text('${f['comment']}', style: const TextStyle(height: 1.35))),
      ]),
    );
  }
}
