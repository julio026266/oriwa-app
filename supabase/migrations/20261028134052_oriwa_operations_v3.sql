-- Oriwa on Supabase — 8: operations v3.
--
-- Dispatch:  offers last 30 s (settings.offer_ttl_s, Host-adjustable). Matching mode
--            'balanced' (default): nearest 500 m band first, then whoever has waited
--            longest inside that band — proximity AND availability. Host can switch to
--            'nearest' or 'waiting'. A captain holds one offer and one trip at a time.
-- Places:    Host-managed list of named pickup / drop-off points (Kizinda, KIU, hotels…).
-- Contact:   once a captain accepts, rider and captain see each other's phone number
--            and can chat in the trip; chat closes when the trip ends.
-- Support:   help requests become chat threads; Host can open a chat with any rider
--            or captain.
-- Host:      allocate or re-allocate a captain to a passenger (override).
-- Special:   vehicle classes (Premium car, Van, Small truck, Big truck) with their own
--            rates set by Host. Captains apply with make/model/colour; Host approves and
--            grades them. Riders pick a class — and may pick a specific captain after
--            seeing the car (outside + inside photos).

-- ---------- settings ----------
alter table public.settings
  add column if not exists dispatch_mode     text not null default 'balanced'
    check (dispatch_mode in ('balanced','nearest','waiting')),
  add column if not exists proximity_band_m  integer not null default 500 check (proximity_band_m between 100 and 5000),
  add column if not exists board_refresh_s   integer not null default 30;
update public.settings set offer_ttl_s = 30 where id = 1 and offer_ttl_s < 30;
alter table public.settings alter column offer_ttl_s set default 30;

-- ---------- vehicle classes (special layer) ----------
create table if not exists public.vehicle_classes (
  code            text primary key check (code ~ '^[a-z_]{2,20}$'),
  label           text not null,
  description     text,
  product         public.product not null default 'car',
  base            integer not null check (base >= 0),
  per_km          integer not null check (per_km >= 0),
  per_min         integer not null check (per_min >= 0),
  min_fare        integer not null check (min_fare >= 0),
  enabled         boolean not null default true,
  serves_standard boolean not null default false,   -- may also take ordinary car trips
  sort            integer not null default 0,
  updated_at      timestamptz not null default now()
);
insert into public.vehicle_classes (code, label, description, product, base, per_km, per_min, min_fare, serves_standard, sort) values
  ('premium',     'Oriwa Premium',  'Newer, comfortable cars from top-graded captains', 'car',  5000, 1800, 200,  8000, true,  1),
  ('van',         'Oriwa Van',      'Vans and minibuses for families and groups',        'car',  6000, 2000, 200, 10000, false, 2),
  ('small_truck', 'Small Truck',    'Light goods, shop stock and small moves',          'car', 15000, 3000, 100, 25000, false, 3),
  ('big_truck',   'Big Truck',      'Heavy goods, building materials and big moves',    'car', 40000, 6000, 200, 80000, false, 4)
on conflict (code) do nothing;

alter table public.captains
  add column if not exists vehicle_class text references public.vehicle_classes(code) on update cascade,
  add column if not exists class_status  text not null default 'none'
    check (class_status in ('none','pending','approved','rejected')),
  add column if not exists vehicle_make  text,
  add column if not exists vehicle_model text,
  add column if not exists vehicle_color text,
  add column if not exists vehicle_year  integer check (vehicle_year between 1970 and 2100),
  add column if not exists capacity      text,
  add column if not exists host_grade    smallint check (host_grade between 1 and 5);
create index if not exists captains_class_idx on public.captains (vehicle_class, class_status);

alter table public.trips
  add column if not exists vehicle_class        text references public.vehicle_classes(code) on update cascade,
  add column if not exists preferred_captain_id uuid references public.captains(id),
  add column if not exists assigned_by_host     boolean not null default false;
create index if not exists trips_vehicle_class_idx on public.trips (vehicle_class);
create index if not exists trips_preferred_idx on public.trips (preferred_captain_id);

-- ---------- places ----------
create table if not exists public.places (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  area       text,
  lat        double precision not null check (lat between -90 and 90),
  lng        double precision not null check (lng between -180 and 180),
  active     boolean not null default true,
  sort       integer not null default 0,
  created_at timestamptz not null default now()
);
insert into public.places (name, area, lat, lng, sort)
select v.name, v.area, v.lat, v.lng, v.sort from (values
  ('Ishaka Town',         'Ishaka',   -0.5440, 30.1375, 1),
  ('KIU Western Campus',  'Ishaka',   -0.5465, 30.1410, 2),
  ('Bushenyi Town',       'Bushenyi', -0.5385, 30.1850, 3),
  ('Nyakabirizi',         'Bushenyi', -0.5300, 30.1650, 4)) v(name, area, lat, lng, sort)
where not exists (select 1 from public.places p where p.name = v.name);

-- ---------- trip chat ----------
create table if not exists public.trip_messages (
  id          bigserial primary key,
  trip_id     uuid not null references public.trips(id) on delete cascade,
  sender_role text not null check (sender_role in ('rider','captain','host')),
  sender_user uuid references auth.users(id) on delete set null,
  body        text not null check (length(body) between 1 and 1000),
  created_at  timestamptz not null default now()
);
create index if not exists trip_messages_trip_idx on public.trip_messages (trip_id, id);
create index if not exists trip_messages_sender_idx on public.trip_messages (sender_user);

