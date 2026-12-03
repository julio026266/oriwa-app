# Oriwa on Supabase

Oriwa's backend runs on Supabase: Postgres holds the data and the dispatch rules,
Realtime pushes live updates to the apps, and Edge Functions handle mobile money.

## What is live

| | |
|---|---|
| Project | `gwjjqlltsbmsoyxjanvb` (organization **Oriwa**, region eu-west-1) |
| API URL | `https://gwjjqlltsbmsoyxjanvb.supabase.co` |
| Database | 22 tables, row-level security on all of them, 58 app functions, 13 migrations |
| Storage | private `captain-docs` (captain photos) · private `trip-backups` (CSV trip backups, Host only) |
| Realtime | `trips`, `captains`, `captain_private`, `trip_messages`, `support_messages` |
| Cron | `oriwa-expire-offers` every 5 s (starts due bookings, rotates 30-second offers, re-offers open requests) |
| Edge Functions | `momo-collect` (signed-in users) · `momo-status` (app checks + MTN/Airtel callbacks) · `payment-webhook` (Flutterwave, hash-checked) |

```
 Oriwa Rides ─┐                         ┌───────────── Supabase ─────────────┐
 Oriwa Captain┼── sign in (Auth) ──────▶│ Postgres: tables + RLS              │
 Oriwa Host ──┘── call functions (RPC) ▶│   request_trip · accept_trip · …     │
        ▲                                │   waiting-longest queue, open board, │
        └──── live updates (Realtime) ───│   wallet settlement, admin tools     │
                                         │ Cron: offer expiry every 5 s         │
 MTN / Airtel ◀── Flutterwave ◀──────────│ Edge Functions: momo-collect,        │
              ──▶ payment-webhook ──────▶│   payment-webhook → apply_payment()  │
                                         └──────────────────────────────────────┘
```

The apps can only **read** rows they are entitled to. Every **write** (requesting,
accepting, completing, rating, changing rates) goes through a database function that
checks who is calling — so the Host's rules can't be bypassed from a phone.

## One-time setup (owner)

### 1. Sign-in emails
Supabase → **Authentication → Sign In / Providers → Email**.
- "Confirm email" is on by default: new users must click the link in their inbox
  before signing in. For quick testing you can switch it off; switch it back on
  before launch.
- **Authentication → URL Configuration → Site URL**: set this to your website (or
  `https://oriwa.app` once you have one). The link still confirms the account even if
  the page it lands on doesn't load.

### 2. Make yourself the Host admin
Install **Oriwa Host**, create an account, then in Supabase → **SQL Editor** run:

```sql
insert into public.admins (user_id)
select id from auth.users where email = 'you@example.com';
```

Pull down to refresh in Oriwa Host — the dashboard opens.

### 3. Onboard captains
Captains register in **Oriwa Captain** (NIN, permit class, stage, plate, helmet ID, at
least two emergency contacts), then photograph their **driving licence**, **National ID**
and their **vehicle outside and inside**. Photos go to the private `captain-docs` bucket:
only that captain and Host admins can open them. They show as **Awaiting KYC** in Oriwa
Host → Captains; tap **View documents**, check them, then **Approve** (the database
refuses approval until all four photos are in) and **Add float** (e.g. UGX 5,000 paid in
cash at the office) so they can take cash rides. Captains must pass the daily safety
check before they can go online — the database enforces it.

### 4. Mobile money
**Manual (default, no gateway).** Oriwa Host → **Payments** → tap *Oriwa's mobile money
numbers* and enter Oriwa's MTN and/or Airtel number and the registered name. Captains
(top-ups) and passengers (mobile-money fares) then see that number, send the money from
their own phone, and type the transaction ID from their SMS. Each deposit waits in
Host → Payments: check the SMS on the Oriwa phone, then **Confirm** (float credited,
captain goes online automatically / fare marked paid) or **Reject**. A transaction ID
can only be used once.

