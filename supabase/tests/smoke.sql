-- Oriwa on Supabase — database smoke test.
-- Run on a plain Postgres after local_shim.sql + migrations 1–3:
--   psql -v ON_ERROR_STOP=1 -f supabase/tests/smoke.sql
-- Every check prints "ok - …"; any failure stops the run with "FAIL: …".
\set ON_ERROR_STOP 1
\set QUIET 1
set client_min_messages = notice;

create schema t;
grant usage on schema t to authenticated, anon, service_role;
create function t.ok(c boolean, m text) returns void language plpgsql as $$
begin
  if c is not true then raise exception 'FAIL: %', m; end if;
  raise notice 'ok - %', m;
end $$;
create function t.expect_error(q text, needle text, m text) returns void language plpgsql as $$
begin
  begin
    execute q;
  exception when others then
    if position(lower(needle) in lower(sqlerrm)) > 0 then
      raise notice 'ok - % (rejected: %)', m, sqlerrm; return;
    end if;
    raise exception 'FAIL: % — wrong error: %', m, sqlerrm;
  end;
  raise exception 'FAIL: % — expected an error containing "%"', m, needle;
end $$;
grant execute on all functions in schema t to authenticated, anon, service_role;

-- ---------- people ----------
\set R1 '00000000-0000-0000-0000-000000000011'
\set R2 '00000000-0000-0000-0000-000000000012'
\set R3 '00000000-0000-0000-0000-000000000013'
\set R4 '00000000-0000-0000-0000-000000000014'
\set CN '00000000-0000-0000-0000-000000000021'
\set CB '00000000-0000-0000-0000-000000000022'
\set AD '00000000-0000-0000-0000-000000000031'
insert into auth.users (id, email) values
  (:'R1','amooti@test'), (:'R2','kakuru@test'), (:'R3','atwiine@test'), (:'R4','komuhangi@test'),
  (:'CN','tumusiime@test'), (:'CB','joel@test'), (:'AD','host@test');
insert into public.admins (user_id) values (:'AD');      -- the documented manual step

\echo '--- registration'
select test_login(:'R1'); set role authenticated; select public.register_rider('Amooti', '0770000001'); reset role;
select test_login(:'R2'); set role authenticated; select public.register_rider('Kakuru'); reset role;
select test_login(:'R3'); set role authenticated; select public.register_rider('Atwiine'); reset role;
select test_login(:'R4'); set role authenticated; select public.register_rider('Komuhangi'); reset role;

select test_login(:'CN'); set role authenticated;
select t.expect_error($q$select public.register_captain('X','0780',
  'boda','UFR 1','ISH-1','CM1','A','Ishaka','[{"name":"Mum","phone":"070"}]')$q$, 'two emergency contacts',
  'captains must give two emergency contacts');
select public.register_captain('Tumusiime Allan','0780000001','boda','ufr 221k','ish-012','CM900001','A','Ishaka Stage',
  '[{"name":"Mum","phone":"0700000001"},{"name":"Brother","phone":"0700000002"}]');
reset role;
select test_login(:'CB'); set role authenticated;
select public.register_captain('Ahimbisibwe Joel','0780000002','boda','uax 552z','ish-099','CM900002','A','Ishaka Stage',
  '[{"name":"Wife","phone":"0700000003"},{"name":"Friend","phone":"0700000004"}]');
reset role;

select id as cn_id from public.captains where user_id = :'CN' \gset
select id as cb_id from public.captains where user_id = :'CB' \gset
select t.ok((select plate from public.captains where id = :'cn_id') = 'UFR 221K', 'plate stored upper-case');
select t.ok((select kyc from public.captains where id = :'cn_id') = 'pending', 'new captains start pending KYC');

\echo '--- KYC, wallet float, safety check'
select test_login(:'CN'); set role authenticated;
select t.expect_error(format('select public.admin_set_kyc(%L, ''approved'')', :'cn_id'), 'admins only',
  'a captain cannot approve himself');
select public.captain_safety_check(true, true, true);
select t.expect_error('select public.captain_set_status(''online'', -0.5446, 30.1380)', 'waiting for verification',
  'unverified captains cannot go online');
reset role;

select test_login(:'AD'); set role authenticated;
select public.admin_set_kyc(:'cn_id', 'approved');
select public.admin_set_kyc(:'cb_id', 'approved');
select public.admin_adjust_wallet(:'cn_id', 9000, 'Float paid at Oriwa office');
select public.admin_adjust_wallet(:'cb_id', 500, 'Float paid at Oriwa office');
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 9000, 'Tumusiime float UGX 9,000');
select t.ok((select count(*) from public.wallet_ledger where kind = 'adjustment') = 2, 'float top-ups recorded in the ledger');

select test_login(:'CB'); set role authenticated;
select t.expect_error('select public.captain_set_status(''online'', -0.5441, 30.1376)', 'safety check',
  'no going online without today''s safety check');
select t.expect_error('select public.captain_safety_check(true, true, false)', 'spare passenger helmet',
  'safety check needs the spare passenger helmet');