-- ---------- support threads ----------
create table if not exists public.support_messages (
  id          bigserial primary key,
  ticket_id   uuid not null references public.support_tickets(id) on delete cascade,
  sender_role text not null check (sender_role in ('user','host')),
  body        text not null check (length(body) between 1 and 2000),
  created_at  timestamptz not null default now()
);
create index if not exists support_messages_ticket_idx on public.support_messages (ticket_id, id);
-- Earlier tickets become threads (question + Host reply).
insert into public.support_messages (ticket_id, sender_role, body, created_at)
select k.id, 'user', k.body, k.created_at from public.support_tickets k
where not exists (select 1 from public.support_messages m where m.ticket_id = k.id);
insert into public.support_messages (ticket_id, sender_role, body, created_at)
select k.id, 'host', k.reply, coalesce(k.replied_at, k.updated_at) from public.support_tickets k
where k.reply is not null
  and not exists (select 1 from public.support_messages m where m.ticket_id = k.id and m.sender_role = 'host');

-- ---------- row-level security ----------
alter table public.vehicle_classes  enable row level security;
alter table public.places           enable row level security;
alter table public.trip_messages    enable row level security;
alter table public.support_messages enable row level security;

create policy "vehicle_classes: readable" on public.vehicle_classes
  for select to authenticated using (true);
create policy "places: active ones, or admin" on public.places
  for select to authenticated using (active or (select internal.is_admin()));
create policy "trip_messages: the trip's rider, captain, or admin" on public.trip_messages
  for select to authenticated using (
    exists (select 1 from public.trips t where t.id = trip_id
            and (t.rider_id = (select internal.my_rider_id()) or t.captain_id = (select internal.my_captain_id())))
    or (select internal.is_admin()));
create policy "support_messages: ticket owner or admin" on public.support_messages
  for select to authenticated using (
    exists (select 1 from public.support_tickets k where k.id = ticket_id and k.user_id = (select auth.uid()))
    or (select internal.is_admin()));

-- Riders may see the vehicle photos (never ID or licence) of approved special-class captains.
create or replace function internal.is_showcase_captain(p_folder text) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.captains c
                 where c.id::text = p_folder and c.class_status = 'approved' and c.kyc = 'approved')
$$;
grant execute on function internal.is_showcase_captain(text) to authenticated, service_role;
create policy "captain-docs: special-class vehicle photos" on storage.objects
  for select to authenticated
  using (bucket_id = 'captain-docs'
         and split_part(name, '/', 2) like 'vehicle\_%'
         and internal.is_showcase_captain(split_part(name, '/', 1)));

alter publication supabase_realtime add table public.trip_messages, public.support_messages;

-- ---------- helpers ----------
-- Can this captain serve this trip's class? Standard trips go to captains with no special
-- class (or a class that also serves standard trips); special trips only to captains
-- approved in exactly that class.
create or replace function internal.class_fits(c_product public.product, c_class text, c_class_status text,
  t_product public.product, t_class text) returns boolean
language sql stable security definer set search_path = '' as $$
  select case
    when t_class is null then c_product = t_product
      and (c_class is null or coalesce((select v.serves_standard from public.vehicle_classes v where v.code = c_class), false))
    else c_class = t_class and c_class_status = 'approved'
  end
$$;

create or replace function internal.class_fare(p_class text, p_distance_m integer, p_duration_s integer, p_surge numeric)
returns integer language plpgsql stable security definer set search_path = '' as $$
declare v public.vehicle_classes; raw numeric;
begin
  select * into v from public.vehicle_classes where code = p_class;
  if v.code is null then raise exception 'Unknown vehicle class %', p_class; end if;
  raw := (v.base + v.per_km * p_distance_m / 1000.0 + v.per_min * p_duration_s / 60.0) * p_surge;
  return greatest(v.min_fare, (round(raw / 100) * 100)::integer);
end $$;

-- Proximity + availability queue.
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
      and (t.payment_method <> 'cash' or cp.wallet >= s.wallet_min_cash)
      and (not s.require_kyc or c.kyc = 'approved')
      and not (c.id = any (t.passed_by))
      and not exists (select 1 from public.trips o
                      where o.offer_captain_id = c.id and o.status = 'dispatching' and o.id <> t.id)
  ) x where x.d <= s.search_radius_m;
  return q;
end $$;

-- A rider/captain/host's role on a trip (null = none).
create or replace function internal.trip_role(p_trip uuid) returns text
language sql stable security definer set search_path = '' as $$
  select case
    when t.rider_id = internal.my_rider_id() then 'rider'
    when t.captain_id is not null and t.captain_id = internal.my_captain_id() then 'captain'
    when internal.is_admin() then 'host' end
  from public.trips t where t.id = p_trip
$$;

-- ---------- one task at a time ----------
create or replace function public.accept_trip(p_trip uuid)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips;
begin
  if exists (select 1 from public.trips where captain_id = cid and status in ('accepted','arrived','in_progress')) then
    raise exception 'Finish your current trip first';
  end if;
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

