-- Oriwa on Supabase — 7: the service layer, run from Oriwa Host.
--
-- Services:   Host switches each service on/off and names it; riders see every
--             service with its upfront price, or "Currently unavailable".
-- Deliveries: parcels go by boda with a recipient name + phone; Host sets an
--             optional delivery fee and can pause deliveries.
-- Scheduled:  riders book 20 min – 7 days ahead (no surge); the trip starts
--             dispatching settings.schedule_lead_min (10) minutes before pickup.
--             Status 'requested' + scheduled_for = an upcoming booking.
-- Promos:     Host-created codes (percent or flat UGX, caps, limits, expiry).
--             The rider pays fare − discount; Oriwa funds the discount, so the
--             captain's earnings never drop (cash: discount credited to float).
-- Announcements: Host banners for riders, captains or everyone.
-- Support:    "Help" tickets from Rides and Captain; Host replies in-app.
-- Riders:     Host can suspend a rider (blocks new requests, cancels bookings).

-- ---------- columns & settings ----------
alter table public.rates
  add column if not exists enabled boolean not null default true,
  add column if not exists label   text,
  add column if not exists tagline text;
update public.rates set
  label   = coalesce(label,   case product when 'boda' then 'Oriwa Boda' else 'Oriwa Car' end),
  tagline = coalesce(tagline, case product when 'boda' then 'Quick and affordable around town'
                                           else 'Comfortable rides for up to 4 people' end);

alter table public.settings
  add column if not exists deliveries_enabled boolean not null default true,
  add column if not exists scheduling_enabled boolean not null default true,
  add column if not exists schedule_lead_min  integer not null default 10,
  add column if not exists delivery_fee       integer not null default 0 check (delivery_fee >= 0),
  add column if not exists support_phone      text;

alter table public.riders
  add column if not exists blocked        boolean not null default false,
  add column if not exists blocked_reason text;

alter table public.trips
  add column if not exists kind            text not null default 'ride' check (kind in ('ride','delivery')),
  add column if not exists recipient_name  text,
  add column if not exists recipient_phone text,
  add column if not exists parcel_note     text,
  add column if not exists scheduled_for   timestamptz,
  add column if not exists promo_code      text,
  add column if not exists discount        integer not null default 0 check (discount >= 0);
create index if not exists trips_scheduled_idx on public.trips (scheduled_for) where status = 'requested';

alter table public.wallet_ledger drop constraint if exists wallet_ledger_kind_check;
alter table public.wallet_ledger add constraint wallet_ledger_kind_check
  check (kind in ('commission','earning','topup','payout','adjustment','promo'));

-- ---------- promo codes ----------
create table if not exists public.promos (
  code         text primary key check (code ~ '^[A-Z0-9]{3,20}$'),
  description  text,
  kind         text not null check (kind in ('percent','flat')),
  value        integer not null check (value > 0),
  max_discount integer check (max_discount > 0),
  product      public.product,                 -- null = any service
  max_uses     integer check (max_uses > 0),   -- null = unlimited
  per_rider    integer not null default 1 check (per_rider > 0),
  active       boolean not null default true,
  expires_at   timestamptz,
  created_at   timestamptz not null default now(),
  check (kind <> 'percent' or value <= 100)
);
create table if not exists public.promo_redemptions (
  id         bigserial primary key,
  code       text not null references public.promos(code) on delete cascade,
  rider_id   uuid not null references public.riders(id) on delete cascade,
  trip_id    uuid not null unique references public.trips(id) on delete cascade,
  discount   integer not null,
  created_at timestamptz not null default now()
);
create index if not exists promo_redemptions_code_idx  on public.promo_redemptions (code);
create index if not exists promo_redemptions_rider_idx on public.promo_redemptions (rider_id);

-- ---------- announcements ----------
create table if not exists public.announcements (
  id         uuid primary key default gen_random_uuid(),
  title      text not null,
  body       text,
  audience   text not null default 'all' check (audience in ('all','riders','captains')),
  active     boolean not null default true,
  starts_at  timestamptz not null default now(),
  ends_at    timestamptz,
  created_at timestamptz not null default now()
);

