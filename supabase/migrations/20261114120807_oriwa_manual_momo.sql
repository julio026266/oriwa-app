-- Oriwa — manual mobile money (no payment gateway).
--
-- Captains top up, and passengers pay mobile-money fares, by sending money
-- straight to Oriwa's own MTN / Airtel numbers. They then type the transaction
-- ID from their confirmation SMS into the app. Oriwa Host checks the SMS on the
-- Oriwa phone and confirms (wallet credited, captain auto-online) or rejects.
-- The Flutterwave path stays available: switch momo_mode to 'flutterwave'.

-- ---------- settings ----------
alter table public.settings
  add column momo_mode     text not null default 'manual' check (momo_mode in ('manual','flutterwave')),
  add column mtn_number    text,
  add column airtel_number text,
  add column momo_name     text;

-- ---------- payments: manual deposits ----------
alter table public.payments
  add column rider_id    uuid references public.riders(id),
  add column txn_id      text,                      -- transaction ID from the MTN / Airtel SMS
  add column reviewed_by uuid,
  add column reviewed_at timestamptz,
  add column review_note text;

-- One transaction ID can only be claimed once per network (unless it was rejected).
create unique index payments_txn_once on public.payments (network, upper(txn_id))
  where txn_id is not null and status <> 'failed';
create index payments_pending_manual on public.payments (created_at) where provider = 'manual' and status = 'pending';
create index payments_rider_idx on public.payments (rider_id);

drop policy "payments: own captain or admin" on public.payments;
create policy "payments: own captain, own rider or admin" on public.payments
  for select to authenticated
  using (captain_id = (select internal.my_captain_id())
         or rider_id = (select internal.my_rider_id())
         or (select internal.is_admin()));

-- ---------- submit a deposit (captain top-up or passenger fare) ----------
create function public.submit_manual_payment(p_purpose text, p_network text, p_phone text, p_txn_id text,
  p_amount integer default null, p_trip uuid default null)
returns public.payments language plpgsql security definer set search_path = '' as $$
declare
  s public.settings := internal.settings();
  net text := upper(trim(coalesce(p_network, '')));
  txn text := upper(regexp_replace(coalesce(p_txn_id, ''), '\s', '', 'g'));
  ph text := regexp_replace(coalesce(p_phone, ''), '[^0-9+]', '', 'g');
  cap uuid; rid uuid; t public.trips; amt integer; p public.payments;
begin
  if s.momo_mode <> 'manual' then raise exception 'Use the mobile-money prompt instead'; end if;
  if net not in ('MTN','AIRTEL') then raise exception 'Choose MTN or Airtel'; end if;
  if (net = 'MTN' and coalesce(s.mtn_number, '') = '') or (net = 'AIRTEL' and coalesce(s.airtel_number, '') = '') then
    raise exception 'Oriwa has not added its % number yet — pay in cash or ask Oriwa support', case net when 'MTN' then 'MTN' else 'Airtel' end;
  end if;
  if length(txn) < 6 or length(txn) > 40 then
    raise exception 'Type the transaction ID from your % SMS', case net when 'MTN' then 'MTN' else 'Airtel' end;
  end if;
  if length(ph) < 9 then raise exception 'Enter the number you sent the money from'; end if;
  if exists (select 1 from public.payments where network = net and upper(txn_id) = txn and status <> 'failed') then
    raise exception 'That transaction ID has already been used';
  end if;

  if p_purpose = 'topup' then
    cap := internal.my_captain_id();
    if cap is null then raise exception 'Register as an Oriwa Captain first'; end if;
    amt := p_amount;
    if amt is null or amt < 1000 or amt > 500000 then raise exception 'Top-ups must be between UGX 1,000 and UGX 500,000'; end if;
    if (select count(*) from public.payments where captain_id = cap and provider = 'manual' and status = 'pending') >= 3 then
      raise exception 'You already have 3 top-ups waiting for Oriwa to confirm';
    end if;
  elsif p_purpose = 'fare' then
    rid := internal.my_rider_id();
    select * into t from public.trips where id = p_trip for update;
    if t.id is null or t.rider_id is distinct from rid then raise exception 'Trip not found'; end if;
    if t.payment_method not in ('momo','airtel') then raise exception 'This trip is not a mobile-money trip'; end if;
    if t.status <> 'completed' then raise exception 'You pay the final fare when your trip is complete'; end if;
    if t.payment_status = 'paid' then raise exception 'This trip is already paid'; end if;
    if t.payment_status = 'pending' then raise exception 'Your payment is waiting for Oriwa to confirm'; end if;
    amt := t.fare - coalesce(t.discount, 0);
    if amt <= 0 then raise exception 'Nothing to pay — your promo covers this trip'; end if;
  else
    raise exception 'purpose must be topup or fare';
  end if;

  insert into public.payments (tx_ref, provider, purpose, captain_id, rider_id, trip_id, phone, network, amount, txn_id)
  values ('oriwa-manual-' || gen_random_uuid(), 'manual', p_purpose, cap, rid, t.id, ph, net, amt, txn)
  returning * into p;
  if p_purpose = 'fare' then
    update public.trips set payment_status = 'pending', updated_at = now() where id = t.id;
  end if;
  return p;
