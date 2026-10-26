import 'package:flutter/material.dart';

import 'config.dart';

/// Which Oriwa app is drawing the logo — each has its own colourway.
enum OriwaBrand {
  rides('rides', 'Rides', kBrand, kAccent),
  captain('captain', 'Captain', kAccent, kBrand),
  host('host', 'Host', Color(0xFF0B1F18), kAccent);

  const OriwaBrand(this.key, this.suffix, this.background, this.foreground);
  final String key, suffix;
  final Color background, foreground;

  String get markAsset => 'assets/oriwa_mark_$key.png';
}

/// The Oriwa mark: a location pin calling out "Oriwa? — where are you?".
class OriwaMark extends StatelessWidget {
  const OriwaMark({super.key, required this.brand, this.size = 64});
  final OriwaBrand brand;
  final double size;

  @override
  Widget build(BuildContext context) => Image.asset(brand.markAsset, package: 'oriwa_core',
      width: size, height: size, filterQuality: FilterQuality.high,
      errorBuilder: (_, __, ___) => Icon(Icons.location_on, size: size, color: brand.foreground));
}

/// Mark + "oriwa" wordmark + the app name, for sign-in and headers.
class OriwaLogo extends StatelessWidget {
  const OriwaLogo({super.key, required this.brand, this.size = 56, this.onDark = true, this.showSuffix = true});
  final OriwaBrand brand;
  final double size;
  final bool onDark, showSuffix;

  @override
  Widget build(BuildContext context) {
    final ink = onDark ? Colors.white : kBrand;
    return Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
      OriwaMark(brand: brand, size: size),
      SizedBox(width: size * .12),
      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text.rich(TextSpan(children: [
          TextSpan(text: 'oriwa', style: TextStyle(color: ink)),
          TextSpan(text: '?', style: TextStyle(color: brand == OriwaBrand.captain && !onDark ? kBrand2 : kAccent)),
        ]), style: TextStyle(fontSize: size * .62, height: 1, fontWeight: FontWeight.w900, letterSpacing: -1.2)),
        if (showSuffix) Padding(
          padding: EdgeInsets.only(top: size * .06, left: 2),
          child: Text(brand.suffix.toUpperCase(), style: TextStyle(
              color: onDark ? Colors.white70 : Colors.black54, fontSize: size * .2,
              fontWeight: FontWeight.w800, letterSpacing: size * .06)),
        ),
      ]),
    ]);
  }
}