-- ---------- support ----------
create table if not exists public.support_tickets (
  id         uuid primary key default gen_random_uuid(),
  user_id    uuid not null references auth.users(id) on delete cascade,
  app        text not null check (app in ('rides','captain')),
  name       text,
  contact    text,
  trip_id    uuid references public.trips(id) on delete set null,
  subject    text not null,
  body       text not null,
  status     text not null default 'open' check (status in ('open','answered','closed')),
  reply      text,
  replied_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists support_tickets_user_idx   on public.support_tickets (user_id, created_at desc);
create index if not exists support_tickets_trip_idx   on public.support_tickets (trip_id);
create index if not exists support_tickets_status_idx on public.support_tickets (status, created_at desc);

-- ---------- row-level security ----------
alter table public.promos            enable row level security;
alter table public.promo_redemptions enable row level security;
alter table public.announcements     enable row level security;
alter table public.support_tickets   enable row level security;

-- Codes stay secret: riders check one code at a time through check_promo().
create policy "promos: admin" on public.promos
  for select to authenticated using ((select internal.is_admin()));
create policy "promo_redemptions: own rider or admin" on public.promo_redemptions
  for select to authenticated
  using (rider_id = (select internal.my_rider_id()) or (select internal.is_admin()));
create policy "announcements: live ones, or admin" on public.announcements
  for select to authenticated
  using ((active and starts_at <= now() and (ends_at is null or ends_at > now())) or (select internal.is_admin()));
create policy "support_tickets: own or admin" on public.support_tickets
  for select to authenticated
  using (user_id = (select auth.uid()) or (select internal.is_admin()));

-- ---------- helpers ----------
-- Discount for a code, or a readable error. Counts finished redemptions plus
-- live trips already carrying the code, so a code can't be stacked.
create or replace function internal.promo_discount(p_code text, p_rider uuid, p_product public.product, p_fare integer)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare p public.promos; used integer; mine integer; d integer;
begin
  select * into p from public.promos where code = upper(trim(p_code));
  if p.code is null or not p.active or (p.expires_at is not null and p.expires_at < now()) then
    raise exception 'This promo code is not valid';
  end if;
  if p.product is not null and p.product <> p_product then
    raise exception 'This promo code is only for % rides', p.product;
  end if;
  select count(*) filter (where true), count(*) filter (where x.rider_id = p_rider) into used, mine from (
    select r.rider_id from public.promo_redemptions r where r.code = p.code
    union all
    select t.rider_id from public.trips t where t.promo_code = p.code
      and t.status in ('requested','dispatching','accepted','arrived','in_progress')) x;
  if p.max_uses is not null and used >= p.max_uses then raise exception 'This promo code has been fully used'; end if;
  if mine >= p.per_rider then raise exception 'You have already used this promo code'; end if;
  d := case when p.kind = 'percent' then (floor(p_fare * p.value / 100.0 / 100) * 100)::integer else p.value end;
  if p.max_discount is not null then d := least(d, p.max_discount); end if;
  return greatest(0, least(d, p_fare));
end $$;

-- Demand surge now counts only requests being dispatched (not future bookings).
create or replace function internal.compute_surge(p_product public.product) returns numeric
language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings(); avail integer; open_n integer;
begin
  if s.manual_surge is not null then
    return least(s.surge_max, greatest(1.0, s.manual_surge));
  end if;
  select count(*) into avail from public.captains where status = 'online' and product = p_product;
  select count(*) + 1 into open_n from public.trips where status = 'dispatching';
  if avail = 0 then return s.surge_max; end if;
  return least(s.surge_max, greatest(1.0, round(1 + 0.5 * greatest(0, open_n::numeric / avail - 1), 1)));
end $$;

-- Every 5 s (cron): 0) start scheduled trips that are due, 1) rotate expired
-- offers, 2) re-offer or close open requests.
create or replace function internal.expire_offers() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; s public.settings := internal.settings(); q uuid[];
begin
  for r in select id from public.trips
           where status = 'requested' and scheduled_for is not null
             and scheduled_for <= now() + make_interval(mins => s.schedule_lead_min)
           for update skip locked
  loop
    update public.trips set status = 'dispatching', requested_at = now(), updated_at = now() where id = r.id;
    q := internal.build_queue(r.id);
    if coalesce(array_length(q, 1), 0) > 0 then
      update public.trips set offer_queue = q, offer_idx = -1 where id = r.id;
      perform internal.offer_next(r.id);
    end if;
    n := n + 1;
  end loop;

  for r in select id, offer_captain_id from public.trips
           where status = 'dispatching' and offer_captain_id is not null and offer_expires_at < now()
           for update skip locked
  loop
    update public.trips set passed_by = array_append(passed_by, r.offer_captain_id) where id = r.id;
    update public.captains set available_since = now() where id = r.offer_captain_id and status = 'online';
    perform internal.offer_next(r.id);
    n := n + 1;
  end loop;

  for r in select id, requested_at from public.trips
           where status = 'dispatching' and offer_captain_id is null
           for update skip locked
  loop
    if r.requested_at < now() - make_interval(secs => s.open_trip_ttl_s) then
      update public.trips set status = 'no_captains', updated_at = now() where id = r.id;
      n := n + 1;
    else
      q := internal.build_queue(r.id);
      if coalesce(array_length(q, 1), 0) > 0 then
        update public.trips set offer_queue = q, offer_idx = -1 where id = r.id;
        perform internal.offer_next(r.id);
        n := n + 1;
      end if;
    end if;
  end loop;
  return n;