drop function if exists public.claim_trip(uuid);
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
  if t.payment_method = 'cash' and cp.wallet < s.wallet_min_cash then
    raise exception 'Cash rides need a float of at least UGX %. Top up first.', to_char(s.wallet_min_cash, 'FM999,999,999');
  end if;
  update public.trips set status = 'accepted', captain_id = cid, accepted_at = now(),
    offer_captain_id = null, offer_expires_at = null, updated_at = now()
  where id = p_trip returning * into t;
  update public.captains set status = 'on_trip', available_since = null, updated_at = now() where id = cid;
  return t;
end $$;

-- All open requests this captain could take (refreshed by the app every 30 s).
drop function if exists public.captain_open_trips();
create function public.captain_open_trips()
returns table (id uuid, product public.product, payment_method public.payment_method, fare integer,
               distance_m integer, pickup_label text, dropoff_label text, zone text,
               waiting_s integer, away_m integer, kind text, vehicle_class text,
               pickup_lat float8, pickup_lng float8)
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
           t.kind, t.vehicle_class, t.pickup_lat, t.pickup_lng
    from public.trips t
    where t.status = 'dispatching' and t.offer_captain_id is null
      and internal.class_fits(c.product, c.vehicle_class, c.class_status, t.product, t.vehicle_class)
      and t.requested_at >= now() - make_interval(secs => s.open_trip_ttl_s)
    order by 10 nulls last, t.requested_at;
end $$;

-- ---------- contact + chat (only while the trip is live) ----------
create or replace function public.trip_contact(p_trip uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t public.trips; role text := internal.trip_role(p_trip); rr public.riders; cc public.captains; cp public.captain_private;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if role is null then raise exception 'Not your trip'; end if;
  select * into t from public.trips where id = p_trip;
  if t.status not in ('accepted','arrived','in_progress') and role <> 'host' then
    raise exception 'Contact details are shared only while the trip is on';
  end if;
  select * into rr from public.riders where id = t.rider_id;
  select * into cc from public.captains where id = t.captain_id;
  select * into cp from public.captain_private where captain_id = t.captain_id;
  return case role
    when 'rider' then jsonb_build_object('role', 'captain', 'name', cc.name, 'phone', cp.phone)
    when 'captain' then jsonb_build_object('role', 'rider', 'name', rr.name, 'phone', rr.phone,
        'recipient_name', t.recipient_name, 'recipient_phone', t.recipient_phone)
    else jsonb_build_object('rider', jsonb_build_object('name', rr.name, 'phone', rr.phone),
                            'captain', jsonb_build_object('name', cc.name, 'phone', cp.phone)) end;
end $$;

create or replace function public.send_trip_message(p_trip uuid, p_body text)
returns public.trip_messages language plpgsql security definer set search_path = '' as $$
declare role text := internal.trip_role(p_trip); st public.trip_status; m public.trip_messages;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  if role is null then raise exception 'Not your trip'; end if;
  select status into st from public.trips where id = p_trip;
  if st not in ('accepted','arrived','in_progress') then
    raise exception 'Chat opens when a captain accepts and closes when the trip ends';
  end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'Write a message'; end if;
  if length(p_body) > 1000 then raise exception 'Keep messages under 1,000 characters'; end if;
  insert into public.trip_messages (trip_id, sender_role, sender_user, body)
  values (p_trip, role, auth.uid(), trim(p_body)) returning * into m;
  return m;
end $$;

-- ---------- support threads ----------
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
  insert into public.support_messages (ticket_id, sender_role, body) values (tk.id, 'user', trim(p_body));
  return tk;
end $$;

create or replace function public.send_support_message(p_ticket uuid, p_body text)
returns public.support_messages language plpgsql security definer set search_path = '' as $$
declare tk public.support_tickets; role text; m public.support_messages;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into tk from public.support_tickets where id = p_ticket for update;
  if tk.id is null then raise exception 'Request not found'; end if;
  role := case when tk.user_id = auth.uid() then 'user' when internal.is_admin() then 'host' end;
  if role is null then raise exception 'Request not found'; end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'Write a message'; end if;
  if length(p_body) > 2000 then raise exception 'Keep the message under 2,000 characters'; end if;
  insert into public.support_messages (ticket_id, sender_role, body) values (p_ticket, role, trim(p_body)) returning * into m;
  update public.support_tickets set
    status = case when role = 'user' then 'open' else 'answered' end,
    reply = case when role = 'host' then trim(p_body) else reply end,
    replied_at = case when role = 'host' then now() else replied_at end,
    updated_at = now()
  where id = p_ticket;
  return m;
end $$;

-- Host replies now post into the thread too.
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
  insert into public.support_messages (ticket_id, sender_role, body) values (p_ticket, 'host', trim(p_reply));
  return tk;
end $$;

-- Host opens a chat with a rider or captain.
create or replace function public.admin_start_chat(p_user uuid, p_app text, p_subject text, p_body text)
returns public.support_tickets language plpgsql security definer set search_path = '' as $$
declare tk public.support_tickets; nm text; ct text;
begin
  perform internal.require_admin();
  if p_app not in ('rides','captain') then raise exception 'Choose rides or captain'; end if;
  if coalesce(trim(p_body), '') = '' then raise exception 'Write a message'; end if;
  if p_app = 'captain' then
    select c.name, cp.phone into nm, ct from public.captains c
      join public.captain_private cp on cp.captain_id = c.id where c.user_id = p_user;
  else
    select r.name, r.phone into nm, ct from public.riders r where r.user_id = p_user;
  end if;
  if nm is null then raise exception 'That person is not registered in Oriwa %', initcap(p_app); end if;
  insert into public.support_tickets (user_id, app, name, contact, subject, body, status, reply, replied_at)
  values (p_user, p_app, nm, ct, coalesce(nullif(trim(p_subject), ''), 'Message from Oriwa'), trim(p_body),
          'answered', trim(p_body), now())
  returning * into tk;
  insert into public.support_messages (ticket_id, sender_role, body) values (tk.id, 'host', trim(p_body));
  return tk;
end $$;

-- ---------- special layer: captains ----------
create or replace function public.captain_apply_class(p_class text, p_make text, p_model text,
  p_color text default null, p_year integer default null, p_capacity text default null)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); v public.vehicle_classes; c public.captains;
