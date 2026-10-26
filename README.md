# Oriwa — "Oriwa?" (where are you?)

A ride-hailing platform (boda + car) for Uganda, **launching in Bushenyi–Ishaka**.

- **Oriwa Rides** — passengers: services home with banners, Pickup / Where-to search, upfront price for every
  service, cash / MTN MoMo / Airtel Money, promo codes, scheduled trips, parcel delivery, live tracking, Activity
  history, Help & Support.
- **Oriwa Captain** — drivers: KYC sign-up, daily safety check, go online, upload licence, ID and vehicle photos, daily safety check, go online, take offers or pick open requests, wallet float and earnings.
- **Oriwa Host** — admin: live operations, rates and surge, captain verification, float, trip control — plus the
  service layer: switch services on/off, parcel delivery and scheduling, promo codes, banners, help requests,
  rider suspension.

The backend runs on **Supabase** (Postgres, Auth, Realtime, Edge Functions) —
see **[SUPABASE.md](SUPABASE.md)**. Everything here is original Oriwa code.

## Repository layout

```
oriwa/
├── supabase/                      # the live backend
│   ├── migrations/                # schema + RLS, dispatch functions, launch config, cron
│   ├── functions/
│   │   ├── momo-collect/          # start MTN / Airtel payments (top-ups, fares)
│   │   └── payment-webhook/       # Flutterwave confirmation → wallet / trip paid
│   ├── tests/                     # local Supabase stand-in + 110-check smoke test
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
├── demo/                          # interactive prototype + the two walkthroughs
├── oriwa-host/                    # earlier Node.js engine (reference only)
├── SUPABASE.md                    # backend setup + rules
└── INSTALL-APKS.md                # build and install the apps
```

## How a trip works

1. A rider requests a ride. The database prices it (rates × surge), then queues the
   eligible online captains within 4 km by **who has waited longest** — like a boda
   stage. Cash trips skip captains whose float is under UGX 5,000.
2. The first captain in the queue gets a 12-second offer through Realtime. Declining
   or not answering passes it on and sends that captain to the back of the queue
   (a cron job checks every 5 seconds). Nobody holds two offers at once.
3. If nobody takes it, the request stays on the **open board**: any idle captain can
   pick it from anywhere in the market. It's re-offered as soon as a captain frees up,
   and closes after 10 minutes.
4. The captain accepts, arrives, starts and completes the trip. The rider follows them
   live on the map.
5. On completion, 12% commission settles automatically: cash trips take it from the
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
