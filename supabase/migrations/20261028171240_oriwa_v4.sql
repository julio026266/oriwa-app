-- Oriwa on Supabase — 9: v4.
--
-- Floats:    boda riders need UGX 1,000 and car/truck drivers UGX 5,000 in their wallet to
--            go online and to take cash trips (Host-adjustable). A top-up that reaches the
--            minimum puts a ready captain online automatically.
-- Documents: every captain uploads a profile photo (seen only by themselves and Host).
--            Boda riders need licence, National ID and profile photo; car and truck drivers
--            also need vehicle photos outside and inside.
-- Host:      delete rider / captain profiles; clear finished trips from the dashboard into a
--            permanent archive (backup), plus CSV backups in the private `trip-backups` bucket.

-- ---------- settings ----------
alter table public.settings
  add column if not exists min_online_boda integer not null default 1000 check (min_online_boda >= 0),
  add column if not exists min_online_car  integer not null default 5000 check (min_online_car >= 0),
  add column if not exists cash_min_boda   integer not null default 1000 check (cash_min_boda >= 0),
  add column if not exists cash_min_car    integer not null default 5000 check (cash_min_car >= 0);

create or replace function internal.min_online(p_product public.product) returns integer
language sql stable security definer set search_path = '' as $$
  select case when p_product = 'boda' then s.min_online_boda else s.min_online_car end from public.settings s where s.id = 1
$$;
create or replace function internal.cash_min(p_product public.product) returns integer
language sql stable security definer set search_path = '' as $$
  select case when p_product = 'boda' then s.cash_min_boda else s.cash_min_car end from public.settings s where s.id = 1
$$;

-- ---------- documents ----------
alter table public.captain_documents drop constraint if exists captain_documents_doc_type_check;
alter table public.captain_documents add constraint captain_documents_doc_type_check
  check (doc_type in ('driving_licence','national_id','vehicle_outside','vehicle_inside','profile_photo'));

create or replace function internal.required_documents(p_captain uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select case when c.product = 'boda' and c.vehicle_class is null
              then array['profile_photo','driving_licence','national_id']
              else array['profile_photo','driving_licence','national_id','vehicle_outside','vehicle_inside'] end
  from public.captains c where c.id = p_captain
$$;

create or replace function internal.missing_documents(p_captain uuid) returns text[]
language sql stable security definer set search_path = '' as $$
  select coalesce(array_agg(d order by d), '{}') from unnest(coalesce(internal.required_documents(p_captain),
    array['profile_photo','driving_licence','national_id'])) d
  where not exists (select 1 from public.captain_documents cd
                    where cd.captain_id = p_captain and cd.doc_type = d)
$$;

create or replace function public.captain_add_document(p_doc_type text, p_path text)
returns public.captain_documents language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); d public.captain_documents;
begin
  if p_doc_type not in ('driving_licence','national_id','vehicle_outside','vehicle_inside','profile_photo') then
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
  update public.captains set kyc = 'pending', updated_at = now() where id = cid and kyc = 'rejected';
  return d;
end $$;

-- Host may remove captain files (when deleting a profile).
create policy "captain-docs: admin removes" on storage.objects
  for delete to authenticated
  using (bucket_id = 'captain-docs' and (select internal.is_admin()));

-- ---------- going online needs the minimum float ----------
create or replace function public.captain_set_status(p_status public.captain_status,
  p_lat float8 default null, p_lng float8 default null)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); c public.captains; cp public.captain_private;
        s public.settings := internal.settings(); need integer;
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
    need := internal.min_online(c.product);
    if cp.wallet < need then
      raise exception 'Top up to at least UGX % to go online', to_char(need, 'FM999,999,999');
    end if;
    if coalesce(p_lat, c.lat) is null then raise exception 'Share your location to go online'; end if;
  end if;
  if p_status = 'offline' then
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

-- A top-up that reaches the minimum puts a ready captain online automatically.
create or replace function internal.auto_online(p_captain uuid) returns boolean
language plpgsql security definer set search_path = '' as $$
declare c public.captains; cp public.captain_private; s public.settings := internal.settings();
begin
  select * into c from public.captains where id = p_captain for update;
  select * into cp from public.captain_private where captain_id = p_captain;
  if c.id is null or c.status <> 'offline' then return false; end if;
  if s.require_kyc and c.kyc <> 'approved' then return false; end if;
  if c.lat is null or cp.wallet < internal.min_online(c.product) then return false; end if;
  if cp.safety_checked_at is null
     or (cp.safety_checked_at at time zone 'Africa/Kampala')::date <> (now() at time zone 'Africa/Kampala')::date then
    return false;
  end if;
  update public.captains set status = 'online', available_since = now(), updated_at = now() where id = p_captain;
  return true;
