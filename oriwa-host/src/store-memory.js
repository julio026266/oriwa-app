// Oriwa Host — in-memory store (zero dependencies).
// Implements the same contract as store-sqlite.js so the dispatcher and the
// dev server can run anywhere, including CI, with no database to provision.

export class MemoryStore {
  constructor() {
    this._riders = new Map();
    this._captains = new Map();
    this._trips = new Map();
  }

  riders = {
    create: (r) => { this._riders.set(r.id, { ...r }); return r; },
    get: (id) => this._riders.get(id) ?? null,
  };

  captains = {
    create: (c) => { this._captains.set(c.id, { ...c }); return c; },
    get: (id) => this._captains.get(id) ?? null,
    setStatus: (id, status) => {
      const c = this._captains.get(id);
      if (c) { c.status = status; c.updated_at = Date.now(); }
    },
    setLocation: (id, lat, lng) => {
      const c = this._captains.get(id);
      if (c) { c.lat = lat; c.lng = lng; c.updated_at = Date.now(); }
    },
    adjustWallet: (id, delta) => {
      const c = this._captains.get(id);
      if (c) { c.wallet = (c.wallet ?? 0) + delta; }
      return c ? c.wallet : null;
    },
    onlineByProduct: (product) =>
      [...this._captains.values()].filter(
        (c) => c.status === 'online' && c.product === product && c.lat != null
      ).map((c) => ({ ...c })),
    all: () => [...this._captains.values()].map((c) => ({ ...c })),
  };

  trips = {
    create: (t) => { this._trips.set(t.id, { ...t }); return t; },
    get: (id) => { const t = this._trips.get(id); return t ? { ...t } : null; },
    save: (t) => { this._trips.set(t.id, { ...t }); return t; },
    forRider: (riderId) =>
      [...this._trips.values()]
        .filter((t) => t.rider_id === riderId)
        .sort((a, b) => b.requested_at - a.requested_at)
        .slice(0, 20),
    recent: (n = 20) =>
      [...this._trips.values()].sort((a, b) => b.requested_at - a.requested_at).slice(0, n),
    activeForCaptain: (captainId) =>
      [...this._trips.values()]
        .filter((t) => t.captain_id === captainId &&
          ['accepted', 'arrived', 'in_progress'].includes(t.status))
        .sort((a, b) => b.requested_at - a.requested_at)[0] ?? null,
  };
}
