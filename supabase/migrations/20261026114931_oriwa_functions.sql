-- Oriwa on Supabase — 2/4: rate engine, dispatch, settlement, admin.
-- Mirrors the Oriwa Host rules: rates per product, demand-based surge
-- (clamp(1 + 0.5·max(0, open/available − 1), 1..surge_max)), nearest-first
-- matching within 4 km, cash rides need wallet ≥ UGX 5,000, 12-second offers,
-- 12% commission, cash → deduct commission, cashless → credit fare − commission.

-- =====================================================================
-- internal helpers (not exposed through the API)
-- =====================================================================
create function internal.settings() returns public.settings
language sql stable security definer set search_path = '' as $$
  select * from public.settings where id = 1
$$;

create function internal.haversine_m(lat1 float8, lng1 float8, lat2 float8, lng2 float8)
returns float8 language sql immutable set search_path = '' as $$
  select 2 * 6371000 * asin(sqrt(
    power(sin(radians(lat2 - lat1) / 2), 2) +
    cos(radians(lat1)) * cos(radians(lat2)) * power(sin(radians(lng2 - lng1) / 2), 2)))
$$;

create function internal.zone_for(p_lat float8, p_lng float8) returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((
    select z.id from public.zones z
    where internal.haversine_m(p_lat, p_lng, z.lat, z.lng) <= z.radius_m
    order by internal.haversine_m(p_lat, p_lng, z.lat, z.lng)
    limit 1), 'corridor')
$$;

create function internal.estimate(p_lat1 float8, p_lng1 float8, p_lat2 float8, p_lng2 float8,
  out distance_m integer, out duration_s integer)
language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings(); d numeric;
begin
  d := internal.haversine_m(p_lat1, p_lng1, p_lat2, p_lng2)::numeric * s.road_factor;
  distance_m := round(d);
  duration_s := round(d / 1000 / s.avg_kmh * 3600);
end $$;

create function internal.compute_surge(p_product public.product) returns numeric
language plpgsql stable security definer set search_path = '' as $$
declare
  s public.settings := internal.settings();
  avail integer; open_n integer;
begin
  if s.manual_surge is not null then
    return least(s.surge_max, greatest(1.0, s.manual_surge));
  end if;
  select count(*) into avail from public.captains where status = 'online' and product = p_product;
  select count(*) + 1 into open_n from public.trips where status in ('requested','dispatching');
  if avail = 0 then return s.surge_max; end if;
  return least(s.surge_max, greatest(1.0, round(1 + 0.5 * greatest(0, open_n::numeric / avail - 1), 1)));
end $$;

create function internal.fare(p_product public.product, p_distance_m integer, p_duration_s integer, p_surge numeric)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare r public.rates; raw numeric;
begin
  select * into r from public.rates where product = p_product;
  raw := (r.base + r.per_km * p_distance_m / 1000.0 + r.per_min * p_duration_s / 60.0) * p_surge;
  return greatest(r.min_fare, (round(raw / 100) * 100)::integer);
end $$;

create function internal.commission_on(p_fare integer) returns integer
language sql stable security definer set search_path = '' as $$
  select (round(p_fare * (internal.settings()).commission / 100) * 100)::integer
$$;

-- Nearest-first eligible captains for a trip (proximity matching).
create function internal.build_queue(p_trip uuid) returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare
  t public.trips; s public.settings := internal.settings();
  dlat float8; dlng float8; q uuid[];
begin
  select * into t from public.trips where id = p_trip;
  dlat := s.search_radius_m / 111320.0;
  dlng := s.search_radius_m / (111320.0 * greatest(cos(radians(t.pickup_lat)), 0.01));
  select coalesce(array_agg(x.id order by x.d), '{}') into q from (
    select c.id, internal.haversine_m(c.lat, c.lng, t.pickup_lat, t.pickup_lng) as d
    from public.captains c
    join public.captain_private cp on cp.captain_id = c.id
    where c.status = 'online'
      and c.product = t.product
      and c.lat between t.pickup_lat - dlat and t.pickup_lat + dlat   -- cheap box prefilter
      and c.lng between t.pickup_lng - dlng and t.pickup_lng + dlng
      and (t.payment_method <> 'cash' or cp.wallet >= s.wallet_min_cash)
      and (not s.require_kyc or c.kyc = 'approved')
  ) x where x.d <= s.search_radius_m;
  return q;
end $$;

