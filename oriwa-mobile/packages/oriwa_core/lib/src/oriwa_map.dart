import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart' as fm;
import 'package:google_maps_flutter/google_maps_flutter.dart' as gm;
import 'package:latlong2/latlong.dart' as ll;
import 'package:url_launcher/url_launcher.dart';

import 'config.dart';

/// Built with `--dart-define=GMAPS=1` (CI does this when a Google Maps key is set):
/// Google Maps with 3D buildings, tilt and full street labels. Otherwise OpenStreetMap.
const kUseGoogleMaps = bool.fromEnvironment('GMAPS');

class GeoPoint {
  const GeoPoint(this.lat, this.lng);
  final double lat, lng;
  @override
  bool operator ==(Object o) => o is GeoPoint && o.lat == lat && o.lng == lng;
  @override
  int get hashCode => Object.hash(lat, lng);
}

enum PinKind { pickup, dropoff, captain, place, rider, bike, car }

class MapPin {
  const MapPin(this.id, this.at, this.kind, {this.label, this.onTap});
  final String id;
  final GeoPoint at;
  final PinKind kind;
  final String? label;
  final VoidCallback? onTap;
}

/// Lets a screen move or fit the map without knowing which map engine is in use.
class OriwaMapController {
  void Function(GeoPoint p, double zoom)? _move;
  void Function(List<GeoPoint> pts)? _fit;
  void move(GeoPoint p, [double zoom = 16]) => _move?.call(p, zoom);
  void fit(List<GeoPoint> pts) { if (pts.isNotEmpty) _fit?.call(pts); }
}

/// The Oriwa map: pins, a route line, tap to choose a point.
class OriwaMap extends StatefulWidget {
  const OriwaMap({super.key, required this.center, this.zoom = 15, this.pins = const [], this.route = const [],
      this.onTap, this.controller, this.tilt3d = true, this.padding = EdgeInsets.zero});
  final GeoPoint center;
  final double zoom;
  final List<MapPin> pins;
  final List<GeoPoint> route;
  final void Function(GeoPoint p)? onTap;
  final OriwaMapController? controller;
  final bool tilt3d;
  final EdgeInsets padding;
  @override
  State<OriwaMap> createState() => _OriwaMapState();
}

class _OriwaMapState extends State<OriwaMap> {
  final _fm = fm.MapController();
  gm.GoogleMapController? _gm;

  @override
  void initState() {
    super.initState();
    final c = widget.controller;
    if (c != null) {
      c._move = (p, z) {
        try {
          if (kUseGoogleMaps) {
            _gm?.animateCamera(gm.CameraUpdate.newCameraPosition(
                gm.CameraPosition(target: gm.LatLng(p.lat, p.lng), zoom: z, tilt: widget.tilt3d ? 45 : 0)));
          } else {
            _fm.move(ll.LatLng(p.lat, p.lng), z);
          }
        } catch (_) {}
      };
      c._fit = (pts) {
        try {
          if (pts.length == 1) { c._move?.call(pts.first, 16); return; }
          var s = pts.first.lat, n = pts.first.lat, w = pts.first.lng, e = pts.first.lng;
          for (final p in pts) {
            if (p.lat < s) s = p.lat;
            if (p.lat > n) n = p.lat;
            if (p.lng < w) w = p.lng;
            if (p.lng > e) e = p.lng;
          }
          if (kUseGoogleMaps) {
            _gm?.animateCamera(gm.CameraUpdate.newLatLngBounds(
                gm.LatLngBounds(southwest: gm.LatLng(s, w), northeast: gm.LatLng(n, e)), 70));
          } else {
            _fm.fitCamera(fm.CameraFit.bounds(bounds: fm.LatLngBounds(ll.LatLng(s, w), ll.LatLng(n, e)),
                padding: const EdgeInsets.fromLTRB(60, 90, 60, 60) + widget.padding));
          }
        } catch (_) {}
      };
    }
  }

  double _hue(PinKind k) => switch (k) {
        PinKind.pickup => gm.BitmapDescriptor.hueGreen,
        PinKind.dropoff => gm.BitmapDescriptor.hueOrange,
        PinKind.captain => gm.BitmapDescriptor.hueAzure,
        PinKind.rider => gm.BitmapDescriptor.hueViolet,
        PinKind.place => gm.BitmapDescriptor.hueYellow,
        PinKind.bike => gm.BitmapDescriptor.hueAzure,
        PinKind.car => gm.BitmapDescriptor.hueRose,
      };

