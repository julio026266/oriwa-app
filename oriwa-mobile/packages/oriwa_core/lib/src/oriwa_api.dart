import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'models.dart';

/// A readable error from the Oriwa backend (database rule or Edge Function).
class OriwaException implements Exception {
  final String message;
  OriwaException(this.message);
  @override
  String toString() => message;
}

/// One client for all three apps. Every write goes through a database
/// function (the Host's rules); reads and live updates come from tables the
/// signed-in user is allowed to see.
class OriwaApi {
  OriwaApi([SupabaseClient? client]) : db = client ?? Supabase.instance.client;
  final SupabaseClient db;

  String? get userId => db.auth.currentUser?.id;
  String? get email => db.auth.currentUser?.email;

  Future<dynamic> _rpc(String fn, [Map<String, dynamic>? params]) async {
    try {
      return await db.rpc(fn, params: params);
    } on PostgrestException catch (e) {
      throw OriwaException(e.message);
    }
  }

  Future<Map<String, dynamic>> _invoke(String fn, Map<String, dynamic> body) async {
    try {
      final res = await db.functions.invoke(fn, body: body);
      return Map<String, dynamic>.from(res.data as Map);
    } on FunctionException catch (e) {
      final d = e.details;
      final msg = d is Map && d['error'] != null ? d['error'].toString() : (e.reasonPhrase ?? 'Payment request failed');
      throw OriwaException(msg);
    }
  }

  static const _active = ['requested', 'dispatching', 'accepted', 'arrived', 'in_progress'];

  // ------------------------------------------------------------ Oriwa Rides
  Future<Map<String, dynamic>?> myRider() =>
      db.from('riders').select().eq('user_id', userId!).maybeSingle();

  Future<void> registerRider(String name, String? phone) =>
      _rpc('register_rider', {'p_name': name, 'p_phone': phone});

  Future<Quote> quote(String product, double pLat, double pLng, double dLat, double dLng) async {
    final j = await _rpc('quote', {
      'p_product': product, 'p_pickup_lat': pLat, 'p_pickup_lng': pLng,
      'p_dropoff_lat': dLat, 'p_dropoff_lng': dLng,
    });
    return Quote.fromJson(Map<String, dynamic>.from(j as Map));
  }

  Future<Trip> requestTrip({
    required String product, required PaymentMethod payment,
    required double pickupLat, required double pickupLng, required String pickupLabel,
    required double dropoffLat, required double dropoffLng, required String dropoffLabel,
  }) async {
    final row = await _rpc('request_trip', {
      'p_product': product,
      'p_pickup_lat': pickupLat, 'p_pickup_lng': pickupLng, 'p_pickup_label': pickupLabel,
      'p_dropoff_lat': dropoffLat, 'p_dropoff_lng': dropoffLng, 'p_dropoff_label': dropoffLabel,
      'p_payment_method': payment.name,
    });
    return Trip.fromRow(Map<String, dynamic>.from(row as Map));
  }

  /// The rider's trip still in progress, if any (to resume after reopening the app).
  Future<Trip?> myActiveRiderTrip(String riderId) async {
    final row = await db.from('trips').select().eq('rider_id', riderId)
        .inFilter('status', _active).order('requested_at', ascending: false).limit(1).maybeSingle();
    return row == null ? null : Trip.fromRow(row);
  }

  Future<void> rateTrip(String tripId, int stars) => _rpc('rate_trip', {'p_trip': tripId, 'p_stars': stars});

  Future<String> payFare(String tripId, String network, String phone) async =>
      (await _invoke('momo-collect', {'purpose': 'fare', 'trip_id': tripId, 'network': network, 'phone': phone}))['message']
          ?.toString() ?? 'Payment started';

  // ---------------------------------------------------------- Oriwa Captain
  Future<CaptainProfile?> myCaptain() async {
    final row = await db.from('captains').select().eq('user_id', userId!).maybeSingle();
    return row == null ? null : CaptainProfile.fromRow(row);
  }

  Future<void> registerCaptain({
    required String name, required String phone, required String product, required String plate,
    required String helmet, required String nin, required String permitClass, required String stage,
    required List<Map<String, String>> emergencyContacts,
  }) =>
      _rpc('register_captain', {
        'p_name': name, 'p_phone': phone, 'p_product': product, 'p_plate': plate, 'p_helmet': helmet,
        'p_nin': nin, 'p_permit_class': permitClass, 'p_stage': stage, 'p_emergency_contacts': emergencyContacts,
      });

  Future<void> safetyCheck({required bool jacket, required bool helmet, required bool spareHelmet}) =>
      _rpc('captain_safety_check', {'p_jacket': jacket, 'p_helmet': helmet, 'p_spare_helmet': spareHelmet});

  Future<void> setStatus(String status, {double? lat, double? lng}) =>
      _rpc('captain_set_status', {'p_status': status, 'p_lat': lat, 'p_lng': lng});

  Future<void> updateLocation(double lat, double lng) =>
      _rpc('captain_update_location', {'p_lat': lat, 'p_lng': lng});

