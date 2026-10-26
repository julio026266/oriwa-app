-- Oriwa on Supabase — 6: captain documents, availability-first dispatch,
-- and the open-requests board.
--
-- Documents: captains photograph their driving licence, National ID and the
--   vehicle outside + inside. Files live in the private `captain-docs` bucket
--   under <captain_id>/; only that captain and Host admins can read them.
--   Host approval requires all four.
-- Dispatch: auto-offers go to the eligible captain who has waited longest
--   (stage-queue fairness); distance only breaks ties inside the 4 km zone.
--   Declining or letting an offer expire sends a captain to the back of the
--   queue, and nobody holds two offers at once.
-- Open board: a request nobody accepts stays open for any idle captain to
--   pick from anywhere in the market, is re-offered when a captain frees up,
--   and closes as `no_captains` after settings.open_trip_ttl_s (10 min).

-- ---------- columns & settings ----------
alter table public.captains add column if not exists available_since timestamptz;
alter table public.trips    add column if not exists passed_by uuid[] not null default '{}';
alter table public.settings add column if not exists open_trip_ttl_s integer not null default 600;

update public.captains set available_since = updated_at where status = 'online' and available_since is null;
create index if not exists captains_available_idx on public.captains (status, product, available_since);

-- ---------- documents ----------
create table if not exists public.captain_documents (
  captain_id  uuid not null references public.captains(id) on delete cascade,
  doc_type    text not null check (doc_type in ('driving_licence','national_id','vehicle_outside','vehicle_inside')),
  path        text not null,
  uploaded_at timestamptz not null default now(),
  primary key (captain_id, doc_type)
);
alter table public.captain_documents enable row level security;
create policy "captain_documents: self or admin" on public.captain_documents
  for select to authenticated
  using (captain_id = (select internal.my_captain_id()) or (select internal.is_admin()));

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('captain-docs', 'captain-docs', false, 5242880, array['image/jpeg','image/png','image/webp'])
on conflict (id) do nothing;

create policy "captain-docs: captain uploads own" on storage.objects
  for insert to authenticated
  with check (bucket_id = 'captain-docs'
              and (storage.foldername(name))[1] = (select internal.my_captain_id())::text);
create policy "captain-docs: captain replaces own" on storage.objects
  for update to authenticated
  using (bucket_id = 'captain-docs'
         and (storage.foldername(name))[1] = (select internal.my_captain_id())::text);
create policy "captain-docs: captain or admin reads" on storage.objects
  for select to authenticated
  using (bucket_id = 'captain-docs'
         and ((storage.foldername(name))[1] = (select internal.my_captain_id())::text
              or (select internal.is_admin())));

create or replace function internal.missing_documents(p_captain uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(d order by d), '{}') from unnest(
    array['driving_licence','national_id','vehicle_outside','vehicle_inside']) d
  where not exists (select 1 from public.captain_documents cd
                    where cd.captain_id = p_captain and cd.doc_type = d)
$$;

create function public.captain_add_document(p_doc_type text, p_path text)
returns public.captain_documents language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); d public.captain_documents;
begin
  if p_doc_type not in ('driving_licence','national_id','vehicle_outside','vehicle_inside') then
    raise exception 'Unknown document type %', p_doc_type;
  end if;
  if split_part(p_path, '/', 1) <> cid::text then
    raise exception 'Documents must be uploaded to your own folder';
  end if;
  if not exists (select 1 from storage.objects where bucket_id = 'captain-docs' and name = p_path) then
    raise exception 'Upload the photo first, then save it';
  end if;
  insert into public.captain_documents (captain_id, doc_type, path) values (cid, p_doc_type, p_path)
  on conflict (captain_id, doc_type) do update set path = excluded.path, uploaded_at = now()
  returning * into d;
  -- A rejected captain who re-submits goes back into the review queue.
  update public.captains set kyc = 'pending', updated_at = now() where id = cid and kyc = 'rejected';
  return d;
end $$;

-- ---------- availability-first queue ----------
create or replace function internal.build_queue(p_trip uuid) returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare
  t public.trips; s public.settings := internal.settings();
  dlat float8; dlng float8; q uuid[];
