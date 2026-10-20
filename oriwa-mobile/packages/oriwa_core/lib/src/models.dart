/// Domain models — mirror the JSON the Oriwa Host emits (see publicTrip()).

class Place {
  final double lat;
  final double lng;
  final String? label;
  const Place(this.lat, this.lng, {this.label});

  factory Place.fromJson(Map<String, dynamic> j) =>
      Place((j['lat'] as num).toDouble(), (j['lng'] as num).toDouble(), label: j['label'] as String?);

  Map<String, dynamic> toJson() => {'lat': lat, 'lng': lng, if (label != null) 'label': label};
}

class Captain {
  final String id;
  final String name;
  final String? plate;
  final String? helmet;
  final double rating;
  final double? lat;
  final double? lng;
  const Captain({required this.id, required this.name, this.plate, this.helmet, this.rating = 5, this.lat, this.lng});

  factory Captain.fromJson(Map<String, dynamic> j) => Captain(
        id: j['id'] as String,
        name: j['name'] as String,
        plate: j['plate'] as String?,
        helmet: j['helmet'] as String?,
        rating: (j['rating'] as num?)?.toDouble() ?? 5,
        lat: (j['lat'] as num?)?.toDouble(),
        lng: (j['lng'] as num?)?.toDouble(),
      );
}

/// Hybrid payment options for a trip.
enum PaymentMethod {
  cash, momo, airtel, wallet;

  String get wire => name; // 'cash' | 'momo' | 'airtel' | 'wallet'
  String get label => switch (this) {
        cash => 'Cash',
        momo => 'MTN MoMo',
        airtel => 'Airtel Money',
        wallet => 'Oriwa Wallet',
      };
}

/// Trip lifecycle, identical to the Host's STATES.
enum TripStatus {
  requested, dispatching, accepted, arrived, inProgress, completed, cancelled, noCaptains, unknown;

  static TripStatus parse(String s) => switch (s) {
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

  String get label => switch (this) {
        requested => 'Requested',
        dispatching => 'Finding a captain',
        accepted => 'Captain on the way',
        arrived => 'Captain has arrived',
        inProgress => 'On trip',
        completed => 'Completed',
        cancelled => 'Cancelled',
        noCaptains => 'No captains available',
        unknown => 'Unknown',
      };
}

class Trip {
  final String id;
  final String product; // 'boda' | 'car'
  final TripStatus status;
  final String paymentMethod; // 'cash' | 'momo' | 'airtel' | 'wallet'
  final double surge;
  final String? zone;
  final Place pickup;
  final Place dropoff;
  final int distanceM;
  final int durationS;
  final int fare; // UGX
  final Captain? captain;

  const Trip({
    required this.id,
    required this.product,
    required this.status,
    this.paymentMethod = 'cash',
    this.surge = 1,
    this.zone,
    required this.pickup,
    required this.dropoff,
    required this.distanceM,
    required this.durationS,
    required this.fare,
    this.captain,
  });

  factory Trip.fromJson(Map<String, dynamic> j) => Trip(
        id: j['id'] as String,
        product: j['product'] as String,
        status: TripStatus.parse(j['status'] as String),
        paymentMethod: (j['paymentMethod'] as String?) ?? 'cash',
        surge: (j['surge'] as num?)?.toDouble() ?? 1,
        zone: j['zone'] as String?,
        pickup: Place.fromJson(Map<String, dynamic>.from(j['pickup'])),
        dropoff: Place.fromJson(Map<String, dynamic>.from(j['dropoff'])),
        distanceM: (j['distanceM'] as num?)?.toInt() ?? 0,
        durationS: (j['durationS'] as num?)?.toInt() ?? 0,
        fare: (j['fare'] as num?)?.toInt() ?? 0,
        captain: j['captain'] == null ? null : Captain.fromJson(Map<String, dynamic>.from(j['captain'])),
      );

  double get km => distanceM / 1000.0;
  int get minutes => (durationS / 60).round();
}

/// A ride offer pushed to a captain, with its countdown window.
class RideOffer {
  final Trip trip;
  final int expiresInMs;
  const RideOffer(this.trip, this.expiresInMs);
}

String formatUgx(int amount) {
  final s = amount.toString();
  final buf = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return 'UGX $buf';
}
