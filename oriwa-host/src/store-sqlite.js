// Oriwa Host — SQLite store (production persistence).
// Same contract as store-memory.js. Requires `better-sqlite3` (npm install).
import Database from 'better-sqlite3';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';

const __dirname = dirname(fileURLToPath(import.meta.url));

export class SqliteStore {
  constructor(path = process.env.ORIWA_DB || join(__dirname, '..', 'oriwa.db')) {
    this.db = new Database(path);
    this.db.pragma('journal_mode = WAL');
    this.#migrate();
    this.#prepare();
  }

  #migrate() {
    this.db.exec(`
    CREATE TABLE IF NOT EXISTS riders (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT, created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS captains (
      id TEXT PRIMARY KEY, name TEXT NOT NULL, phone TEXT,
      product TEXT NOT NULL DEFAULT 'boda', plate TEXT, helmet TEXT,
      status TEXT NOT NULL DEFAULT 'offline', lat REAL, lng REAL,
      rating REAL DEFAULT 5.0, wallet INTEGER DEFAULT 0,
      updated_at INTEGER, created_at INTEGER NOT NULL
    );
    CREATE TABLE IF NOT EXISTS trips (
      id TEXT PRIMARY KEY, rider_id TEXT NOT NULL, captain_id TEXT,
      product TEXT NOT NULL, status TEXT NOT NULL,
      payment_method TEXT NOT NULL DEFAULT 'cash', surge REAL DEFAULT 1.0,
      zone TEXT, commission INTEGER DEFAULT 0,
      pickup_lat REAL NOT NULL, pickup_lng REAL NOT NULL, pickup_label TEXT,
      dropoff_lat REAL NOT NULL, dropoff_lng REAL NOT NULL, dropoff_label TEXT,
      distance_m INTEGER, duration_s INTEGER, fare INTEGER, cancel_reason TEXT,
      requested_at INTEGER NOT NULL, accepted_at INTEGER, started_at INTEGER, completed_at INTEGER
    );
    CREATE INDEX IF NOT EXISTS idx_captains_status ON captains(status, product);
    CREATE INDEX IF NOT EXISTS idx_trips_status ON trips(status);`);
  }

  #prepare() {
    const d = this.db;
    this._s = {
      insRider: d.prepare(`INSERT INTO riders (id,name,phone,created_at) VALUES (@id,@name,@phone,@created_at)`),
      getRider: d.prepare(`SELECT * FROM riders WHERE id=?`),
      insCaptain: d.prepare(`INSERT INTO captains (id,name,phone,product,plate,helmet,status,lat,lng,rating,wallet,updated_at,created_at)
        VALUES (@id,@name,@phone,@product,@plate,@helmet,@status,@lat,@lng,@rating,@wallet,@updated_at,@created_at)`),
      getCaptain: d.prepare(`SELECT * FROM captains WHERE id=?`),
      setCapStatus: d.prepare(`UPDATE captains SET status=@status, updated_at=@updated_at WHERE id=@id`),
      setCapLoc: d.prepare(`UPDATE captains SET lat=@lat, lng=@lng, updated_at=@updated_at WHERE id=@id`),
      adjWallet: d.prepare(`UPDATE captains SET wallet=wallet+@delta WHERE id=@id`),
      onlineByProduct: d.prepare(`SELECT * FROM captains WHERE status='online' AND product=? AND lat IS NOT NULL`),
      allCaptains: d.prepare(`SELECT * FROM captains ORDER BY created_at ASC`),
      recentTrips: d.prepare(`SELECT * FROM trips ORDER BY requested_at DESC LIMIT ?`),
      insTrip: d.prepare(`INSERT INTO trips
        (id,rider_id,captain_id,product,status,payment_method,surge,zone,commission,pickup_lat,pickup_lng,pickup_label,
         dropoff_lat,dropoff_lng,dropoff_label,distance_m,duration_s,fare,requested_at)
        VALUES (@id,@rider_id,@captain_id,@product,@status,@payment_method,@surge,@zone,@commission,@pickup_lat,@pickup_lng,@pickup_label,
         @dropoff_lat,@dropoff_lng,@dropoff_label,@distance_m,@duration_s,@fare,@requested_at)`),
      getTrip: d.prepare(`SELECT * FROM trips WHERE id=?`),
      updTrip: d.prepare(`UPDATE trips SET status=@status, captain_id=@captain_id, commission=@commission,
         accepted_at=@accepted_at, started_at=@started_at, completed_at=@completed_at,
         cancel_reason=@cancel_reason WHERE id=@id`),
      forRider: d.prepare(`SELECT * FROM trips WHERE rider_id=? ORDER BY requested_at DESC LIMIT 20`),
      activeForCap: d.prepare(`SELECT * FROM trips WHERE captain_id=? AND
         status IN ('accepted','arrived','in_progress') ORDER BY requested_at DESC LIMIT 1`),
    };
  }

  riders = {
    create: (r) => { this._s.insRider.run(r); return r; },
    get: (id) => this._s.getRider.get(id) ?? null,
  };
  captains = {
    create: (c) => { this._s.insCaptain.run(c); return c; },
    get: (id) => this._s.getCaptain.get(id) ?? null,
    setStatus: (id, status) => this._s.setCapStatus.run({ id, status, updated_at: Date.now() }),
    setLocation: (id, lat, lng) => this._s.setCapLoc.run({ id, lat, lng, updated_at: Date.now() }),
    adjustWallet: (id, delta) => { this._s.adjWallet.run({ id, delta }); return this._s.getCaptain.get(id)?.wallet ?? null; },
    onlineByProduct: (product) => this._s.onlineByProduct.all(product),
    all: () => this._s.allCaptains.all(),
  };
  trips = {
    create: (t) => { this._s.insTrip.run(t); return t; },
    get: (id) => this._s.getTrip.get(id) ?? null,
    recent: (n = 20) => this._s.recentTrips.all(n),
    save: (t) => {
      this._s.updTrip.run({
        id: t.id, status: t.status, captain_id: t.captain_id ?? null, commission: t.commission ?? 0,
        accepted_at: t.accepted_at ?? null, started_at: t.started_at ?? null,
        completed_at: t.completed_at ?? null, cancel_reason: t.cancel_reason ?? null,
      });
      return t;
    },
    forRider: (id) => this._s.forRider.all(id),
    activeForCaptain: (id) => this._s.activeForCap.get(id) ?? null,
  };
}
