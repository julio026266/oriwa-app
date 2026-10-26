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

  const Trip({
    required this.id, required this.product, required this.status, required this.paymentMethod,
    required this.paymentStatus, required this.surge, this.zone,
    required this.pickupLat, required this.pickupLng, required this.dropoffLat, required this.dropoffLng,
    this.pickupLabel, this.dropoffLabel,
    required this.distanceM, required this.durationS, required this.fare, required this.commission,
    required this.riderName, this.captainId, this.offerCaptainId, this.offerExpiresAt, this.riderRating,
    this.kind = 'ride', this.discount = 0, this.promoCode, this.recipientName, this.recipientPhone, this.parcelNote,
    this.scheduledFor, this.requestedAt, this.completedAt,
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
      );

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

  const CaptainProfile({
    required this.id, required this.name, required this.product, this.plate, this.helmet,
    required this.kyc, required this.status, this.lat, this.lng, required this.rating,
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
      );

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

  const AppConfig({required this.market, required this.deliveriesEnabled, required this.schedulingEnabled,
      required this.deliveryFee, this.supportPhone, required this.services, required this.announcements});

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
      );

  bool serviceOn(String product) {
    for (final s in services) {
      if (s.product == product) return s.enabled;
    }
    return false;
  }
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

/// The four KYC photos Oriwa Host needs before approving a captain.
enum DocType {
  drivingLicence('driving_licence', 'Driving licence', 'Photo of the front of your driving permit'),
  nationalId('national_id', 'National ID', 'Photo of the front of your National ID'),
  vehicleOutside('vehicle_outside', 'Vehicle — outside', 'Whole vehicle with the number plate visible'),
  vehicleInside('vehicle_inside', 'Vehicle — inside', 'Seat / cabin, clean and in good condition');

  const DocType(this.wire, this.label, this.hint);
  final String wire, label, hint;

  static DocType? parse(String s) {
    for (final d in DocType.values) {
      if (d.wire == s) return d;
    }
    return null;
  }
}

/// A waiting request on the open board (no rider name — privacy).
class OpenTrip {
  final String id, product;
  final PaymentMethod paymentMethod;
  final int fare, distanceM, waitingS;
  final int? awayM;
  final String? pickupLabel, dropoffLabel, zone;
  final String kind;

  const OpenTrip({required this.id, required this.product, required this.paymentMethod, required this.fare,
      required this.distanceM, required this.waitingS, this.awayM, this.pickupLabel, this.dropoffLabel, this.zone,
      this.kind = 'ride'});

  factory OpenTrip.fromRow(Map<String, dynamic> r) => OpenTrip(
        id: r['id'] as String,
        product: r['product'] as String,
        paymentMethod: PaymentMethod.parse(r['payment_method'] as String?),
        fare: _i(r['fare']), distanceM: _i(r['distance_m']), waitingS: _i(r['waiting_s']),
        awayM: r['away_m'] == null ? null : _i(r['away_m']),
        pickupLabel: r['pickup_label'] as String?, dropoffLabel: r['dropoff_label'] as String?,
        zone: r['zone'] as String?,
        kind: (r['kind'] as String?) ?? 'ride',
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