end $$;

create or replace function internal.wallet_move(p_captain uuid, p_amount integer, p_kind text,
  p_trip uuid default null, p_payment uuid default null, p_note text default null)
returns integer language plpgsql security definer set search_path = '' as $$
declare bal integer;
begin
  update public.captain_private set wallet = wallet + p_amount, updated_at = now()
  where captain_id = p_captain returning wallet into bal;
  insert into public.wallet_ledger (captain_id, trip_id, payment_id, amount, kind, balance_after, note)
  values (p_captain, p_trip, p_payment, p_amount, p_kind, bal, p_note);
  if p_amount > 0 and p_kind in ('topup','adjustment') then
    perform internal.auto_online(p_captain);
  end if;
  return bal;
end $$;

-- ---------- per-product cash minimum in dispatch ----------
create or replace function internal.build_queue(p_trip uuid) returns uuid[]
language plpgsql stable security definer set search_path = '' as $$
declare
  t public.trips; s public.settings := internal.settings();
  dlat float8; dlng float8; q uuid[];
begin
  select * into t from public.trips where id = p_trip;
  dlat := s.search_radius_m / 111320.0;
  dlng := s.search_radius_m / (111320.0 * greatest(cos(radians(t.pickup_lat)), 0.01));
  select coalesce(array_agg(x.id order by
           (x.id = t.preferred_captain_id) desc,
           case s.dispatch_mode when 'nearest' then 0
                                when 'waiting' then 0
                                else floor(x.d / s.proximity_band_m) end,
           case when s.dispatch_mode = 'nearest' then x.d end,
           x.available_since nulls last,
           x.d), '{}') into q
  from (
    select c.id, c.available_since,
           internal.haversine_m(c.lat, c.lng, t.pickup_lat, t.pickup_lng) as d
    from public.captains c
    join public.captain_private cp on cp.captain_id = c.id
    where c.status = 'online'
      and internal.class_fits(c.product, c.vehicle_class, c.class_status, t.product, t.vehicle_class)
      and c.lat between t.pickup_lat - dlat and t.pickup_lat + dlat
      and c.lng between t.pickup_lng - dlng and t.pickup_lng + dlng
      and (t.payment_method <> 'cash' or cp.wallet >= internal.cash_min(c.product))
      and (not s.require_kyc or c.kyc = 'approved')
      and not (c.id = any (t.passed_by))
      and not exists (select 1 from public.trips o
                      where o.offer_captain_id = c.id and o.status = 'dispatching' and o.id <> t.id)
  ) x where x.d <= s.search_radius_m;
  return q;
end $$;

create or replace function public.claim_trip(p_trip uuid)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); c public.captains; cp public.captain_private;
        t public.trips; s public.settings := internal.settings(); need integer;
begin
  select * into c from public.captains where id = cid for update;
  select * into cp from public.captain_private where captain_id = cid;
  if s.require_kyc and c.kyc <> 'approved' then
    raise exception 'Your account is waiting for verification by Oriwa Host';
  end if;
  if c.status = 'on_trip' or exists (select 1 from public.trips where captain_id = cid
                                     and status in ('accepted','arrived','in_progress')) then
    raise exception 'Finish your current trip first';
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
  if not internal.class_fits(c.product, c.vehicle_class, c.class_status, t.product, t.vehicle_class) then
    raise exception 'This request needs a %', coalesce((select label from public.vehicle_classes where code = t.vehicle_class), t.product::text);
  end if;
  need := internal.cash_min(c.product);
  if t.payment_method = 'cash' and cp.wallet < need then
    raise exception 'Cash rides need a float of at least UGX %. Top up first.', to_char(need, 'FM999,999,999');
  end if;
  update public.trips set status = 'accepted', captain_id = cid, accepted_at = now(),
    offer_captain_id = null, offer_expires_at = null, updated_at = now()
  where id = p_trip returning * into t;
  update public.captains set status = 'on_trip', available_since = null, updated_at = now() where id = cid;
  return t;