begin
  if coalesce(trim(p_make), '') = '' or coalesce(trim(p_model), '') = '' then
    raise exception 'Add the vehicle make and model';
  end if;
  if p_class is not null then
    select * into v from public.vehicle_classes where code = p_class;
    if v.code is null then raise exception 'Unknown vehicle class'; end if;
  end if;
  update public.captains set
    vehicle_class = p_class,
    class_status  = case when p_class is null then 'none' else 'pending' end,
    product       = coalesce(v.product, product),
    vehicle_make  = trim(p_make), vehicle_model = trim(p_model),
    vehicle_color = nullif(trim(p_color), ''), vehicle_year = p_year,
    capacity      = nullif(trim(p_capacity), ''), updated_at = now()
  where id = cid returning * into c;
  return c;
end $$;

-- ---------- special layer: riders ----------
-- Every class with its upfront price and how many approved captains are free nearby.
create or replace function public.quote_classes(p_pickup_lat float8, p_pickup_lng float8,
  p_dropoff_lat float8, p_dropoff_lng float8)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare e record; s public.settings := internal.settings();
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  e := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  return (select coalesce(jsonb_agg(jsonb_build_object(
      'code', v.code, 'label', v.label, 'description', v.description, 'product', v.product, 'enabled', v.enabled,
      'fare', internal.class_fare(v.code, e.distance_m, e.duration_s, internal.compute_surge(v.product)),
      'distance_m', e.distance_m, 'duration_s', e.duration_s,
      'available', (select count(*) from public.captains c
                    where c.vehicle_class = v.code and c.class_status = 'approved' and c.status = 'online'
                      and c.lat is not null
                      and internal.haversine_m(c.lat, c.lng, p_pickup_lat, p_pickup_lng) <= s.search_radius_m)
    ) order by v.sort, v.code), '[]') from public.vehicle_classes v);
end $$;

-- Approved captains of a class near the pickup, with their car details and photo paths.
create or replace function public.class_captains(p_class text, p_pickup_lat float8, p_pickup_lng float8)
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
      'away_m', round(internal.haversine_m(c.lat, c.lng, p_pickup_lat, p_pickup_lng)),
      'photos', (select coalesce(jsonb_object_agg(d.doc_type, d.path), '{}') from public.captain_documents d
                 where d.captain_id = c.id and d.doc_type in ('vehicle_outside','vehicle_inside'))) as x
    from public.captains c
    where c.vehicle_class = p_class and c.class_status = 'approved' and c.kyc = 'approved'
      and c.status = 'online' and c.lat is not null
      and internal.haversine_m(c.lat, c.lng, p_pickup_lat, p_pickup_lng) <= s.search_radius_m * 2) q);
end $$;

-- request_trip gains the special layer: a vehicle class and, optionally, a chosen captain.
drop function if exists public.request_trip(public.product, float8, float8, text, float8, float8, text,
  public.payment_method, text, text, text, text, timestamptz, text);
create function public.request_trip(
  p_product public.product,
  p_pickup_lat float8, p_pickup_lng float8, p_pickup_label text,
  p_dropoff_lat float8, p_dropoff_lng float8, p_dropoff_label text,
  p_payment_method public.payment_method default 'cash',
  p_kind text default 'ride',
  p_recipient_name text default null, p_recipient_phone text default null, p_parcel_note text default null,
  p_scheduled_for timestamptz default null,
  p_promo text default null,
  p_vehicle_class text default null,
  p_preferred_captain uuid default null)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); r public.riders; rt public.rates; s public.settings := internal.settings();
        v public.vehicle_classes; prod public.product := p_product;
        e record; sg numeric; v_fare integer; disc integer := 0; t public.trips; q uuid[];
