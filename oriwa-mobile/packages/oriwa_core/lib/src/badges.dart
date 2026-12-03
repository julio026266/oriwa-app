import 'package:flutter/material.dart';

import 'config.dart';

/// Oriwa's verified tick: a small filled circle with a white check, shown next to
/// a captain's name once Oriwa Host has checked their licence, National ID and vehicle.
class VerifiedTick extends StatelessWidget {
  const VerifiedTick({super.key, this.size = 16, this.tooltip = true});
  final double size;
  final bool tooltip;

  @override
  Widget build(BuildContext context) {
    final tick = Container(
      width: size, height: size,
      decoration: const BoxDecoration(color: kGood, shape: BoxShape.circle),
      child: Icon(Icons.check_rounded, size: size * 0.78, color: Colors.white),
    );
    return tooltip
        ? Tooltip(message: 'Verified by Oriwa — licence, National ID and vehicle checked', child: tick)
        : tick;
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
        if (showVerified && verified) const OriwaBadge(icon: Icons.verified, label: 'Verified', color: kGood),
        if (showVerified && !verified) const OriwaBadge(icon: Icons.hourglass_top, label: 'Not yet verified', color: kWarn),
        OriwaBadge(icon: Icons.star_rounded, label: rating.toStringAsFixed(1), color: kWarn),
        if (isTopRated(rating, trips)) const OriwaBadge(icon: Icons.workspace_premium, label: 'Top rated', color: kAccentInk),
        OriwaBadge(icon: trips < 5 ? Icons.fiber_new : Icons.route, label: tripsLabel(trips)),
        if (stage != null && stage!.isNotEmpty) OriwaBadge(icon: Icons.place, label: stage!, color: kBrand),
        if (safetyChecked) const OriwaBadge(icon: Icons.health_and_safety, label: 'Safety checked today', color: kGood),
      ]);
}