end $$;

-- ---------- Oriwa Rides ----------
-- What the rider app needs on its home screen.
create or replace function public.app_config(p_app text default 'rides')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return jsonb_build_object(
    'market', s.market,
    'deliveries_enabled', s.deliveries_enabled,
    'scheduling_enabled', s.scheduling_enabled,
    'delivery_fee', s.delivery_fee,
    'support_phone', s.support_phone,
    'services', (select coalesce(jsonb_agg(jsonb_build_object(
        'product', r.product, 'label', coalesce(r.label, r.product::text), 'tagline', r.tagline,
        'enabled', r.enabled) order by r.product), '[]') from public.rates r),
    'announcements', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'title', a.title, 'body', a.body) order by a.starts_at desc), '[]')
      from public.announcements a
      where a.active and a.starts_at <= now() and (a.ends_at is null or a.ends_at > now())
        and a.audience in ('all', case when p_app = 'captain' then 'captains' else 'riders' end)));
end $$;

-- Upfront price for every service (SafeBoda-style list, but a fixed price, not a range).
create or replace function public.quote_all(p_pickup_lat float8, p_pickup_lng float8,
  p_dropoff_lat float8, p_dropoff_lng float8, p_kind text default 'ride', p_scheduled boolean default false)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e record; s public.settings := internal.settings();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  e := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  return (select coalesce(jsonb_agg(x order by x ->> 'product'), '[]') from (
    select jsonb_build_object(
      'product', r.product, 'label', coalesce(r.label, r.product::text), 'tagline', r.tagline,
      'enabled', r.enabled and (p_kind <> 'delivery' or (r.product = 'boda' and s.deliveries_enabled)),
      'distance_m', e.distance_m, 'duration_s', e.duration_s,
      'surge', case when p_scheduled then 1.0 else internal.compute_surge(r.product) end,
      'zone', internal.zone_for(p_pickup_lat, p_pickup_lng),
      'fare', internal.fare(r.product, e.distance_m, e.duration_s,
                case when p_scheduled then 1.0 else internal.compute_surge(r.product) end)
              + case when p_kind = 'delivery' then s.delivery_fee else 0 end) as x
    from public.rates r) q);
end $$;

create or replace function public.check_promo(p_code text, p_product public.product, p_fare integer)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); d integer; p public.promos;
begin
  d := internal.promo_discount(p_code, rid, p_product, greatest(coalesce(p_fare, 0), 0));
  select * into p from public.promos where code = upper(trim(p_code));
  return jsonb_build_object('code', p.code, 'discount', d, 'description', p.description);
end $$;

drop function if exists public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method);
create function public.request_trip(
  p_product public.product,
  p_pickup_lat float8, p_pickup_lng float8, p_pickup_label text,
  p_dropoff_lat float8, p_dropoff_lng float8, p_dropoff_label text,
  p_payment_method public.payment_method default 'cash',
  p_kind text default 'ride',
  p_recipient_name text default null, p_recipient_phone text default null, p_parcel_note text default null,
  p_scheduled_for timestamptz default null,
  p_promo text default null)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); r public.riders; rt public.rates; s public.settings := internal.settings();
        e record; sg numeric; v_fare integer; disc integer := 0; t public.trips; q uuid[];