begin
  select * into r from public.riders where id = rid;
  if r.blocked then
    raise exception 'Your Oriwa Rides account is suspended. Contact Oriwa support.';
  end if;

  if p_vehicle_class is not null then
    select * into v from public.vehicle_classes where code = p_vehicle_class;
    if v.code is null then raise exception 'Unknown vehicle class'; end if;
    if not v.enabled then raise exception '% is currently unavailable', v.label; end if;
    prod := v.product;
    if coalesce(p_kind, 'ride') <> 'ride' then raise exception 'Choose a normal parcel delivery, or a truck for goods'; end if;
    if p_preferred_captain is not null and not exists (select 1 from public.captains c
        where c.id = p_preferred_captain and c.vehicle_class = p_vehicle_class and c.class_status = 'approved') then
      raise exception 'That captain is not available in %', v.label;
    end if;
  else
    if p_preferred_captain is not null then raise exception 'Choose a captain from the special layer'; end if;
    select * into rt from public.rates where product = prod;
    if not rt.enabled then raise exception '% is currently unavailable', coalesce(rt.label, prod::text); end if;
  end if;

  if coalesce(p_kind, 'ride') not in ('ride','delivery') then raise exception 'Unknown request type %', p_kind; end if;
  if p_kind = 'delivery' then
    if not s.deliveries_enabled then raise exception 'Deliveries are currently unavailable'; end if;
    if prod <> 'boda' then raise exception 'Deliveries go by boda'; end if;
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
    sg := 1.0;
  else
    if exists (select 1 from public.trips where rider_id = rid
               and status in ('dispatching','accepted','arrived','in_progress')) then
      raise exception 'You already have an active trip';
    end if;
    sg := internal.compute_surge(prod);
  end if;

  e := internal.estimate(p_pickup_lat, p_pickup_lng, p_dropoff_lat, p_dropoff_lng);
  v_fare := case when p_vehicle_class is not null then internal.class_fare(p_vehicle_class, e.distance_m, e.duration_s, sg)
                 else internal.fare(prod, e.distance_m, e.duration_s, sg) end
          + case when p_kind = 'delivery' then s.delivery_fee else 0 end;
  if nullif(trim(coalesce(p_promo, '')), '') is not null then
    disc := internal.promo_discount(p_promo, rid, prod, v_fare);
  end if;

  insert into public.trips (rider_id, rider_name, product, status, payment_method, payment_status, surge, zone,
    pickup_lat, pickup_lng, pickup_label, dropoff_lat, dropoff_lng, dropoff_label,
    distance_m, duration_s, fare, kind, recipient_name, recipient_phone, parcel_note,
    scheduled_for, promo_code, discount, vehicle_class, preferred_captain_id)
  values (rid, r.name, prod,
    case when p_scheduled_for is null then 'dispatching'::public.trip_status else 'requested'::public.trip_status end,
    p_payment_method,
    case when p_payment_method <> 'cash' and disc >= v_fare then 'paid' else 'unpaid' end,
    sg, internal.zone_for(p_pickup_lat, p_pickup_lng),
    p_pickup_lat, p_pickup_lng, p_pickup_label, p_dropoff_lat, p_dropoff_lng, p_dropoff_label,
    e.distance_m, e.duration_s, v_fare, coalesce(p_kind, 'ride'),
    nullif(trim(p_recipient_name), ''), nullif(trim(p_recipient_phone), ''), nullif(trim(p_parcel_note), ''),
    p_scheduled_for, case when disc > 0 then upper(trim(p_promo)) end, disc, p_vehicle_class, p_preferred_captain)
  returning * into t;

  if p_scheduled_for is null then
    q := internal.build_queue(t.id);
    if coalesce(array_length(q, 1), 0) > 0 then
      update public.trips set offer_queue = q where id = t.id;
      perform internal.offer_next(t.id);
    end if;
  end if;
  select * into t from public.trips where id = t.id;
  return t;
end $$;

-- Home-screen config now includes places, classes and the offer window.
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
    'offer_seconds', s.offer_ttl_s,
    'board_refresh_s', s.board_refresh_s,
    'services', (select coalesce(jsonb_agg(jsonb_build_object(
        'product', r.product, 'label', coalesce(r.label, r.product::text), 'tagline', r.tagline,
        'enabled', r.enabled) order by r.product), '[]') from public.rates r),
    'classes', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', v.code, 'label', v.label, 'description', v.description, 'enabled', v.enabled,
        'base', v.base, 'per_km', v.per_km, 'min_fare', v.min_fare) order by v.sort, v.code), '[]')
      from public.vehicle_classes v),
    'places', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', p.id, 'name', p.name, 'area', p.area, 'lat', p.lat, 'lng', p.lng) order by p.sort, p.name), '[]')
      from public.places p where p.active),
    'announcements', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'title', a.title, 'body', a.body) order by a.starts_at desc), '[]')
      from public.announcements a
      where a.active and a.starts_at <= now() and (a.ends_at is null or a.ends_at > now())
        and a.audience in ('all', case when p_app = 'captain' then 'captains' else 'riders' end)));
end $$;