select public.captain_safety_check(true, true, true);
select public.captain_set_status('online', -0.5441, 30.1376);   -- 15 m from pickup (closest)
reset role;
select test_login(:'CN'); set role authenticated;
select public.captain_set_status('online', -0.5446, 30.1380);   -- 85 m from pickup
reset role;

\echo '--- cash trip: proximity + wallet threshold'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash')).id as t1 \gset
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash')$q$,
  'already have an active trip', 'one active trip per rider');
reset role;
select t.ok((select status from public.trips where id = :'t1') = 'dispatching', 'trip is dispatching');
select t.ok((select offer_captain_id from public.trips where id = :'t1') = :'cn_id',
  'cash offer skips the closer captain whose float is below UGX 5,000');
select t.ok((select distance_m from public.trips where id = :'t1') = 6912, 'route 6,912 m (matches the JS engine)');
select t.ok((select fare from public.trips where id = :'t1') = 7000, 'boda fare UGX 7,000 at surge 1.0 (matches the JS engine)');
select t.ok((select zone from public.trips where id = :'t1') = 'ishaka', 'pickup zone is Ishaka Town');

\echo '--- privacy (row-level security)'
select test_login(:'R2'); set role authenticated;
select t.ok((select count(*) from public.trips where id = :'t1') = 0, 'other riders cannot see the trip');
reset role;
select test_login(:'CB'); set role authenticated;
select t.ok((select count(*) from public.trips where id = :'t1') = 0, 'captains not offered the trip cannot see it');
reset role;
select test_login(:'CN'); set role authenticated;
select t.ok((select count(*) from public.trips where id = :'t1') = 1, 'the offered captain sees the trip');
reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((select count(*) from public.captains where id = :'cn_id') = 0, 'rider cannot see a captain before matching');
update public.trips set fare = 1 where id = :'t1';
select t.expect_error($q$insert into public.trips (rider_id, rider_name, product, pickup_lat, pickup_lng,
  dropoff_lat, dropoff_lng, distance_m, duration_s, fare) values (gen_random_uuid(),'x','boda',0,0,0,0,1,1,1)$q$,
  'row-level security', 'apps cannot insert trips directly');
reset role;
select t.ok((select fare from public.trips where id = :'t1') = 7000, 'apps cannot edit fares directly');

\echo '--- accept + live trip'
select test_login(:'CB'); set role authenticated;
select t.expect_error(format('select public.accept_trip(%L)', :'t1'), 'no longer available',
  'a captain cannot accept an offer made to someone else');
reset role;
select test_login(:'CN'); set role authenticated; select public.accept_trip(:'t1'); reset role;
select t.ok((select status from public.trips where id = :'t1') = 'accepted', 'trip accepted');
select t.ok((select status from public.captains where id = :'cn_id') = 'on_trip', 'captain is on_trip');
select test_login(:'R1'); set role authenticated;
select t.ok((select count(*) from public.captains where id = :'cn_id') = 1, 'matched rider sees captain name, plate, helmet, location');
select t.ok((select count(*) from public.captain_private where captain_id = :'cn_id') = 0, 'rider never sees captain NIN, phone or wallet');
select t.ok((select count(*) from public.captains where id = :'cb_id') = 0, 'rider cannot see other captains');
reset role;

\echo '--- state machine + cash settlement'
select test_login(:'CN'); set role authenticated;
select t.expect_error(format('select public.advance_trip(%L, ''completed'')', :'t1'), 'cannot move',
  'cannot skip from accepted to completed');
select public.advance_trip(:'t1', 'arrived');
select public.advance_trip(:'t1', 'in_progress');
select public.advance_trip(:'t1', 'completed');
select t.ok((select count(*) from public.captain_private where captain_id = :'cn_id') = 1, 'captain sees own wallet');
reset role;
select t.ok((select status from public.trips where id = :'t1') = 'completed', 'trip completed');
select t.ok((select commission from public.trips where id = :'t1') = 800, '12% commission = UGX 800');
select t.ok((select payment_status from public.trips where id = :'t1') = 'paid', 'cash trip marked paid');
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 8200, 'cash: commission deducted from float (9,000 → 8,200)');
select t.ok((select status from public.captains where id = :'cn_id') = 'online', 'captain back online');

select test_login(:'R2'); set role authenticated;
select t.expect_error(format('select public.rate_trip(%L, 5)', :'t1'), 'not your trip', 'only the rider can rate');
reset role;
select test_login(:'R1'); set role authenticated; select public.rate_trip(:'t1', 4); reset role;
select t.ok((select rating from public.captains where id = :'cn_id') = 4.0, 'captain rating updated from rider stars');

\echo '--- MTN MoMo trip: cashless matching, decline, settlement'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as t2 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t2') = :'cb_id', 'cashless offer goes to the nearest captain, float or not');
select test_login(:'CB'); set role authenticated; select public.decline_trip(:'t2'); reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t2') = :'cn_id', 'decline passes the offer to the next nearest');
select test_login(:'CN'); set role authenticated;
select public.accept_trip(:'t2');
select public.advance_trip(:'t2', 'arrived');
select public.advance_trip(:'t2', 'in_progress');
select public.advance_trip(:'t2', 'completed');
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 14400,
  'cashless: captain credited fare − commission (8,200 → 14,400, matches the JS engine)');