begin
  select * into t from public.trips where id = p_trip;
  dlat := s.search_radius_m / 111320.0;
  dlng := s.search_radius_m / (111320.0 * greatest(cos(radians(t.pickup_lat)), 0.01));
  select coalesce(array_agg(x.id order by x.available_since nulls last, x.d), '{}') into q from (
    select c.id, c.available_since,
           internal.haversine_m(c.lat, c.lng, t.pickup_lat, t.pickup_lng) as d
    from public.captains c
    join public.captain_private cp on cp.captain_id = c.id
    where c.status = 'online'
      and c.product = t.product
      and c.lat between t.pickup_lat - dlat and t.pickup_lat + dlat
      and c.lng between t.pickup_lng - dlng and t.pickup_lng + dlng
      and (t.payment_method <> 'cash' or cp.wallet >= s.wallet_min_cash)
      and (not s.require_kyc or c.kyc = 'approved')
      and not (c.id = any (t.passed_by))
      and not exists (select 1 from public.trips o
                      where o.offer_captain_id = c.id and o.status = 'dispatching' and o.id <> t.id)
  ) x where x.d <= s.search_radius_m;
  return q;
end $$;

-- Offer to the next free captain; when the queue runs out the request opens on the board.
create or replace function internal.offer_next(p_trip uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare t public.trips; s public.settings := internal.settings(); cid uuid; n integer;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.status <> 'dispatching' then return; end if;
  n := coalesce(array_length(t.offer_queue, 1), 0);
  loop
    t.offer_idx := t.offer_idx + 1;
    if t.offer_idx >= n then
      update public.trips set offer_idx = t.offer_idx, offer_captain_id = null,
        offer_expires_at = null, updated_at = now()
      where id = p_trip;
      return;
    end if;
    cid := t.offer_queue[t.offer_idx + 1];
    if exists (select 1 from public.captains where id = cid and status = 'online')
       and not exists (select 1 from public.trips o
                       where o.offer_captain_id = cid and o.status = 'dispatching' and o.id <> p_trip) then
      update public.trips set offer_idx = t.offer_idx, offer_captain_id = cid,
        offer_expires_at = now() + make_interval(secs => s.offer_ttl_s), updated_at = now()
      where id = p_trip;
      return;
    end if;
  end loop;
end $$;

-- Runs every 5 s (cron) and on app nudges:
-- 1) expired offers → that captain passes and goes to the back; next captain.
-- 2) open requests → close after the TTL, otherwise re-offer if someone is free.
create or replace function internal.expire_offers() returns integer
language plpgsql security definer set search_path = '' as $$
declare r record; n integer := 0; s public.settings := internal.settings(); q uuid[];
begin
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