-- ---------- Host ----------
create or replace function public.admin_set_dispatch(p_mode text default null, p_offer_seconds integer default null,
  p_radius_m integer default null, p_band_m integer default null)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if p_mode is not null and p_mode not in ('balanced','nearest','waiting') then
    raise exception 'Mode must be balanced, nearest or waiting';
  end if;
  if p_offer_seconds is not null and p_offer_seconds not between 10 and 120 then
    raise exception 'Offer time must be 10–120 seconds';
  end if;
  if p_radius_m is not null and p_radius_m not between 500 and 30000 then
    raise exception 'Search radius must be 500 m – 30 km';
  end if;
  update public.settings set dispatch_mode = coalesce(p_mode, dispatch_mode),
    offer_ttl_s = coalesce(p_offer_seconds, offer_ttl_s), search_radius_m = coalesce(p_radius_m, search_radius_m),
    proximity_band_m = coalesce(p_band_m, proximity_band_m), updated_at = now()
  where id = 1 returning * into s;
  return s;
end $$;

-- Allocate (or re-allocate) a captain to a passenger.
create or replace function public.admin_assign_trip(p_trip uuid, p_captain uuid)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare t public.trips; c public.captains; old uuid;
begin
  perform internal.require_admin();
  select * into t from public.trips where id = p_trip for update;
  if t.id is null then raise exception 'Trip not found'; end if;
  if t.status not in ('requested','dispatching','accepted','arrived') then
    raise exception 'Only waiting or not-yet-started trips can be allocated';
  end if;
  select * into c from public.captains where id = p_captain for update;
  if c.id is null then raise exception 'Captain not found'; end if;
  if c.kyc <> 'approved' then raise exception '% is not verified yet', c.name; end if;
  if c.id is distinct from t.captain_id and (c.status = 'on_trip' or exists (select 1 from public.trips o
      where o.captain_id = c.id and o.status in ('accepted','arrived','in_progress'))) then
    raise exception '% is already on a trip', c.name;
  end if;
  if not internal.class_fits(c.product, c.vehicle_class, c.class_status, t.product, t.vehicle_class) then
    raise exception '% cannot serve this % request', c.name,
      coalesce((select label from public.vehicle_classes where code = t.vehicle_class), t.product::text);
  end if;
  old := t.captain_id;
  -- release any offer this captain was holding on another trip
  update public.trips set passed_by = array_append(passed_by, c.id) where offer_captain_id = c.id and status = 'dispatching' and id <> p_trip;
  perform internal.offer_next(o.id) from public.trips o where o.offer_captain_id = c.id and o.status = 'dispatching' and o.id <> p_trip;
  update public.trips set status = case when t.status = 'arrived' and old = c.id then 'arrived'::public.trip_status
                                        else 'accepted'::public.trip_status end,
    captain_id = c.id, accepted_at = now(), offer_captain_id = null, offer_expires_at = null,
    assigned_by_host = true, updated_at = now()
  where id = p_trip returning * into t;
  update public.captains set status = 'on_trip', available_since = null, updated_at = now() where id = c.id;
  if old is not null and old <> c.id then
    update public.captains set status = 'online', available_since = now(), updated_at = now()
    where id = old and status = 'on_trip';
  end if;
  return t;
end $$;

create or replace function public.admin_save_class(p_code text, p_label text, p_description text,
  p_product public.product, p_base integer, p_per_km integer, p_per_min integer, p_min_fare integer,
  p_enabled boolean default true, p_serves_standard boolean default false, p_sort integer default 0)
returns public.vehicle_classes language plpgsql security definer set search_path = '' as $$
declare v public.vehicle_classes; c text := lower(trim(p_code));
begin
  perform internal.require_admin();
  if c !~ '^[a-z_]{2,20}$' then raise exception 'Class codes are 2–20 lowercase letters or _, e.g. small_truck'; end if;
  if coalesce(trim(p_label), '') = '' then raise exception 'Add a name'; end if;
  if least(p_base, p_per_km, p_per_min, p_min_fare) < 0 then raise exception 'Rates cannot be negative'; end if;
  insert into public.vehicle_classes (code, label, description, product, base, per_km, per_min, min_fare, enabled, serves_standard, sort)
  values (c, trim(p_label), nullif(trim(p_description), ''), p_product, p_base, p_per_km, p_per_min, p_min_fare,
          coalesce(p_enabled, true), coalesce(p_serves_standard, false), coalesce(p_sort, 0))
  on conflict (code) do update set label = excluded.label, description = excluded.description, product = excluded.product,
    base = excluded.base, per_km = excluded.per_km, per_min = excluded.per_min, min_fare = excluded.min_fare,
    enabled = excluded.enabled, serves_standard = excluded.serves_standard, sort = excluded.sort, updated_at = now()
  returning * into v;
  return v;
end $$;

-- Approve / reject a captain for their special class and give them an Oriwa grade (1–5).
create or replace function public.admin_set_class_status(p_captain uuid, p_status text, p_grade integer default null,
  p_class text default null)