-- Offer the trip to the next online captain in its queue (or give up).
create function internal.offer_next(p_trip uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare t public.trips; s public.settings := internal.settings(); cid uuid; n integer;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.status <> 'dispatching' then return; end if;
  n := coalesce(array_length(t.offer_queue, 1), 0);
  loop
    t.offer_idx := t.offer_idx + 1;
    if t.offer_idx >= n then
      update public.trips set status = 'no_captains', offer_idx = t.offer_idx,
        offer_captain_id = null, offer_expires_at = null, updated_at = now()
      where id = p_trip;
      return;
    end if;
    cid := t.offer_queue[t.offer_idx + 1];             -- arrays are 1-based
    if exists (select 1 from public.captains where id = cid and status = 'online') then
      update public.trips set offer_idx = t.offer_idx, offer_captain_id = cid,
        offer_expires_at = now() + make_interval(secs => s.offer_ttl_s), updated_at = now()
      where id = p_trip;
      return;
    end if;
  end loop;
end $$;

-- Rotate every offer whose 12-second window has passed. Run by pg_cron and by clients.
create function internal.expire_offers() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0;
begin
  for r in select id from public.trips
           where status = 'dispatching' and offer_expires_at < now()
           for update skip locked
  loop
    perform internal.offer_next(r.id);
    n := n + 1;
  end loop;
  return n;
end $$;

-- Move money in/out of a captain's wallet with an audit ledger row.
create function internal.wallet_move(p_captain uuid, p_amount integer, p_kind text,
  p_trip uuid default null, p_payment uuid default null, p_note text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare bal integer;
begin
  update public.captain_private set wallet = wallet + p_amount, updated_at = now()
  where captain_id = p_captain returning wallet into bal;
  insert into public.wallet_ledger (captain_id, trip_id, payment_id, amount, kind, balance_after, note)
  values (p_captain, p_trip, p_payment, p_amount, p_kind, bal, p_note);
  return bal;
end $$;

create function internal.require_rider() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare rid uuid := internal.my_rider_id();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if rid is null then raise exception 'Create your Oriwa Rides profile first'; end if;
  return rid;
end $$;

create function internal.require_captain() returns uuid
language plpgsql stable security definer set search_path = '' as $$
declare cid uuid := internal.my_captain_id();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if cid is null then raise exception 'Register as an Oriwa Captain first'; end if;
  return cid;
end $$;

create function internal.require_admin() returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not internal.is_admin() then raise exception 'Oriwa Host admins only'; end if;
end $$;

-- =====================================================================
-- Oriwa Rides (passenger) API
-- =====================================================================
create function public.register_rider(p_name text, p_phone text default null)
returns public.riders language plpgsql security definer set search_path = '' as $$
declare r public.riders;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Enter your name'; end if;
  insert into public.riders (user_id, name, phone) values (auth.uid(), trim(p_name), p_phone)
  on conflict (user_id) do update set name = excluded.name, phone = coalesce(excluded.phone, public.riders.phone)
  returning * into r;
  return r;
end $$;

create function public.quote(p_product public.product, p_pickup_lat float8, p_pickup_lng float8,
  p_dropoff_lat float8, p_dropoff_lng float8)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e record; sg numeric;
begin
  e := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  sg := internal.compute_surge(p_product);
  return jsonb_build_object(
    'product', p_product, 'distance_m', e.distance_m, 'duration_s', e.duration_s,
    'surge', sg, 'zone', internal.zone_for(p_pickup_lat, p_pickup_lng),
    'fare', internal.fare(p_product, e.distance_m, e.duration_s, sg));
end $$;

create function public.request_trip(
  p_product public.product,
  p_pickup_lat float8, p_pickup_lng float8, p_pickup_label text,
  p_dropoff_lat float8, p_dropoff_lng float8, p_dropoff_label text,
  p_payment_method public.payment_method default 'cash')
returns public.trips language plpgsql security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); r public.riders; e record; sg numeric; t public.trips; q uuid[];
begin
  if exists (select 1 from public.trips where rider_id = rid
             and status in ('requested','dispatching','accepted','arrived','in_progress')) then
    raise exception 'You already have an active trip';
  end if;
  select * into r from public.riders where id = rid;
  e  := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  sg := internal.compute_surge(p_product);
  insert into public.trips (rider_id, rider_name, product, status, payment_method, surge, zone,
    pickup_lat, pickup_lng, pickup_label, dropoff_lat, dropoff_lng, dropoff_label,
    distance_m, duration_s, fare)
  values (rid, r.name, p_product, 'dispatching', p_payment_method, sg, internal.zone_for(p_pickup_lat, p_pickup_lng),
    p_pickup_lat, p_pickup_lng, p_pickup_label, p_dropoff_lat, p_dropoff_lng, p_dropoff_label,
    e.distance_m, e.duration_s, internal.fare(p_product, e.distance_m, e.duration_s, sg))
  returning * into t;

  q := internal.build_queue(t.id);
  if coalesce(array_length(q, 1), 0) = 0 then
    update public.trips set status = 'no_captains', updated_at = now() where id = t.id;
  else
    update public.trips set offer_queue = q where id = t.id;
    perform internal.offer_next(t.id);
  end if;
  select * into t from public.trips where id = t.id;
  return t;
end $$;

create function public.rate_trip(p_trip uuid, p_stars integer)
returns void language plpgsql security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); t public.trips;
begin
  select * into t from public.trips where id = p_trip;
  if t.id is null or t.rider_id <> rid then raise exception 'Not your trip'; end if;
  if t.status <> 'completed' then raise exception 'You can rate a trip once it is complete'; end if;
  if p_stars not between 1 and 5 then raise exception 'Rating must be 1 to 5 stars'; end if;
  update public.trips set rider_rating = p_stars, updated_at = now() where id = p_trip;
  update public.captains set rating = (
    select round(avg(rider_rating)::numeric, 1) from public.trips
    where captain_id = t.captain_id and rider_rating is not null), updated_at = now()
  where id = t.captain_id;