select t.ok((select payment_status from public.trips where id = :'t2') = 'unpaid', 'MoMo fare awaits payment confirmation');

\echo '--- 12-second offer expiry'
select test_login(:'R2'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5300, 30.1650, 'Nyakabirizi', 'airtel')).id as t3 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t3') = :'cb_id', 'Airtel trip offered to nearest captain');
update public.trips set offer_expires_at = now() - interval '1 second' where id = :'t3';
select test_login(:'R2'); set role authenticated;
select t.ok(public.expire_offers() = 1, 'expired offer rotated');
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t3') = :'cn_id', 'offer moved to the next captain');
update public.trips set offer_expires_at = now() - interval '1 second' where id = :'t3';
select public.expire_offers();
select t.ok((select status from public.trips where id = :'t3') = 'no_captains', 'queue exhausted → no_captains');

\echo '--- Host rate control + demand surge'
select test_login(:'CN'); set role authenticated;
select t.expect_error('select public.admin_set_surge(2)', 'admins only', 'captains cannot change surge');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_surge(1.5); reset role;
select test_login(:'R3'); set role authenticated;
select t.ok((public.quote('boda', -0.5440, 30.1375, -0.5385, 30.1850) ->> 'fare')::int = 10500, 'Host-forced 1.5× lifts the fare to UGX 10,500');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_surge(null); reset role;

select test_login(:'CB'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'R3'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).surge as s1 \gset
reset role;
select test_login(:'R4'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).surge as s2 \gset
reset role;
select test_login(:'R2'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).surge as s3 \gset
reset role;
select t.ok(:s1 = 1.0 and :s2 = 1.5 and :s3 = 2.0, format('demand surge climbs 1.0 → 1.5 → 2.0 with one captain (%s, %s, %s)', :s1, :s2, :s3));

select id as t_r3 from public.trips where rider_id = (select id from public.riders where user_id = :'R3') and status = 'dispatching' \gset
select test_login(:'R4'); set role authenticated;
select t.expect_error(format('select public.cancel_trip(%L)', :'t_r3'), 'not your trip', 'riders cannot cancel each other''s trips');
reset role;
select test_login(:'R3'); set role authenticated; select public.cancel_trip(:'t_r3', 'changed my mind'); reset role;
select t.ok((select status from public.trips where id = :'t_r3') = 'cancelled', 'rider cancelled own trip');

\echo '--- no captains for a product'
select test_login(:'R1'); set role authenticated;
select t.ok((public.request_trip('car', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash')).status = 'no_captains',
  'no car captains online → no_captains');
reset role;

\echo '--- mobile-money payments (Edge Function path)'
insert into public.payments (tx_ref, provider, purpose, captain_id, amount, phone, network)
values ('oriwa-test-topup', 'simulate', 'topup', :'cn_id', 5000, '256780000001', 'MTN');
insert into public.payments (tx_ref, provider, purpose, trip_id, amount, phone, network)
values ('oriwa-test-fare', 'simulate', 'fare', :'t2', (select fare from public.trips where id = :'t2'), '256770000001', 'MTN');
select test_login(:'CN'); set role authenticated;
select t.expect_error('select public.apply_payment(''oriwa-test-topup'', true)', 'permission denied',
  'apps cannot confirm their own payments');
reset role;
set role service_role;
select public.apply_payment('oriwa-test-topup', true);
select public.apply_payment('oriwa-test-topup', true);   -- webhook retry
select public.apply_payment('oriwa-test-fare', true);
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 19400, 'MoMo top-up credited exactly once (14,400 → 19,400)');
select t.ok((select count(*) from public.wallet_ledger where kind = 'topup') = 1, 'one ledger row for the top-up');
select t.ok((select payment_status from public.trips where id = :'t2') = 'paid', 'MoMo fare confirmed → trip paid');

\echo '--- Host snapshot + access'
select test_login(:'AD'); set role authenticated;
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'captains') = 2, 'Host snapshot lists the fleet');
select t.ok((public.admin_snapshot() -> 'stats' ->> 'completed_today')::int = 2, 'Host snapshot counts today''s completed trips');
reset role;
select test_login(:'R1'); set role authenticated;
select t.expect_error('select public.admin_snapshot()', 'admins only', 'riders cannot open the Host dashboard');
select t.expect_error(format('select internal.offer_next(%L)', :'t1'), 'permission denied', 'internal dispatch functions are not callable');
reset role;
select set_config('request.jwt.claims', '', false);
set role anon;
select t.expect_error($q$select public.request_trip('boda', 0, 0, 'a', 0, 0, 'b', 'cash')$q$, 'permission denied',
  'signed-out visitors cannot request trips');
reset role;

\echo 'PASS: all Oriwa Supabase database checks'