**Automatic, straight from MTN and Airtel (`direct`).** The payer types their number,
the app picks MTN or Airtel from it (077/078/076 → MTN, 070/074/075 → Airtel) and a
PIN prompt pops up on their phone — no codes to dial. The app waits and confirms by
itself (`momo-status` asks the network; nothing is credited on a callback alone).
Add these in Supabase → **Edge Functions → Secrets** (leave a network out to keep it off),
then set Host → Payments → Mode to `direct`:

| Secret | Value |
|---|---|
| `MTN_ENV` | `sandbox` to test, `mtnuganda` when live |
| `MTN_COLLECTION_KEY` | Collection subscription key (MTN MoMo developer / partner portal) |
| `MTN_API_USER`, `MTN_API_KEY` | API user and key for that subscription |
| `AIRTEL_ENV` | `uat` to test, `live` when live |
| `AIRTEL_CLIENT_ID`, `AIRTEL_CLIENT_SECRET` | from the Airtel Africa developer portal (Collection API) |

In the Airtel portal set the callback URL to
`https://gwjjqlltsbmsoyxjanvb.supabase.co/functions/v1/momo-status`. MTN's callback is sent
automatically with each request.

**Automatic through Flutterwave.** Switch Host → Payments → Mode to `flutterwave`, then:

1. Flutterwave dashboard → Settings → API keys → copy the **Secret key**.
2. Flutterwave → Settings → Webhooks: URL
   `https://gwjjqlltsbmsoyxjanvb.supabase.co/functions/v1/payment-webhook`,
   and choose a **Secret hash**.
3. Supabase → **Edge Functions → Secrets**: add `FLW_SECRET_KEY` and `FLW_WEBHOOK_HASH`.

For a dry run without real money, add the secret `PAYMENTS_MODE=simulate`: every
top-up and fare payment confirms instantly. **Delete it before launch** — while it is
set, anyone can add float for free.

### 5. Build the apps
The apps already point at this project, so nothing needs configuring: run the
**Build Oriwa APKs** workflow (see `INSTALL-APKS.md`).

### 6. Optional: deploy database changes from GitHub
`.github/workflows/supabase.yml` tests every change to `supabase/` (213 checks) and,
on `main`, deploys it — once you add repository secrets `SUPABASE_ACCESS_TOKEN`
and `SUPABASE_DB_PASSWORD` and the variable `SUPABASE_PROJECT_REF` =
`gwjjqlltsbmsoyxjanvb`. The migration files are named to match the versions already
applied, so the first deploy only applies new changes.

## The rules in the database