end $$;

-- =====================================================================
-- Oriwa Captain (driver) API
-- =====================================================================
create function public.register_captain(
  p_name text, p_phone text, p_product public.product, p_plate text, p_helmet text,
  p_nin text, p_permit_class text, p_stage text, p_emergency_contacts jsonb default '[]')
returns public.captains language plpgsql security definer set search_path = '' as $$
declare c public.captains; s public.settings := internal.settings();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Enter your name'; end if;
  if jsonb_array_length(coalesce(p_emergency_contacts, '[]')) < 2 then
    raise exception 'Add two emergency contacts';
  end if;
  insert into public.captains (user_id, name, product, plate, helmet, kyc)
  values (auth.uid(), trim(p_name), p_product, upper(p_plate), upper(p_helmet),
          case when s.require_kyc then 'pending'::public.kyc_status else 'approved' end)
  on conflict (user_id) do update set name = excluded.name, product = excluded.product,
    plate = excluded.plate, helmet = excluded.helmet, updated_at = now()
  returning * into c;
  insert into public.captain_private (captain_id, phone, nin, permit_class, stage, emergency_contacts)
  values (c.id, p_phone, p_nin, p_permit_class, p_stage, coalesce(p_emergency_contacts, '[]'))
  on conflict (captain_id) do update set phone = excluded.phone, nin = excluded.nin,
    permit_class = excluded.permit_class, stage = excluded.stage,
    emergency_contacts = excluded.emergency_contacts, updated_at = now();
  return c;
end $$;

create function public.captain_safety_check(p_jacket boolean, p_helmet boolean, p_spare_helmet boolean)
returns timestamptz language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); ts timestamptz;
begin
  if not (coalesce(p_jacket, false) and coalesce(p_helmet, false) and coalesce(p_spare_helmet, false)) then
    raise exception 'Confirm your reflective jacket, helmet and spare passenger helmet';
  end if;
  update public.captain_private set safety_checked_at = now(), updated_at = now()
  where captain_id = cid returning safety_checked_at into ts;
  return ts;
end $$;

create function public.captain_set_status(p_status public.captain_status,
  p_lat float8 default null, p_lng float8 default null)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); c public.captains; cp public.captain_private;
        s public.settings := internal.settings();
begin
  select * into c from public.captains where id = cid for update;
  select * into cp from public.captain_private where captain_id = cid;
  if p_status = 'on_trip' then raise exception 'Trips set this status automatically'; end if;
  if c.status = 'on_trip' then raise exception 'Finish your current trip first'; end if;
  if p_status = 'online' then
    if s.require_kyc and c.kyc <> 'approved' then
      raise exception 'Your account is waiting for verification by Oriwa Host';
    end if;
    if cp.safety_checked_at is null
       or (cp.safety_checked_at at time zone 'Africa/Kampala')::date <> (now() at time zone 'Africa/Kampala')::date then
      raise exception 'Complete today''s safety check first';
    end if;
    if coalesce(p_lat, c.lat) is null then raise exception 'Share your location to go online'; end if;
  end if;
  update public.captains set status = p_status, lat = coalesce(p_lat, lat), lng = coalesce(p_lng, lng),
    updated_at = now() where id = cid returning * into c;
  return c;
end $$;