returns public.captains language plpgsql security definer set search_path = '' as $$
declare c public.captains; missing text[];
begin
  perform internal.require_admin();
  if p_status not in ('none','pending','approved','rejected') then raise exception 'Unknown status'; end if;
  if p_grade is not null and p_grade not between 1 and 5 then raise exception 'Grade must be 1–5'; end if;
  select * into c from public.captains where id = p_captain for update;
  if c.id is null then raise exception 'Captain not found'; end if;
  if p_class is not null then
    if not exists (select 1 from public.vehicle_classes where code = p_class) then raise exception 'Unknown vehicle class'; end if;
    c.vehicle_class := p_class;
  end if;
  if p_status = 'approved' then
    if c.vehicle_class is null then raise exception 'Choose a vehicle class first'; end if;
    if c.kyc <> 'approved' then raise exception 'Verify % first (KYC)', c.name; end if;
    missing := internal.missing_documents(p_captain);
    if array_length(missing, 1) > 0 then raise exception 'Missing documents: %', array_to_string(missing, ', '); end if;
  end if;
  update public.captains set vehicle_class = case when p_status = 'none' then null else c.vehicle_class end,
    class_status = p_status,
    product = coalesce((select v.product from public.vehicle_classes v where v.code = c.vehicle_class and p_status <> 'none'), product),
    host_grade = coalesce(p_grade, host_grade), updated_at = now()
  where id = p_captain returning * into c;
  return c;
end $$;

create or replace function public.admin_save_place(p_id uuid, p_name text, p_area text, p_lat float8, p_lng float8,
  p_active boolean default true)
returns public.places language plpgsql security definer set search_path = '' as $$
declare p public.places;
begin
  perform internal.require_admin();
  if coalesce(trim(p_name), '') = '' then raise exception 'Add a place name'; end if;
  if p_lat is null or p_lng is null then raise exception 'Set the place on the map'; end if;
  if p_id is null then
    insert into public.places (name, area, lat, lng, active) values (trim(p_name), nullif(trim(p_area), ''), p_lat, p_lng, coalesce(p_active, true))
    returning * into p;
  else
    update public.places set name = trim(p_name), area = nullif(trim(p_area), ''), lat = p_lat, lng = p_lng,
      active = coalesce(p_active, active) where id = p_id returning * into p;
    if p.id is null then raise exception 'Place not found'; end if;
  end if;
  return p;
end $$;

create or replace function public.admin_delete_place(p_id uuid)
returns void language plpgsql security definer set search_path = '' as $$
begin
  perform internal.require_admin();
  delete from public.places where id = p_id;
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
      'support_phone', s.support_phone, 'commission', s.commission, 'wallet_min_cash', s.wallet_min_cash,
      'dispatch_mode', s.dispatch_mode, 'offer_seconds', s.offer_ttl_s, 'search_radius_m', s.search_radius_m,
      'proximity_band_m', s.proximity_band_m),
    'stats', jsonb_build_object(
      'captains_on', (select count(*) from public.captains where status in ('online','on_trip')),
      'pending_kyc', (select count(*) from public.captains where kyc = 'pending'),
      'pending_class', (select count(*) from public.captains where class_status = 'pending'),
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
        'id', c.id, 'user_id', c.user_id, 'name', c.name, 'product', c.product, 'plate', c.plate, 'helmet', c.helmet,
        'kyc', c.kyc, 'status', c.status, 'rating', c.rating, 'wallet', cp.wallet, 'lat', c.lat, 'lng', c.lng,
        'phone', cp.phone, 'nin', cp.nin, 'permit_class', cp.permit_class, 'stage', cp.stage,
        'emergency_contacts', cp.emergency_contacts,
        'vehicle_class', c.vehicle_class, 'class_status', c.class_status, 'host_grade', c.host_grade,
        'vehicle_make', c.vehicle_make, 'vehicle_model', c.vehicle_model, 'vehicle_color', c.vehicle_color,
        'vehicle_year', c.vehicle_year, 'capacity', c.capacity,
        'active_trip', (select t.id from public.trips t where t.captain_id = c.id
                        and t.status in ('accepted','arrived','in_progress') limit 1),
        'documents', (select coalesce(jsonb_object_agg(d.doc_type, d.path), '{}')
                      from public.captain_documents d where d.captain_id = c.id),
        'missing_documents', to_jsonb(internal.missing_documents(c.id))
      ) order by c.created_at), '[]')
      from public.captains c join public.captain_private cp on cp.captain_id = c.id),
    -- Who is linked to whom right now.
    'links', (select coalesce(jsonb_agg(jsonb_build_object(
        'trip_id', t.id, 'status', t.status, 'kind', t.kind, 'vehicle_class', t.vehicle_class,
        'assigned_by_host', t.assigned_by_host, 'fare', t.fare, 'discount', t.discount,
        'rider_name', rr.name, 'rider_phone', rr.phone, 'rider_user_id', rr.user_id,
        'captain_id', c.id, 'captain_name', c.name, 'captain_phone', cp.phone, 'captain_user_id', c.user_id,
        'plate', c.plate, 'captain_lat', c.lat, 'captain_lng', c.lng,
        'offered_to', (select oc.name from public.captains oc where oc.id = t.offer_captain_id),
        'pickup_label', t.pickup_label, 'dropoff_label', t.dropoff_label,
        'pickup_lat', t.pickup_lat, 'pickup_lng', t.pickup_lng, 'dropoff_lat', t.dropoff_lat, 'dropoff_lng', t.dropoff_lng,
        'requested_at', t.requested_at
      ) order by t.requested_at desc), '[]')
      from public.trips t join public.riders rr on rr.id = t.rider_id
      left join public.captains c on c.id = t.captain_id
      left join public.captain_private cp on cp.captain_id = c.id
      where t.status in ('dispatching','accepted','arrived','in_progress')),
    'trips', (select coalesce(jsonb_agg(to_jsonb(t) order by t.requested_at desc), '[]') from (
        select id, rider_name, captain_id, product, status, payment_method, payment_status, surge, zone,
               pickup_label, dropoff_label, distance_m, fare, commission, discount, promo_code, kind, vehicle_class,
               recipient_name, recipient_phone, requested_at, assigned_by_host,
               (status = 'dispatching' and offer_captain_id is null) as open
        from public.trips where status <> 'requested' order by requested_at desc limit 30) t),
    'scheduled', (select coalesce(jsonb_agg(to_jsonb(t) order by t.scheduled_for), '[]') from (
        select id, rider_name, product, kind, vehicle_class, payment_method, pickup_label, dropoff_label, fare, discount,
               scheduled_for
        from public.trips where status = 'requested' order by scheduled_for limit 50) t),
    'riders', (select coalesce(jsonb_agg(to_jsonb(x) order by x.created_at desc), '[]') from (
        select r.id, r.user_id, r.name, r.phone, r.blocked, r.blocked_reason, r.created_at,
               count(t.id) filter (where t.status = 'completed') as completed,
               count(t.id) filter (where t.status = 'cancelled' and t.cancel_reason like 'rider:%') as cancelled
        from public.riders r left join public.trips t on t.rider_id = r.id
        group by r.id order by r.created_at desc limit 200) x),
    'classes', (select coalesce(jsonb_agg(to_jsonb(v) order by v.sort, v.code), '[]') from public.vehicle_classes v),
    'places', (select coalesce(jsonb_agg(to_jsonb(p) order by p.sort, p.name), '[]') from public.places p),
    'promos', (select coalesce(jsonb_agg(jsonb_build_object(
        'code', p.code, 'description', p.description, 'kind', p.kind, 'value', p.value,
        'max_discount', p.max_discount, 'product', p.product, 'max_uses', p.max_uses,
        'per_rider', p.per_rider, 'active', p.active, 'expires_at', p.expires_at,
        'uses', (select count(*) from public.promo_redemptions pr where pr.code = p.code),
        'cost', (select coalesce(sum(pr.discount), 0) from public.promo_redemptions pr where pr.code = p.code)
      ) order by p.created_at desc), '[]') from public.promos p),
    'announcements', (select coalesce(jsonb_agg(to_jsonb(a) order by a.created_at desc), '[]') from (
        select * from public.announcements order by created_at desc limit 30) a),
    'tickets', (select coalesce(jsonb_agg(to_jsonb(k) order by (k.status = 'open') desc, k.updated_at desc), '[]') from (
        select id, user_id, app, name, contact, trip_id, subject, body, status, reply, replied_at, created_at, updated_at
        from public.support_tickets order by (status = 'open') desc, updated_at desc limit 60) k)
  );
