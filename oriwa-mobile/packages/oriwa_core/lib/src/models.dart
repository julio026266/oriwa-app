/// Domain models — mirror the rows of the Oriwa Supabase database.

double _d(dynamic v, [double fallback = 0]) => v == null ? fallback : (v as num).toDouble();
int _i(dynamic v, [int fallback = 0]) => v == null ? fallback : (v as num).toInt();
DateTime? _t(dynamic v) => v == null ? null : DateTime.parse(v as String).toLocal();

/// Trip lifecycle, identical to the database enum `trip_status`.
enum TripStatus {
  requested, dispatching, accepted, arrived, inProgress, completed, cancelled, noCaptains, unknown;

  static TripStatus parse(String? s) => switch (s) {
        'requested' => requested,
        'dispatching' => dispatching,
        'accepted' => accepted,
        'arrived' => arrived,
        'in_progress' => inProgress,
        'completed' => completed,
        'cancelled' => cancelled,
        'no_captains' => noCaptains,
        _ => unknown,
      };

  String get wire => switch (this) {
        inProgress => 'in_progress',
        noCaptains => 'no_captains',
        _ => name,
      };

  bool get isActive => this == requested || this == dispatching || this == accepted || this == arrived || this == inProgress;
  bool get isOver => this == completed || this == cancelled || this == noCaptains;

  String get label => switch (this) {
        requested || dispatching => 'Finding you a captain',
        accepted => 'Captain on the way',
        arrived => 'Captain has arrived',
        inProgress => 'On trip',
        completed => 'Trip complete',
        cancelled => 'Trip cancelled',
        noCaptains => 'No captains nearby',
        unknown => '—',
      };
}

/// Hybrid payment options (database enum `payment_method`).
enum PaymentMethod {
  cash, momo, airtel, wallet;

  static PaymentMethod parse(String? s) =>
      PaymentMethod.values.firstWhere((p) => p.name == s, orElse: () => PaymentMethod.cash);

  String get label => switch (this) {
        cash => 'Cash',
        momo => 'MTN MoMo',
        airtel => 'Airtel Money',
        wallet => 'Oriwa Wallet',
      };

  bool get isMobileMoney => this == momo || this == airtel;
  String get network => this == airtel ? 'AIRTEL' : 'MTN';
}

class Trip {
  final String id;
  final String product; // 'boda' | 'car'
  final TripStatus status;
  final PaymentMethod paymentMethod;
  final String paymentStatus; // unpaid | pending | paid
  final double surge;
  final String? zone;
  final double pickupLat, pickupLng, dropoffLat, dropoffLng;
  final String? pickupLabel, dropoffLabel;
  final int distanceM, durationS, fare, commission;
  final String riderName;
  final String? captainId;
  final String? offerCaptainId;
  final DateTime? offerExpiresAt;
  final int? riderRating;
  final String kind; // ride | delivery
  final int discount;
  final String? promoCode, recipientName, recipientPhone, parcelNote;
  final DateTime? scheduledFor, requestedAt, completedAt;
  final String? vehicleClass, preferredCaptainId;
  final bool assignedByHost;
  final int? estimatedFare, finalDistanceM;

  const Trip({
    required this.id, required this.product, required this.status, required this.paymentMethod,
    required this.paymentStatus, required this.surge, this.zone,
    required this.pickupLat, required this.pickupLng, required this.dropoffLat, required this.dropoffLng,
    this.pickupLabel, this.dropoffLabel,
    required this.distanceM, required this.durationS, required this.fare, required this.commission,
    required this.riderName, this.captainId, this.offerCaptainId, this.offerExpiresAt, this.riderRating,
    this.kind = 'ride', this.discount = 0, this.promoCode, this.recipientName, this.recipientPhone, this.parcelNote,
    this.scheduledFor, this.requestedAt, this.completedAt,
    this.vehicleClass, this.preferredCaptainId, this.assignedByHost = false,
    this.estimatedFare, this.finalDistanceM,
  });

