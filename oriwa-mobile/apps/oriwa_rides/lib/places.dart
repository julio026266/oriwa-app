import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:oriwa_core/oriwa_core.dart';

/// A place the rider can pick as pickup or drop-off.
class Place {
  const Place(this.name, this.detail, this.lat, this.lng);
  final String name, detail;
  final double lat, lng;
}

/// Always-available suggestions for the launch market.
const kStarterPlaces = [
  Place('Ishaka Town', 'Bushenyi–Ishaka', kIshakaLat, kIshakaLng),
  Place('Bushenyi Town', 'Bushenyi–Ishaka', -0.5385, 30.1850),
];

/// Place search and street names from OpenStreetMap (Nominatim), biased to
/// Bushenyi–Ishaka. Light use only: one request per search, never in a loop.
class PlaceSearch {
  static const _host = 'nominatim.openstreetmap.org';
  static const _headers = {'User-Agent': 'OriwaRides/0.3 (app.oriwa.oriwa_rides)'};

  static Future<List<Place>> search(String query) async {
    final q = query.trim();
    if (q.length < 3) return const [];
    try {
      final res = await http.get(Uri.https(_host, '/search', {
        'q': q, 'format': 'jsonv2', 'countrycodes': 'ug', 'limit': '8',
        'viewbox': '29.95,-0.35,30.35,-0.75', 'bounded': '0',
      }), headers: _headers).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return const [];
      final list = jsonDecode(res.body) as List;
      return [
        for (final p in list)
          Place(
            (p['name'] as String?)?.isNotEmpty == true ? p['name'] as String : (p['display_name'] as String).split(',').first,
            _detail(p['display_name'] as String? ?? ''),
            double.parse(p['lat'] as String), double.parse(p['lon'] as String),
          ),
      ];
    } catch (_) {
      return const [];
    }
  }

  /// A short readable name for a map point, or null.
  static Future<String?> nameFor(double lat, double lng) async {
    try {
      final res = await http.get(Uri.https(_host, '/reverse', {
        'lat': '$lat', 'lon': '$lng', 'format': 'jsonv2', 'zoom': '17',
      }), headers: _headers).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final name = j['name'] as String?;
      if (name != null && name.isNotEmpty) return name;
      final parts = (j['display_name'] as String? ?? '').split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
      return parts.isEmpty ? null : parts.take(2).join(', ');
    } catch (_) {
      return null;
    }
  }

  static String _detail(String display) {
    final parts = display.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    return parts.length <= 1 ? 'Uganda' : parts.skip(1).take(2).join(', ');
  }
}
