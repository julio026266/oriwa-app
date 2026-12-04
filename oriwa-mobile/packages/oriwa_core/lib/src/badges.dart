import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'config.dart';

/// The verified tick, in CattleMart's style: a scalloped blue rosette with a white check
/// (left half light blue, right half deeper blue). Shown after a captain's name once Oriwa Host
/// has checked their licence, National ID and vehicle.
class VerifiedTick extends StatelessWidget {
  const VerifiedTick({super.key, this.size = 16, this.tooltip = true});
  final double size;
  final bool tooltip;

  @override
  Widget build(BuildContext context) {
    final tick = SizedBox(width: size, height: size, child: CustomPaint(painter: _RosettePainter()));
    return tooltip
        ? Tooltip(message: 'Verified by Oriwa: licence, National ID and vehicle checked', child: tick)
        : tick;
  }
}

const kVerifiedLight = Color(0xFF5FCBF3);
const kVerifiedBlue = Color(0xFF4A94FF);

class _RosettePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / 100;
    final path = Path();
    for (var i = 0; i < 16; i++) {
      final a = (math.pi * 2 * i) / 16 - math.pi / 2;
      final r = (i.isOdd ? 36.5 : 43) * k;
      final pt = Offset(50 * k + r * math.cos(a), 50 * k + r * math.sin(a));
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    void half(Rect clip, Color c) {
      canvas.save();
      canvas.clipRect(clip);
      canvas.drawPath(path, Paint()..color = c);
      canvas.drawPath(path, Paint()..color = c..style = PaintingStyle.stroke..strokeWidth = 7 * k..strokeJoin = StrokeJoin.round);
      canvas.restore();
    }
    half(Rect.fromLTWH(0, 0, 50 * k, 100 * k), kVerifiedLight);
    half(Rect.fromLTWH(50 * k, 0, 50 * k, 100 * k), kVerifiedBlue);
    canvas.drawPath(
      Path()..moveTo(33 * k, 51 * k)..lineTo(45 * k, 63 * k)..lineTo(68 * k, 38 * k),
      Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 8.5 * k
        ..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// A round rubber-stamp seal for vehicle photos, like CattleMart's "INSPECTED" stamp:
/// rings, the word around the top, a tick in the middle and stars along the bottom.
class OriwaStamp extends StatelessWidget {
  const OriwaStamp({super.key, this.size = 72, this.label = 'ORIWA CHECKED'});
  final double size;
  final String label;
  @override
  Widget build(BuildContext context) => Container(
        width: size, height: size,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.88), shape: BoxShape.circle,
            boxShadow: const [BoxShadow(color: Color(0x33000000), blurRadius: 6, offset: Offset(0, 2))]),
        child: CustomPaint(painter: _StampPainter(label)),
      );
}

class _StampPainter extends CustomPainter {
  _StampPainter(this.label);
  final String label;
  static const ink = Color(0xFF3D6B26);

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final k = size.width / 1000;
    final ring = Paint()..color = ink..style = PaintingStyle.stroke;
    canvas.drawCircle(c, 470 * k, ring..strokeWidth = 26 * k);
    canvas.drawCircle(c, 420 * k, ring..strokeWidth = 8 * k);
    canvas.drawCircle(c, 235 * k, ring..strokeWidth = 22 * k);
    canvas.drawPath(
      Path()..moveTo(c.dx - 115 * k, c.dy + 5 * k)..lineTo(c.dx - 30 * k, c.dy + 90 * k)..lineTo(c.dx + 140 * k, c.dy - 100 * k),
      Paint()..color = ink..style = PaintingStyle.stroke..strokeWidth = 58 * k
        ..strokeCap = StrokeCap.round..strokeJoin = StrokeJoin.round,
    );
    // The word around the top arc, one letter at a time.
    final style = TextStyle(color: ink, fontSize: 112 * k, fontWeight: FontWeight.w900, letterSpacing: 0);
    final letters = label.split('');
    const sweep = math.pi * 0.95;
    final step = letters.length > 1 ? sweep / (letters.length - 1) : 0.0;
    final radius = 330 * k;
    for (var i = 0; i < letters.length; i++) {
      final a = -math.pi / 2 - sweep / 2 + step * i;
      final tp = TextPainter(text: TextSpan(text: letters[i], style: style), textDirection: TextDirection.ltr)..layout();
      canvas.save();
      canvas.translate(c.dx + radius * math.cos(a), c.dy + radius * math.sin(a));
      canvas.rotate(a + math.pi / 2);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }
    // Stars along the bottom and at the sides.
    final star = Paint()..color = ink;
    void drawStar(Offset o, double s) {
      final p = Path();
      for (var i = 0; i < 10; i++) {
        final a = -math.pi / 2 + i * math.pi / 5;
        final r = (i.isEven ? 34 : 14) * s * k;
        final pt = Offset(o.dx + r * math.cos(a), o.dy + r * math.sin(a));
        i == 0 ? p.moveTo(pt.dx, pt.dy) : p.lineTo(pt.dx, pt.dy);
      }
      canvas.drawPath(p..close(), star);
    }
    drawStar(c + Offset(0, 345 * k), 1.2);
    drawStar(c + Offset(-120 * k, 318 * k), 0.9);
    drawStar(c + Offset(120 * k, 318 * k), 0.9);
    drawStar(c + Offset(-342 * k, 60 * k), 1.2);
    drawStar(c + Offset(342 * k, 60 * k), 1.2);
  }

  @override
  bool shouldRepaint(covariant _StampPainter oldDelegate) => oldDelegate.label != label;
}

