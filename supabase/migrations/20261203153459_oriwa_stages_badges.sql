-- Oriwa: boda stages, verified ticks and captain badges.
--
-- 1. public.stages — Host-managed list of boda stages / parks (name, area, map pin).
-- 2. Captains pick a stage (stage_id + stage_name kept on captains for fast display).
-- 3. Verified tick: captains.verified_at is stamped when KYC is approved, cleared if not.
-- 4. Trip counter: captains.completed_trips (survives trip archiving), shown as "120 trips".
-- 5. class_captains / app_config / admin_snapshot return the new fields.

-- ------------------------------------------------------------------ stages
create table if not exists public.stages (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(trim(name)) between 2 and 60),
  area text,
  lat double precision not null,
  lng double precision not null,
  active boolean not null default true,
  sort integer not null default 0,
  created_at timestamptz not null default now()
);
create unique index if not exists stages_name_key on public.stages (lower(name));
create index if not exists stages_active_sort_idx on public.stages (sort, name) where active;

alter table public.stages enable row level security;
revoke all on public.stages from anon, authenticated;
grant select on public.stages to authenticated;
drop policy if exists "stages: active ones, or admin" on public.stages;
create policy "stages: active ones, or admin" on public.stages
  for select to authenticated using (active or (select internal.is_admin()));

-- ------------------------------------------------------------------ captain fields
alter table public.captains
  add column if not exists stage_id uuid references public.stages (id) on delete set null,
  add column if not exists stage_name text,
  add column if not exists verified_at timestamptz,
  add column if not exists completed_trips integer not null default 0;
create index if not exists captains_stage_idx on public.captains (stage_id) where stage_id is not null;

-- Verified tick follows KYC.
create or replace function internal.captain_verified_stamp()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.kyc = 'approved' then
    new.verified_at := coalesce(new.verified_at, now());
  else
    new.verified_at := null;
  end if;
  return new;
end $$;
drop trigger if exists captains_verified_stamp on public.captains;
create trigger captains_verified_stamp before insert or update of kyc on public.captains
  for each row execute function internal.captain_verified_stamp();
update public.captains set verified_at = coalesce(updated_at, created_at, now()) where kyc = 'approved' and verified_at is null;

-- Trip counter: +1 when a trip becomes completed.
create or replace function internal.captain_count_trip()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.status = 'completed' and old.status is distinct from 'completed' and new.captain_id is not null then
    update public.captains set completed_trips = completed_trips + 1 where id = new.captain_id;
  end if;
  return new;
end $$;
revoke all on function internal.captain_count_trip() from public, anon, authenticated;
drop trigger if exists trips_count_completed on public.trips;
create trigger trips_count_completed after update of status on public.trips
  for each row execute function internal.captain_count_trip();

-- Backfill from live and archived trips.
update public.captains c set completed_trips = x.n
from (
  select cid, count(*)::int n from (
    select captain_id cid from public.trips where status = 'completed' and captain_id is not null
    union all
    select (data ->> 'captain_id')::uuid from public.trip_archive
     where status = 'completed' and data ->> 'captain_id' is not null
       and not exists (select 1 from public.trips t where t.id = trip_archive.trip_id)
  ) s group by cid
) x where x.cid = c.id;

-- Keep captains.stage_name in step when Host renames a stage.
create or replace function internal.stage_rename_sync()
returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.name is distinct from old.name then
    update public.captains set stage_name = new.name where stage_id = new.id;
  end if;
  return new;
end $$;
revoke all on function internal.stage_rename_sync() from public, anon, authenticated;
drop trigger if exists stages_rename_sync on public.stages;
create trigger stages_rename_sync after update of name on public.stages
  for each row execute function internal.stage_rename_sync();

-- ------------------------------------------------------------------ functions
create or replace function public.admin_save_stage(p_id uuid, p_name text, p_area text, p_lat double precision,
  p_lng double precision, p_active boolean default true, p_sort integer default 0)
