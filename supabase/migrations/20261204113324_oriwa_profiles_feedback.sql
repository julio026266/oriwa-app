-- Oriwa: captain profile page and rider feedback (CattleMart-style seller page).
--
-- 1. public.captain_feedback: one row per rated trip, with an optional comment. It survives trip archiving.
-- 2. rate_trip(p_trip, p_stars, p_comment): older apps that send no comment still work.
-- 3. captain_profile(p_captain): what the profile page shows, including Positive / Neutral / Negative counts
--    and recent feedback. Only the rider's first name is shown and no phone numbers are returned;
--    phones stay in trip_contact while a trip is on.

create table if not exists public.captain_feedback (
  trip_id uuid primary key,
  captain_id uuid not null references public.captains (id) on delete cascade,
  rider_id uuid references public.riders (id) on delete set null,
  rider_first text,
  stars integer not null check (stars between 1 and 5),
  comment text check (comment is null or length(comment) <= 300),
  created_at timestamptz not null default now()
);
create index if not exists captain_feedback_captain_idx on public.captain_feedback (captain_id, created_at desc);
alter table public.captain_feedback enable row level security;
revoke all on public.captain_feedback from anon, authenticated;
-- No policies: read through captain_profile(), written through rate_trip().

-- Backfill ratings already given.
insert into public.captain_feedback (trip_id, captain_id, rider_id, rider_first, stars, created_at)
select t.id, t.captain_id, t.rider_id, split_part(coalesce(r.name, t.rider_name, ''), ' ', 1), t.rider_rating,
       coalesce(t.completed_at, t.updated_at, now())
from public.trips t left join public.riders r on r.id = t.rider_id
where t.rider_rating is not null and t.captain_id is not null
on conflict (trip_id) do nothing;

drop function if exists public.rate_trip(uuid, integer);
create or replace function public.rate_trip(p_trip uuid, p_stars integer, p_comment text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare rid uuid := internal.require_rider(); t public.trips; c text := nullif(trim(p_comment), '');
begin
  select * into t from public.trips where id = p_trip;
  if t.id is null or t.rider_id <> rid then raise exception 'Not your trip'; end if;
  if t.status <> 'completed' then raise exception 'You can rate a trip once it is complete'; end if;
  if p_stars not between 1 and 5 then raise exception 'Rating must be 1 to 5 stars'; end if;
  if c is not null and length(c) > 300 then raise exception 'Keep your comment under 300 characters'; end if;
  update public.trips set rider_rating = p_stars, updated_at = now() where id = p_trip;
  insert into public.captain_feedback (trip_id, captain_id, rider_id, rider_first, stars, comment)
  values (t.id, t.captain_id, rid, split_part(coalesce(t.rider_name, ''), ' ', 1), p_stars, c)
  on conflict (trip_id) do update set stars = excluded.stars, comment = coalesce(excluded.comment, captain_feedback.comment),
    created_at = now();
  update public.captains set rating = (
    select round(avg(stars)::numeric, 1) from public.captain_feedback where captain_id = t.captain_id), updated_at = now()
  where id = t.captain_id;
end $$;
revoke all on function public.rate_trip(uuid, integer, text) from public, anon;
grant execute on function public.rate_trip(uuid, integer, text) to authenticated;

create or replace function public.captain_profile(p_captain uuid)
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare c public.captains; is_admin boolean := internal.is_admin(); mine boolean;
begin
  if auth.uid() is null then raise exception 'Sign in first'; end if;
  select * into c from public.captains where id = p_captain;
  mine := c.user_id = auth.uid();
  if c.id is null or (c.kyc <> 'approved' and not is_admin and not mine) then raise exception 'Captain not found'; end if;
  return jsonb_build_object(
    'id', c.id,
    'name', case when is_admin or mine then c.name else split_part(c.name, ' ', 1) end,
    'initials', upper(left(split_part(c.name, ' ', 1), 1) || coalesce(nullif(left(split_part(c.name, ' ', 2), 1), ''),
                                                                       substr(split_part(c.name, ' ', 1), 2, 1))),
    'product', c.product, 'plate', c.plate, 'helmet', c.helmet,
    'vehicle', nullif(trim(concat_ws(' ', c.vehicle_color, c.vehicle_make, c.vehicle_model, c.vehicle_year::text)), ''),
    'vehicle_class', c.vehicle_class, 'class_approved', c.class_status = 'approved', 'grade', c.host_grade,
    'verified', c.verified_at is not null, 'verified_at', c.verified_at,
    'rating', c.rating, 'trips', c.completed_trips, 'stage', c.stage_name, 'since', c.created_at,
    'online', c.status <> 'offline',
    'photos', (select coalesce(jsonb_object_agg(d.doc_type, d.path), '{}') from public.captain_documents d
               where d.captain_id = c.id and d.doc_type in ('vehicle_outside','vehicle_inside')),
    'positive', (select count(*) from public.captain_feedback f where f.captain_id = c.id and f.stars >= 4),
    'neutral',  (select count(*) from public.captain_feedback f where f.captain_id = c.id and f.stars = 3),
    'negative', (select count(*) from public.captain_feedback f where f.captain_id = c.id and f.stars <= 2),
    'feedback', coalesce((select jsonb_agg(x order by (x ->> 'at') desc) from (
        select jsonb_build_object('who', coalesce(nullif(f.rider_first, ''), 'Rider'), 'stars', f.stars,
                 'comment', f.comment, 'at', f.created_at) x
        from public.captain_feedback f where f.captain_id = c.id
        order by f.created_at desc limit 20) q), '[]'::jsonb));
end $$;
revoke all on function public.captain_profile(uuid) from public, anon;
grant execute on function public.captain_profile(uuid) to authenticated;