  factory Trip.fromRow(Map<String, dynamic> r) => Trip(
        id: r['id'] as String,
        product: r['product'] as String,
        status: TripStatus.parse(r['status'] as String?),
        paymentMethod: PaymentMethod.parse(r['payment_method'] as String?),
        paymentStatus: (r['payment_status'] as String?) ?? 'unpaid',
        surge: _d(r['surge'], 1),
        zone: r['zone'] as String?,
        pickupLat: _d(r['pickup_lat']), pickupLng: _d(r['pickup_lng']),
        dropoffLat: _d(r['dropoff_lat']), dropoffLng: _d(r['dropoff_lng']),
        pickupLabel: r['pickup_label'] as String?, dropoffLabel: r['dropoff_label'] as String?,
        distanceM: _i(r['distance_m']), durationS: _i(r['duration_s']),
        fare: _i(r['fare']), commission: _i(r['commission']),
        riderName: (r['rider_name'] as String?) ?? 'Rider',
        captainId: r['captain_id'] as String?,
        offerCaptainId: r['offer_captain_id'] as String?,
        offerExpiresAt: _t(r['offer_expires_at']),
        riderRating: r['rider_rating'] == null ? null : _i(r['rider_rating']),
        kind: (r['kind'] as String?) ?? 'ride',
        discount: _i(r['discount']),
        promoCode: r['promo_code'] as String?,
        recipientName: r['recipient_name'] as String?,
        recipientPhone: r['recipient_phone'] as String?,
        parcelNote: r['parcel_note'] as String?,
        scheduledFor: _t(r['scheduled_for']),
        requestedAt: _t(r['requested_at']),
        completedAt: _t(r['completed_at']),
        vehicleClass: r['vehicle_class'] as String?,
        preferredCaptainId: r['preferred_captain_id'] as String?,
        assignedByHost: (r['assigned_by_host'] as bool?) ?? false,
        estimatedFare: r['estimated_fare'] == null ? null : _i(r['estimated_fare']),
        finalDistanceM: r['final_distance_m'] == null ? null : _i(r['final_distance_m']),
      );

  /// The booking-time estimate (the fare until the trip is completed).
  int get estimate => estimatedFare ?? fare;
  /// True once the fare was re-priced to the real drop-off point.
  bool get hasFinalFare => status == TripStatus.completed && finalDistanceM != null;

  /// Chat and calling are open from acceptance until the trip ends.
  bool get contactOpen => status == TripStatus.accepted || status == TripStatus.arrived || status == TripStatus.inProgress;

  /// What the rider pays after any promo (Oriwa funds the discount).
  int get payable => (fare - discount) < 0 ? 0 : fare - discount;
  bool get isDelivery => kind == 'delivery';
  /// A future booking that has not started dispatching yet.
  bool get isUpcoming => status == TripStatus.requested && scheduledFor != null;
  /// Happening now (not a future booking, not finished).
  bool get isLive => status.isActive && !isUpcoming;

  double get km => distanceM / 1000.0;
  int get minutes => (durationS / 60).round();
  bool get isPaid => paymentStatus == 'paid';
}

class CaptainProfile {
  final String id;
  final String name;
  final String product;
  final String? plate, helmet;
  final String kyc;    // pending | approved | rejected
  final String status; // offline | online | on_trip
  final double? lat, lng;
  final double rating;
  final String? vehicleClass, vehicleMake, vehicleModel, vehicleColor, capacity;
  final String classStatus; // none | pending | approved | rejected
  final int? vehicleYear, hostGrade;
  final String? stageId, stageName;
  final DateTime? verifiedAt, createdAt;
  final int completedTrips;

  const CaptainProfile({
    required this.id, required this.name, required this.product, this.plate, this.helmet,
    required this.kyc, required this.status, this.lat, this.lng, required this.rating,
    this.vehicleClass, this.vehicleMake, this.vehicleModel, this.vehicleColor, this.capacity,
    this.classStatus = 'none', this.vehicleYear, this.hostGrade,
    this.stageId, this.stageName, this.verifiedAt, this.createdAt, this.completedTrips = 0,
  });