begin
  select * into r from public.riders where id = rid;
  if r.blocked then
    raise exception 'Your Oriwa Rides account is suspended. Contact Oriwa support.';
  end if;
  select * into rt from public.rates where product = p_product;
  if not rt.enabled then raise exception '% is currently unavailable', coalesce(rt.label, p_product::text); end if;

  if coalesce(p_kind, 'ride') not in ('ride','delivery') then raise exception 'Unknown request type %', p_kind; end if;
  if p_kind = 'delivery' then
    if not s.deliveries_enabled then raise exception 'Deliveries are currently unavailable'; end if;
    if p_product <> 'boda' then raise exception 'Deliveries go by boda'; end if;
    if coalesce(trim(p_recipient_name), '') = '' or coalesce(trim(p_recipient_phone), '') = '' then
      raise exception 'Add the recipient''s name and phone number';
    end if;
  end if;

  if p_scheduled_for is not null then
    if not s.scheduling_enabled then raise exception 'Scheduled trips are currently unavailable'; end if;
    if p_scheduled_for < now() + interval '20 minutes' then
      raise exception 'Schedule at least 20 minutes ahead, or book now';
    end if;
    if p_scheduled_for > now() + interval '7 days' then raise exception 'You can schedule up to 7 days ahead'; end if;
    if (select count(*) from public.trips where rider_id = rid and status = 'requested') >= 3 then
      raise exception 'You can have up to 3 scheduled trips';
    end if;
    sg := 1.0;                                   -- no surge on bookings
  else
    if exists (select 1 from public.trips where rider_id = rid
               and status in ('dispatching','accepted','arrived','in_progress')) then
      raise exception 'You already have an active trip';
    end if;
    sg := internal.compute_surge(p_product);
  end if;

  e := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  v_fare := internal.fare(p_product, e.distance_m, e.duration_s, sg)
          + case when p_kind = 'delivery' then s.delivery_fee else 0 end;
  if nullif(trim(coalesce(p_promo, '')), '') is not null then
    disc := internal.promo_discount(p_promo, rid, p_product, v_fare);
  end if;

  insert into public.trips (rider_id, rider_name, product, status, payment_method, payment_status, surge, zone,
    pickup_lat, pickup_lng, pickup_label, dropoff_lat, dropoff_lng, dropoff_label,
    distance_m, duration_s, fare, kind, recipient_name, recipient_phone, parcel_note,
    scheduled_for, promo_code, discount)
  values (rid, r.name, p_product,
    case when p_scheduled_for is null then 'dispatching'::public.trip_status else 'requested'::public.trip_status end,
    p_payment_method,
    case when p_payment_method <> 'cash' and disc >= v_fare then 'paid' else 'unpaid' end,
    sg, internal.zone_for(p_pickup_lat, p_pickup_lng),
    p_pickup_lat, p_pickup_lng, p_pickup_label, p_dropoff_lat, p_dropoff_lng, p_dropoff_label,
    e.distance_m, e.duration_s, v_fare, coalesce(p_kind, 'ride'),
    nullif(trim(p_recipient_name), ''), nullif(trim(p_recipient_phone), ''), nullif(trim(p_parcel_note), ''),
    p_scheduled_for, case when disc > 0 then upper(trim(p_promo)) end, disc)
  returning * into t;

  if p_scheduled_for is null then
    q := internal.build_queue(t.id);
    if coalesce(array_length(q, 1), 0) > 0 then
      update public.trips set offer_queue = q where id = t.id;
      perform internal.offer_next(t.id);
    end if;                                     -- else: stays open on the board
  end if;
  select * into t from public.trips where id = t.id;
  return t;
end $$;

