// Oriwa Host — dispatch engine + trip state machine (pure, dependency-injected).
// Receives a `store` (memory or sqlite), an `io`-like emitter, and optional
// idgen/clock so it can be unit-tested with fakes.
import { haversineMeters, estimateTrip, estimateFare, computeSurge, zoneFor,
  commissionOn, WALLET_MIN_CASH } from './geo.js';

export const STATES = {
  REQUESTED: 'requested',
  DISPATCHING: 'dispatching',
  ACCEPTED: 'accepted',
  ARRIVED: 'arrived',
  IN_PROGRESS: 'in_progress',
  COMPLETED: 'completed',
  CANCELLED: 'cancelled',
  NO_CAPTAINS: 'no_captains',
};

export const roomRider = (id) => `rider:${id}`;
export const roomCaptain = (id) => `captain:${id}`;

const randId = (p) => p + Math.random().toString(36).slice(2, 12);

export class Dispatcher {
  constructor(store, io, opts = {}) {
    this.store = store;
    this.io = io;
    this.now = opts.now ?? (() => Date.now());
    this.idgen = opts.idgen ?? ((p) => randId(p));
    this.searchRadiusM = opts.searchRadiusM ?? 4000;
    this.offerTtlMs = opts.offerTtlMs ?? 12000;
    this.setTimeout = opts.setTimeout ?? setTimeout;
    this.clearTimeout = opts.clearTimeout ?? clearTimeout;
    this.manualSurge = null; // host can pin a surge multiplier; null = demand-based
    this.offers = new Map(); // tripId -> { queue, idx, timer }
  }

  requestTrip({ riderId, product = 'boda', pickup, dropoff, paymentMethod = 'cash' }) {
    const { distance, duration } = estimateTrip(pickup, dropoff);
    // Surge from live demand: open dispatching trips vs. available captains.
    const available = this.store.captains.onlineByProduct(product).length;
    const surge = computeSurge(this.offers.size + 1, available, this.manualSurge);
    const trip = {
      id: this.idgen('trip_'),
      rider_id: riderId,
      captain_id: null,
      product,
      status: STATES.REQUESTED,
      payment_method: paymentMethod,
      surge,
      zone: zoneFor(pickup),
      commission: 0,
      pickup_lat: pickup.lat, pickup_lng: pickup.lng, pickup_label: pickup.label ?? null,
      dropoff_lat: dropoff.lat, dropoff_lng: dropoff.lng, dropoff_label: dropoff.label ?? null,
      distance_m: distance, duration_s: duration,
      fare: estimateFare(product, distance, duration, surge),
      cancel_reason: null,
      requested_at: this.now(),
      accepted_at: null, started_at: null, completed_at: null,
    };
    this.store.trips.create(trip);
    this.#emitRider(trip.rider_id, 'trip:update', publicTrip(trip));
    this.#beginDispatch(trip);
    return this.store.trips.get(trip.id); // fresh: reflects dispatch outcome
  }

  #beginDispatch(trip) {
    const candidates = this.store.captains
      .onlineByProduct(trip.product)
      .map((c) => ({ ...c, dist: haversineMeters({ lat: c.lat, lng: c.lng },
        { lat: trip.pickup_lat, lng: trip.pickup_lng }) }))
      .filter((c) => c.dist <= this.searchRadiusM)
      // Cash rides only go to captains who hold the minimum wallet float.
      .filter((c) => trip.payment_method !== 'cash' || (c.wallet ?? 0) >= WALLET_MIN_CASH)
      .sort((a, b) => a.dist - b.dist); // nearest first (proximity matching)

    if (candidates.length === 0) return this.#setStatus(trip.id, STATES.NO_CAPTAINS);