  factory CaptainProfile.fromRow(Map<String, dynamic> r) => CaptainProfile(
        id: r['id'] as String,
        name: r['name'] as String,
        product: r['product'] as String,
        plate: r['plate'] as String?,
        helmet: r['helmet'] as String?,
        kyc: (r['kyc'] as String?) ?? 'pending',
        status: (r['status'] as String?) ?? 'offline',
        lat: r['lat'] == null ? null : _d(r['lat']),
        lng: r['lng'] == null ? null : _d(r['lng']),
        rating: _d(r['rating'], 5),
        vehicleClass: r['vehicle_class'] as String?,
        vehicleMake: r['vehicle_make'] as String?,
        vehicleModel: r['vehicle_model'] as String?,
        vehicleColor: r['vehicle_color'] as String?,
        capacity: r['capacity'] as String?,
        classStatus: (r['class_status'] as String?) ?? 'none',
        vehicleYear: r['vehicle_year'] == null ? null : _i(r['vehicle_year']),
        hostGrade: r['host_grade'] == null ? null : _i(r['host_grade']),
        stageId: r['stage_id'] as String?,
        stageName: r['stage_name'] as String?,
        verifiedAt: _t(r['verified_at']),
        createdAt: _t(r['created_at']),
        completedTrips: r['completed_trips'] == null ? 0 : _i(r['completed_trips']),
      );

  /// Shows the Oriwa verified tick: KYC approved by Oriwa Host.
  bool get verified => kyc == 'approved';

  String get vehicleLabel => [vehicleColor, vehicleMake, vehicleModel].whereType<String>().join(' ');

  bool get approved => kyc == 'approved';
  bool get online => status == 'online';
  bool get onTrip => status == 'on_trip';
}

class CaptainPrivate {
  final int wallet;
  final String? phone;
  final DateTime? safetyCheckedAt;
  const CaptainPrivate({required this.wallet, this.phone, this.safetyCheckedAt});

  factory CaptainPrivate.fromRow(Map<String, dynamic> r) => CaptainPrivate(
        wallet: _i(r['wallet']),
        phone: r['phone'] as String?,
        safetyCheckedAt: _t(r['safety_checked_at']),
      );

  /// The database checks this against the Africa/Kampala calendar day.
  bool get safetyDoneToday {
    final s = safetyCheckedAt;
    if (s == null) return false;
    final now = DateTime.now().toUtc().add(const Duration(hours: 3));
    final day = s.toUtc().add(const Duration(hours: 3));
    return now.year == day.year && now.month == day.month && now.day == day.day;
  }
}

class Quote {
  final int fare, distanceM, durationS;
  final double surge;
  final String zone;
  const Quote({required this.fare, required this.distanceM, required this.durationS, required this.surge, required this.zone});

  factory Quote.fromJson(Map<String, dynamic> j) => Quote(
        fare: _i(j['fare']), distanceM: _i(j['distance_m']), durationS: _i(j['duration_s']),
        surge: _d(j['surge'], 1), zone: (j['zone'] as String?) ?? 'corridor',
      );

  int get minutes => (durationS / 60).round();
}

/// One service row from quote_all(): every product with its upfront price.
class ServiceQuote {
  final String product, label;
  final String? tagline;
  final bool enabled;
  final int fare, distanceM, durationS;
  final double surge;
  const ServiceQuote({required this.product, required this.label, this.tagline, required this.enabled,
      required this.fare, required this.distanceM, required this.durationS, required this.surge});

  factory ServiceQuote.fromJson(Map<String, dynamic> j) => ServiceQuote(
        product: j['product'] as String,
        label: (j['label'] as String?) ?? (j['product'] as String),
        tagline: j['tagline'] as String?,
        enabled: (j['enabled'] as bool?) ?? true,
        fare: _i(j['fare']), distanceM: _i(j['distance_m']), durationS: _i(j['duration_s']),
        surge: _d(j['surge'], 1),
      );

  int get minutes => (durationS / 60).round();
}

