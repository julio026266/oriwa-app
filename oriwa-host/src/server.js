// Oriwa Host — HTTP + realtime server (production: Express + Socket.IO).
// Run: `npm install && npm start`. Set ORIWA_STORE=memory to run without SQLite.
import express from 'express';
import cors from 'cors';
import http from 'node:http';
import { randomUUID } from 'node:crypto';
import { Server } from 'socket.io';
import { Dispatcher, roomRider, roomCaptain, publicTrip, STATES } from './dispatch.js';
import { estimateTrip, estimateFare, computeSurge, zoneFor, RATES, ORIGIN,
  WALLET_MIN_CASH, PAYMENT_METHODS } from './geo.js';
import { parseWebhook } from './payments.js';
import { MemoryStore } from './store-memory.js';

const PORT = process.env.PORT || 4000;
const id = (p) => p + randomUUID().replace(/-/g, '').slice(0, 12);

async function makeStore() {
  if ((process.env.ORIWA_STORE || 'sqlite') === 'memory') return new MemoryStore();
  const { SqliteStore } = await import('./store-sqlite.js');
  return new SqliteStore();
}

const store = await makeStore();
const app = express();
app.use(cors());
app.use(express.json());

const server = http.createServer(app);
const io = new Server(server, { cors: { origin: '*' } });
const dispatcher = new Dispatcher(store, io, { idgen: id });

// ---------- REST ----------
app.get('/health', (_req, res) => res.json({ ok: true, service: 'oriwa-host' }));

app.post('/riders', (req, res) => {
  const r = { id: id('rdr_'), name: req.body.name || 'Rider', phone: req.body.phone || null, created_at: Date.now() };
  store.riders.create(r);
  res.status(201).json(r);
});

app.post('/captains', (req, res) => {
  const c = {
    id: id('cap_'), name: req.body.name || 'Captain', phone: req.body.phone || null,
    product: req.body.product || 'boda', plate: req.body.plate || null,
    helmet: req.body.helmet || null, status: 'offline',
    lat: null, lng: null, rating: 5.0, wallet: req.body.wallet ?? 0,
    updated_at: Date.now(), created_at: Date.now(),
  };
  store.captains.create(c);
  res.status(201).json(c);
});

// Top up a captain's wallet float (in production this triggers a MoMo collection).
app.post('/captains/:id/topup', (req, res) => {
  const cap = store.captains.get(req.params.id);
  if (!cap) return res.status(404).json({ error: 'unknown captain' });
  const amount = Number(req.body.amount) || 0;
  if (amount <= 0) return res.status(400).json({ error: 'amount must be positive' });
  const wallet = store.captains.adjustWallet(cap.id, amount);
  res.json({ id: cap.id, wallet });
});

// Host-controlled rates + surge settings.
app.get('/rates', (_req, res) => res.json({
  origin: ORIGIN.name, rates: RATES, walletMinCash: WALLET_MIN_CASH,
  paymentMethods: PAYMENT_METHODS, manualSurge: dispatcher.manualSurge,
}));
app.put('/rates/surge', (req, res) => {
  dispatcher.manualSurge = req.body.surge == null ? null : Number(req.body.surge);
  res.json({ manualSurge: dispatcher.manualSurge });
});

app.post('/quote', (req, res) => {
  const { product = 'boda', pickup, dropoff } = req.body;
  if (!pickup || !dropoff) return res.status(400).json({ error: 'pickup and dropoff required' });
  const { distance, duration } = estimateTrip(pickup, dropoff);
  const available = store.captains.onlineByProduct(product).length;
  const surge = computeSurge(dispatcher.offers.size + 1, available, dispatcher.manualSurge);
  res.json({ product, distanceM: distance, durationS: duration, surge, zone: zoneFor(pickup),
    fare: estimateFare(product, distance, duration, surge) });
});