    this.#setStatus(trip.id, STATES.DISPATCHING);
    this.offers.set(trip.id, { queue: candidates.map((c) => c.id), idx: -1, timer: null });
    this.#offerNext(trip.id);
  }

  #offerNext(tripId) {
    const offer = this.offers.get(tripId);
    const trip = this.store.trips.get(tripId);
    if (!offer || !trip || trip.status !== STATES.DISPATCHING) return;

    offer.idx += 1;
    if (offer.idx >= offer.queue.length) {
      this.offers.delete(tripId);
      return this.#setStatus(tripId, STATES.NO_CAPTAINS);
    }
    const captainId = offer.queue[offer.idx];
    const captain = this.store.captains.get(captainId);
    if (!captain || captain.status !== 'online') return this.#offerNext(tripId);

    this.#emitCaptain(captainId, 'trip:offer', { ...publicTrip(trip), expiresInMs: this.offerTtlMs });
    offer.timer = this.setTimeout(() => this.#offerNext(tripId), this.offerTtlMs);
  }

  acceptTrip(tripId, captainId) {
    const trip = this.store.trips.get(tripId);
    const offer = this.offers.get(tripId);
    if (!trip || trip.status !== STATES.DISPATCHING) return { ok: false, reason: 'gone' };
    if (!offer || offer.queue[offer.idx] !== captainId) return { ok: false, reason: 'not_your_offer' };

    this.clearTimeout(offer.timer);
    this.offers.delete(tripId);

    trip.captain_id = captainId;
    trip.status = STATES.ACCEPTED;
    trip.accepted_at = this.now();
    this.store.trips.save(trip);
    this.store.captains.setStatus(captainId, 'on_trip');

    const captain = this.store.captains.get(captainId);
    this.#emitRider(trip.rider_id, 'trip:update', publicTrip(trip, captain));
    this.#emitCaptain(captainId, 'trip:assigned', publicTrip(trip, captain));
    return { ok: true, trip: publicTrip(trip, captain) };
  }

  advanceTrip(tripId, captainId, next) {
    const trip = this.store.trips.get(tripId);
    if (!trip || trip.captain_id !== captainId) return { ok: false, reason: 'not_found' };

    const flow = {
      [STATES.ACCEPTED]: STATES.ARRIVED,
      [STATES.ARRIVED]: STATES.IN_PROGRESS,
      [STATES.IN_PROGRESS]: STATES.COMPLETED,
    };
    if (next !== flow[trip.status]) return { ok: false, reason: `cannot ${trip.status}->${next}` };

    trip.status = next;
    if (next === STATES.IN_PROGRESS) trip.started_at = this.now();
    if (next === STATES.COMPLETED) {
      trip.completed_at = this.now();
      // Settlement: cash rides deduct the platform commission from the captain's
      // wallet float; cashless rides credit the captain (fare minus commission).
      const comm = commissionOn(trip.fare);
      trip.commission = comm;
      if (trip.payment_method === 'cash') this.store.captains.adjustWallet(captainId, -comm);
      else this.store.captains.adjustWallet(captainId, trip.fare - comm);
      this.store.captains.setStatus(captainId, 'online');
    }
    this.store.trips.save(trip);

    const captain = this.store.captains.get(captainId);
    const payload = publicTrip(trip, captain);
    this.#emitRider(trip.rider_id, 'trip:update', payload);
    this.#emitCaptain(captainId, 'trip:update', payload);
    return { ok: true, trip: payload };
  }

  cancelTrip(tripId, by, reason = '') {
    const trip = this.store.trips.get(tripId);
    if (!trip) return { ok: false };
    const offer = this.offers.get(tripId);
    if (offer) { this.clearTimeout(offer.timer); this.offers.delete(tripId); }

    trip.status = STATES.CANCELLED;
    trip.cancel_reason = `${by}:${reason}`;
    this.store.trips.save(trip);
    if (trip.captain_id) {
      this.store.captains.setStatus(trip.captain_id, 'online');
      this.#emitCaptain(trip.captain_id, 'trip:update', publicTrip(trip));
    }
    this.#emitRider(trip.rider_id, 'trip:update', publicTrip(trip));
    return { ok: true };
  }

  captainLocation(captainId, lat, lng) {
    this.store.captains.setLocation(captainId, lat, lng);
    const trip = this.store.trips.activeForCaptain(captainId);
    if (trip) this.#emitRider(trip.rider_id, 'captain:location', { tripId: trip.id, lat, lng });
  }

  // --- internals ---
  #setStatus(tripId, status) {
    const trip = this.store.trips.get(tripId);
    if (!trip) return;
    trip.status = status;
    this.store.trips.save(trip);
    this.#emitRider(trip.rider_id, 'trip:update', publicTrip(trip));
  }
  #emitRider(id, ev, data) { this.io.to(roomRider(id)).emit(ev, data); }
  #emitCaptain(id, ev, data) { this.io.to(roomCaptain(id)).emit(ev, data); }
}

export function publicTrip(t, captain = null) {
  return {
    id: t.id, product: t.product, status: t.status,
    paymentMethod: t.payment_method, surge: t.surge, zone: t.zone, commission: t.commission,
    pickup: { lat: t.pickup_lat, lng: t.pickup_lng, label: t.pickup_label },
    dropoff: { lat: t.dropoff_lat, lng: t.dropoff_lng, label: t.dropoff_label },
    distanceM: t.distance_m, durationS: t.duration_s, fare: t.fare,
    captain: captain
      ? { id: captain.id, name: captain.name, plate: captain.plate, helmet: captain.helmet,
          rating: captain.rating, lat: captain.lat, lng: captain.lng }
      : null,
    requestedAt: t.requested_at,
  };
}