returns public.stages language plpgsql security definer set search_path = '' as $$
declare s public.stages;
begin
  perform internal.require_admin();
  if coalesce(trim(p_name), '') = '' then raise exception 'Add a stage name'; end if;
  if p_lat is null or p_lng is null then raise exception 'Set the stage on the map'; end if;
  if exists (select 1 from public.stages where lower(name) = lower(trim(p_name)) and id is distinct from p_id) then
    raise exception 'A stage called % already exists', trim(p_name);
  end if;
  if p_id is null then
    insert into public.stages (name, area, lat, lng, active, sort)
    values (trim(p_name), nullif(trim(p_area), ''), p_lat, p_lng, coalesce(p_active, true), coalesce(p_sort, 0))
    returning * into s;
  else
    update public.stages set name = trim(p_name), area = nullif(trim(p_area), ''), lat = p_lat, lng = p_lng,
      active = coalesce(p_active, active), sort = coalesce(p_sort, sort)
    where id = p_id returning * into s;
    if s.id is null then raise exception 'Stage not found'; end if;
  end if;
  return s;
end $$;

create or replace function public.admin_delete_stage(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform internal.require_admin();
  update public.captains set stage_name = null where stage_id = p_id;
  delete from public.stages where id = p_id;
end $$;

-- A captain sets (or changes) their own stage. Host can set any captain's stage.
create or replace function public.captain_set_stage(p_stage uuid, p_captain uuid default null)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.stages; cid uuid;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if p_captain is not null and p_captain is distinct from internal.my_captain_id() then
    perform internal.require_admin();
    cid := p_captain;
  else
    cid := internal.my_captain_id();
  end if;
  if cid is null then raise exception 'Register as a captain first'; end if;
  select * into s from public.stages where id = p_stage and (active or internal.is_admin());
  if s.id is null then raise exception 'Choose a stage from the list'; end if;
  update public.captains set stage_id = s.id, stage_name = s.name where id = cid;
  update public.captain_private set stage = s.name where captain_id = cid;
  return jsonb_build_object('stage_id', s.id, 'stage_name', s.name);
end $$;

revoke all on function public.admin_save_stage(uuid, text, text, double precision, double precision, boolean, integer) from public, anon;
revoke all on function public.admin_delete_stage(uuid) from public, anon;
revoke all on function public.captain_set_stage(uuid, uuid) from public, anon;
grant execute on function public.admin_save_stage(uuid, text, text, double precision, double precision, boolean, integer) to authenticated;
grant execute on function public.admin_delete_stage(uuid) to authenticated;
grant execute on function public.captain_set_stage(uuid, uuid) to authenticated;

-- Captains choosing a class car now also show their verified tick, trips and stage.
create or replace function public.class_captains(p_class text, p_pickup_lat double precision, p_pickup_lng double precision)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  return (select coalesce(jsonb_agg(x order by (x ->> 'grade')::int desc nulls last, (x ->> 'rating')::numeric desc,
                                     (x ->> 'away_m')::int), '[]') from (
    select jsonb_build_object(
      'id', c.id, 'name', split_part(c.name, ' ', 1), 'make', c.vehicle_make, 'model', c.vehicle_model,
      'color', c.vehicle_color, 'year', c.vehicle_year, 'capacity', c.capacity, 'plate', c.plate,
      'rating', c.rating, 'grade', c.host_grade, 'online', c.status = 'online',
      'verified', c.verified_at is not null, 'trips', c.completed_trips, 'stage', c.stage_name,
      'since', c.created_at,
      'away_m', round(internal.haversine_m(c.lat, c.lng, p_pickup_lat, p_pickup_lng)),
      'photos', (select coalesce(jsonb_object_agg(d.doc_type, d.path), '{}') from public.captain_documents d
                 where d.captain_id = c.id and d.doc_type in ('vehicle_outside','vehicle_inside'))) as x
    from public.captains c
    where c.vehicle_class = p_class and c.class_status = 'approved' and c.kyc = 'approved'
      and c.status = 'online' and c.lat is not null
      and internal.haversine_m(c.lat, c.lng, p_pickup_lat, p_pickup_lng) <= s.search_radius_m * 2) q);
end $$;

-- Apps get the active stage list with their config.
create or replace function public.app_config(p_app text default 'rides')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  return internal.app_config_v4(p_app) || jsonb_build_object(
    'momo_mode', s.momo_mode, 'mtn_number', s.mtn_number, 'airtel_number', s.airtel_number, 'momo_name', s.momo_name,
    'stages', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'area', g.area,
                         'lat', g.lat, 'lng', g.lng) order by g.sort, g.name)
                        from public.stages g where g.active), '[]'::jsonb));