  @override
  Widget build(BuildContext context) => kUseGoogleMaps ? _google() : _osm();

  Widget _google() => gm.GoogleMap(
        initialCameraPosition: gm.CameraPosition(target: gm.LatLng(widget.center.lat, widget.center.lng),
            zoom: widget.zoom, tilt: widget.tilt3d ? 45 : 0),
        onMapCreated: (c) => _gm = c,
        buildingsEnabled: true,
        tiltGesturesEnabled: true,
        compassEnabled: true,
        mapToolbarEnabled: false,
        zoomControlsEnabled: false,
        myLocationButtonEnabled: false,
        padding: widget.padding,
        onTap: widget.onTap == null ? null : (p) => widget.onTap!(GeoPoint(p.latitude, p.longitude)),
        markers: {
          for (final p in widget.pins)
            gm.Marker(
              markerId: gm.MarkerId(p.id),
              position: gm.LatLng(p.at.lat, p.at.lng),
              icon: gm.BitmapDescriptor.defaultMarkerWithHue(_hue(p.kind)),
              infoWindow: p.label == null ? gm.InfoWindow.noText
                  : gm.InfoWindow(title: '${p.kind == PinKind.bike ? '🏍 ' : p.kind == PinKind.car ? '🚗 ' : ''}${p.label}'),
              onTap: p.onTap,
            ),
        },
        polylines: {
          if (widget.route.length >= 2)
            gm.Polyline(polylineId: const gm.PolylineId('route'), color: kAccent, width: 5,
                points: [for (final r in widget.route) gm.LatLng(r.lat, r.lng)]),
        },
      );

  Widget _osm() => fm.FlutterMap(
        mapController: _fm,
        options: fm.MapOptions(
          initialCenter: ll.LatLng(widget.center.lat, widget.center.lng),
          initialZoom: widget.zoom,
          onTap: widget.onTap == null ? null : (_, p) => widget.onTap!(GeoPoint(p.latitude, p.longitude)),
        ),
        children: [
          fm.TileLayer(urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png', userAgentPackageName: 'app.oriwa'),
          if (widget.route.length >= 2) fm.PolylineLayer(polylines: [
            fm.Polyline(points: [for (final r in widget.route) ll.LatLng(r.lat, r.lng)], strokeWidth: 5, color: kAccent),
          ]),
          fm.MarkerLayer(markers: [for (final p in widget.pins) _osmMarker(p)]),
          const fm.RichAttributionWidget(attributions: [fm.TextSourceAttribution('OpenStreetMap contributors')]),
        ],
      );

  fm.Marker _osmMarker(MapPin p) {
    final (Color color, IconData icon) = switch (p.kind) {
      PinKind.pickup => (kBrand, Icons.trip_origin),
      PinKind.dropoff => (kAccent, Icons.location_on),
      PinKind.captain => (kBrand2, Icons.two_wheeler),
      PinKind.rider => (const Color(0xFF6A4BC4), Icons.person_pin_circle),
      PinKind.place => (kWarn, Icons.place),
      PinKind.bike => (kBrand2, Icons.two_wheeler),
      PinKind.car => (const Color(0xFF1565C0), Icons.directions_car_filled),
    };
    return fm.Marker(
      point: ll.LatLng(p.at.lat, p.at.lng), width: 120, height: 58, alignment: Alignment.topCenter,
      child: GestureDetector(
        onTap: p.onTap,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (p.label != null) Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(6),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)]),
            child: Text(p.label!, maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700)),
          ),
          Icon(icon, color: color, size: 30),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- phone + navigation
/// Opens the phone dialler.
Future<bool> callNumber(String? phone) async {
  final p = (phone ?? '').replaceAll(RegExp(r'[^0-9+]'), '');
  if (p.isEmpty) return false;
  return launchUrl(Uri(scheme: 'tel', path: p));
}

/// Turn-by-turn directions in Google Maps (falls back to the browser).
Future<bool> navigateTo(double lat, double lng) async {
  final app = Uri.parse('google.navigation:q=$lat,$lng&mode=d');
  try {
    if (await launchUrl(app, mode: LaunchMode.externalApplication)) return true;
  } catch (_) {}
  return launchUrl(Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$lat,$lng&travelmode=driving'),
      mode: LaunchMode.externalApplication);
}