/// Home-screen settings Oriwa Host controls.
class AppConfig {
  final String market;
  final bool deliveriesEnabled, schedulingEnabled;
  final int deliveryFee;
  final String? supportPhone;
  final List<({String product, String label, String? tagline, bool enabled})> services;
  final List<({String id, String title, String? body})> announcements;
  final List<SavedPlace> places;
  final List<VehicleClass> classes;
  final List<Stage> stages;
  final int offerSeconds, boardRefreshS, minOnlineBoda, minOnlineCar;
  /// 'manual' = pay to Oriwa's own MTN/Airtel numbers and type the SMS transaction ID; 'flutterwave' = phone prompt.
  final String momoMode;
  final String? mtnNumber, airtelNumber, momoName;

  const AppConfig({required this.market, required this.deliveriesEnabled, required this.schedulingEnabled,
      required this.deliveryFee, this.supportPhone, required this.services, required this.announcements,
      this.places = const [], this.classes = const [], this.stages = const [], this.offerSeconds = 30, this.boardRefreshS = 30,
      this.minOnlineBoda = 1000, this.minOnlineCar = 5000,
      this.momoMode = 'manual', this.mtnNumber, this.airtelNumber, this.momoName});

  factory AppConfig.fromJson(Map<String, dynamic> j) => AppConfig(
        market: (j['market'] as String?) ?? 'Bushenyi–Ishaka',
        deliveriesEnabled: (j['deliveries_enabled'] as bool?) ?? false,
        schedulingEnabled: (j['scheduling_enabled'] as bool?) ?? false,
        deliveryFee: _i(j['delivery_fee']),
        supportPhone: j['support_phone'] as String?,
        services: [
          for (final s in (j['services'] as List? ?? const []))
            (product: s['product'] as String, label: (s['label'] as String?) ?? s['product'] as String,
             tagline: s['tagline'] as String?, enabled: (s['enabled'] as bool?) ?? true),
        ],
        announcements: [
          for (final a in (j['announcements'] as List? ?? const []))
            (id: a['id'] as String, title: a['title'] as String, body: a['body'] as String?),
        ],
        places: [for (final p in (j['places'] as List? ?? const [])) SavedPlace.fromJson(Map<String, dynamic>.from(p as Map))],
        classes: [for (final c in (j['classes'] as List? ?? const [])) VehicleClass.fromJson(Map<String, dynamic>.from(c as Map))],
        stages: [for (final g in (j['stages'] as List? ?? const [])) Stage.fromJson(Map<String, dynamic>.from(g as Map))],
        offerSeconds: _i(j['offer_seconds'], 30),
        boardRefreshS: _i(j['board_refresh_s'], 30),
        minOnlineBoda: _i(j['min_online_boda'], 1000),
        minOnlineCar: _i(j['min_online_car'], 5000),
        momoMode: (j['momo_mode'] as String?) ?? 'manual',
        mtnNumber: j['mtn_number'] as String?,
        airtelNumber: j['airtel_number'] as String?,
        momoName: j['momo_name'] as String?,
      );

  bool get manualMomo => momoMode == 'manual';
  /// Oriwa's number for a network ('MTN' or 'AIRTEL'), or null if Host hasn't added it.
  String? momoNumber(String network) => network == 'AIRTEL' ? airtelNumber : mtnNumber;

  /// Float a captain needs to be online (boda riders 1,000, car drivers 5,000 by default).
  int minOnline(String product) => product == 'boda' ? minOnlineBoda : minOnlineCar;

  bool get specialOn => classes.any((c) => c.enabled);

  bool serviceOn(String product) {
    for (final s in services) {
      if (s.product == product) return s.enabled;
    }
    return false;
  }
}

/// A named pickup / drop-off point managed by Oriwa Host (Kizinda, KIU, hotels…).
class SavedPlace {
  final String id, name;
  final String? area;
  final double lat, lng;
  const SavedPlace({required this.id, required this.name, this.area, required this.lat, required this.lng});
  factory SavedPlace.fromJson(Map<String, dynamic> j) => SavedPlace(
        id: j['id'] as String, name: j['name'] as String, area: j['area'] as String?,
        lat: _d(j['lat']), lng: _d(j['lng']));
}

