# Oriwa — "Oriwa?" (where are you?)

A ride-hailing platform (boda + car) for Uganda, **launching in Bushenyi–Ishaka**.

- **Oriwa Rides** — passengers: services home with banners, Pickup / Where-to search, upfront price for every
  service, cash / MTN MoMo / Airtel Money, promo codes, scheduled trips, parcel delivery, live tracking, Activity
  history, Help & Support.
- **Oriwa Captain** — drivers: KYC sign-up, daily safety check, go online, upload licence, ID and vehicle photos, daily safety check, go online, take offers or pick open requests, wallet float and earnings.
- **Oriwa Host** — admin: live operations, rates and surge, captain verification, float, trip control — plus the
  service layer: boda stages, verified ticks and captain badges, switch services on/off, parcel delivery and scheduling, promo codes, banners, help requests,
  rider suspension.

The backend runs on **Supabase** (Postgres, Auth, Realtime, Edge Functions) —
see **[SUPABASE.md](SUPABASE.md)**. Everything here is original Oriwa code.

## What's new
December 2026: boda stages, verified ticks and captain badges. See [CHANGELOG.md](CHANGELOG.md) and the
[video walkthrough](demo/oriwa-update-stages-badges.mp4).

## Repository layout

```
oriwa/
├── supabase/                      # the live backend
│   ├── migrations/                # schema + RLS, dispatch functions, launch config, cron
│   ├── functions/
│   │   ├── momo-collect/          # start MTN / Airtel payments (top-ups, fares)
│   │   └── payment-webhook/       # Flutterwave confirmation → wallet / trip paid
│   ├── tests/                     # local Supabase stand-in + 222-check smoke test
│   └── config.toml
├── oriwa-mobile/                  # Flutter apps (Android + iOS)
│   ├── packages/oriwa_core/       # Supabase client, models, sign-in, logo, Help page, GPS
│   ├── branding/                  # Oriwa logo (SVG) + launcher icons for each app
│   ├── apps/oriwa_rides/          # passenger app
│   ├── apps/oriwa_captain/        # driver app
│   ├── apps/oriwa_host/           # admin app
│   └── build_apks.sh
├── .github/workflows/
│   ├── build-apks.yml             # builds the 3 APKs
│   └── supabase.yml               # tests the database, deploys supabase/ on main
├── demo/                          # interactive prototype, walkthroughs + update video
├── oriwa-host/                    # earlier Node.js engine (reference only)
├── SUPABASE.md                    # backend setup + rules
└── INSTALL-APKS.md                # build and install the apps
```

## Google Maps (3D, street labels)
The apps use OpenStreetMap until you add a Google Maps key. To switch to Google Maps (3D buildings,
tilt, full street names around Bushenyi): Google Cloud → enable **Maps SDK for Android** → create an API key,
then in GitHub → Settings → Secrets and variables → Actions → **New repository secret** `MAPS_API_KEY`.
The next APK build turns Google Maps on automatically.

## How a trip works

1. A rider requests a ride. The database prices it (rates × surge), then queues the free
   captains within 4 km — nearest first, and among captains in the same area, whoever has
   waited longest. Cash trips skip captains whose float is under UGX 5,000.
2. The first captain gets a 30-second offer with an engine-start sound and vibration.
   Declining or not answering passes it on and sends that captain to the back of the queue.
   Nobody holds two offers or two trips at once. Oriwa Host can allocate a captain directly.
3. If nobody takes it, the request stays on the **open board**: any idle captain can
   pick it from anywhere in the market. It's re-offered as soon as a captain frees up,
   and closes after 10 minutes.
4. The captain accepts and is guided to the passenger (map + Google Maps navigation). Both
   sides can now call and chat until the trip ends. The rider follows the captain live.
5. On completion the captain's app records where the passenger got off; the **final fare** is priced
   from pickup to that point (the booking price was an estimate) and that is what the rider pays.
   12% commission settles automatically: cash trips take it from the
   captain's float, cashless trips credit the captain the fare minus commission.

Trip states: `requested → dispatching → accepted → arrived → in_progress → completed`
(+ `cancelled`, `no_captains`).

## The Oriwa logo
A location pin calling out on both sides — *"Oriwa? — where are you?"*. One mark, three colourways:
green + amber for **Rides**, amber + green for **Captain**, night green + mint for **Host**. Source SVGs and
Android launcher icons are in `oriwa-mobile/branding/`; CI installs them into each APK.

## Getting started

1. **Backend** — already deployed. Finish the one-time steps in [SUPABASE.md](SUPABASE.md):
   email settings, make yourself the Host admin, and add mobile money when ready.
2. **Apps** — run the **Build Oriwa APKs** workflow, or `oriwa-mobile/build_apks.sh`
   locally. See [INSTALL-APKS.md](INSTALL-APKS.md).
3. **Database tests** — `supabase/tests/smoke.sql` (instructions in SUPABASE.md); runs
   automatically on every change to `supabase/`.

## Roadmap
Phone-number sign-in (Africa's Talking SMS hook) · captain payouts to MoMo ·
PostGIS + real road routing for larger towns · SOS button and trip sharing ·
expansion to Mbarara and Kasese · package delivery and scheduled rides.
