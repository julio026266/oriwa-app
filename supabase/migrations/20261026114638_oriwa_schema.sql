-- Oriwa on Supabase — 1/4: schema, row-level security, realtime.
-- Launch market: Bushenyi–Ishaka. All money is UGX (integers).
--
-- Security model: clients (Oriwa Rides / Captain / Host apps) can only READ
-- rows they are entitled to. Every WRITE goes through SECURITY DEFINER
-- functions in migration 2, so the Host stays the single authority over
-- dispatch, rates, surge and settlement.

-- ---------- types ----------
create type public.product        as enum ('boda', 'car');
create type public.trip_status    as enum ('requested','dispatching','accepted','arrived','in_progress','completed','cancelled','no_captains');
create type public.payment_method as enum ('cash','momo','airtel','wallet');
create type public.captain_status as enum ('offline','online','on_trip');
create type public.kyc_status     as enum ('pending','approved','rejected');

-- Internal helpers live outside the API-exposed `public` schema.
create schema if not exists internal;
revoke all on schema internal from public;

-- ---------- people ----------
create table public.admins (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table public.riders (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null unique references auth.users(id) on delete cascade,
  name       text not null,
  phone      text,
  created_at timestamptz not null default now()
);

-- Public captain profile + live state (what a matched rider may see).
create table public.captains (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null unique references auth.users(id) on delete cascade,
  name       text not null,
  product    public.product not null default 'boda',
  plate      text,
  helmet     text,
  kyc        public.kyc_status not null default 'pending',
  status     public.captain_status not null default 'offline',
  lat        double precision,
  lng        double precision,
  rating     numeric(2,1) not null default 5.0,
  updated_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);
create index captains_status_product_idx on public.captains (status, product);
create index captains_latlng_idx on public.captains (lat, lng);

-- Private captain data (KYC documents, phone, wallet): self + Host only.
create table public.captain_private (
  captain_id         uuid primary key references public.captains(id) on delete cascade,
  phone              text,
  nin                text,            -- National ID number
  permit_class       text,            -- driving permit class (A for boda)
  stage              text,            -- stage / park registration
  emergency_contacts jsonb not null default '[]',
  wallet             integer not null default 0,   -- float in UGX
  safety_checked_at  timestamptz,
  updated_at         timestamptz not null default now()
);

-- ---------- Host-controlled configuration ----------
create table public.rates (
  product    public.product primary key,
  base       integer not null,
  per_km     integer not null,
  per_min    integer not null,
  min_fare   integer not null,
  updated_at timestamptz not null default now()
);

create table public.settings (
  id              integer primary key default 1 check (id = 1),
  market          text not null default 'Bushenyi–Ishaka',
  manual_surge    numeric(3,1),                    -- null = demand-based
  surge_max       numeric(3,1) not null default 2.0,
  commission      numeric(4,3) not null default 0.12,
  wallet_min_cash integer not null default 5000,
  search_radius_m integer not null default 4000,
  offer_ttl_s     integer not null default 12,
  avg_kmh         numeric not null default 24,
  road_factor     numeric not null default 1.3,
  require_kyc     boolean not null default true,
  updated_at      timestamptz not null default now()
);

create table public.zones (
  id       text primary key,
  name     text not null,
  lat      double precision not null,
  lng      double precision not null,
  radius_m integer not null
);

-- ---------- trips ----------
create table public.trips (
  id                uuid primary key default gen_random_uuid(),
  rider_id          uuid not null references public.riders(id),
  rider_name        text not null,
  captain_id        uuid references public.captains(id),
  product           public.product not null,
  status            public.trip_status not null default 'requested',
  payment_method    public.payment_method not null default 'cash',
  payment_status    text not null default 'unpaid' check (payment_status in ('unpaid','pending','paid')),
  surge             numeric(3,1) not null default 1.0,
  zone              text,
  pickup_lat        double precision not null,
  pickup_lng        double precision not null,
  pickup_label      text,
  dropoff_lat       double precision not null,
  dropoff_lng       double precision not null,
  dropoff_label     text,
  distance_m        integer not null,
  duration_s        integer not null,
  fare              integer not null,
  commission        integer not null default 0,
  offer_queue       uuid[] not null default '{}',
  offer_idx         integer not null default -1,
  offer_captain_id  uuid references public.captains(id),
  offer_expires_at  timestamptz,
  rider_rating      integer check (rider_rating between 1 and 5),
  cancel_reason     text,
  requested_at      timestamptz not null default now(),
  accepted_at       timestamptz,
  started_at        timestamptz,
  completed_at      timestamptz,
  updated_at        timestamptz not null default now()
);
create index trips_status_idx  on public.trips (status);
create index trips_rider_idx   on public.trips (rider_id);
create index trips_captain_idx on public.trips (captain_id);
create index trips_offer_idx   on public.trips (offer_captain_id);

-- ---------- money ----------
create table public.payments (
  id         uuid primary key default gen_random_uuid(),
  tx_ref     text not null unique,
  provider   text not null,                      -- 'flutterwave' | 'simulate' | 'momo'
  purpose    text not null check (purpose in ('topup','fare')),
  captain_id uuid references public.captains(id),
  trip_id    uuid references public.trips(id),
  phone      text,
  network    text,                               -- 'MTN' | 'AIRTEL'
  amount     integer not null check (amount > 0),
  status     text not null default 'pending' check (status in ('pending','successful','failed')),
  raw        jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.wallet_ledger (
  id            bigserial primary key,
  captain_id    uuid not null references public.captains(id),
  trip_id       uuid references public.trips(id),
  payment_id    uuid references public.payments(id),
  amount        integer not null,                -- signed UGX
  kind          text not null check (kind in ('commission','earning','topup','payout','adjustment')),
  balance_after integer not null,
  note          text,
  created_at    timestamptz not null default now()
);
create index wallet_ledger_captain_idx on public.wallet_ledger (captain_id, created_at desc);

-- ---------- identity helpers (used by policies) ----------
create function internal.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = auth.uid())
$$;

create function internal.my_rider_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.riders where user_id = auth.uid()
$$;

create function internal.my_captain_id() returns uuid
language sql stable security definer set search_path = '' as $$
  select id from public.captains where user_id = auth.uid()
$$;

-- A rider may see a captain only while that captain is on (or just finished) their trip.
create function internal.rider_can_see_captain(p_captain uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.trips t
    where t.captain_id = p_captain
      and t.rider_id = internal.my_rider_id()
      and t.status in ('accepted','arrived','in_progress','completed')
  )
$$;

grant usage on schema internal to authenticated, service_role;
grant execute on function internal.is_admin(), internal.my_rider_id(),
  internal.my_captain_id(), internal.rider_can_see_captain(uuid) to authenticated, service_role;

-- ---------- row-level security ----------
alter table public.admins          enable row level security;
alter table public.riders          enable row level security;
alter table public.captains        enable row level security;
alter table public.captain_private enable row level security;
alter table public.rates           enable row level security;
alter table public.settings        enable row level security;
alter table public.zones           enable row level security;
alter table public.trips           enable row level security;
alter table public.payments        enable row level security;
alter table public.wallet_ledger   enable row level security;

create policy "admins: self or admin" on public.admins
  for select to authenticated using (user_id = auth.uid() or internal.is_admin());

create policy "riders: self or admin" on public.riders
  for select to authenticated using (user_id = auth.uid() or internal.is_admin());

create policy "captains: self, admin, or matched rider" on public.captains
  for select to authenticated
  using (user_id = auth.uid() or internal.is_admin() or internal.rider_can_see_captain(id));

create policy "captain_private: self or admin" on public.captain_private
  for select to authenticated
  using (captain_id = internal.my_captain_id() or internal.is_admin());

create policy "rates: readable" on public.rates    for select to authenticated using (true);
create policy "settings: readable" on public.settings for select to authenticated using (true);
create policy "zones: readable" on public.zones    for select to authenticated using (true);

create policy "trips: rider, assigned/offered captain, or admin" on public.trips
  for select to authenticated
  using (
    rider_id = internal.my_rider_id()
    or captain_id = internal.my_captain_id()
    or offer_captain_id = internal.my_captain_id()
    or internal.is_admin()
  );

create policy "payments: own captain or admin" on public.payments
  for select to authenticated
  using (captain_id = internal.my_captain_id() or internal.is_admin());

create policy "wallet_ledger: own captain or admin" on public.wallet_ledger
  for select to authenticated
  using (captain_id = internal.my_captain_id() or internal.is_admin());

-- No insert/update/delete policies: clients cannot write tables directly.

-- ---------- realtime (live trip updates, offers, captain location, wallet) ----------
alter publication supabase_realtime add table public.trips, public.captains, public.captain_private;