/// A boda stage / park, managed by Oriwa Host (Host → Stages).
class Stage {
  final String id, name;
  final String? area;
  final double lat, lng;
  const Stage({required this.id, required this.name, this.area, required this.lat, required this.lng});
  factory Stage.fromJson(Map<String, dynamic> j) => Stage(
        id: j['id'] as String, name: j['name'] as String, area: j['area'] as String?,
        lat: _d(j['lat']), lng: _d(j['lng']));
}

/// A special-layer vehicle class (Premium, Van, Small/Big truck) with Host-set rates.
class VehicleClass {
  final String code, label;
  final String? description;
  final bool enabled;
  final int fare, available, distanceM, durationS, base, perKm, minFare;
  const VehicleClass({required this.code, required this.label, this.description, required this.enabled,
      this.fare = 0, this.available = 0, this.distanceM = 0, this.durationS = 0, this.base = 0, this.perKm = 0, this.minFare = 0});
  factory VehicleClass.fromJson(Map<String, dynamic> j) => VehicleClass(
        code: j['code'] as String, label: j['label'] as String, description: j['description'] as String?,
        enabled: (j['enabled'] as bool?) ?? true, fare: _i(j['fare']), available: _i(j['available']),
        distanceM: _i(j['distance_m']), durationS: _i(j['duration_s']),
        base: _i(j['base']), perKm: _i(j['per_km']), minFare: _i(j['min_fare']));

  bool get isTruck => code.contains('truck');
}

/// An approved special-class captain a rider can choose (no phone, no ID — just the car).
class ClassCaptain {
  final String id, name;
  final String? make, model, color, plate, capacity;
  final int? year, grade, awayM;
  final double rating;
  final Map<String, String> photos; // vehicle_outside / vehicle_inside → storage path
  final bool verified;
  final int trips;
  final String? stage;
  const ClassCaptain({required this.id, required this.name, this.make, this.model, this.color, this.plate,
      this.capacity, this.year, this.grade, this.awayM, required this.rating, this.photos = const {},
      this.verified = false, this.trips = 0, this.stage});
  factory ClassCaptain.fromJson(Map<String, dynamic> j) => ClassCaptain(
        id: j['id'] as String, name: (j['name'] as String?) ?? 'Captain',
        make: j['make'] as String?, model: j['model'] as String?, color: j['color'] as String?,
        plate: j['plate'] as String?, capacity: j['capacity'] as String?,
        year: j['year'] == null ? null : _i(j['year']), grade: j['grade'] == null ? null : _i(j['grade']),
        awayM: j['away_m'] == null ? null : _i(j['away_m']), rating: _d(j['rating'], 5),
        photos: {for (final e in ((j['photos'] as Map?) ?? const {}).entries) e.key as String: e.value as String},
        verified: (j['verified'] as bool?) ?? false, trips: j['trips'] == null ? 0 : _i(j['trips']),
        stage: j['stage'] as String?);

  String get car => [color, make, model, if (year != null) '$year'].whereType<String>().join(' ');
}

/// One chat line in a trip or support conversation.
class ChatLine {
  final int id;
  final String role, body; // rider | captain | host | user
  final DateTime? at;
  const ChatLine({required this.id, required this.role, required this.body, this.at});
  factory ChatLine.fromRow(Map<String, dynamic> r) => ChatLine(
        id: _i(r['id']), role: r['sender_role'] as String, body: r['body'] as String, at: _t(r['created_at']));
}

/// A "Help" request and Oriwa Host's reply.
class SupportTicket {
  final String id, subject, body, status;
  final String? reply;
  final DateTime? createdAt;
  const SupportTicket({required this.id, required this.subject, required this.body, required this.status,
      this.reply, this.createdAt});

  factory SupportTicket.fromRow(Map<String, dynamic> r) => SupportTicket(
        id: r['id'] as String, subject: r['subject'] as String, body: r['body'] as String,
        status: (r['status'] as String?) ?? 'open', reply: r['reply'] as String?, createdAt: _t(r['created_at']),
      );
}