end $$;

-- ---------- grants ----------
revoke all on function internal.class_fits(public.product, text, text, public.product, text),
  internal.class_fare(text, integer, integer, numeric), internal.trip_role(uuid)
  from public, anon, authenticated;
grant execute on function internal.class_fits(public.product, text, text, public.product, text),
  internal.class_fare(text, integer, integer, numeric), internal.trip_role(uuid) to service_role;

revoke execute on function
  public.claim_trip(uuid),
  public.captain_open_trips(),
  public.trip_contact(uuid),
  public.send_trip_message(uuid, text),
  public.send_support_message(uuid, text),
  public.admin_start_chat(uuid, text, text, text),
  public.captain_apply_class(text, text, text, text, integer, text),
  public.quote_classes(float8, float8, float8, float8),
  public.class_captains(text, float8, float8),
  public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method,
                      text, text, text, text, timestamptz, text, text, uuid),
  public.admin_set_dispatch(text, integer, integer, integer),
  public.admin_assign_trip(uuid, uuid),
  public.admin_save_class(text, text, text, public.product, integer, integer, integer, integer, boolean, boolean, integer),
  public.admin_set_class_status(uuid, text, integer, text),
  public.admin_save_place(uuid, text, text, float8, float8, boolean),
  public.admin_delete_place(uuid)
from public, anon;
grant execute on function
  public.claim_trip(uuid),
  public.captain_open_trips(),
  public.trip_contact(uuid),
  public.send_trip_message(uuid, text),
  public.send_support_message(uuid, text),
  public.admin_start_chat(uuid, text, text, text),
  public.captain_apply_class(text, text, text, text, integer, text),
  public.quote_classes(float8, float8, float8, float8),
  public.class_captains(text, float8, float8),
  public.request_trip(public.product, float8, float8, text, float8, float8, text, public.payment_method,
                      text, text, text, text, timestamptz, text, text, uuid),
  public.admin_set_dispatch(text, integer, integer, integer),
  public.admin_assign_trip(uuid, uuid),
  public.admin_save_class(text, text, text, public.product, integer, integer, integer, integer, boolean, boolean, integer),
  public.admin_set_class_status(uuid, text, integer, text),
  public.admin_save_place(uuid, text, text, float8, float8, boolean),
  public.admin_delete_place(uuid)
to authenticated;