end $$;

-- ---------- trip archive (backup) ----------
create table if not exists public.trip_archive (
  trip_id       uuid primary key,
  archived_at   timestamptz not null default now(),
  archived_by   uuid references auth.users(id) on delete set null,
  reason        text,
  status        text,
  product       text,
  vehicle_class text,
  payment_method text,
  fare          integer,
  discount      integer,
  commission    integer,
  rider_name    text,
  rider_phone   text,
  captain_name  text,
  captain_phone text,
  pickup_label  text,
  dropoff_label text,
  requested_at  timestamptz,
  completed_at  timestamptz,
  data          jsonb not null
);
create index if not exists trip_archive_requested_idx on public.trip_archive (requested_at desc);
create index if not exists trip_archive_by_idx on public.trip_archive (archived_by);

create table if not exists public.deleted_profiles (
  id         bigserial primary key,
  kind       text not null check (kind in ('rider','captain')),
  name       text,
  phone      text,
  deleted_at timestamptz not null default now(),
  deleted_by uuid references auth.users(id) on delete set null,
  reason     text,
  data       jsonb not null
);
create index if not exists deleted_profiles_by_idx on public.deleted_profiles (deleted_by);

alter table public.trip_archive     enable row level security;
alter table public.deleted_profiles enable row level security;
create policy "trip_archive: admin" on public.trip_archive
  for select to authenticated using ((select internal.is_admin()));
create policy "deleted_profiles: admin" on public.deleted_profiles
  for select to authenticated using ((select internal.is_admin()));

-- CSV backups live in a private bucket only Host admins can open.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('trip-backups', 'trip-backups', false, 20971520, array['text/csv','application/json','text/plain'])
on conflict (id) do nothing;
create policy "trip-backups: admin reads" on storage.objects
  for select to authenticated using (bucket_id = 'trip-backups' and (select internal.is_admin()));
create policy "trip-backups: admin writes" on storage.objects
  for insert to authenticated with check (bucket_id = 'trip-backups' and (select internal.is_admin()));
create policy "trip-backups: admin deletes" on storage.objects
  for delete to authenticated using (bucket_id = 'trip-backups' and (select internal.is_admin()));

-- Copy ended trips (with names, phones and chat) into the archive, then remove them from the live tables.
create or replace function internal.archive_trips(p_ids uuid[], p_reason text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare out jsonb;
begin
  with src as (
    select t.*, rr.name as r_name, rr.phone as r_phone, c.name as c_name, cp.phone as c_phone
    from public.trips t
    left join public.riders rr on rr.id = t.rider_id
    left join public.captains c on c.id = t.captain_id
    left join public.captain_private cp on cp.captain_id = t.captain_id
    where t.id = any (p_ids) and t.status in ('completed','cancelled','no_captains')
  ), ins as (
    insert into public.trip_archive (trip_id, archived_by, reason, status, product, vehicle_class, payment_method,
      fare, discount, commission, rider_name, rider_phone, captain_name, captain_phone, pickup_label, dropoff_label,
      requested_at, completed_at, data)
    select s.id, auth.uid(), p_reason, s.status::text, s.product::text, s.vehicle_class, s.payment_method::text,
      s.fare, s.discount, s.commission, coalesce(s.r_name, s.rider_name), s.r_phone, s.c_name, s.c_phone,
      s.pickup_label, s.dropoff_label, s.requested_at, s.completed_at,
      to_jsonb(s) - 'offer_queue' || jsonb_build_object('messages', (select coalesce(jsonb_agg(jsonb_build_object(
        'from', m.sender_role, 'body', m.body, 'at', m.created_at) order by m.id), '[]')
        from public.trip_messages m where m.trip_id = s.id))
    from src s
    on conflict (trip_id) do update set archived_at = now(), reason = excluded.reason, data = excluded.data
    returning *
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'trip_id', i.trip_id, 'status', i.status, 'product', i.product, 'vehicle_class', i.vehicle_class,
      'payment_method', i.payment_method, 'fare', i.fare, 'discount', i.discount, 'commission', i.commission,
      'rider_name', i.rider_name, 'rider_phone', i.rider_phone, 'captain_name', i.captain_name,
      'captain_phone', i.captain_phone, 'pickup', i.pickup_label, 'dropoff', i.dropoff_label,
      'requested_at', i.requested_at, 'completed_at', i.completed_at) order by i.requested_at), '[]')
    into out from ins i;

  update public.wallet_ledger set trip_id = null
  where trip_id in (select (x ->> 'trip_id')::uuid from jsonb_array_elements(out) x);
  update public.payments set trip_id = null
  where trip_id in (select (x ->> 'trip_id')::uuid from jsonb_array_elements(out) x);
  delete from public.trips where id in (select (x ->> 'trip_id')::uuid from jsonb_array_elements(out) x);
  return out;