-- Completion settles promos too: Oriwa funds the discount.
create or replace function public.advance_trip(p_trip uuid, p_next public.trip_status)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips; expected public.trip_status; comm integer;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.id is null or t.captain_id is distinct from cid then raise exception 'Not your trip'; end if;
  expected := case t.status when 'accepted' then 'arrived'::public.trip_status
                            when 'arrived' then 'in_progress'::public.trip_status
                            when 'in_progress' then 'completed'::public.trip_status end;
  if expected is null or p_next is distinct from expected then
    raise exception 'Cannot move a trip from % to %', t.status, p_next;
  end if;

  if p_next = 'arrived' then
    update public.trips set status = 'arrived', updated_at = now() where id = p_trip;
  elsif p_next = 'in_progress' then
    update public.trips set status = 'in_progress', started_at = now(), updated_at = now() where id = p_trip;
  else
    comm := internal.commission_on(t.fare);
    update public.trips set status = 'completed', completed_at = now(), commission = comm,
      payment_status = case when t.payment_method = 'cash' then 'paid' else t.payment_status end,
      updated_at = now()
    where id = p_trip;
    if t.payment_method = 'cash' then
      perform internal.wallet_move(cid, -comm, 'commission', p_trip, null, 'Commission on cash trip');
      if t.discount > 0 then
        perform internal.wallet_move(cid, t.discount, 'promo', p_trip, null,
          'Promo ' || coalesce(t.promo_code, '') || ' paid by Oriwa');
      end if;
    else
      perform internal.wallet_move(cid, t.fare - comm, 'earning', p_trip, null, 'Cashless trip earnings');
    end if;
    if t.promo_code is not null and t.discount > 0 then
      insert into public.promo_redemptions (code, rider_id, trip_id, discount)
      values (t.promo_code, t.rider_id, t.id, t.discount) on conflict (trip_id) do nothing;
    end if;
    update public.captains set status = 'online', available_since = now(), updated_at = now()
    where id = cid and status = 'on_trip';
  end if;
  select * into t from public.trips where id = p_trip;
  return t;
end $$;

-- ---------- Oriwa Captain: the open board shows deliveries too ----------
drop function if exists public.captain_open_trips();
create function public.captain_open_trips()
returns table (id uuid, product public.product, payment_method public.payment_method, fare integer,
               distance_m integer, pickup_label text, dropoff_label text, zone text,
               waiting_s integer, away_m integer, kind text)
language plpgsql stable security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); c public.captains; s public.settings := internal.settings();
begin
  select * into c from public.captains where captains.id = cid;
  if s.require_kyc and c.kyc <> 'approved' then
    raise exception 'Your account is waiting for verification by Oriwa Host';
  end if;
  return query
    select t.id, t.product, t.payment_method, t.fare, t.distance_m, t.pickup_label, t.dropoff_label, t.zone,
           extract(epoch from now() - t.requested_at)::integer,
           case when c.lat is null then null
                else round(internal.haversine_m(c.lat, c.lng, t.pickup_lat, t.pickup_lng))::integer end,
           t.kind
    from public.trips t
    where t.status = 'dispatching' and t.offer_captain_id is null and t.product = c.product
      and t.requested_at >= now() - make_interval(secs => s.open_trip_ttl_s)
    order by 10 nulls last, t.requested_at;
end $$;

-- ---------- support (Rides + Captain) ----------
create or replace function public.submit_ticket(p_app text, p_subject text, p_body text, p_trip uuid default null)
returns public.support_tickets language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); nm text; ct text; tk public.support_tickets;
begin
  if uid is null then raise exception 'Sign in first'; end if;
  if p_app not in ('rides','captain') then raise exception 'Unknown app'; end if;
  if coalesce(trim(p_subject), '') = '' or coalesce(trim(p_body), '') = '' then
    raise exception 'Add a subject and describe the problem';
  end if;
  if length(p_body) > 2000 then raise exception 'Keep the message under 2,000 characters'; end if;
  if (select count(*) from public.support_tickets where user_id = uid and status = 'open') >= 5 then
    raise exception 'You have 5 open requests. Oriwa will reply soon.';
  end if;
  if p_trip is not null and not exists (select 1 from public.trips t where t.id = p_trip
      and (t.rider_id = internal.my_rider_id() or t.captain_id = internal.my_captain_id())) then
    raise exception 'Not your trip';
  end if;
  if p_app = 'captain' then
    select c.name, cp.phone into nm, ct from public.captains c
      join public.captain_private cp on cp.captain_id = c.id where c.user_id = uid;
  else
    select r.name, r.phone into nm, ct from public.riders r where r.user_id = uid;
  end if;
  insert into public.support_tickets (user_id, app, name, contact, trip_id, subject, body)
  values (uid, p_app, nm, coalesce(ct, (select email from auth.users where id = uid)), p_trip,
          trim(p_subject), trim(p_body))
  returning * into tk;
  return tk;