| Rule | Value | Where |
|---|---|---|
| Boda fare | base 1,500 + 600/km + 80/min, minimum 2,000 | `rates` (Host can edit) |
| Car fare | base 3,000 + 1,200/km + 150/min, minimum 4,000 | `rates` |
| Surge | `1 + 0.5 × max(0, open ÷ available − 1)`, capped at 2×; Host can force it | `internal.compute_surge` |
| Matching | **balanced** (default): free captains within 4 km, nearest 500 m band first, then whoever waited longest in that band. Host can switch to *nearest* or *waiting* | `internal.build_queue`, `admin_set_dispatch` |
| Offers | one at a time, **30 seconds** (Host-adjustable 10–120); a captain holds one offer and one trip at a time; declining or letting it expire sends them to the back | `internal.offer_next`, cron |
| Contact | after acceptance rider and captain see each other's phone and can chat; chat closes when the trip ends | `trip_contact`, `send_trip_message` |
| Host allocation | Host can allocate or re-allocate any free verified captain to a waiting or accepted passenger | `admin_assign_trip` |
| Oriwa Special | vehicle classes (Premium, Van, Small truck, Big truck) with Host rates; captains apply, Host approves + grades 1–5; riders see the car (outside/inside photos) and may choose the captain | `vehicle_classes`, `class_captains`, `request_trip(p_vehicle_class, p_preferred_captain)` |
| Places | named pickup/drop-off points managed by Host (Kizinda, KIU, hotels…) | `places`, `admin_save_place` |
| Stages | boda stages / parks managed by Host; captains pick theirs; riders see it on the captain card | `stages`, `admin_save_stage`, `captain_set_stage` |
| Verified tick & badges | tick when KYC is approved (`captains.verified_at`), trip count kept by a trigger (`completed_trips`), Top rated at ★4.8 over 20+ trips | `captains`, `class_captains`, `admin_snapshot` |
| Open board | requests nobody accepts stay open; any idle captain can pick them from anywhere; re-offered when a captain frees up; closed after 10 minutes | `captain_open_trips`, `claim_trip`, cron |
| Documents | everyone: profile photo (Host + captain only), driving licence, National ID; car/truck drivers also vehicle outside + inside | `internal.required_documents`, `admin_set_kyc` |
| Archive & deletion | Host clears finished trips into `trip_archive` (+ CSV in `trip-backups`); deleting a rider/captain archives their trips and logs the profile in `deleted_profiles` | `admin_archive_trips`, `admin_delete_rider`, `admin_delete_captain` |
| Floats | boda riders need UGX 1,000, car/truck drivers UGX 5,000 to go online and take cash trips; a top-up that reaches it puts a ready captain online automatically | `min_online_*`, `cash_min_*`, `internal.auto_online` |
| Estimated vs final fare | the booking price is an estimate; on completion the Captain app sends the drop-off GPS point and the final fare is priced from pickup to that point (same rates, surge and class). The rider pays the final fare (mobile money only after completion) | `advance_trip(p_lat, p_lng)`, `internal.final_fare` |
| Commission | 12% of the final fare, rounded to UGX 100 | `settings.commission` |
| Settlement | cash → commission off the float; cashless → float + fare − commission | `advance_trip` |
| Going online | KYC approved + today's safety check + location | `captain_set_status` |
| Services | Host switches boda / car on or off; riders see "Currently unavailable" | `rates.enabled`, `admin_set_service` |
| Parcel delivery | by boda, recipient name + phone required, optional Host delivery fee | `request_trip(p_kind => 'delivery')` |
| Scheduled trips | 20 min – 7 days ahead, no surge, max 3 per rider; dispatch starts 10 min before pickup | `scheduled_for`, cron |
| Promo codes | % or UGX off, optional cap / service / total uses / per-rider limit / expiry; Oriwa funds the discount (cash: credited to the captain's float) | `promos`, `check_promo`, `advance_trip` |
| Banners | Host messages for riders, captains or both | `announcements`, `app_config` |
| Help requests | from Rides and Captain; Host replies in-app | `support_tickets`, `submit_ticket`, `admin_reply_ticket` |
| Rider suspension | blocks new requests and cancels upcoming bookings | `admin_set_rider_blocked` |

## Testing the database yourself

Any PostgreSQL 16+ works (`supabase/tests/local_shim.sql` stands in for Supabase's
auth layer):

```bash
createdb oriwa
psql -d oriwa -f supabase/tests/local_shim.sql
for f in $(ls supabase/migrations/*.sql | grep -v _oriwa_cron.sql); do psql -d oriwa -f "$f"; done
psql -v ON_ERROR_STOP=1 -d oriwa -f supabase/tests/smoke.sql
```

It plays out riders, captains and an admin and checks 213 rules: documents, dispatch modes, 30-second offers, chat and contact, Host allocation, Oriwa Special, waiting-longest matching, the open board, services, promos, bookings, deliveries, support, the cash
threshold, surge, settlement, offer expiry, privacy, admin-only actions, payment
idempotency and manual mobile-money deposits.

## About `oriwa-host/`
The Node.js server from earlier is kept as a reference engine and for offline
experiments. The apps no longer use it — Supabase is the production backend.