  Future<void> acceptTrip(String tripId) => _rpc('accept_trip', {'p_trip': tripId});
  Future<void> declineTrip(String tripId) => _rpc('decline_trip', {'p_trip': tripId});
  Future<void> advanceTrip(String tripId, TripStatus next) =>
      _rpc('advance_trip', {'p_trip': tripId, 'p_next': next.wire});

  // KYC documents: photos go to the private `captain-docs` bucket under <captainId>/.
  static const docsBucket = 'captain-docs';

  Future<void> uploadDocument(String captainId, DocType type, Uint8List bytes, {String contentType = 'image/jpeg'}) async {
    final ext = contentType == 'image/png' ? 'png' : contentType == 'image/webp' ? 'webp' : 'jpg';
    final path = '$captainId/${type.wire}.$ext';
    try {
      await db.storage.from(docsBucket).uploadBinary(path, bytes,
          fileOptions: FileOptions(upsert: true, contentType: contentType));
    } on StorageException catch (e) {
      throw OriwaException('Photo upload failed: ${e.message}');
    }
    await _rpc('captain_add_document', {'p_doc_type': type.wire, 'p_path': path});
  }

  /// doc_type → storage path for this captain's uploaded documents.
  Future<Map<DocType, String>> myDocuments(String captainId) async {
    final rows = await db.from('captain_documents').select('doc_type, path').eq('captain_id', captainId);
    final out = <DocType, String>{};
    for (final r in rows) {
      final t = DocType.parse(r['doc_type'] as String);
      if (t != null) out[t] = r['path'] as String;
    }
    return out;
  }

  /// Short-lived link to view a private document (captain's own, or any for Host admins).
  Future<String> documentUrl(String path) => db.storage.from(docsBucket).createSignedUrl(path, 600);

  /// Waiting requests any idle captain may pick, nearest first.
  Future<List<OpenTrip>> openTrips() async {
    final rows = await _rpc('captain_open_trips');
    return [for (final r in (rows as List)) OpenTrip.fromRow(Map<String, dynamic>.from(r as Map))];
  }

  Future<void> claimTrip(String tripId) => _rpc('claim_trip', {'p_trip': tripId});

  Future<String> topUp(int amount, String network, String phone) async =>
      (await _invoke('momo-collect', {'purpose': 'topup', 'amount': amount, 'network': network, 'phone': phone}))['message']
          ?.toString() ?? 'Top-up started';

  // ------------------------------------------------------------------ shared
  Future<void> cancelTrip(String tripId, [String? reason]) =>
      _rpc('cancel_trip', {'p_trip': tripId, 'p_reason': reason});

  /// Nudges 12-second offer rotation (the server also does this every 5 s).
  Future<void> expireOffers() async {
    try { await _rpc('expire_offers'); } catch (_) {}
  }

  // ------------------------------------------------------- live updates
  Stream<Trip?> watchTrip(String tripId) => db.from('trips').stream(primaryKey: ['id']).eq('id', tripId)
      .map((rows) => rows.isEmpty ? null : Trip.fromRow(rows.first));

  Stream<CaptainProfile?> watchCaptain(String captainId) => db.from('captains').stream(primaryKey: ['id'])
      .eq('id', captainId).map((rows) => rows.isEmpty ? null : CaptainProfile.fromRow(rows.first));

  Stream<CaptainPrivate?> watchCaptainPrivate(String captainId) => db.from('captain_private')
      .stream(primaryKey: ['captain_id']).eq('captain_id', captainId)
      .map((rows) => rows.isEmpty ? null : CaptainPrivate.fromRow(rows.first));

  /// Offers currently addressed to this captain.
  Stream<List<Trip>> watchOffers(String captainId) => db.from('trips').stream(primaryKey: ['id'])
      .eq('offer_captain_id', captainId)
      .map((rows) => rows.map(Trip.fromRow).where((t) => t.status == TripStatus.dispatching).toList());

  /// This captain's accepted / running trips.
  Stream<List<Trip>> watchCaptainTrips(String captainId) => db.from('trips').stream(primaryKey: ['id'])
      .eq('captain_id', captainId)
      .map((rows) => rows.map(Trip.fromRow).where((t) => t.status.isActive).toList());

  // ------------------------------------------------------------ Oriwa Host
  Future<Map<String, dynamic>> adminSnapshot() async =>
      Map<String, dynamic>.from(await _rpc('admin_snapshot') as Map);
  Future<void> adminSetSurge(double? surge) => _rpc('admin_set_surge', {'p_surge': surge});
  Future<void> adminSetKyc(String captainId, String kyc) => _rpc('admin_set_kyc', {'p_captain': captainId, 'p_kyc': kyc});
  Future<void> adminAdjustWallet(String captainId, int amount, String note) =>
      _rpc('admin_adjust_wallet', {'p_captain': captainId, 'p_amount': amount, 'p_note': note});
  Future<void> adminSetRates(String product, int base, int perKm, int perMin, int minFare) => _rpc('admin_set_rates', {
        'p_product': product, 'p_base': base, 'p_per_km': perKm, 'p_per_min': perMin, 'p_min_fare': minFare,
      });

  Future<void> signOut() => db.auth.signOut();
}
