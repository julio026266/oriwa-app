-- Oriwa on Supabase — 10: estimated vs final fare.
--
-- The price shown when booking is an ESTIMATE (pickup → chosen drop-off). When the
-- captain completes the trip, the app sends the GPS point where the passenger was
-- actually dropped off; the FINAL fare is priced from pickup to that point with the
-- same rates, surge and class, and that final amount is what the rider pays (cash or
-- mobile money) and what commission and settlement use.

alter table public.trips
  add column if not exists estimated_fare       integer,
  add column if not exists estimated_distance_m integer,
  add column if not exists final_dropoff_lat    double precision,
  add column if not exists final_dropoff_lng    double precision,
  add column if not exists final_distance_m     integer;
update public.trips set estimated_fare = fare, estimated_distance_m = distance_m where estimated_fare is null;

-- Every new trip keeps its booking-time estimate.
create or replace function internal.trips_keep_estimate() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  new.estimated_fare := coalesce(new.estimated_fare, new.fare);
  new.estimated_distance_m := coalesce(new.estimated_distance_m, new.distance_m);
  return new;
end $$;
drop trigger if exists trips_keep_estimate on public.trips;
create trigger trips_keep_estimate before insert on public.trips
  for each row execute function internal.trips_keep_estimate();

-- Price a trip from its pickup to where the passenger was really dropped off.
create or replace function internal.final_fare(t public.trips, p_lat float8, p_lng float8,
  out fare integer, out distance_m integer, out duration_s integer)
language plpgsql stable security definer set search_path = '' as $$
declare e record; s public.settings := internal.settings();
begin
  e := internal.estimate(t.pickup_lat, t.pickup_lng, p_lat, p_lng);
  distance_m := e.distance_m; duration_s := e.duration_s;
  fare := case when t.vehicle_class is not null
               then internal.class_fare(t.vehicle_class, e.distance_m, e.duration_s, t.surge)
               else internal.fare(t.product, e.distance_m, e.duration_s, t.surge) end
          + case when t.kind = 'delivery' then s.delivery_fee else 0 end;
end $$;

drop function if exists public.advance_trip(uuid, public.trip_status);
create function public.advance_trip(p_trip uuid, p_next public.trip_status,
  p_lat float8 default null, p_lng float8 default null)
returns public.trips language plpgsql security definer set search_path = '' as $$
declare cid uuid := internal.require_captain(); t public.trips; c public.captains; expected public.trip_status;
        comm integer; f record; dlat float8; dlng float8; disc integer;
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
    -- Where was the passenger dropped off? The app's GPS point, else the captain's last GPS
    -- position sent during this trip (within 3 minutes), else the planned drop-off (fare stays the estimate).
    select * into c from public.captains where id = cid;
    if p_lat is not null and p_lng is not null then
      dlat := p_lat; dlng := p_lng;
    elsif c.lat is not null and c.updated_at > now() - interval '3 minutes'
          and t.started_at is not null and c.updated_at > t.started_at then
      dlat := c.lat; dlng := c.lng;
    end if;
    if dlat is not null then
      f := internal.final_fare(t, dlat, dlng);
      disc := least(t.discount, f.fare);
      update public.trips set fare = f.fare, distance_m = f.distance_m, duration_s = f.duration_s,
        final_dropoff_lat = dlat, final_dropoff_lng = dlng, final_distance_m = f.distance_m, discount = disc,
        payment_status = case when t.payment_method <> 'cash' and disc >= f.fare then 'paid' else payment_status end
      where id = p_trip returning * into t;
    end if;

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

revoke all on function internal.trips_keep_estimate(), internal.final_fare(public.trips, float8, float8)
  from public, anon, authenticated;
grant execute on function internal.final_fare(public.trips, float8, float8) to service_role;
revoke execute on function public.advance_trip(uuid, public.trip_status, float8, float8) from public, anon;
grant execute on function public.advance_trip(uuid, public.trip_status, float8, float8) to authenticated;