end $$;

-- ---------- Host confirms or rejects ----------
create function public.admin_review_payment(p_payment uuid, p_ok boolean, p_note text default null)
returns public.payments language plpgsql security definer set search_path = '' as $$
declare p public.payments;
begin
  perform internal.require_admin();
  select * into p from public.payments where id = p_payment for update;
  if p.id is null then raise exception 'Payment not found'; end if;
  if p.provider <> 'manual' then raise exception 'Only manual deposits are confirmed here'; end if;
  if p.status <> 'pending' then raise exception 'This payment was already %', case p.status when 'successful' then 'confirmed' else 'rejected' end; end if;
  update public.payments set reviewed_by = auth.uid(), reviewed_at = now(), review_note = nullif(trim(p_note), '')
  where id = p.id;
  -- Same path a gateway confirmation takes: wallet top-up (auto-online) or fare marked paid.
  return public.apply_payment(p.tx_ref, p_ok, jsonb_build_object('manual', true, 'by', auth.uid(), 'note', p_note));
end $$;

create function public.admin_set_momo(p_mode text default null, p_mtn text default null, p_airtel text default null,
  p_name text default null)
returns public.settings language plpgsql security definer set search_path = '' as $$
declare s public.settings;
begin
  perform internal.require_admin();
  if p_mode is not null and p_mode not in ('manual','flutterwave') then raise exception 'Mode must be manual or flutterwave'; end if;
  update public.settings set
    momo_mode = coalesce(p_mode, momo_mode),
    mtn_number = case when p_mtn is null then mtn_number else nullif(trim(p_mtn), '') end,
    airtel_number = case when p_airtel is null then airtel_number else nullif(trim(p_airtel), '') end,
    momo_name = case when p_name is null then momo_name else nullif(trim(p_name), '') end,
    updated_at = now()
  where id = 1 returning * into s;
  return s;
end $$;

-- ---------- config + snapshot ----------
alter function public.app_config(text) set schema internal;
alter function internal.app_config(text) rename to app_config_v4;
create function public.app_config(p_app text default 'rides')
returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare s public.settings := internal.settings();
begin
  return internal.app_config_v4(p_app) || jsonb_build_object(
    'momo_mode', s.momo_mode, 'mtn_number', s.mtn_number, 'airtel_number', s.airtel_number, 'momo_name', s.momo_name);
end $$;

alter function public.admin_snapshot() set schema internal;
alter function internal.admin_snapshot() rename to admin_snapshot_v4;
create function public.admin_snapshot()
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
           select p.id, p.purpose, p.network, p.phone, p.amount, p.txn_id, p.status, p.created_at, p.reviewed_at, p.review_note,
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
           where p.provider = 'manual' and (p.status = 'pending' or p.created_at > now() - interval '14 days')
           order by (p.status = 'pending') desc, p.created_at desc
           limit 100) d), '[]'::jsonb));
end $$;

-- ---------- grants ----------
revoke all on function internal.app_config_v4(text), internal.admin_snapshot_v4() from public, anon, authenticated;
grant execute on function internal.app_config_v4(text), internal.admin_snapshot_v4() to service_role;

revoke execute on function public.submit_manual_payment(text, text, text, text, integer, uuid),
  public.admin_review_payment(uuid, boolean, text), public.admin_set_momo(text, text, text, text),
  public.app_config(text), public.admin_snapshot() from public, anon;
grant execute on function public.submit_manual_payment(text, text, text, text, integer, uuid),
  public.admin_review_payment(uuid, boolean, text), public.admin_set_momo(text, text, text, text),
  public.app_config(text), public.admin_snapshot() to authenticated;
