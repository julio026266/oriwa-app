import 'dart:convert';
import 'dart:typed_data';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import 'models.dart';

/// A started mobile-money payment: what to tell the payer, and the reference to check.
typedef PaymentStart = ({String message, String? txRef, bool done});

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

  static const _live = ['dispatching', 'accepted', 'arrived', 'in_progress'];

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
    String kind = 'ride', String? recipientName, String? recipientPhone, String? parcelNote,
    DateTime? scheduledFor, String? promo, String? vehicleClass, String? preferredCaptainId,
  }) async {
    final row = await _rpc('request_trip', {
      'p_product': product,
      'p_pickup_lat': pickupLat, 'p_pickup_lng': pickupLng, 'p_pickup_label': pickupLabel,
      'p_dropoff_lat': dropoffLat, 'p_dropoff_lng': dropoffLng, 'p_dropoff_label': dropoffLabel,
      'p_payment_method': payment.name,
      if (kind != 'ride') 'p_kind': kind,
      if (recipientName != null) 'p_recipient_name': recipientName,
      if (recipientPhone != null) 'p_recipient_phone': recipientPhone,
      if (parcelNote != null) 'p_parcel_note': parcelNote,
      if (scheduledFor != null) 'p_scheduled_for': scheduledFor.toUtc().toIso8601String(),
      if (promo != null && promo.trim().isNotEmpty) 'p_promo': promo.trim(),
      if (vehicleClass != null) 'p_vehicle_class': vehicleClass,
      if (preferredCaptainId != null) 'p_preferred_captain': preferredCaptainId,
    });
    return Trip.fromRow(Map<String, dynamic>.from(row as Map));
  }

  /// Host-controlled home screen: services on/off, banners, deliveries, scheduling.
  Future<AppConfig> appConfig(String app) async =>
      AppConfig.fromJson(Map<String, dynamic>.from(await _rpc('app_config', {'p_app': app}) as Map));

  /// Upfront price for every service, including ones that are switched off.
  Future<List<ServiceQuote>> quoteAll(double pLat, double pLng, double dLat, double dLng,
      {String kind = 'ride', bool scheduled = false}) async {
    final j = await _rpc('quote_all', {
      'p_pickup_lat': pLat, 'p_pickup_lng': pLng, 'p_dropoff_lat': dLat, 'p_dropoff_lng': dLng,
      'p_kind': kind, 'p_scheduled': scheduled,
    });
    return [for (final x in (j as List)) ServiceQuote.fromJson(Map<String, dynamic>.from(x as Map))];
  }

  /// Special layer: every vehicle class with its price and free captains nearby.
  Future<List<VehicleClass>> quoteClasses(double pLat, double pLng, double dLat, double dLng) async {
    final j = await _rpc('quote_classes', {'p_pickup_lat': pLat, 'p_pickup_lng': pLng, 'p_dropoff_lat': dLat, 'p_dropoff_lng': dLng});
    return [for (final x in (j as List)) VehicleClass.fromJson(Map<String, dynamic>.from(x as Map))];
  }

  /// Approved captains of a class near the pickup (car details + photo paths).
  Future<List<ClassCaptain>> classCaptains(String code, double pLat, double pLng) async {
    final j = await _rpc('class_captains', {'p_class': code, 'p_pickup_lat': pLat, 'p_pickup_lng': pLng});
    return [for (final x in (j as List)) ClassCaptain.fromJson(Map<String, dynamic>.from(x as Map))];
  }

  /// Validates a promo code for this rider; returns (code, discount, description).
  Future<({String code, int discount, String? description})> checkPromo(String code, String product, int fare) async {
    final j = Map<String, dynamic>.from(await _rpc('check_promo', {'p_code': code, 'p_product': product, 'p_fare': fare}) as Map);
    return (code: j['code'] as String, discount: (j['discount'] as num).toInt(), description: j['description'] as String?);
  }

  /// Past and upcoming trips for the Activity tab (newest first).
  Future<List<Trip>> riderTrips(String riderId, {int limit = 40}) async {
    final rows = await db.from('trips').select().eq('rider_id', riderId)
        .order('requested_at', ascending: false).limit(limit);
    return [for (final r in rows) Trip.fromRow(r)];
  }

  /// The rider's trip happening now, if any (to resume after reopening the app).
  /// Future bookings (status requested) are not included.
  Future<Trip?> myActiveRiderTrip(String riderId) async {
    final row = await db.from('trips').select().eq('rider_id', riderId)
        .inFilter('status', _live).order('requested_at', ascending: false).limit(1).maybeSingle();
    return row == null ? null : Trip.fromRow(row);
  }

  Future<void> rateTrip(String tripId, int stars, {String? comment}) => _rpc('rate_trip',
      {'p_trip': tripId, 'p_stars': stars, if (comment != null && comment.trim().isNotEmpty) 'p_comment': comment.trim()});

  /// A captain's public profile: first name, verified tick, rating, trips, stage, vehicle and rider feedback.
  Future<Map<String, dynamic>> captainProfile(String captainId) async =>
      Map<String, dynamic>.from(await _rpc('captain_profile', {'p_captain': captainId}) as Map);

  Future<PaymentStart> payFare(String tripId, String network, String phone) =>
      _collect({'purpose': 'fare', 'trip_id': tripId, 'network': network, 'phone': phone}, 'Payment started');

  /// Starts a mobile-money payment: a PIN prompt goes to the payer's phone (MTN/Airtel
  /// directly, or through Flutterwave). Flutterwave may instead return an authorisation
  /// page — open it so the payer can finish.
  Future<PaymentStart> _collect(Map<String, dynamic> body, String fallback) async {
    final r = await _invoke('momo-collect', body);
    final ref = r['tx_ref']?.toString();
    final link = r['redirect']?.toString();
    if (link != null && link.startsWith('https://')) {
      try {
        await launchUrl(Uri.parse(link), mode: LaunchMode.externalApplication);
        return (message: 'Finish the payment on the page that opened, then come back to Oriwa.', txRef: ref,
            done: false);
      } catch (_) {}
    }
    return (message: r['message']?.toString() ?? fallback, txRef: ref, done: r['status'] == 'successful');
  }

  /// Asks Oriwa whether a mobile-money payment went through (it checks with MTN/Airtel).
  Future<({String status, String message})> paymentStatus(String txRef) async {
    final r = await _invoke('momo-status', {'tx_ref': txRef});
    return (status: r['status']?.toString() ?? 'pending', message: r['message']?.toString() ?? '');
  }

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

  /// The signed-in captain picks their stage from Host's list.
  Future<void> setMyStage(String stageId) => _rpc('captain_set_stage', {'p_stage': stageId});

  Future<void> safetyCheck({required bool jacket, required bool helmet, required bool spareHelmet}) =>
      _rpc('captain_safety_check', {'p_jacket': jacket, 'p_helmet': helmet, 'p_spare_helmet': spareHelmet});

  Future<void> setStatus(String status, {double? lat, double? lng}) =>
      _rpc('captain_set_status', {'p_status': status, 'p_lat': lat, 'p_lng': lng});

  Future<void> updateLocation(double lat, double lng) =>
      _rpc('captain_update_location', {'p_lat': lat, 'p_lng': lng});

  Future<void> acceptTrip(String tripId) => _rpc('accept_trip', {'p_trip': tripId});
  Future<void> declineTrip(String tripId) => _rpc('decline_trip', {'p_trip': tripId});
  /// Moves a trip on. When completing, pass the GPS point where the passenger got off:
  /// the final fare is priced to that point.
  Future<Trip> advanceTrip(String tripId, TripStatus next, {double? lat, double? lng}) async =>
      Trip.fromRow(Map<String, dynamic>.from(await _rpc('advance_trip', {
        'p_trip': tripId, 'p_next': next.wire,
        if (lat != null && lng != null) 'p_lat': lat,
        if (lat != null && lng != null) 'p_lng': lng,
      }) as Map));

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

  /// Apply for a special class (premium car, van, small or big truck), or clear it with [code] null.
  Future<void> applyClass({String? code, required String make, required String model, String? color, int? year, String? capacity}) =>
      _rpc('captain_apply_class', {
        'p_class': code, 'p_make': make, 'p_model': model, 'p_color': color, 'p_year': year, 'p_capacity': capacity,
      });

  /// Manual mobile money: the user already sent the money to Oriwa's number; Host confirms it.
  Future<void> submitManualPayment({required String purpose, required String network, required String phone,
          required String txnId, int? amount, String? tripId}) =>
      _rpc('submit_manual_payment', {
        'p_purpose': purpose, 'p_network': network, 'p_phone': phone, 'p_txn_id': txnId,
        'p_amount': amount, 'p_trip': tripId,
      });

  Future<PaymentStart> topUp(int amount, String network, String phone) =>
      _collect({'purpose': 'topup', 'amount': amount, 'network': network, 'phone': phone}, 'Top-up started');

  // ------------------------------------------------------------------ shared
  /// The other party's name and phone (only while the trip is on).
  Future<Map<String, dynamic>> tripContact(String tripId) async =>
      Map<String, dynamic>.from(await _rpc('trip_contact', {'p_trip': tripId}) as Map);

  Stream<List<ChatLine>> watchTripChat(String tripId) => db.from('trip_messages').stream(primaryKey: ['id'])
      .eq('trip_id', tripId).order('id').map((rows) => rows.map(ChatLine.fromRow).toList());

  Future<void> sendTripMessage(String tripId, String body) =>
      _rpc('send_trip_message', {'p_trip': tripId, 'p_body': body});

  Stream<List<ChatLine>> watchSupportChat(String ticketId) => db.from('support_messages').stream(primaryKey: ['id'])
      .eq('ticket_id', ticketId).order('id').map((rows) => rows.map(ChatLine.fromRow).toList());

  Future<void> sendSupportMessage(String ticketId, String body) =>
      _rpc('send_support_message', {'p_ticket': ticketId, 'p_body': body});

  /// "Help" requests to Oriwa Host. [app] is 'rides' or 'captain'.
  Future<void> submitTicket(String app, String subject, String body, {String? tripId}) =>
      _rpc('submit_ticket', {'p_app': app, 'p_subject': subject, 'p_body': body, 'p_trip': tripId});

  Future<List<SupportTicket>> myTickets() async {
    final rows = await db.from('support_tickets').select().eq('user_id', userId!)
        .order('created_at', ascending: false).limit(20);
    return [for (final r in rows) SupportTicket.fromRow(r)];
  }

  Future<void> closeTicket(String id) => _rpc('close_ticket', {'p_ticket': id});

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

  Future<void> adminSetService(String product, {bool? enabled, String? label, String? tagline}) =>
      _rpc('admin_set_service', {'p_product': product, 'p_enabled': enabled, 'p_label': label, 'p_tagline': tagline});
  Future<void> adminSetOptions({bool? deliveries, bool? scheduling, int? deliveryFee, String? supportPhone}) =>
      _rpc('admin_set_options', {
        'p_deliveries_enabled': deliveries, 'p_scheduling_enabled': scheduling,
        'p_delivery_fee': deliveryFee, 'p_support_phone': supportPhone,
      });
  Future<void> adminSavePromo({required String code, required String kind, required int value, String? description,
      int? maxDiscount, String? product, int? maxUses, int perRider = 1, DateTime? expiresAt, bool active = true}) =>
      _rpc('admin_save_promo', {
        'p_code': code, 'p_kind': kind, 'p_value': value, 'p_description': description,
        'p_max_discount': maxDiscount, 'p_product': product, 'p_max_uses': maxUses, 'p_per_rider': perRider,
        'p_expires_at': expiresAt?.toUtc().toIso8601String(), 'p_active': active,
      });
  Future<void> adminSetPromoActive(String code, bool active) =>
      _rpc('admin_set_promo_active', {'p_code': code, 'p_active': active});
  Future<void> adminSaveAnnouncement({String? id, required String title, String? body, String audience = 'all',
      DateTime? endsAt, bool active = true}) =>
      _rpc('admin_save_announcement', {
        'p_id': id, 'p_title': title, 'p_body': body, 'p_audience': audience,
        'p_ends_at': endsAt?.toUtc().toIso8601String(), 'p_active': active,
      });
  Future<void> adminDeleteAnnouncement(String id) => _rpc('admin_delete_announcement', {'p_id': id});
  Future<void> adminReplyTicket(String id, String reply, {bool close = false}) =>
      _rpc('admin_reply_ticket', {'p_ticket': id, 'p_reply': reply, 'p_close': close});
  Future<void> adminSetRiderBlocked(String riderId, bool blocked, [String? reason]) =>
      _rpc('admin_set_rider_blocked', {'p_rider': riderId, 'p_blocked': blocked, 'p_reason': reason});

  Future<void> adminSetDispatch({String? mode, int? offerSeconds, int? radiusM, int? bandM}) =>
      _rpc('admin_set_dispatch', {'p_mode': mode, 'p_offer_seconds': offerSeconds, 'p_radius_m': radiusM, 'p_band_m': bandM});
  Future<void> adminAssignTrip(String tripId, String captainId) =>
      _rpc('admin_assign_trip', {'p_trip': tripId, 'p_captain': captainId});
  Future<void> adminSaveClass({required String code, required String label, String? description, required String product,
      required int base, required int perKm, required int perMin, required int minFare,
      bool enabled = true, bool servesStandard = false, int sort = 0}) =>
      _rpc('admin_save_class', {
        'p_code': code, 'p_label': label, 'p_description': description, 'p_product': product,
        'p_base': base, 'p_per_km': perKm, 'p_per_min': perMin, 'p_min_fare': minFare,
        'p_enabled': enabled, 'p_serves_standard': servesStandard, 'p_sort': sort,
      });
  Future<void> adminSetClassStatus(String captainId, String status, {int? grade, String? code}) =>
      _rpc('admin_set_class_status', {'p_captain': captainId, 'p_status': status, 'p_grade': grade, 'p_class': code});
  Future<void> adminSavePlace({String? id, required String name, String? area, required double lat, required double lng, bool active = true}) =>
      _rpc('admin_save_place', {'p_id': id, 'p_name': name, 'p_area': area, 'p_lat': lat, 'p_lng': lng, 'p_active': active});
  Future<void> adminDeletePlace(String id) => _rpc('admin_delete_place', {'p_id': id});
  Future<void> adminSaveStage({String? id, required String name, String? area, required double lat, required double lng,
          bool active = true, int sort = 0}) =>
      _rpc('admin_save_stage', {'p_id': id, 'p_name': name, 'p_area': area, 'p_lat': lat, 'p_lng': lng,
        'p_active': active, 'p_sort': sort});
  Future<void> adminDeleteStage(String id) => _rpc('admin_delete_stage', {'p_id': id});
  /// Host sets a captain's stage.
  Future<void> adminSetCaptainStage(String captainId, String stageId) =>
      _rpc('captain_set_stage', {'p_stage': stageId, 'p_captain': captainId});
  Future<String> adminStartChat(String userId, String app, String subject, String body) async {
    final row = Map<String, dynamic>.from(await _rpc('admin_start_chat',
        {'p_user': userId, 'p_app': app, 'p_subject': subject, 'p_body': body}) as Map);
    return row['id'] as String;
  }

  /// Clear finished trips into the archive; returns the archived rows (for a CSV backup).
  Future<List<Map<String, dynamic>>> adminArchiveTrips({List<String>? ids, DateTime? before}) async {
    final j = await _rpc('admin_archive_trips', {
      if (ids != null) 'p_ids': ids,
      if (before != null) 'p_before': before.toUtc().toIso8601String(),
    });
    return [for (final x in (j as List)) Map<String, dynamic>.from(x as Map)];
  }
  Future<void> adminDeleteRider(String riderId, [String? reason]) =>
      _rpc('admin_delete_rider', {'p_rider': riderId, 'p_reason': reason});
  /// Removes the captain's photos from storage first, then the profile.
  Future<void> adminDeleteCaptain(String captainId, List<String> photoPaths, [String? reason]) async {
    if (photoPaths.isNotEmpty) {
      try { await db.storage.from(docsBucket).remove(photoPaths); } catch (_) {}
    }
    await _rpc('admin_delete_captain', {'p_captain': captainId, 'p_reason': reason});
  }
  Future<void> adminReviewPayment(String paymentId, bool ok, [String? note]) =>
      _rpc('admin_review_payment', {'p_payment': paymentId, 'p_ok': ok, 'p_note': note});
  Future<void> adminSetMomo({String? mode, String? mtn, String? airtel, String? name}) =>
      _rpc('admin_set_momo', {'p_mode': mode, 'p_mtn': mtn, 'p_airtel': airtel, 'p_name': name});
  Future<void> adminSetFloats({int? minOnlineBoda, int? minOnlineCar, int? cashMinBoda, int? cashMinCar}) =>
      _rpc('admin_set_floats', {
        'p_min_online_boda': minOnlineBoda, 'p_min_online_car': minOnlineCar,
        'p_cash_min_boda': cashMinBoda, 'p_cash_min_car': cashMinCar,
      });

  // Trip backups: CSV files in the private `trip-backups` bucket (Host admins only).
  static const backupsBucket = 'trip-backups';
  Future<List<Map<String, dynamic>>> allArchivedTrips() async {
    final rows = await db.from('trip_archive')
        .select('trip_id, archived_at, reason, status, product, vehicle_class, payment_method, fare, discount, commission, '
            'rider_name, rider_phone, captain_name, captain_phone, pickup_label, dropoff_label, requested_at, completed_at')
        .order('requested_at', ascending: false).limit(5000);
    return [for (final r in rows) Map<String, dynamic>.from(r)];
  }
  Future<String> uploadBackup(String name, String csv) async {
    try {
      await db.storage.from(backupsBucket).uploadBinary(name, Uint8List.fromList(utf8.encode(csv)),
          fileOptions: const FileOptions(contentType: 'text/csv', upsert: true));
    } on StorageException catch (e) {
      throw OriwaException('Backup upload failed: ${e.message}');
    }
    return name;
  }
  Future<List<({String name, String? createdAt})>> listBackups() async {
    try {
      final files = await db.storage.from(backupsBucket).list(searchOptions: const SearchOptions(limit: 200,
          sortBy: SortBy(column: 'created_at', order: 'desc')));
      return [for (final f in files) (name: f.name, createdAt: f.createdAt)];
    } on StorageException catch (e) {
      throw OriwaException(e.message);
    }
  }
  Future<String> backupUrl(String name) => db.storage.from(backupsBucket).createSignedUrl(name, 600);

  Future<void> signOut() => db.auth.signOut();
}