create function public.captain_update_location(p_lat float8, p_lng float8)
returns void language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain();
begin
  update public.captains set lat = p_lat, lng = p_lng, updated_at = now() where id = cid;
end $$;

create function public.accept_trip(p_trip uuid)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.id is null or t.status <> 'dispatching' or t.offer_captain_id is distinct from cid then
    raise exception 'This offer is no longer available';
  end if;
  if t.offer_expires_at < now() then raise exception 'This offer has expired'; end if;
  update public.trips set status = 'accepted', captain_id = cid, accepted_at = now(),
    offer_captain_id = null, offer_expires_at = null, updated_at = now()
  where id = p_trip returning * into t;
  update public.captains set status = 'on_trip', updated_at = now() where id = cid;
  return t;
end $$;

create function public.decline_trip(p_trip uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.status = 'dispatching' and t.offer_captain_id = cid then
    perform internal.offer_next(p_trip);
  end if;
end $$;

create function public.advance_trip(p_trip uuid, p_next public.trip_status)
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
    -- Settlement: cash -> captain holds the fare, owes commission;
    --             cashless -> platform holds the fare, credits captain fare - commission.
    if t.payment_method = 'cash' then
      perform internal.wallet_move(cid, -comm, 'commission', p_trip, null, 'Commission on cash trip');
    else
      perform internal.wallet_move(cid, t.fare - comm, 'earning', p_trip, null, 'Cashless trip earnings');
    end if;
    update public.captains set status = 'online', updated_at = now() where id = cid and status = 'on_trip';
  end if;
  select * into t from public.trips where id = p_trip;
  return t;
end $$;

-- =====================================================================
-- shared
-- =====================================================================
create function public.cancel_trip(p_trip uuid, p_reason text default null)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare t public.trips; who text;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into t from public.trips where id = p_trip for update;
  if t.id is null then raise exception 'Trip not found'; end if;
  who := case when t.rider_id = internal.my_rider_id() then 'rider'
              when t.captain_id = internal.my_captain_id() then 'captain'
              when internal.is_admin() then 'host' end;
  if who is null then raise exception 'Not your trip'; end if;
  if t.status in ('completed','cancelled','no_captains') then raise exception 'This trip has already ended'; end if;
  if t.status = 'in_progress' and who <> 'host' then
    raise exception 'A trip in progress can only be cancelled by Oriwa Host';
  end if;
  update public.trips set status = 'cancelled', cancel_reason = who || ':' || coalesce(p_reason, ''),
    offer_captain_id = null, offer_expires_at = null, updated_at = now()
  where id = p_trip returning * into t;
  if t.captain_id is not null then
    update public.captains set status = 'online', updated_at = now() where id = t.captain_id and status = 'on_trip';
  end if;
  return t;
end $$;

-- Any signed-in app may nudge offer rotation (a fallback if pg_cron is off).
create function public.expire_offers() returns integer
language sql security definer set search_path = '' as $$
  select internal.expire_offers()
$$;

-- =====================================================================
-- Oriwa Host (admin) API
-- =====================================================================
create function public.admin_set_surge(p_surge numeric)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if p_surge is not null and (p_surge < 1 or p_surge > 3) then raise exception 'Surge must be between 1.0 and 3.0'; end if;
  update public.settings set manual_surge = p_surge, updated_at = now() where id = 1 returning * into s;
  return s;
end $$;

create function public.admin_set_rates(p_product public.product, p_base integer, p_per_km integer,
  p_per_min integer, p_min_fare integer)
returns public.rates language plpgsql security definer set search_path = '' as $$
declare r public.rates;
begin
  perform internal.require_admin();
  update public.rates set base = p_base, per_km = p_per_km, per_min = p_per_min, min_fare = p_min_fare,
    updated_at = now() where product = p_product returning * into r;
  return r;
end $$;

create function public.admin_set_kyc(p_captain uuid, p_kyc public.kyc_status)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare c public.captains;
begin
  perform internal.require_admin();
  update public.captains set kyc = p_kyc,
    status = case when p_kyc <> 'approved' and status = 'online' then 'offline'::public.captain_status else status end,
    updated_at = now()
  where id = p_captain returning * into c;
  if c.id is null then raise exception 'Captain not found'; end if;
  return c;
end $$;

-- Manual wallet adjustment (e.g. a captain pays float in cash at the Oriwa office).
create function public.admin_adjust_wallet(p_captain uuid, p_amount integer, p_note text)
returns integer language plpgsql security definer set search_path = '' as $$
begin
  perform internal.require_admin();
  if p_amount = 0 then raise exception 'Amount cannot be zero'; end if;
  return internal.wallet_move(p_captain, p_amount, 'adjustment', null, null, coalesce(p_note, 'Host adjustment'));
end $$;

create function public.admin_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  perform internal.require_admin();
  return jsonb_build_object(
    'market', s.market,
    'surge', jsonb_build_object('manual', s.manual_surge,
      'boda', internal.compute_surge('boda'), 'car', internal.compute_surge('car')),
    'rates', (select jsonb_agg(to_jsonb(r) order by r.product) from public.rates r),
    'stats', jsonb_build_object(
      'captains_on', (select count(*) from public.captains where status in ('online','on_trip')),
      'pending_kyc', (select count(*) from public.captains where kyc = 'pending'),
      'live_trips',  (select count(*) from public.trips where status in ('dispatching','accepted','arrived','in_progress')),
      'completed_today', (select count(*) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = (now() at time zone 'Africa/Kampala')::date),
      'commission_today', (select coalesce(sum(commission), 0) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = (now() at time zone 'Africa/Kampala')::date)),
    'captains', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', c.id, 'name', c.name, 'product', c.product, 'plate', c.plate, 'helmet', c.helmet,
        'kyc', c.kyc, 'status', c.status, 'rating', c.rating, 'wallet', cp.wallet,
        'phone', cp.phone, 'nin', cp.nin, 'permit_class', cp.permit_class, 'stage', cp.stage
      ) order by c.created_at), '[]')
      from public.captains c join public.captain_private cp on cp.captain_id = c.id),
    'trips', (select coalesce(jsonb_agg(to_jsonb(t) order by t.requested_at desc), '[]') from (
        select id, rider_name, captain_id, product, status, payment_method, payment_status, surge, zone,
               pickup_label, dropoff_label, distance_m, fare, commission, requested_at
        from public.trips order by requested_at desc limit 30) t)
  );