app.post('/trips', (req, res) => {
  const { riderId, product = 'boda', pickup, dropoff, paymentMethod = 'cash' } = req.body;
  if (!store.riders.get(riderId)) return res.status(404).json({ error: 'unknown rider' });
  if (!pickup || !dropoff) return res.status(400).json({ error: 'pickup and dropoff required' });
  if (!PAYMENT_METHODS.includes(paymentMethod)) return res.status(400).json({ error: 'bad paymentMethod' });
  res.status(201).json(publicTrip(dispatcher.requestTrip({ riderId, product, pickup, dropoff, paymentMethod })));
});

// Admin snapshot for the Oriwa Host app (stats, fleet, recent trips, surge).
app.get('/admin/snapshot', (_req, res) => {
  const captains = store.captains.all();
  const trips = store.trips.recent(20);
  const online = captains.filter((c) => c.status === 'online').length;
  const onTrip = captains.filter((c) => c.status === 'on_trip').length;
  const live = trips.filter((t) => ['dispatching', 'accepted', 'arrived', 'in_progress'].includes(t.status)).length;
  const done = trips.filter((t) => t.status === 'completed');
  res.json({
    origin: ORIGIN.name,
    surge: { manual: dispatcher.manualSurge, boda: computeSurge(dispatcher.offers.size, online, dispatcher.manualSurge) },
    stats: { online: online + onTrip, live, completed: done.length,
      commission: done.reduce((s, t) => s + (t.commission || 0), 0) },
    captains: captains.map((c) => ({ id: c.id, name: c.name, product: c.product, status: c.status,
      plate: c.plate, helmet: c.helmet, wallet: c.wallet, rating: c.rating })),
    trips: trips.map((t) => publicTrip(t, t.captain_id ? store.captains.get(t.captain_id) : null)),
  });
});

// Mobile-money confirmation callback (MTN/Airtel/aggregator post here).
app.post('/payments/webhook', (req, res) => {
  const r = parseWebhook(req.body);
  // TODO: mark the trip PAID / credit the captain wallet using r.txRef.
  res.status(200).json({ received: true, parsed: r });
});

app.get('/trips/:id', (req, res) => {
  const t = store.trips.get(req.params.id);
  if (!t) return res.status(404).json({ error: 'not found' });
  res.json(publicTrip(t, t.captain_id ? store.captains.get(t.captain_id) : null));
});

app.post('/trips/:id/cancel', (req, res) => {
  const r = dispatcher.cancelTrip(req.params.id, req.body.by || 'rider', req.body.reason || '');
  res.status(r.ok ? 200 : 404).json(r);
});

// ---------- Realtime ----------
io.on('connection', (socket) => {
  socket.on('rider:hello', ({ riderId }) => socket.join(roomRider(riderId)));
  socket.on('captain:hello', ({ captainId }) => { socket.data.captainId = captainId; socket.join(roomCaptain(captainId)); });

  socket.on('captain:online', ({ captainId, lat, lng }) => {
    store.captains.setStatus(captainId, 'online');
    if (lat != null && lng != null) store.captains.setLocation(captainId, lat, lng);
  });
  socket.on('captain:offline', ({ captainId }) => store.captains.setStatus(captainId, 'offline'));
  socket.on('captain:location', ({ captainId, lat, lng }) => dispatcher.captainLocation(captainId, lat, lng));
  socket.on('captain:accept', ({ tripId, captainId }, ack) => ack?.(dispatcher.acceptTrip(tripId, captainId)));
  socket.on('captain:advance', ({ tripId, captainId, next }, ack) => ack?.(dispatcher.advanceTrip(tripId, captainId, next)));

  socket.on('trip:request', ({ riderId, product, pickup, dropoff, paymentMethod }, ack) =>
    ack?.(publicTrip(dispatcher.requestTrip({ riderId, product, pickup, dropoff, paymentMethod }))));
  socket.on('trip:cancel', ({ tripId, by, reason }, ack) => ack?.(dispatcher.cancelTrip(tripId, by || 'rider', reason || '')));
});

server.listen(PORT, () => console.log(`Oriwa Host listening on :${PORT} (store=${process.env.ORIWA_STORE || 'sqlite'})`));

export { app, server, io, dispatcher, STATES };