end $$;

-- Clear finished trips from the dashboard: the chosen ones, or every finished trip before a date.
create or replace function public.admin_archive_trips(p_ids uuid[] default null, p_before timestamptz default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare ids uuid[];
begin
  perform internal.require_admin();
  if p_ids is not null then
    if exists (select 1 from public.trips where id = any (p_ids)
               and status not in ('completed','cancelled','no_captains')) then
      raise exception 'Live trips cannot be archived — cancel them first';
    end if;
    ids := p_ids;
  else
    select coalesce(array_agg(id), '{}') into ids from public.trips
    where status in ('completed','cancelled','no_captains') and requested_at < coalesce(p_before, now());
  end if;
  return internal.archive_trips(ids, 'cleared by Oriwa Host');
end $$;

-- ---------- delete profiles ----------
create or replace function public.admin_delete_rider(p_rider uuid, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare r public.riders; ids uuid[]; archived jsonb;
begin
  perform internal.require_admin();
  select * into r from public.riders where id = p_rider for update;
  if r.id is null then raise exception 'Rider not found'; end if;
  if exists (select 1 from public.trips where rider_id = p_rider and status in ('dispatching','accepted','arrived','in_progress')) then
    raise exception '% has a trip in progress — finish or cancel it first', r.name;
  end if;
  update public.trips set status = 'cancelled', cancel_reason = 'host:profile deleted', updated_at = now()
  where rider_id = p_rider and status = 'requested';
  select coalesce(array_agg(id), '{}') into ids from public.trips where rider_id = p_rider;
  archived := internal.archive_trips(ids, 'rider profile deleted');
  insert into public.deleted_profiles (kind, name, phone, deleted_by, reason, data)
  values ('rider', r.name, r.phone, auth.uid(), nullif(trim(p_reason), ''),
          to_jsonb(r) || jsonb_build_object('trips_archived', jsonb_array_length(archived)));
  delete from public.riders where id = p_rider;
  return jsonb_build_object('deleted', r.name, 'trips_archived', jsonb_array_length(archived));
end $$;

create or replace function public.admin_delete_captain(p_captain uuid, p_reason text default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare c public.captains; cp public.captain_private; ids uuid[]; archived jsonb;
begin
  perform internal.require_admin();
  select * into c from public.captains where id = p_captain for update;
  if c.id is null then raise exception 'Captain not found'; end if;
  select * into cp from public.captain_private where captain_id = p_captain;
  if c.status = 'on_trip' or exists (select 1 from public.trips where captain_id = p_captain
       and status in ('accepted','arrived','in_progress')) then
    raise exception '% is on a trip — finish or re-allocate it first', c.name;
  end if;
  -- hand any held offer to the next captain, and forget this captain on open requests
  update public.trips set passed_by = array_append(passed_by, p_captain)
  where offer_captain_id = p_captain and status = 'dispatching';
  perform internal.offer_next(t.id) from public.trips t where t.offer_captain_id = p_captain and t.status = 'dispatching';
  update public.trips set preferred_captain_id = null where preferred_captain_id = p_captain;
  update public.trips set offer_captain_id = null, offer_expires_at = null where offer_captain_id = p_captain;
  select coalesce(array_agg(id), '{}') into ids from public.trips where captain_id = p_captain;
  archived := internal.archive_trips(ids, 'captain profile deleted');
  insert into public.deleted_profiles (kind, name, phone, deleted_by, reason, data)
  values ('captain', c.name, cp.phone, auth.uid(), nullif(trim(p_reason), ''),
          to_jsonb(c) || jsonb_build_object('private', to_jsonb(cp) - 'nin',
            'nin_last4', right(coalesce(cp.nin, ''), 4),
            'ledger', (select coalesce(jsonb_agg(to_jsonb(l) order by l.id), '[]') from public.wallet_ledger l where l.captain_id = p_captain),
            'trips_archived', jsonb_array_length(archived)));
  delete from public.wallet_ledger where captain_id = p_captain;
  update public.payments set captain_id = null where captain_id = p_captain;
  delete from public.captains where id = p_captain;     -- private data and document rows cascade
  return jsonb_build_object('deleted', c.name, 'trips_archived', jsonb_array_length(archived));
end $$;

create or replace function public.admin_set_floats(p_min_online_boda integer default null, p_min_online_car integer default null,
  p_cash_min_boda integer default null, p_cash_min_car integer default null)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if least(coalesce(p_min_online_boda, 0), coalesce(p_min_online_car, 0), coalesce(p_cash_min_boda, 0), coalesce(p_cash_min_car, 0)) < 0 then
    raise exception 'Amounts cannot be negative';
  end if;
  update public.settings set
    min_online_boda = coalesce(p_min_online_boda, min_online_boda), min_online_car = coalesce(p_min_online_car, min_online_car),
    cash_min_boda = coalesce(p_cash_min_boda, cash_min_boda), cash_min_car = coalesce(p_cash_min_car, cash_min_car),
    updated_at = now()
  where id = 1 returning * into s;
  return s;
end $$;

-- ---------- snapshots: extend the v3 versions ----------
alter function public.admin_snapshot() set schema internal;
alter function internal.admin_snapshot() rename to admin_snapshot_v3;
create function public.admin_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare base jsonb; s public.settings := internal.settings();
begin
  base := internal.admin_snapshot_v3();           -- checks admin
  return base
    || jsonb_build_object('options', (base -> 'options') || jsonb_build_object(
         'min_online_boda', s.min_online_boda, 'min_online_car', s.min_online_car,
         'cash_min_boda', s.cash_min_boda, 'cash_min_car', s.cash_min_car))
    || jsonb_build_object('captains', (select coalesce(jsonb_agg(x || jsonb_build_object(
         'required_documents', to_jsonb(internal.required_documents((x ->> 'id')::uuid)))), '[]')
         from jsonb_array_elements(base -> 'captains') x))
    || jsonb_build_object(
      'archive', (select coalesce(jsonb_agg(to_jsonb(a) - 'data' order by a.archived_at desc, a.requested_at desc), '[]') from (
          select * from public.trip_archive order by archived_at desc, requested_at desc limit 100) a),
      'archive_count', (select count(*) from public.trip_archive),
      'deleted_profiles', (select coalesce(jsonb_agg(jsonb_build_object('kind', d.kind, 'name', d.name, 'phone', d.phone,
          'deleted_at', d.deleted_at, 'reason', d.reason) order by d.deleted_at desc), '[]') from (
          select * from public.deleted_profiles order by deleted_at desc limit 50) d));
end $$;

alter function public.app_config(text) set schema internal;
alter function internal.app_config(text) rename to app_config_v3;
create function public.app_config(p_app text default 'rides')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  return internal.app_config_v3(p_app) || jsonb_build_object(
    'min_online_boda', s.min_online_boda, 'min_online_car', s.min_online_car,
    'cash_min_boda', s.cash_min_boda, 'cash_min_car', s.cash_min_car);
end $$;

-- ---------- grants ----------
revoke all on function internal.min_online(public.product), internal.cash_min(public.product),
  internal.required_documents(uuid), internal.auto_online(uuid), internal.archive_trips(uuid[], text),
  internal.admin_snapshot_v3(), internal.app_config_v3(text)
  from public, anon, authenticated;
grant execute on function internal.min_online(public.product), internal.cash_min(public.product),
  internal.required_documents(uuid), internal.auto_online(uuid), internal.archive_trips(uuid[], text),
  internal.admin_snapshot_v3(), internal.app_config_v3(text) to service_role;

revoke execute on function public.admin_snapshot(), public.app_config(text),
  public.admin_archive_trips(uuid[], timestamptz), public.admin_delete_rider(uuid, text),
  public.admin_delete_captain(uuid, text), public.admin_set_floats(integer, integer, integer, integer)
  from public, anon;
grant execute on function public.admin_snapshot(), public.app_config(text),
  public.admin_archive_trips(uuid[], timestamptz), public.admin_delete_rider(uuid, text),
  public.admin_delete_captain(uuid, text), public.admin_set_floats(integer, integer, integer, integer)
  to authenticated;
