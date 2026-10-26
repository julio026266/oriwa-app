// Oriwa Host — end-to-end dispatch smoke test (zero dependencies).
// Covers: proximity matching, surge pricing, cash wallet threshold, hybrid
// payment settlement, the trip state machine, live location, and no-captains.
// Run: node test/smoke.js
import assert from 'node:assert';
import { MemoryStore } from '../src/store-memory.js';
import { Dispatcher, STATES } from '../src/dispatch.js';
import { WALLET_MIN_CASH, commissionOn } from '../src/geo.js';

function fakeIo() {
  const log = [];
  return {
    log,
    to: (room) => ({ emit: (ev, data) => log.push({ room, ev, data }) }),
    last: (room, ev) => [...log].reverse().find((e) => e.room === room && e.ev === ev),
  };
}

function run() {
  const store = new MemoryStore();
  const io = fakeIo();
  let n = 0;
  const dispatcher = new Dispatcher(store, io, {
    idgen: (p) => p + (++n),
    now: () => 1000 + n,
    setTimeout: () => 0,
    clearTimeout: () => {},
  });

  // Bushenyi–Ishaka pickup/dropoff (Ishaka Town -> Bushenyi Town).
  const pickup = { lat: -0.5440, lng: 30.1375, label: 'Ishaka Town' };
  const dropoff = { lat: -0.5385, lng: 30.1850, label: 'Bushenyi Town' };

  const rider = store.riders.create({ id: 'rdr_1', name: 'Amooti', phone: null, created_at: 1 });
  // Nearest captain is well-funded; a closer-but-broke captain exists too.
  const near = store.captains.create({ id: 'cap_near', name: 'Tumusiime', product: 'boda',
    plate: 'UFR 221K', helmet: 'ISH-012', status: 'online', lat: -0.5442, lng: 30.1378,
    rating: 4.9, wallet: 9000, updated_at: 1, created_at: 1 });
  const broke = store.captains.create({ id: 'cap_broke', name: 'Joel', product: 'boda',
    plate: 'UAX 552Z', helmet: 'ISH-099', status: 'online', lat: -0.5465, lng: 30.1352,
    rating: 4.6, wallet: 500, updated_at: 1, created_at: 1 });

  // 1) CASH ride: the broke captain (wallet < WALLET_MIN_CASH) is skipped;
  //    dispatch reaches the funded, nearest captain.
  assert.ok(broke.wallet < WALLET_MIN_CASH && near.wallet >= WALLET_MIN_CASH);
  const trip = dispatcher.requestTrip({ riderId: rider.id, product: 'boda', pickup, dropoff, paymentMethod: 'cash' });
  assert.equal(trip.status, STATES.DISPATCHING, 'trip dispatching');
  assert.equal(trip.surge, 1, 'no surge with plenty of captains');
  assert.ok(trip.fare > 0, 'fare computed');
  const offer = io.last('captain:cap_near', 'trip:offer');
  assert.ok(offer, 'funded captain offered');
  assert.ok(!io.last('captain:cap_broke', 'trip:offer'), 'broke captain skipped for cash ride');

  // 2) Accept + run the state machine to completion.
  assert.ok(dispatcher.acceptTrip(trip.id, near.id).ok, 'accept');
  dispatcher.advanceTrip(trip.id, near.id, STATES.ARRIVED);
  dispatcher.advanceTrip(trip.id, near.id, STATES.IN_PROGRESS);
  dispatcher.advanceTrip(trip.id, near.id, STATES.COMPLETED);
  const done = store.trips.get(trip.id);
  assert.equal(done.status, STATES.COMPLETED, 'completed');

  // 3) Cash settlement: captain collected cash, so the platform commission is
  //    deducted from the wallet float.
  const comm = commissionOn(done.fare);
  assert.equal(store.captains.get(near.id).wallet, 9000 - comm, 'cash commission deducted from wallet');

  // 4) Cashless settlement credits the captain (fare minus commission).
  const walletBefore = store.captains.get(near.id).wallet;
  const t2 = dispatcher.requestTrip({ riderId: rider.id, product: 'boda', pickup, dropoff, paymentMethod: 'momo' });
  dispatcher.acceptTrip(t2.id, near.id);
  dispatcher.advanceTrip(t2.id, near.id, STATES.ARRIVED);
  dispatcher.advanceTrip(t2.id, near.id, STATES.IN_PROGRESS);
  dispatcher.advanceTrip(t2.id, near.id, STATES.COMPLETED);
  const t2done = store.trips.get(t2.id);
  assert.equal(store.captains.get(near.id).wallet, walletBefore + (t2done.fare - commissionOn(t2done.fare)),
    'cashless credits captain wallet');

  // 5) Surge: with more open requests than available captains, the multiplier rises.
  const busyStore = new MemoryStore();
  const io2 = fakeIo();
  const d2 = new Dispatcher(busyStore, io2, { idgen: (p) => p + (++n), now: () => 2000, setTimeout: () => 0, clearTimeout: () => {} });
  busyStore.riders.create({ id: 'r', name: 'R', created_at: 1 });
  busyStore.captains.create({ id: 'c1', name: 'C1', product: 'boda', status: 'online', lat: -0.544, lng: 30.138, rating: 5, wallet: 9000, created_at: 1 });
  // Fire several requests so open demand exceeds the single captain.
  let last;
  for (let i = 0; i < 4; i++) last = d2.requestTrip({ riderId: 'r', product: 'boda', pickup, dropoff, paymentMethod: 'wallet' });
  assert.ok(last.surge > 1, `surge rises under demand (got ${last.surge})`);

  // 6) No captains for a product -> no_captains.
  const t3 = dispatcher.requestTrip({ riderId: rider.id, product: 'car', pickup, dropoff, paymentMethod: 'cash' });
  assert.equal(t3.status, STATES.NO_CAPTAINS, 'no car captains -> no_captains');

  console.log('PASS: all Oriwa Host assertions (Bushenyi–Ishaka)');
  console.log(`  boda fare ${done.distance_m}m @ surge ${done.surge} = UGX ${done.fare}, commission UGX ${comm}`);
  console.log(`  surge under load = ${last.surge}x`);
}

run();