/// Short local date + time, e.g. "Tue 27 Oct, 07:30".
String formatWhen(DateTime d) {
  const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  String two(int n) => n.toString().padLeft(2, '0');
  return '${days[d.weekday - 1]} ${d.day} ${months[d.month - 1]}, ${two(d.hour)}:${two(d.minute)}';
}

/// KYC photos Oriwa Host checks. Boda riders need the first three; car and truck
/// drivers also need vehicle photos.
enum DocType {
  profilePhoto('profile_photo', 'Profile photo', 'A clear photo of your face (seen only by you and Oriwa Host)'),
  drivingLicence('driving_licence', 'Driving licence', 'Photo of the front of your driving permit'),
  nationalId('national_id', 'National ID', 'Photo of the front of your National ID'),
  vehicleOutside('vehicle_outside', 'Vehicle — outside', 'Whole vehicle with the number plate visible'),
  vehicleInside('vehicle_inside', 'Vehicle — inside', 'Seats / cabin, clean and in good condition');

  const DocType(this.wire, this.label, this.hint);
  final String wire, label, hint;

  static DocType? parse(String s) {
    for (final d in DocType.values) {
      if (d.wire == s) return d;
    }
    return null;
  }

  /// What a captain must upload: boda riders skip vehicle photos.
  static List<DocType> requiredFor(String product, {String? vehicleClass}) =>
      product == 'boda' && vehicleClass == null
          ? const [profilePhoto, drivingLicence, nationalId]
          : DocType.values;
}

/// "Boda rider" / "Car driver" / "Truck driver".
String captainRole(String product, [String? vehicleClass]) =>
    vehicleClass != null && vehicleClass.contains('truck') ? 'Truck driver' : product == 'boda' ? 'Boda rider' : 'Car driver';

/// A waiting request on the open board (no rider name — privacy).
class OpenTrip {
  final String id, product;
  final PaymentMethod paymentMethod;
  final int fare, distanceM, waitingS;
  final int? awayM;
  final String? pickupLabel, dropoffLabel, zone;
  final String kind;
  final String? vehicleClass;
  final double? pickupLat, pickupLng;

  const OpenTrip({required this.id, required this.product, required this.paymentMethod, required this.fare,
      required this.distanceM, required this.waitingS, this.awayM, this.pickupLabel, this.dropoffLabel, this.zone,
      this.kind = 'ride', this.vehicleClass, this.pickupLat, this.pickupLng});

  factory OpenTrip.fromRow(Map<String, dynamic> r) => OpenTrip(
        id: r['id'] as String,
        product: r['product'] as String,
        paymentMethod: PaymentMethod.parse(r['payment_method'] as String?),
        fare: _i(r['fare']), distanceM: _i(r['distance_m']), waitingS: _i(r['waiting_s']),
        awayM: r['away_m'] == null ? null : _i(r['away_m']),
        pickupLabel: r['pickup_label'] as String?, dropoffLabel: r['dropoff_label'] as String?,
        zone: r['zone'] as String?,
        kind: (r['kind'] as String?) ?? 'ride',
        vehicleClass: r['vehicle_class'] as String?,
        pickupLat: r['pickup_lat'] == null ? null : _d(r['pickup_lat']),
        pickupLng: r['pickup_lng'] == null ? null : _d(r['pickup_lng']),
      );

  String get awayLabel => awayM == null ? '' : awayM! < 1000 ? '$awayM m away' : '${(awayM! / 1000).toStringAsFixed(1)} km away';
  String get waitingLabel => waitingS < 60 ? 'just now' : 'waiting ${waitingS ~/ 60} min';
}

/// Minimum float a captain needs to accept cash rides (matches settings.wallet_min_cash).
const kWalletMinCash = 5000;

String formatUgx(num amount) {
  final s = amount.round().abs().toString();
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return '${amount < 0 ? '-' : ''}UGX $buf';
}