-- ---------- rider: a request with nobody free waits on the board ----------
create or replace function public.request_trip(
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
  if coalesce(array_length(q, 1), 0) > 0 then
    update public.trips set offer_queue = q where id = t.id;
    perform internal.offer_next(t.id);
  end if;                                   -- else: stays open on the board
  select * into t from public.trips where id = t.id;
  return t;
end $$;

-- ---------- captain ----------
create or replace function public.captain_set_status(p_status public.captain_status,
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
  if p_status = 'offline' then
    -- Going offline gives up any offer you are holding.
    update public.trips set passed_by = array_append(passed_by, cid)
    where offer_captain_id = cid and status = 'dispatching';
    perform internal.offer_next(t.id) from public.trips t where t.offer_captain_id = cid and t.status = 'dispatching';
  end if;
  update public.captains set status = p_status, lat = coalesce(p_lat, lat), lng = coalesce(p_lng, lng),
    available_since = case when p_status = 'online' then coalesce(available_since, now()) else null end,
    updated_at = now()
  where id = cid returning * into c;
  return c;
end $$;

create or replace function public.accept_trip(p_trip uuid)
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
  update public.captains set status = 'on_trip', available_since = null, updated_at = now() where id = cid;
  return t;
end $$;

create or replace function public.decline_trip(p_trip uuid)
returns void language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips;
begin
  select * into t from public.trips where id = p_trip for update;
  if t.status = 'dispatching' and t.offer_captain_id = cid then
    update public.trips set passed_by = array_append(passed_by, cid) where id = p_trip;
    update public.captains set available_since = now(), updated_at = now() where id = cid;   -- back of the queue
    perform internal.offer_next(p_trip);
  end if;
end $$;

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
    else
      perform internal.wallet_move(cid, t.fare - comm, 'earning', p_trip, null, 'Cashless trip earnings');
    end if;
    -- Back online at the end of the queue.
    update public.captains set status = 'online', available_since = now(), updated_at = now()
    where id = cid and status = 'on_trip';
  end if;
  select * into t from public.trips where id = p_trip;
  return t;
end $$;

create or replace function public.cancel_trip(p_trip uuid, p_reason text default null)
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
    update public.captains set status = 'online', available_since = now(), updated_at = now()
    where id = t.captain_id and status = 'on_trip';
  end if;
  return t;
end $$;

-- Open requests any idle captain may pick, nearest to them first. No rider names.
create function public.captain_open_trips()
returns table (id uuid, product public.product, payment_method public.payment_method, fare integer,
               distance_m integer, pickup_label text, dropoff_label text, zone text,
               waiting_s integer, away_m integer)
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
                else round(internal.haversine_m(c.lat, c.lng, t.pickup_lat, t.pickup_lng))::integer end
    from public.trips t
    where t.status = 'dispatching' and t.offer_captain_id is null and t.product = c.product
      and t.requested_at >= now() - make_interval(secs => s.open_trip_ttl_s)
    order by 10 nulls last, t.requested_at;
end $$;

create function public.claim_trip(p_trip uuid)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); c public.captains; cp public.captain_private;
        t public.trips; s public.settings := internal.settings();
begin
  select * into c from public.captains where id = cid for update;
  select * into cp from public.captain_private where captain_id = cid;
  if s.require_kyc and c.kyc <> 'approved' then
    raise exception 'Your account is waiting for verification by Oriwa Host';
  end if;
  if c.status <> 'online' then raise exception 'Go online to pick passengers'; end if;
  if exists (select 1 from public.trips where offer_captain_id = cid and status = 'dispatching' and id <> p_trip) then
    raise exception 'Answer your current offer first';
  end if;
  select * into t from public.trips where id = p_trip for update;
  if t.id is null or t.status <> 'dispatching'
     or (t.offer_captain_id is not null and t.offer_captain_id <> cid) then
    raise exception 'This request is no longer open';
  end if;
  if t.product <> c.product then raise exception 'This request needs a %', t.product; end if;
  if t.payment_method = 'cash' and cp.wallet < s.wallet_min_cash then
    raise exception 'Cash rides need a float of at least UGX %. Top up first.', to_char(s.wallet_min_cash, 'FM999,999,999');
  end if;
  update public.trips set status = 'accepted', captain_id = cid, accepted_at = now(),
    offer_captain_id = null, offer_expires_at = null, updated_at = now()
  where id = p_trip returning * into t;
  update public.captains set status = 'on_trip', available_since = null, updated_at = now() where id = cid;
  return t;
end $$;

-- ---------- Host ----------
create or replace function public.admin_set_kyc(p_captain uuid, p_kyc public.kyc_status)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare c public.captains; missing text[];
begin
  perform internal.require_admin();
  if p_kyc = 'approved' then
    missing := internal.missing_documents(p_captain);
    if array_length(missing, 1) > 0 then
      raise exception 'Missing documents: %', array_to_string(missing, ', ');
    end if;
  end if;
  update public.captains set kyc = p_kyc,
    status = case when p_kyc <> 'approved' and status = 'online' then 'offline'::public.captain_status else status end,
    available_since = case when p_kyc <> 'approved' then null else available_since end,
    updated_at = now()
  where id = p_captain returning * into c;
  if c.id is null then raise exception 'Captain not found'; end if;
  return c;
end $$;

create or replace function public.admin_snapshot()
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
      'open_requests', (select count(*) from public.trips where status = 'dispatching' and offer_captain_id is null),
      'completed_today', (select count(*) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = (now() at time zone 'Africa/Kampala')::date),
      'commission_today', (select coalesce(sum(commission), 0) from public.trips where status = 'completed'
          and (completed_at at time zone 'Africa/Kampala')::date = (now() at time zone 'Africa/Kampala')::date)),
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
               pickup_label, dropoff_label, distance_m, fare, commission, requested_at,
               (status = 'dispatching' and offer_captain_id is null) as open
        from public.trips order by requested_at desc limit 30) t)
  );
end $$;

-- ---------- grants ----------
revoke all on function internal.missing_documents(uuid) from public, anon, authenticated;
grant execute on function internal.missing_documents(uuid) to service_role;
revoke execute on function public.captain_add_document(text, text), public.captain_open_trips(),
  public.claim_trip(uuid) from public, anon;
grant execute on function public.captain_add_document(text, text), public.captain_open_trips(),
  public.claim_trip(uuid) to authenticated;