/// The green "Verified by Oriwa" panel with the date, like CattleMart's "Inspected by a vet" box.
class VerifiedInfoBox extends StatelessWidget {
  const VerifiedInfoBox({super.key, this.verifiedAt});
  final DateTime? verifiedAt;
  @override
  Widget build(BuildContext context) {
    final d = verifiedAt?.toLocal();
    final when = d == null ? '' : ' on ${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: const Color(0xFFE6F2DC), borderRadius: BorderRadius.circular(16)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Icon(Icons.verified_user, color: Color(0xFF2F6B1F), size: 26),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('Verified by Oriwa', style: TextStyle(color: Color(0xFF2F6B1F), fontWeight: FontWeight.w800, fontSize: 15.5)),
          const SizedBox(height: 2),
          Text('Oriwa checked this captain\'s driving permit, National ID and vehicle$when.',
              style: const TextStyle(height: 1.35)),
        ])),
      ]),
    );
  }
}

/// A name followed by the verified tick when [verified] is true.
class VerifiedName extends StatelessWidget {
  const VerifiedName(this.name, {super.key, required this.verified, this.style, this.tickSize});
  final String name;
  final bool verified;
  final TextStyle? style;
  final double? tickSize;

  @override
  Widget build(BuildContext context) {
    final s = style ?? const TextStyle(fontWeight: FontWeight.w800);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Flexible(child: Text(name, style: s, maxLines: 1, overflow: TextOverflow.ellipsis)),
      if (verified) ...[
        const SizedBox(width: 4),
        VerifiedTick(size: tickSize ?? ((s.fontSize ?? 14) + 1)),
      ],
    ]);
  }
}

/// One small rounded label: icon + text in a soft colour.
class OriwaBadge extends StatelessWidget {
  const OriwaBadge({super.key, required this.icon, required this.label, this.color = kBrand2});
  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 3),
          Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
        ]),
      );
}

/// Trust badges for a captain, shared by Rides, Captain and Host:
/// Verified · ★ 4.9 · Top rated · 120 trips / New · Ishaka Town Stage · Safety checked.
class CaptainBadges extends StatelessWidget {
  const CaptainBadges({
    super.key,
    required this.verified,
    required this.rating,
    required this.trips,
    this.stage,
    this.safetyChecked = false,
    this.showVerified = true,
  });

  final bool verified;
  final double rating;
  final int trips;
  final String? stage;
  final bool safetyChecked;
  final bool showVerified;

  /// Top rated: at least 4.8 stars over 20 or more trips.
  static bool isTopRated(double rating, int trips) => rating >= 4.8 && trips >= 20;

  static String tripsLabel(int trips) => trips < 5 ? 'New captain' : trips >= 1000
      ? '${(trips / 1000).toStringAsFixed(1)}k trips'
      : '$trips trips';

  @override
  Widget build(BuildContext context) => Wrap(spacing: 5, runSpacing: 4, children: [
        if (showVerified && verified) const OriwaBadge(icon: Icons.verified, label: 'Verified', color: kVerifiedBlue),
        if (showVerified && !verified) const OriwaBadge(icon: Icons.hourglass_top, label: 'Not yet verified', color: kWarn),
        OriwaBadge(icon: Icons.star_rounded, label: rating.toStringAsFixed(1), color: kWarn),
        if (isTopRated(rating, trips)) const OriwaBadge(icon: Icons.workspace_premium, label: 'Top rated', color: kAccentInk),
        OriwaBadge(icon: trips < 5 ? Icons.fiber_new : Icons.route, label: tripsLabel(trips)),
        if (stage != null && stage!.isNotEmpty) OriwaBadge(icon: Icons.place, label: stage!, color: kBrand),
        if (safetyChecked) const OriwaBadge(icon: Icons.health_and_safety, label: 'Safety checked today', color: kGood),
      ]);
}
