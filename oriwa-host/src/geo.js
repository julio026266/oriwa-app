// Oriwa Host — geo, zones, host-controlled rates, surge + fare engine.
// Launch market: Bushenyi–Ishaka Municipality, Western Uganda.

const R = 6371000; // earth radius (m)
const toRad = (d) => (d * Math.PI) / 180;

/** Great-circle distance in metres between two {lat,lng} points. */
export function haversineMeters(a, b) {
  const dLat = toRad(b.lat - a.lat), dLng = toRad(b.lng - a.lng);
  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(toRad(a.lat)) * Math.cos(toRad(b.lat)) * Math.sin(dLng / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

// ---- Launch market ----
export const ORIGIN = {
  name: 'Bushenyi–Ishaka',
  center: { lat: -0.5425, lng: 30.1625 },
  bbox: { minLat: -0.560, maxLat: -0.525, minLng: 30.120, maxLng: 30.205 },
};

// ---- Host-controlled rates (UGX). The admin owns these values. ----
// Tuned lower than a capital-city tariff for a smaller upcountry town.
export const RATES = {
  boda: { base: 1500, perKm: 600, perMin: 80, min: 2000 },
  car:  { base: 3000, perKm: 1200, perMin: 150, min: 4000 },
};

export const SURGE = { min: 1.0, max: 2.0 };     // multiplier bounds
export const COMMISSION = 0.12;                   // platform take (12%)
export const WALLET_MIN_CASH = 5000;              // UGX a captain needs to accept CASH rides
export const PAYMENT_METHODS = ['cash', 'momo', 'airtel', 'wallet'];

// ---- Geofenced operating zones (surge is tracked per zone). ----
export const ZONES = [
  { id: 'ishaka',   name: 'Ishaka Town',    center: { lat: -0.5440, lng: 30.1375 }, radiusM: 1500 },
  { id: 'kiu',      name: 'KIU Western',    center: { lat: -0.5465, lng: 30.1410 }, radiusM: 900 },
  { id: 'bushenyi', name: 'Bushenyi Town',  center: { lat: -0.5385, lng: 30.1850 }, radiusM: 1600 },
  { id: 'nyakabirizi', name: 'Nyakabirizi', center: { lat: -0.5300, lng: 30.1650 }, radiusM: 1400 },
];

/** Which zone a point falls in (nearest covering zone, else the highway corridor). */
export function zoneFor(point) {
  let best = null, bd = Infinity;
  for (const z of ZONES) {
    const d = haversineMeters(point, z.center);
    if (d <= z.radiusM && d < bd) { bd = d; best = z; }
  }
  return best ? best.id : 'corridor';
}

/**
 * Demand-based surge: more open requests per available captain pushes the
 * multiplier up, capped at SURGE.max. The Host can also pin a manual surge.
 */
export function computeSurge(openRequests, availableCaptains, manual = null) {
  if (manual != null) return clampSurge(manual);
  if (availableCaptains <= 0) return SURGE.max;
  const ratio = openRequests / availableCaptains;
  // Surge only rises once open demand exceeds available captains.
  return clampSurge(1 + 0.5 * Math.max(0, ratio - 1));
}
const clampSurge = (s) => Math.min(SURGE.max, Math.max(SURGE.min, Math.round(s * 10) / 10));

/** Route estimate: road distance (straight-line × road factor) and duration. */
export function estimateTrip(from, to, avgKmh = 24) {
  const distance = haversineMeters(from, to) * 1.3;
  const duration = (distance / 1000 / avgKmh) * 3600;
  return { distance: Math.round(distance), duration: Math.round(duration) };
}

/** Fare in UGX for a product over a route, with a surge multiplier applied. */
export function estimateFare(product, distanceM, durationS, surge = 1) {
  const p = RATES[product] ?? RATES.boda;
  const km = distanceM / 1000, min = durationS / 60;
  const raw = (p.base + p.perKm * km + p.perMin * min) * surge;
  return Math.max(p.min, Math.round(raw / 100) * 100);
}

/** Platform commission on a completed fare (UGX, rounded to 100). */
export function commissionOn(fare) {
  return Math.round((fare * COMMISSION) / 100) * 100;
}
