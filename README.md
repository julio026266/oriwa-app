# Oriwa — "Oriwa?" (where are you?)

A ride-hailing platform (boda + car) for Uganda, **launching in Bushenyi–Ishaka**.
Three apps around one dispatch brain:

- **Oriwa Rides** — passenger app: request a ride, live fare, pay cash or mobile money, track the captain.
- **Oriwa Captain** — driver app: daily safety check, go online, accept nearby trips, wallet & earnings.
- **Oriwa Host** — admin: dispatch control, **rates & surge**, driver verification, settlements, SOS.

Everything here is **original Oriwa code** — a clean-room build of the standard
ride-hailing architecture, nothing decompiled from or copied out of any other app.

---

## What's in the box

```
oriwa/
├── demo/oriwa-app.html       # Functioning interactive prototype (Bushenyi–Ishaka),
│                             #   all three apps + the engine, running in the browser.
├── oriwa-host/               # The backend "Host" — controls requests, rates & money.
│   ├── src/
│   │   ├── geo.js            # Bushenyi–Ishaka geo, zones, host rates, surge, fare + commission
│   │   ├── dispatch.js       # Dispatch engine, proximity matching, wallet settlement (pure)
│   │   ├── payments.js       # MTN MoMo Open API + Flutterwave (MTN/Airtel) + webhook parser
│   │   ├── store-memory.js   # Zero-dependency store (dev / tests)
│   │   ├── store-sqlite.js   # SQLite store (production persistence)
│   │   ├── server.js         # Express REST + Socket.IO realtime server
│   │   └── seed.js           # Seed Bushenyi–Ishaka captains
│   └── test/smoke.js         # End-to-end test (pure Node): proximity, surge, wallet, payments
├── oriwa-mobile/             # Flutter apps (one codebase → Android + iOS)
│   ├── packages/oriwa_core/  # Shared models + Host client (REST + Socket.IO)
│   ├── build_apks.sh         # Build all three APKs locally
│   └── apps/
│       ├── oriwa_rides/      # Oriwa Rides (passenger)
│       ├── oriwa_captain/    # Oriwa Captain (driver)
│       └── oriwa_host/       # Oriwa Host (admin dashboard)
└── .github/workflows/
    └── build-apks.yml        # CI: builds installable APKs for all three apps
```

**Want installable APKs?** See `INSTALL-APKS.md` — push to GitHub and the included
workflow builds `oriwa_rides.apk`, `oriwa_captain.apk` and `oriwa_host.apk` for you,
or run `oriwa-mobile/build_apks.sh <backend-url>` locally.

## Architecture

```
  ┌──────────────┐        ┌──────────────────────────────┐        ┌──────────────┐
  │ Oriwa Rides  │  trip  │          ORIWA HOST           │ offer  │ Oriwa Captain│
  │ (passenger)  │───────▶│  dispatch · proximity match   │───────▶│  (driver)    │
  │              │◀───────│  rates · surge · wallet/payout │◀───────│              │
  └──────────────┘ updates│  trip state machine · SOS      │ accept └──────────────┘
         ▲  live captain location (WebSocket)              advance        │
         └──────────────────────────────────────────────────────────────┘
  Payments: MTN MoMo + Airtel (Flutterwave) · Maps: Google/Mapbox · OTP: Africa's Talking
  Storage:  SQLite in dev → PostgreSQL + PostGIS in production
```

## The ideas baked in (from the core design doc)

- **Rate control of routes** — the Host owns per-product tariffs; fare = base + per-km + per-min, over the route distance/duration, times a **surge** multiplier.
- **Surge** — demand-based (open requests vs. available captains), capped at 2×; the Host can also pin a manual surge.
- **Proximity matching** — nearest online captain of the right product within 4 km, offered one at a time.
- **Hybrid payments** — cash, MTN MoMo, Airtel Money, or Oriwa wallet.
- **Wallet float + threshold** — captains need ≥ **UGX 5,000** to accept cash rides; 12% commission is settled from/into the wallet.
- **Safety & KYC** — daily pre-ride check (jacket, helmet, spare passenger helmet), helmet number + plate + rating on the match screen, NIN / Permit Class A onboarding.

---

## 1. Run the Host backend (Node 18+)

```bash
cd oriwa-host
npm install          # express, socket.io, better-sqlite3
npm run seed         # optional: seed Bushenyi–Ishaka captains
npm start            # http://localhost:4000   (ORIWA_STORE=memory to skip SQLite)
node test/smoke.js   # end-to-end dispatch test — no install needed
```

### REST API
| Method | Path | Purpose |
|--------|------|---------|
| GET  | `/health` | liveness |
| POST | `/riders` | register a rider |
| POST | `/captains` | register a captain (name, product, plate, helmet, wallet) |
| POST | `/captains/:id/topup` | top up a captain's wallet float |
| GET  | `/rates` | host-controlled rates, cash threshold, payment methods |
| PUT  | `/rates/surge` | pin/clear a manual surge multiplier |
| POST | `/quote` | fare + surge + zone estimate |
| POST | `/trips` | request a ride (`paymentMethod`: cash/momo/airtel/wallet) |
| GET  | `/trips/:id` | fetch a trip |
| POST | `/trips/:id/cancel` | cancel a trip |
| POST | `/payments/webhook` | MTN/Airtel/aggregator payment confirmation |

### Socket.IO
Rider → `rider:hello`, `trip:request`, `trip:cancel`.
Captain → `captain:hello`, `captain:online/offline`, `captain:location`, `captain:accept`, `captain:advance`.
Server → `trip:update`, `trip:offer`, `trip:assigned`, `captain:location`.

### Payments (`src/payments.js`)
Set credentials via env (`MOMO_SUBSCRIPTION_KEY`, `MOMO_API_USER`, `MOMO_API_KEY`, or `FLW_SECRET_KEY`).
Mobile money is asynchronous — the telco/aggregator calls `POST /payments/webhook`; acknowledge 200 fast, then mark the trip paid / credit the wallet by `tx_ref`.

---

## 2. Run the Flutter apps (Flutter 3.3+)

```bash
cd oriwa-mobile/apps/oriwa_rides
flutter create --platforms=android,ios --project-name oriwa_rides .
flutter pub get
flutter run --dart-define=ORIWA_HOST=http://10.0.2.2:4000   # Android emulator
```

Repeat in `apps/oriwa_captain`. Point `ORIWA_HOST` at your machine: `10.0.2.2`
(Android emulator), `localhost` (iOS simulator), or your LAN IP (physical phone).

---

## 3. The interactive prototype

`demo/oriwa-app.html` is a complete, self-contained mobile web app for
Bushenyi–Ishaka — Oriwa Rides, Oriwa Captain, and Oriwa Host in one, with the
dispatch engine, surge, wallet, and hybrid payments running live in the browser.

---

## Phased launch

1. **Build** — core API, the three apps, MTN + Airtel wallet deposits & payouts.
2. **Soft launch** — concentrate on Ishaka Town + Bushenyi Town; onboard and vet an
   initial cohort of stage captains with safety gear.
3. **Expand** — wider Bushenyi district, then Mbarara / Kasese; add Package Delivery
   and Scheduled Rides.

## Next build steps
Auth/OTP (Africa's Talking) · real geolocation (`geolocator`) · live MoMo/Airtel
settlement wired to the webhook · PostgreSQL + PostGIS spatial matching · routing
& ETAs (Google/OSRM) · Host admin web dashboard · SOS & trip sharing · Redis-backed
dispatch for scale.