end $$;

create or replace function public.close_ticket(p_ticket uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.support_tickets set status = 'closed', updated_at = now()
  where id = p_ticket and (user_id = auth.uid() or internal.is_admin());
  if not found then raise exception 'Request not found'; end if;
end $$;

-- ---------- Oriwa Host ----------
create or replace function public.admin_set_service(p_product public.product, p_enabled boolean,
  p_label text default null, p_tagline text default null)
returns public.rates language plpgsql security definer set search_path = '' as $$
declare r public.rates;
begin
  perform internal.require_admin();
  update public.rates set enabled = coalesce(p_enabled, enabled),
    label = coalesce(nullif(trim(p_label), ''), label), tagline = coalesce(p_tagline, tagline), updated_at = now()
  where product = p_product returning * into r;
  return r;
end $$;

create or replace function public.admin_set_options(p_deliveries_enabled boolean default null,
  p_scheduling_enabled boolean default null, p_delivery_fee integer default null, p_support_phone text default null)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if p_delivery_fee is not null and p_delivery_fee < 0 then raise exception 'Delivery fee cannot be negative'; end if;
  update public.settings set
    deliveries_enabled = coalesce(p_deliveries_enabled, deliveries_enabled),
    scheduling_enabled = coalesce(p_scheduling_enabled, scheduling_enabled),
    delivery_fee       = coalesce(p_delivery_fee, delivery_fee),
    support_phone      = case when p_support_phone is null then support_phone else nullif(trim(p_support_phone), '') end,
    updated_at = now()
  where id = 1 returning * into s;
  return s;
end $$;

create or replace function public.admin_save_promo(p_code text, p_kind text, p_value integer,
  p_description text default null, p_max_discount integer default null, p_product public.product default null,
  p_max_uses integer default null, p_per_rider integer default 1, p_expires_at timestamptz default null,
  p_active boolean default true)
returns public.promos language plpgsql security definer set search_path = '' as $$
declare p public.promos; c text := upper(trim(p_code));
begin
  perform internal.require_admin();
  if c !~ '^[A-Z0-9]{3,20}$' then raise exception 'Codes are 3–20 letters or numbers, e.g. ISHAKA20'; end if;
  if p_kind not in ('percent','flat') then raise exception 'Choose percent or flat'; end if;
  if p_value is null or p_value <= 0 or (p_kind = 'percent' and p_value > 100) then
    raise exception 'Enter a discount between 1 and 100 percent, or a positive UGX amount';
  end if;
  insert into public.promos (code, description, kind, value, max_discount, product, max_uses, per_rider, expires_at, active)
  values (c, nullif(trim(p_description), ''), p_kind, p_value, p_max_discount, p_product, p_max_uses,
          coalesce(p_per_rider, 1), p_expires_at, coalesce(p_active, true))
  on conflict (code) do update set description = excluded.description, kind = excluded.kind, value = excluded.value,
    max_discount = excluded.max_discount, product = excluded.product, max_uses = excluded.max_uses,
    per_rider = excluded.per_rider, expires_at = excluded.expires_at, active = excluded.active
  returning * into p;
  return p;
end $$;

create or replace function public.admin_set_promo_active(p_code text, p_active boolean)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform internal.require_admin();
  update public.promos set active = p_active where code = upper(trim(p_code));
  if not found then raise exception 'Promo code not found'; end if;
end $$;

create or replace function public.admin_save_announcement(p_id uuid, p_title text, p_body text,
  p_audience text default 'all', p_ends_at timestamptz default null, p_active boolean default true)
returns public.announcements language plpgsql security definer set search_path = '' as $$
declare a public.announcements;
begin
  perform internal.require_admin();
  if coalesce(trim(p_title), '') = '' then raise exception 'Add a title'; end if;
  if p_audience not in ('all','riders','captains') then raise exception 'Audience must be all, riders or captains'; end if;
  if p_id is null then
    insert into public.announcements (title, body, audience, ends_at, active)
    values (trim(p_title), nullif(trim(p_body), ''), p_audience, p_ends_at, coalesce(p_active, true))
    returning * into a;
  else
    update public.announcements set title = trim(p_title), body = nullif(trim(p_body), ''), audience = p_audience,
      ends_at = p_ends_at, active = coalesce(p_active, active)
    where id = p_id returning * into a;
    if a.id is null then raise exception 'Announcement not found'; end if;
  end if;
  return a;
end $$;

create or replace function public.admin_delete_announcement(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform internal.require_admin();
  delete from public.announcements where id = p_id;
end $$;

create or replace function public.admin_reply_ticket(p_ticket uuid, p_reply text, p_close boolean default false)
returns public.support_tickets language plpgsql security definer set search_path = '' as $$
declare tk public.support_tickets;
begin
  perform internal.require_admin();
  if coalesce(trim(p_reply), '') = '' then raise exception 'Write a reply'; end if;
  update public.support_tickets set reply = trim(p_reply), replied_at = now(),
    status = case when p_close then 'closed' else 'answered' end, updated_at = now()
  where id = p_ticket returning * into tk;
  if tk.id is null then raise exception 'Request not found'; end if;
  return tk;
end $$;

create or replace function public.admin_set_rider_blocked(p_rider uuid, p_blocked boolean, p_reason text default null)
returns public.riders language plpgsql security definer set search_path = '' as $$
declare r public.riders;
begin
  perform internal.require_admin();
  update public.riders set blocked = p_blocked, blocked_reason = case when p_blocked then nullif(trim(p_reason), '') end
  where id = p_rider returning * into r;
  if r.id is null then raise exception 'Rider not found'; end if;
  if p_blocked then        -- a suspended rider's future bookings are cancelled
    update public.trips set status = 'cancelled', cancel_reason = 'host:account suspended', updated_at = now()
    where rider_id = p_rider and status = 'requested';
  end if;
  return r;
end $$;

create or replace function public.admin_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
        today date := (now() at time zone 'Africa/Kampala')::date;
begin
  perform internal.require_admin();
  return jsonb_build_object(
    'market', s.market,
    'surge', jsonb_build_object('manual', s.manual_surge,
      'boda', internal.compute_surge('boda'), 'car', internal.compute_surge('car')),
    'rates', (select jsonb_agg(to_jsonb(r) order by r.product) from public.rates r),
    'options', jsonb_build_object('deliveries_enabled', s.deliveries_enabled,
      'scheduling_enabled', s.scheduling_enabled, 'delivery_fee', s.delivery_fee,
      'support_phone', s.support_phone, 'commission', s.commission, 'wallet_min_cash', s.wallet_min_cash),
    'stats', jsonb_build_object(
      'captains_on', (select count(*) from public.captains where status in ('online','on_trip')),
      'pending_kyc', (select count(*) from public.captains where kyc = 'pending'),
      'live_trips',  (select count(*) from public.trips where status in ('dispatching','accepted','arrived','in_progress')),
      'open_requests', (select count(*) from public.trips where status = 'dispatching' and offer_captain_id is null),
      'scheduled', (select count(*) from public.trips where status = 'requested'),
      'open_tickets', (select count(*) from public.support_tickets where status = 'open'),
      'riders', (select count(*) from public.riders),
      'completed_today', (select count(*) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = today),
      'commission_today', (select coalesce(sum(commission), 0) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = today),
      'promo_cost_today', (select coalesce(sum(discount), 0) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = today)),
    'captains', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'product', c.product, 'plate', c.plate, 'helmet', c.helmet,
        'kyc', c.kyc, 'status', c.status, 'rating', c.rating, 'wallet', cp.wallet,
        'phone', cp.phone, 'nin', cp.nin, 'permit_class', cp.permit_class, 'stage', cp.stage,
        'emergency_contacts', cp.emergency_contacts,
        'documents', (select coalesce(jsonb_object_agg(d.doc_type, d.path), '{}')
                      from public.captain_documents d where d.captain_id = c.id),
        'missing_documents', to_jsonb(internal.missing_documents(c.id))
      ) order by c.created_at), '[]')
      from public.captains c join public.captain_private cp on cp.captain_id = c.id),
    'trips', (select coalesce(jsonb_agg(to_jsonb(t) order by t.requested_at desc), '[]') from (
        select id, rider_name, captain_id, product, status, payment_method, payment_status, surge, zone,
               pickup_label, dropoff_label, distance_m, fare, commission, discount, promo_code, kind,
               recipient_name, recipient_phone, requested_at,
               (status = 'dispatching' and offer_captain_id is null) as open
        from public.trips where status <> 'requested' order by requested_at desc limit 30) t),
    'scheduled', (select coalesce(jsonb_agg(to_jsonb(t) order by t.scheduled_for), '[]') from (
        select id, rider_name, product, kind, payment_method, pickup_label, dropoff_label, fare, discount,
               scheduled_for
        from public.trips where status = 'requested' order by scheduled_for limit 50) t),
    'riders', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]') from (
        select r.id, r.name, r.phone, r.blocked, r.blocked_reason, r.created_at,
               count(t.id) filter (where t.status = 'completed') as completed,
               count(t.id) filter (where t.status = 'cancelled' and t.cancel_reason like 'rider:%') as cancelled
        from public.riders r left join public.trips t on t.rider_id = r.id
        group by r.id order by r.created_at desc limit 200) x),
    'promos', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', p.code, 'description', p.description, 'kind', p.kind, 'value', p.value,
        'max_discount', p.max_discount, 'product', p.product, 'max_uses', p.max_uses,
        'per_rider', p.per_rider, 'active', p.active, 'expires_at', p.expires_at,
        'uses', (select count(*) from public.promo_redemptions pr where pr.code = p.code),
        'cost', (select coalesce(sum(pr.discount), 0) from public.promo_redemptions pr where pr.code = p.code)
      ) order by p.created_at desc), '[]') from public.promos p),
    'announcements', (select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc), '[]') from (
        select * from public.announcements order by created_at desc limit 30) a),
    'tickets', (select coalesce(jsonb_agg(to_jsonb(k) order by (k.status = 'open') desc, k.created_at desc), '[]') from (
        select id, app, name, contact, trip_id, subject, body, status, reply, replied_at, created_at
        from public.support_tickets order by (status = 'open') desc, created_at desc limit 50) k)
  );
