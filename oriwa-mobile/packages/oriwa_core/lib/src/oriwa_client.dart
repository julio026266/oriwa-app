import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:socket_io_client/socket_io_client.dart' as io;

import 'models.dart';

/// Talks to the Oriwa Host: REST for registration/quotes, Socket.IO for the
/// realtime dispatch flow. One instance is shared per app.
class OriwaClient {
  OriwaClient(this.baseUrl);

  /// e.g. http://10.0.2.2:4000 (Android emulator) or your LAN/host URL.
  final String baseUrl;

  io.Socket? _socket;

  final _tripUpdates = StreamController<Trip>.broadcast();
  final _offers = StreamController<RideOffer>.broadcast();
  final _assigned = StreamController<Trip>.broadcast();
  final _captainLoc = StreamController<({String tripId, double lat, double lng})>.broadcast();
  final _connected = StreamController<bool>.broadcast();

  Stream<Trip> get tripUpdates => _tripUpdates.stream;
  Stream<RideOffer> get offers => _offers.stream;
  Stream<Trip> get assigned => _assigned.stream;
  Stream<({String tripId, double lat, double lng})> get captainLocations => _captainLoc.stream;
  Stream<bool> get connection => _connected.stream;

  // ---------------- REST ----------------
  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) async {
    final r = await http.post(
      Uri.parse('$baseUrl$path'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    if (r.statusCode >= 400) {
      throw OriwaException('POST $path failed (${r.statusCode}): ${r.body}');
    }
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  Future<String> registerRider({String? name, String? phone}) async =>
      (await _post('/riders', {'name': name, 'phone': phone}))['id'] as String;

  Future<Map<String, dynamic>> registerCaptain(
          {String? name, String product = 'boda', String? plate}) async =>
      await _post('/captains', {'name': name, 'product': product, 'plate': plate});

  /// Fare + distance estimate before requesting.
  Future<({int fare, int distanceM, int durationS})> quote(
      String product, Place pickup, Place dropoff) async {
    final j = await _post('/quote', {
      'product': product,
      'pickup': pickup.toJson(),
      'dropoff': dropoff.toJson(),
    });
    return (
      fare: (j['fare'] as num).toInt(),
      distanceM: (j['distanceM'] as num).toInt(),
      durationS: (j['durationS'] as num).toInt(),
    );
  }

  // ---------------- Realtime ----------------
  void _ensureSocket() {
    if (_socket != null) return;
    final s = io.io(baseUrl, io.OptionBuilder().setTransports(['websocket']).disableAutoConnect().build());
    s.onConnect((_) => _connected.add(true));
    s.onDisconnect((_) => _connected.add(false));
    s.on('trip:update', (d) => _tripUpdates.add(Trip.fromJson(Map<String, dynamic>.from(d))));
    s.on('trip:assigned', (d) => _assigned.add(Trip.fromJson(Map<String, dynamic>.from(d))));
    s.on('trip:offer', (d) {
      final m = Map<String, dynamic>.from(d);
      _offers.add(RideOffer(Trip.fromJson(m), (m['expiresInMs'] as num?)?.toInt() ?? 12000));
    });
    s.on('captain:location', (d) {
      final m = Map<String, dynamic>.from(d);
      _captainLoc.add((tripId: m['tripId'] as String, lat: (m['lat'] as num).toDouble(), lng: (m['lng'] as num).toDouble()));
    });
    _socket = s;
  }

  void connectAsRider(String riderId) {
    _ensureSocket();
    _socket!
      ..connect()
      ..emit('rider:hello', {'riderId': riderId});
  }

  void connectAsCaptain(String captainId) {
    _ensureSocket();
    _socket!
      ..connect()
      ..emit('captain:hello', {'captainId': captainId});
  }

  // Rider actions
  Future<Trip> requestTrip({
    required String riderId,
    required String product,
    required Place pickup,
    required Place dropoff,
    PaymentMethod payment = PaymentMethod.cash,
  }) {
    final c = Completer<Trip>();
    _socket!.emitWithAck('trip:request', {
      'riderId': riderId,
      'product': product,
      'pickup': pickup.toJson(),
      'dropoff': dropoff.toJson(),
      'paymentMethod': payment.wire,
    }, ack: (d) => c.complete(Trip.fromJson(Map<String, dynamic>.from(d))));
    return c.future;
  }

  void cancelTrip(String tripId, {String by = 'rider'}) =>
      _socket!.emit('trip:cancel', {'tripId': tripId, 'by': by});

  // Captain actions
  void goOnline(String captainId, double lat, double lng) =>
      _socket!.emit('captain:online', {'captainId': captainId, 'lat': lat, 'lng': lng});

  void goOffline(String captainId) => _socket!.emit('captain:offline', {'captainId': captainId});

  void pushLocation(String captainId, double lat, double lng) =>
      _socket!.emit('captain:location', {'captainId': captainId, 'lat': lat, 'lng': lng});

  Future<bool> acceptOffer(String tripId, String captainId) {
    final c = Completer<bool>();
    _socket!.emitWithAck('captain:accept', {'tripId': tripId, 'captainId': captainId},
        ack: (d) => c.complete((d as Map?)?['ok'] == true));
    return c.future;
  }

  Future<bool> advance(String tripId, String captainId, TripStatus next) {
    final wire = switch (next) {
      TripStatus.arrived => 'arrived',
      TripStatus.inProgress => 'in_progress',
      TripStatus.completed => 'completed',
      _ => throw OriwaException('not a captain-advanceable status: $next'),
    };
    final c = Completer<bool>();
    _socket!.emitWithAck('captain:advance', {'tripId': tripId, 'captainId': captainId, 'next': wire},
        ack: (d) => c.complete((d as Map?)?['ok'] == true));
    return c.future;
  }

  void dispose() {
    _socket?.dispose();
    _tripUpdates.close();
    _offers.close();
    _assigned.close();
    _captainLoc.close();
    _connected.close();
  }
}

class OriwaException implements Exception {
  final String message;
  OriwaException(this.message);
  @override
  String toString() => 'OriwaException: $message';
}