end $$;

-- Host dashboard: stages list + captains per stage.
create or replace function public.admin_snapshot()
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare base jsonb; s public.settings := internal.settings();
begin
  base := internal.admin_snapshot_v4();           -- checks admin
  return base
    || jsonb_build_object('options', (base -> 'options') || jsonb_build_object(
         'momo_mode', s.momo_mode, 'mtn_number', s.mtn_number, 'airtel_number', s.airtel_number, 'momo_name', s.momo_name))
    || jsonb_build_object('stats', (base -> 'stats') || jsonb_build_object(
         'pending_payments', (select count(*) from public.payments where provider = 'manual' and status = 'pending')))
    || jsonb_build_object('stages', coalesce((
         select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'area', g.area, 'lat', g.lat, 'lng', g.lng,
                  'active', g.active, 'sort', g.sort,
                  'captains', (select count(*) from public.captains c where c.stage_id = g.id),
                  'verified', (select count(*) from public.captains c where c.stage_id = g.id and c.verified_at is not null),
                  'online', (select count(*) from public.captains c where c.stage_id = g.id and c.status <> 'offline'))
                order by g.sort, g.name)
         from public.stages g), '[]'::jsonb))
    || jsonb_build_object('captain_badges', coalesce((
         select jsonb_object_agg(c.id, jsonb_build_object('verified', c.verified_at is not null,
                  'trips', c.completed_trips, 'stage', c.stage_name))
         from public.captains c), '{}'::jsonb))
    || jsonb_build_object('deposits', coalesce((
         select jsonb_agg(row_to_json(d) order by d.pending desc, d.created_at desc) from (
           select p.id, p.provider, p.purpose, p.network, p.phone, p.amount, p.txn_id, p.status, p.created_at, p.reviewed_at, p.review_note,
                  p.trip_id, (p.status = 'pending') as pending,
                  c.name as captain_name, c.product as captain_product, cp.phone as captain_phone, cp.wallet as wallet_balance,
                  r.name as rider_name, r.phone as rider_phone,
                  t.pickup_label, t.dropoff_label, tc.name as trip_captain_name
           from public.payments p
           left join public.captains c on c.id = p.captain_id
           left join public.captain_private cp on cp.captain_id = p.captain_id
           left join public.riders r on r.id = p.rider_id
           left join public.trips t on t.id = p.trip_id
           left join public.captains tc on tc.id = t.captain_id
           where p.provider in ('manual','mtn','airtel','flutterwave') and (p.status = 'pending' or p.created_at > now() - interval '14 days')
           order by (p.status = 'pending') desc, p.created_at desc
           limit 100) d), '[]'::jsonb));
end $$;

-- ------------------------------------------------------------------ starter stages
-- Seeded from the five places already in Oriwa; Host renames, moves or adds more.
insert into public.stages (name, area, lat, lng, sort)
select p.name || ' Stage', p.area, p.lat, p.lng, row_number() over (order by p.sort, p.name)
from public.places p
where p.active
on conflict do nothing;

-- Link the two existing captains whose typed stage matches.
update public.captains c set stage_id = g.id, stage_name = g.name
from public.captain_private cp, public.stages g
where cp.captain_id = c.id and c.stage_id is null and cp.stage is not null
  and (lower(g.name) like lower(trim(cp.stage)) || '%' or lower(g.name) like '%' || lower(trim(cp.stage)) || '%');