end $$;

-- =====================================================================
-- payments (called by Edge Functions with the service role only)
-- =====================================================================
create function public.apply_payment(p_tx_ref text, p_success boolean, p_raw jsonb default null)
returns public.payments language plpgsql security definer set search_path = '' as $$
declare p public.payments;
begin
  select * into p from public.payments where tx_ref = p_tx_ref for update;
  if p.id is null then raise exception 'Unknown payment %', p_tx_ref; end if;
  if p.status <> 'pending' then return p; end if;           -- idempotent: webhooks retry
  if not p_success then
    update public.payments set status = 'failed', raw = coalesce(p_raw, raw), updated_at = now()
    where id = p.id returning * into p;
    if p.purpose = 'fare' then
      update public.trips set payment_status = 'unpaid', updated_at = now() where id = p.trip_id;
    end if;
    return p;
  end if;
  update public.payments set status = 'successful', raw = coalesce(p_raw, raw), updated_at = now()
  where id = p.id returning * into p;
  if p.purpose = 'topup' then
    perform internal.wallet_move(p.captain_id, p.amount, 'topup', null, p.id, 'Mobile money top-up');
  else
    update public.trips set payment_status = 'paid', updated_at = now() where id = p.trip_id;
  end if;
  return p;
end $$;

-- =====================================================================
-- who may call what
-- =====================================================================
revoke all on all functions in schema internal from public, anon, authenticated;
grant execute on all functions in schema internal to service_role;
-- Row-level-security policies evaluate these as the caller, so signed-in users need them.
grant execute on function internal.is_admin(), internal.my_rider_id(),
  internal.my_captain_id(), internal.rider_can_see_captain(uuid) to authenticated;

revoke execute on all functions in schema public from public, anon;
grant execute on function
  public.register_rider(text, text),
  public.quote(public.product, float8, float8, float8, float8),
  public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method),
  public.rate_trip(uuid, integer),
  public.register_captain(text, text, public.product, text, text, text, text, text, jsonb),
  public.captain_safety_check(boolean, boolean, boolean),
  public.captain_set_status(public.captain_status, float8, float8),
  public.captain_update_location(float8, float8),
  public.accept_trip(uuid),
  public.decline_trip(uuid),
  public.advance_trip(uuid, public.trip_status),
  public.cancel_trip(uuid, text),
  public.expire_offers(),
  public.admin_set_surge(numeric),
  public.admin_set_rates(public.product, integer, integer, integer, integer),
  public.admin_set_kyc(uuid, public.kyc_status),
  public.admin_adjust_wallet(uuid, integer, text),
  public.admin_snapshot()
to authenticated;
revoke execute on function public.apply_payment(text, boolean, jsonb) from authenticated;
grant execute on function public.apply_payment(text, boolean, jsonb) to service_role;
