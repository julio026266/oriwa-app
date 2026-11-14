-- Oriwa — direct MTN MoMo / Airtel Money prompts (no aggregator).
-- Host → Payments → Mode: manual | direct | flutterwave.
alter table public.settings drop constraint settings_momo_mode_check;
alter table public.settings add constraint settings_momo_mode_check check (momo_mode in ('manual','direct','flutterwave'));

create or replace function public.admin_set_momo(p_mode text default null, p_mtn text default null, p_airtel text default null,
  p_name text default null)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if p_mode is not null and p_mode not in ('manual','direct','flutterwave') then
    raise exception 'Mode must be manual, direct or flutterwave';
  end if;
  update public.settings set
    momo_mode = coalesce(p_mode, momo_mode),
    mtn_number = case when p_mtn is null then mtn_number else nullif(trim(p_mtn), '') end,
    airtel_number = case when p_airtel is null then airtel_number else nullif(trim(p_airtel), '') end,
    momo_name = case when p_name is null then momo_name else nullif(trim(p_name), '') end,
    updated_at = now()
  where id = 1 returning * into s;
  return s;
end $$;

-- Host → Payments also lists automatic (MTN / Airtel / Flutterwave) payments, read-only.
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