end $$;

-- ---------- grants ----------
revoke all on function internal.promo_discount(text, uuid, public.product, integer) from public, anon, authenticated;
grant execute on function internal.promo_discount(text, uuid, public.product, integer) to service_role;

revoke execute on function
  public.app_config(text),
  public.quote_all(float8, float8, float8, float8, text, boolean),
  public.check_promo(text, public.product, integer),
  public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method,
                      text, text, text, text, timestamptz, text),
  public.captain_open_trips(),
  public.submit_ticket(text, text, text, uuid),
  public.close_ticket(uuid),
  public.admin_set_service(public.product, boolean, text, text),
  public.admin_set_options(boolean, boolean, integer, text),
  public.admin_save_promo(text, text, integer, text, integer, public.product, integer, integer, timestamptz, boolean),
  public.admin_set_promo_active(text, boolean),
  public.admin_save_announcement(uuid, text, text, text, timestamptz, boolean),
  public.admin_delete_announcement(uuid),
  public.admin_reply_ticket(uuid, text, boolean),
  public.admin_set_rider_blocked(uuid, boolean, text)
from public, anon;
grant execute on function
  public.app_config(text),
  public.quote_all(float8, float8, float8, float8, text, boolean),
  public.check_promo(text, public.product, integer),
  public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method,
                      text, text, text, text, timestamptz, text),
  public.captain_open_trips(),
  public.submit_ticket(text, text, text, uuid),
  public.close_ticket(uuid),
  public.admin_set_service(public.product, boolean, text, text),
  public.admin_set_options(boolean, boolean, integer, text),
  public.admin_save_promo(text, text, integer, text, integer, public.product, integer, integer, timestamptz, boolean),
  public.admin_set_promo_active(text, boolean),
  public.admin_save_announcement(uuid, text, text, text, timestamptz, boolean),
  public.admin_delete_announcement(uuid),
  public.admin_reply_ticket(uuid, text, boolean),
  public.admin_set_rider_blocked(uuid, boolean, text)
to authenticated;
