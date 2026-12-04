-- Oriwa on Supabase — database smoke test.
-- Run on a plain Postgres after local_shim.sql + all migrations except the cron one:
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
-- Upload all four KYC photos as the signed-in captain (storage RLS applies).
create function t.upload_all_docs() returns void language plpgsql as $$
declare cid uuid := (select id from public.captains where user_id = auth.uid()); d text;
begin
  foreach d in array array['driving_licence','national_id','vehicle_outside','vehicle_inside','profile_photo'] loop
    insert into storage.objects (bucket_id, name, owner) values ('captain-docs', cid || '/' || d || '.jpg', auth.uid());
    perform public.captain_add_document(d, cid || '/' || d || '.jpg');
  end loop;
end $$;
create function t.upload_docs(docs text[]) returns void language plpgsql as $$
declare cid uuid := (select id from public.captains where user_id = auth.uid()); d text;
begin
  foreach d in array docs loop
    insert into storage.objects (bucket_id, name, owner) values ('captain-docs', cid || '/' || d || '.jpg', auth.uid());
    perform public.captain_add_document(d, cid || '/' || d || '.jpg');
  end loop;
end $$;
grant execute on all functions in schema t to authenticated, anon, service_role;

-- ---------- people ----------
\set R1 '00000000-0000-0000-0000-000000000011'
\set R2 '00000000-0000-0000-0000-000000000012'
\set R3 '00000000-0000-0000-0000-000000000013'
\set R4 '00000000-0000-0000-0000-000000000014'
\set CN '00000000-0000-0000-0000-000000000021'
\set CB '00000000-0000-0000-0000-000000000022'
\set CF '00000000-0000-0000-0000-000000000023'
\set AD '00000000-0000-0000-0000-000000000031'
insert into auth.users (id, email) values
  (:'R1','amooti@test'), (:'R2','kakuru@test'), (:'R3','atwiine@test'), (:'R4','komuhangi@test'),
  (:'CN','tumusiime@test'), (:'CB','joel@test'), (:'CF','faith@test'), (:'AD','host@test');
insert into public.admins (user_id) values (:'AD');      -- the documented manual step
-- The first sections test the original rules: no online minimum, UGX 5,000 for cash trips.
update public.settings set min_online_boda = 0, min_online_car = 0, cash_min_boda = 5000, cash_min_car = 5000;

\echo '--- registration'
select test_login(:'R1'); set role authenticated; select public.register_rider('Amooti', '0770000001'); reset role;
select test_login(:'R2'); set role authenticated; select public.register_rider('Kakuru'); reset role;
select test_login(:'R3'); set role authenticated; select public.register_rider('Atwiine'); reset role;
select test_login(:'R4'); set role authenticated; select public.register_rider('Komuhangi'); reset role;

select test_login(:'CN'); set role authenticated;
select t.expect_error($q$select public.register_captain('X','0780',
  'boda','UFR 1','ISH-1','CM1','A','Ishaka','[{"name":"Mum","phone":"070"}]')$q$, 'two emergency contacts',
  'captains must give at least two emergency contacts');
select public.register_captain('Tumusiime Allan','0780000001','boda','ufr 221k','ish-012','CM900001','A','Ishaka Stage',
  '[{"name":"Mum","phone":"0700000001"},{"name":"Brother","phone":"0700000002"},{"name":"Stage chair","phone":"0700000009"}]');
reset role;
select test_login(:'CB'); set role authenticated;
select public.register_captain('Ahimbisibwe Joel','0780000002','boda','uax 552z','ish-099','CM900002','A','Ishaka Stage',
  '[{"name":"Wife","phone":"0700000003"},{"name":"Friend","phone":"0700000004"}]');
reset role;
select test_login(:'CF'); set role authenticated;
select public.register_captain('Kyomuhendo Faith','0780000003','boda','ufp 177b','bush-076','CM900003','A','Nkanga Stage',
  '[{"name":"Sister","phone":"0700000005"},{"name":"Uncle","phone":"0700000006"}]');
reset role;

select id as cn_id from public.captains where user_id = :'CN' \gset
select id as cb_id from public.captains where user_id = :'CB' \gset
select id as cf_id from public.captains where user_id = :'CF' \gset
select t.ok((select plate from public.captains where id = :'cn_id') = 'UFR 221K', 'plate stored upper-case');
select t.ok((select kyc from public.captains where id = :'cn_id') = 'pending', 'new captains start pending KYC');
select t.ok((select jsonb_array_length(emergency_contacts) from public.captain_private where captain_id = :'cn_id') = 3,
  'more than two emergency contacts are kept');

\echo '--- KYC documents (licence, National ID, vehicle outside + inside)'
select test_login(:'AD'); set role authenticated;
select t.expect_error(format('select public.admin_set_kyc(%L, ''approved'')', :'cn_id'), 'missing documents',
  'Host cannot approve a captain without the four photos');
reset role;
select test_login(:'CB'); set role authenticated;
select t.expect_error(format($q$insert into storage.objects (bucket_id, name) values ('captain-docs', %L)$q$, :'cn_id' || '/national_id.jpg'),
  'row-level security', 'a captain cannot upload into another captain''s folder');
select t.expect_error(format('select public.captain_add_document(''national_id'', %L)', :'cn_id' || '/national_id.jpg'),
  'own folder', 'a captain cannot attach another captain''s file');
select t.expect_error(format('select public.captain_add_document(''national_id'', %L)', :'cb_id' || '/missing.jpg'),
  'upload the photo first', 'a document must be uploaded before it is saved');
select t.expect_error(format('select public.captain_add_document(''selfie'', %L)', :'cb_id' || '/x.jpg'),
  'unknown document type', 'only the four KYC document types are accepted');
select t.upload_all_docs();
select t.ok((select count(*) from storage.objects where bucket_id = 'captain-docs') = 5, 'a captain sees only their own photos');
reset role;
select test_login(:'CN'); set role authenticated;
select public.captain_safety_check(true, true, true);
select t.expect_error('select public.captain_set_status(''online'', -0.5446, 30.1380)', 'waiting for verification',
  'unverified captains cannot go online');
select t.upload_all_docs();
reset role;
select test_login(:'CF'); set role authenticated; select t.upload_all_docs(); reset role;
select t.ok((select count(*) from public.captain_documents where captain_id = :'cn_id') = 5, 'all documents recorded (incl. profile photo)');

select test_login(:'R1'); set role authenticated;
select t.ok((select count(*) from storage.objects where bucket_id = 'captain-docs') = 0, 'riders cannot see captain documents');
select t.ok((select count(*) from public.captain_documents) = 0, 'riders cannot list captain documents');
reset role;

select test_login(:'AD'); set role authenticated;
select t.ok((select count(*) from storage.objects where bucket_id = 'captain-docs') = 15, 'Host sees every captain''s photos for review');
select public.admin_set_kyc(:'cn_id', 'approved');
select public.admin_set_kyc(:'cb_id', 'approved');
select public.admin_set_kyc(:'cf_id', 'approved');
select public.admin_adjust_wallet(:'cn_id', 9000, 'Float paid at Oriwa office');
select public.admin_adjust_wallet(:'cb_id', 500, 'Float paid at Oriwa office');
select public.admin_set_dispatch('waiting');   -- these first checks exercise the waiting-longest queue
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 9000, 'Tumusiime float UGX 9,000');
select t.ok((select count(*) from public.wallet_ledger where kind = 'adjustment') = 2, 'float top-ups recorded in the ledger');

\echo '--- safety check + going online (Faith first, then Joel, then Tumusiime)'
select test_login(:'CB'); set role authenticated;
select t.expect_error('select public.captain_set_status(''online'', -0.5441, 30.1376)', 'safety check',
  'no going online without today''s safety check');
select t.expect_error('select public.captain_safety_check(true, true, false)', 'spare passenger helmet',
  'safety check needs the spare passenger helmet');
select public.captain_safety_check(true, true, true);
reset role;
select test_login(:'CF'); set role authenticated;
select public.captain_safety_check(true, true, true);
select public.captain_set_status('online', -0.5350, 30.1520);   -- ~1.9 km away, waiting longest, no float
reset role;
select test_login(:'CB'); set role authenticated; select public.captain_set_status('online', -0.5441, 30.1376); reset role;  -- 15 m, float 500
select test_login(:'CN'); set role authenticated; select public.captain_set_status('online', -0.5446, 30.1380); reset role;  -- 85 m, float 9,000

\echo '--- cash trip: wallet threshold'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash')).id as t1 \gset
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash')$q$,
  'already have an active trip', 'one active trip per rider');
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t1') = :'cn_id',
  'cash offer skips captains whose float is below UGX 5,000');
select t.ok((select distance_m from public.trips where id = :'t1') = 6912, 'route 6,912 m (matches the JS engine)');
select t.ok((select fare from public.trips where id = :'t1') = 7000, 'boda fare UGX 7,000 at surge 1.0 (matches the JS engine)');
select t.ok((select zone from public.trips where id = :'t1') = 'ishaka', 'pickup zone is Ishaka Town');

\echo '--- one offer at a time'
select test_login(:'R2'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5300, 30.1650, 'Nyakabirizi', 'cash')).id as tx \gset
reset role;
select t.ok((select offer_captain_id is null and status = 'dispatching' from public.trips where id = :'tx'),
  'a captain holding an offer is not offered a second request; it waits open on the board');
select test_login(:'R2'); set role authenticated; select public.cancel_trip(:'tx', 'test'); reset role;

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

\echo '--- availability first: the longest-waiting captain gets the offer'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as t2 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t2') = :'cf_id',
  'Faith (waiting longest, 1.9 km away) is offered before two closer captains');
select test_login(:'CF'); set role authenticated; select public.decline_trip(:'t2'); reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t2') = :'cb_id', 'decline passes the offer to the next in the queue');
select test_login(:'CB'); set role authenticated; select public.decline_trip(:'t2'); reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t2') = :'cn_id', 'then the next');
select t.ok((select passed_by from public.trips where id = :'t2') = array[:'cf_id', :'cb_id']::uuid[], 'captains who passed are recorded');
select test_login(:'CN'); set role authenticated;
select public.accept_trip(:'t2');
select public.advance_trip(:'t2', 'arrived');
select public.advance_trip(:'t2', 'in_progress');
select public.advance_trip(:'t2', 'completed');
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 14400,
  'cashless: captain credited fare − commission (8,200 → 14,400, matches the JS engine)');
select t.ok((select payment_status from public.trips where id = :'t2') = 'unpaid', 'MoMo fare awaits payment confirmation');

\echo '--- 12-second expiry, open board, picking a passenger'
select test_login(:'R2'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5300, 30.1650, 'Nyakabirizi', 'airtel')).id as t3 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t3') = :'cf_id',
  'captains who declined earlier queue ahead of the captain who just finished a trip');
update public.trips set offer_expires_at = now() - interval '1 second' where id = :'t3';
select test_login(:'R2'); set role authenticated;
select t.ok(public.expire_offers() >= 1, 'expired offer rotated');
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'t3') = :'cb_id', 'offer moved to the next captain');
select t.ok((select available_since > (select available_since from public.captains where id = :'cb_id')
             from public.captains where id = :'cf_id'), 'a captain who lets an offer expire goes to the back of the queue');
update public.trips set offer_expires_at = now() - interval '1 second' where id = :'t3';
select public.expire_offers();
select t.ok((select offer_captain_id from public.trips where id = :'t3') = :'cn_id', 'then the last captain');
update public.trips set offer_expires_at = now() - interval '1 second' where id = :'t3';
select public.expire_offers();
select t.ok((select status = 'dispatching' and offer_captain_id is null from public.trips where id = :'t3'),
  'when every captain has passed, the request stays open on the board');
select test_login(:'CN'); set role authenticated;
select t.ok((select count(*) from public.captain_open_trips() o where o.id = :'t3' and o.away_m is not null) = 1,
  'idle captains see open requests with their distance to the pickup');
reset role;
select test_login(:'CB'); set role authenticated; select public.claim_trip(:'t3'); reset role;
select t.ok((select status = 'accepted' and captain_id = :'cb_id' from public.trips where id = :'t3'),
  'an idle captain can pick a passenger from the board');
select test_login(:'CN'); set role authenticated;
select t.expect_error(format('select public.claim_trip(%L)', :'t3'), 'no longer open', 'a picked request cannot be picked twice');
reset role;
select test_login(:'CB'); set role authenticated;
select public.advance_trip(:'t3', 'arrived'); select public.advance_trip(:'t3', 'in_progress'); select public.advance_trip(:'t3', 'completed');
reset role;

\echo '--- re-offering open requests + 10-minute timeout'
select test_login(:'CF'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'CB'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'CN'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'R4'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as t4 \gset
reset role;
select t.ok((select status = 'dispatching' and offer_captain_id is null from public.trips where id = :'t4'),
  'with nobody online the request waits on the board');
select test_login(:'CN'); set role authenticated; select public.captain_set_status('online', -0.5446, 30.1380); reset role;
select public.expire_offers();
select t.ok((select offer_captain_id from public.trips where id = :'t4') = :'cn_id', 'open requests are offered as soon as a captain comes online');
select test_login(:'CN'); set role authenticated; select public.decline_trip(:'t4'); reset role;
update public.trips set requested_at = now() - interval '11 minutes' where id = :'t4';
select public.expire_offers();
select t.ok((select status from public.trips where id = :'t4') = 'no_captains', 'unpicked requests close after 10 minutes');

\echo '--- Host rate control + demand surge'
select test_login(:'CN'); set role authenticated;
select t.expect_error('select public.admin_set_surge(2)', 'admins only', 'captains cannot change surge');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_surge(1.5); reset role;
select test_login(:'R3'); set role authenticated;
select t.ok((public.quote('boda', -0.5440, 30.1375, -0.5385, 30.1850) ->> 'fare')::int = 10500, 'Host-forced 1.5× lifts the fare to UGX 10,500');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_surge(null); reset role;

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
select test_login(:'R4'); set role authenticated;
select public.cancel_trip(id) from public.trips where status = 'dispatching'; reset role;
select test_login(:'R2'); set role authenticated;
select public.cancel_trip(id) from public.trips where status = 'dispatching'; reset role;

\echo '--- no captains for a product'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('car', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash')).id as t5 \gset
reset role;
select t.ok((select status = 'dispatching' and offer_captain_id is null from public.trips where id = :'t5'),
  'no car captains online → the request waits on the board');
select test_login(:'R1'); set role authenticated; select public.cancel_trip(:'t5'); reset role;

\echo '--- the board respects the cash float rule'
select t.ok((select wallet from public.captain_private where captain_id = :'cb_id') >= 5000,
  'Joel''s float rose above UGX 5,000 from his Airtel earnings');
select test_login(:'CN'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'CF'); set role authenticated; select public.captain_set_status('online', -0.5350, 30.1520); reset role;
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash')).id as t6 \gset
reset role;
select t.ok((select offer_captain_id is null from public.trips where id = :'t6'), 'no funded captain online → the cash request waits on the board');
select test_login(:'CF'); set role authenticated;
select t.expect_error(format('select public.claim_trip(%L)', :'t6'), 'float', 'a captain below UGX 5,000 float cannot pick a cash ride');
reset role;
select test_login(:'R1'); set role authenticated; select public.cancel_trip(:'t6'); reset role;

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
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'captains') = 3, 'Host snapshot lists the fleet');
select t.ok((select count(*) from jsonb_object_keys(
  (select c -> 'documents' from jsonb_array_elements(public.admin_snapshot() -> 'captains') c where c ->> 'id' = :'cn_id'))) = 5,
  'Host snapshot carries each captain''s documents');
select t.ok((public.admin_snapshot() -> 'stats' ->> 'completed_today')::int = 3, 'Host snapshot counts today''s completed trips');
reset role;
select test_login(:'R1'); set role authenticated;
select t.expect_error('select public.admin_snapshot()', 'admins only', 'riders cannot open the Host dashboard');
select t.expect_error('select * from public.captain_open_trips()', 'register as an oriwa captain', 'riders cannot see the open board');
select t.expect_error(format('select internal.offer_next(%L)', :'t1'), 'permission denied', 'internal dispatch functions are not callable');
reset role;
select set_config('request.jwt.claims', '', false);
set role anon;
select t.expect_error($q$select public.request_trip('boda', 0, 0, 'a', 0, 0, 'b', 'cash')$q$, 'permission denied',
  'signed-out visitors cannot request trips');
reset role;

\echo '--- service layer: services on/off (Host)'
select test_login(:'AD'); set role authenticated;
select public.admin_set_service('car', false, null, null);
reset role;
select test_login(:'R3'); set role authenticated;
select t.ok((select (x ->> 'enabled')::boolean = false from jsonb_array_elements(
  public.quote_all(-0.5440, 30.1375, -0.5385, 30.1850)) x where x ->> 'product' = 'car'),
  'a service Host switches off is listed as unavailable');
select t.ok((select (x ->> 'fare')::int from jsonb_array_elements(
  public.quote_all(-0.5440, 30.1375, -0.5385, 30.1850)) x where x ->> 'product' = 'boda') = 7000,
  'every service shows its upfront price');
select t.expect_error($q$select public.request_trip('car', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash')$q$,
  'currently unavailable', 'riders cannot book a switched-off service');
select t.expect_error($q$select public.admin_set_service('car', true)$q$, 'admins only', 'riders cannot switch services');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_service('car', true, 'Oriwa Car', null); reset role;

\echo '--- service layer: promo codes'
select test_login(:'AD'); set role authenticated;
select t.expect_error($q$select public.admin_save_promo('x!', 'percent', 10)$q$, 'letters or numbers', 'promo codes are validated');
select public.admin_save_promo('ishaka50', 'percent', 50, 'Half price, up to UGX 2,000', 2000);
reset role;
select test_login(:'R3'); set role authenticated;
select t.ok((select count(*) from public.promos) = 0, 'riders cannot list promo codes');
select t.ok((public.check_promo('Ishaka50', 'boda', 7000) ->> 'discount')::int = 2000, 'percent promo capped at UGX 2,000');
select t.expect_error($q$select public.check_promo('NOPE', 'boda', 7000)$q$, 'not valid', 'unknown codes are rejected');
reset role;
select test_login(:'CF'); set role authenticated; select public.captain_set_status('offline'); reset role;
select test_login(:'CN'); set role authenticated; select public.captain_set_status('online', -0.5446, 30.1380); reset role;
select test_login(:'R3'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash',
        p_promo => 'ishaka50')).id as t7 \gset
select t.expect_error($q$select public.check_promo('ISHAKA50', 'boda', 7000)$q$, 'already used',
  'a code cannot be stacked on a second trip');
reset role;
select t.ok((select discount = 2000 and fare = 7000 and promo_code = 'ISHAKA50' from public.trips where id = :'t7'),
  'trip carries fare 7,000 and discount 2,000 (rider pays 5,000)');
select test_login(:'CN'); set role authenticated;
select public.accept_trip(:'t7'); select public.advance_trip(:'t7', 'arrived');
select public.advance_trip(:'t7', 'in_progress'); select public.advance_trip(:'t7', 'completed');
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'cn_id') = 20600,
  'cash promo: Oriwa credits the discount, captain keeps full earnings (19,400 − 800 + 2,000)');
select t.ok((select count(*) from public.promo_redemptions where code = 'ISHAKA50') = 1, 'redemption recorded');

\echo '--- service layer: scheduled trips'
select test_login(:'R4'); set role authenticated;
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash',
  p_scheduled_for => now() + interval '10 minutes')$q$, '20 minutes', 'bookings need at least 20 minutes notice');
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo',
        p_scheduled_for => now() + interval '1 hour')).id as t8 \gset
reset role;
select t.ok((select status = 'requested' and surge = 1.0 and offer_captain_id is null from public.trips where id = :'t8'),
  'a booking waits without surge and is not offered yet');
select test_login(:'AD'); set role authenticated;
select t.ok((public.admin_snapshot() -> 'stats' ->> 'scheduled')::int = 1, 'Host sees upcoming bookings');
reset role;
update public.trips set scheduled_for = now() + interval '5 minutes' where id = :'t8';
select public.expire_offers();
select t.ok((select status = 'dispatching' and offer_captain_id = :'cn_id' from public.trips where id = :'t8'),
  'a booking starts dispatching 10 minutes before pickup');
select test_login(:'R4'); set role authenticated; select public.cancel_trip(:'t8'); reset role;

\echo '--- service layer: deliveries'
select test_login(:'AD'); set role authenticated; select public.admin_set_options(p_delivery_fee => 1000); reset role;
select test_login(:'R2'); set role authenticated;
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash',
  p_kind => 'delivery')$q$, 'recipient', 'a delivery needs the recipient''s name and phone');
select t.expect_error($q$select public.request_trip('car', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash',
  p_kind => 'delivery', p_recipient_name => 'Rose', p_recipient_phone => '0771')$q$, 'by boda', 'deliveries go by boda');
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash',
        p_kind => 'delivery', p_recipient_name => 'Rose', p_recipient_phone => '0771000000',
        p_parcel_note => 'Small box')).id as t9 \gset
reset role;
select t.ok((select kind = 'delivery' and fare = 8000 from public.trips where id = :'t9'), 'delivery priced with Host''s UGX 1,000 fee');
select test_login(:'R2'); set role authenticated; select public.cancel_trip(:'t9'); reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_options(p_deliveries_enabled => false); reset role;
select test_login(:'R2'); set role authenticated;
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash',
  p_kind => 'delivery', p_recipient_name => 'Rose', p_recipient_phone => '0771')$q$, 'unavailable', 'Host can pause deliveries');
reset role;

\echo '--- service layer: announcements + support'
select test_login(:'AD'); set role authenticated;
select public.admin_save_announcement(null, 'Ishaka launch week', '50% off with ISHAKA50', 'riders');
reset role;
select test_login(:'R1'); set role authenticated;
select t.ok(jsonb_array_length(public.app_config('rides') -> 'announcements') = 1, 'riders see rider banners');
select (public.submit_ticket('rides', 'Lost item', 'I left my umbrella on the boda')).id as k1 \gset
reset role;
select test_login(:'CN'); set role authenticated;
select t.ok(jsonb_array_length(public.app_config('captain') -> 'announcements') = 0, 'captains do not see rider-only banners');
select t.ok((select count(*) from public.support_tickets) = 0, 'people only see their own help requests');
reset role;
select test_login(:'AD'); set role authenticated;
select public.admin_reply_ticket(:'k1', 'Your captain has it — collect at Ishaka Stage.');
reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((select status = 'answered' and reply is not null from public.support_tickets where id = :'k1'), 'rider sees Host''s reply');
reset role;

\echo '--- service layer: suspending a rider'
select test_login(:'R4'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'cash',
        p_scheduled_for => now() + interval '2 hours')).id as t10 \gset
reset role;
select test_login(:'AD'); set role authenticated;
select public.admin_set_rider_blocked((select id from public.riders where user_id = :'R4'), true, 'Repeated no-shows');
reset role;
select t.ok((select status from public.trips where id = :'t10') = 'cancelled', 'a suspended rider''s bookings are cancelled');
select test_login(:'R4'); set role authenticated;
select t.expect_error($q$select public.request_trip('boda', -0.5440, 30.1375, 'A', -0.5385, 30.1850, 'B', 'cash')$q$,
  'suspended', 'a suspended rider cannot request trips');
reset role;

\echo '--- v3: 30-second offers + proximity/availability modes'
select test_login(:'AD'); set role authenticated; select public.admin_set_dispatch('balanced', 30); reset role;
select test_login(:'CB'); set role authenticated; select public.captain_set_status('online', -0.5441, 30.1376); reset role;  -- 15 m, just came online
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as v1 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'v1') = :'cn_id',
  'balanced: both captains are in the same 500 m band, so the one waiting longer gets it');
select t.ok((select offer_expires_at > now() + interval '25 seconds' from public.trips where id = :'v1'),
  'captains get 30 seconds to accept');
select test_login(:'R1'); set role authenticated; select public.cancel_trip(:'v1'); reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_dispatch('nearest'); reset role;
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as v2 \gset
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'v2') = :'cb_id', 'nearest mode: the closest free captain gets it');
select test_login(:'R1'); set role authenticated; select public.cancel_trip(:'v2'); reset role;
select test_login(:'AD'); set role authenticated; select public.admin_set_dispatch('balanced');
select t.expect_error('select public.admin_set_dispatch(null, 5)', '10–120', 'offer time is kept between 10 and 120 s');
reset role;

\echo '--- v3: contact + chat only while the trip is on'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as v3 \gset
select t.expect_error(format('select public.trip_contact(%L)', :'v3'), 'only while', 'no phone numbers before a captain accepts');
reset role;
select test_login(:'CN'); set role authenticated; select public.accept_trip(:'v3'); reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((public.trip_contact(:'v3') ->> 'phone') = '0780000001', 'rider gets the captain''s number to call');
select public.send_trip_message(:'v3', 'I am at the Shell station');
reset role;
select test_login(:'CN'); set role authenticated;
select t.ok((public.trip_contact(:'v3') ->> 'phone') = '0770000001', 'captain gets the passenger''s number to confirm');
select public.send_trip_message(:'v3', 'Coming, 2 minutes');
reset role;
select test_login(:'R2'); set role authenticated;
select t.ok((select count(*) from public.trip_messages) = 0, 'nobody else can read the trip chat');
select t.expect_error(format('select public.send_trip_message(%L, ''hi'')', :'v3'), 'not your trip', 'outsiders cannot post in a trip chat');
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5300, 30.1650, 'Nyakabirizi', 'momo')).id as v4 \gset
reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((select count(*) from public.trip_messages where trip_id = :'v3') = 2, 'rider sees both messages');
reset role;
select t.ok((select offer_captain_id from public.trips where id = :'v4') = :'cb_id', 'a captain on a trip is never offered another');
select test_login(:'CN'); set role authenticated;
select t.expect_error(format('select public.claim_trip(%L)', :'v4'), 'finish your current trip', 'one task at a time: no picking while on a trip');
select public.advance_trip(:'v3', 'arrived'); select public.advance_trip(:'v3', 'in_progress'); select public.advance_trip(:'v3', 'completed');
reset role;
select test_login(:'R1'); set role authenticated;
select t.expect_error(format('select public.send_trip_message(%L, ''thanks'')', :'v3'), 'chat opens', 'chat closes when the trip ends');
reset role;

\echo '--- v3: Host allocates and overrides'
select test_login(:'AD'); set role authenticated;
select public.admin_assign_trip(:'v4', :'cn_id');
reset role;
select t.ok((select status = 'accepted' and captain_id = :'cn_id' and assigned_by_host from public.trips where id = :'v4'),
  'Host can allocate a captain to a waiting passenger');
select t.ok((select status from public.captains where id = :'cn_id') = 'on_trip', 'the allocated captain is busy');
select test_login(:'AD'); set role authenticated;
select public.admin_assign_trip(:'v4', :'cb_id');
reset role;
select t.ok((select captain_id from public.trips where id = :'v4') = :'cb_id', 'Host can re-allocate to another captain');
select t.ok((select status from public.captains where id = :'cn_id') = 'online', 'the replaced captain is freed');
select test_login(:'R3'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as v5 \gset
reset role;
select test_login(:'AD'); set role authenticated;
select t.expect_error(format('select public.admin_assign_trip(%L, %L)', :'v5', :'cb_id'), 'already on a trip',
  'Host cannot give a busy captain a second passenger');
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'links') = 2, 'Host dashboard lists who is linked to whom');
select t.ok((select l ->> 'captain_name' from jsonb_array_elements(public.admin_snapshot() -> 'links') l
             where l ->> 'trip_id' = :'v4') = 'Ahimbisibwe Joel', 'links show the captain serving each passenger');
select public.cancel_trip(:'v4', 'test'); select public.cancel_trip(:'v5', 'test');
reset role;
select test_login(:'R2'); set role authenticated;
select t.expect_error(format('select public.admin_assign_trip(%L, %L)', :'v5', :'cn_id'), 'admins only', 'only Host can allocate');
reset role;

\echo '--- v3: Host-managed places'
select test_login(:'R1'); set role authenticated;
select t.ok(jsonb_array_length(public.app_config('rides') -> 'places') = 4, 'riders get the saved Bushenyi–Ishaka places');
select t.expect_error($q$select public.admin_save_place(null, 'X', null, 0, 0)$q$, 'admins only', 'riders cannot add places');
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_save_place(null, 'Kizinda', 'Bushenyi', -0.4900, 30.2000); reset role;
select test_login(:'R1'); set role authenticated;
select t.ok(jsonb_array_length(public.app_config('rides') -> 'places') = 5, 'a place Host adds appears in Where to');
reset role;

\echo '--- v3: support chat'
select test_login(:'R2'); set role authenticated;
select (public.submit_ticket('rides', 'MoMo', 'The payment prompt did not show')).id as k2 \gset
reset role;
select test_login(:'AD'); set role authenticated; select public.send_support_message(:'k2', 'Please try again now'); reset role;
select t.ok((select status from public.support_tickets where id = :'k2') = 'answered', 'Host chats back');
select test_login(:'R2'); set role authenticated;
select public.send_support_message(:'k2', 'It worked, thanks');
select t.ok((select count(*) from public.support_messages where ticket_id = :'k2') = 3, 'the rider sees the whole conversation');
reset role;
select test_login(:'R3'); set role authenticated;
select t.ok((select count(*) from public.support_messages where ticket_id = :'k2') = 0, 'other people cannot read it');
reset role;
select test_login(:'AD'); set role authenticated;
select (public.admin_start_chat(:'CN', 'captain', 'Float', 'Please top up before the evening rush')).id as k3 \gset
reset role;
select test_login(:'CN'); set role authenticated;
select t.ok((select count(*) from public.support_messages where ticket_id = :'k3') = 1, 'Host can start a chat with a captain');
reset role;

\echo '--- v3: special layer (vehicle classes, trucks, chosen captain)'
select test_login(:'CF'); set role authenticated;
select public.captain_apply_class('small_truck', 'Isuzu', 'Elf', 'White', 2015, '2 tonnes');
reset role;
select t.ok((select class_status = 'pending' and product = 'car' from public.captains where id = :'cf_id'), 'a truck captain applies and waits for Host');
select test_login(:'R1'); set role authenticated;
select t.expect_error(format('select public.request_trip(''car'', -0.5440, 30.1375, ''A'', -0.5385, 30.1850, ''B'', ''momo'',
  p_vehicle_class => ''small_truck'', p_preferred_captain => %L)', :'cf_id'), 'not available', 'unapproved captains cannot be chosen');
reset role;
select test_login(:'AD'); set role authenticated;
select t.expect_error(format('select public.admin_set_class_status(%L, ''approved'', 9)', :'cf_id'), 'grade', 'grades are 1–5');
select public.admin_set_class_status(:'cf_id', 'approved', 4);
select public.admin_save_class('small_truck', 'Small Truck', 'Light goods', 'car', 15000, 3000, 100, 25000);
reset role;
select test_login(:'CF'); set role authenticated; select public.captain_set_status('online', -0.5350, 30.1520); reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((select (x ->> 'available')::int from jsonb_array_elements(public.quote_classes(-0.5440, 30.1375, -0.5385, 30.1850)) x
             where x ->> 'code' = 'small_truck') = 1, 'riders see how many trucks are free nearby');
select t.ok((select (x ->> 'fare')::int from jsonb_array_elements(public.quote_classes(-0.5440, 30.1375, -0.5385, 30.1850)) x
             where x ->> 'code' = 'small_truck') = 37500, 'class price uses Host''s truck rates (15,000 + 3,000/km + 100/min)');
select t.ok((select x ->> 'make' = 'Isuzu' and (x ->> 'grade')::int = 4 and jsonb_typeof(x -> 'photos') = 'object'
             from jsonb_array_elements(public.class_captains('small_truck', -0.5440, 30.1375)) x), 'riders see the truck, its grade and photos');
select t.ok((select count(*) from storage.objects where name = :'cf_id' || '/vehicle_outside.jpg') = 1,
  'riders can open the vehicle photos of a special-class captain');
select t.ok((select count(*) from storage.objects where name = :'cf_id' || '/national_id.jpg') = 0,
  '…but never their ID or licence');
select (public.request_trip('car', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as v6 \gset
reset role;
select t.ok((select offer_captain_id is null from public.trips where id = :'v6'), 'truck captains are not sent ordinary car trips');
select test_login(:'R1'); set role authenticated; select public.cancel_trip(:'v6');
select (public.request_trip('car', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo',
        p_parcel_note => 'Sofa and bed', p_vehicle_class => 'small_truck', p_preferred_captain => :'cf_id')).id as v7 \gset
reset role;
select t.ok((select offer_captain_id = :'cf_id' and vehicle_class = 'small_truck' and fare = 37500 from public.trips where id = :'v7'),
  'the chosen truck captain gets the special order at the class price');
select test_login(:'CF'); set role authenticated; select public.accept_trip(:'v7'); reset role;
select t.ok((select status from public.trips where id = :'v7') = 'accepted', 'special order accepted');


\echo '--- v4: boda riders vs car drivers, floats and automatic online'
select test_login(:'AD'); set role authenticated; select public.admin_set_floats(1000, 5000, 1000, 5000); reset role;
\set CD '00000000-0000-0000-0000-000000000024'
\set CE '00000000-0000-0000-0000-000000000025'
insert into auth.users (id, email) values (:'CD', 'mugisha@test'), (:'CE', 'okello@test');
select test_login(:'CD'); set role authenticated;
select public.register_captain('Mugisha Ronald','0780000004','boda','ufz 100a','ish-200','CM900004','A','Ishaka Stage',
  '[{"name":"Mum","phone":"0700000010"},{"name":"Dad","phone":"0700000011"}]');
select t.upload_docs(array['profile_photo','driving_licence','national_id']);
reset role;
select test_login(:'CE'); set role authenticated;
select public.register_captain('Okello James','0780000005','car','uba 555c','drv-01','CM900005','B','Bushenyi Park',
  '[{"name":"Wife","phone":"0700000012"},{"name":"Brother","phone":"0700000013"}]');
select t.upload_docs(array['profile_photo','driving_licence','national_id']);
reset role;
select id as cd_id from public.captains where user_id = :'CD' \gset
select id as ce_id from public.captains where user_id = :'CE' \gset
select test_login(:'AD'); set role authenticated;
select public.admin_set_kyc(:'cd_id', 'approved');
select t.expect_error(format('select public.admin_set_kyc(%L, ''approved'')', :'ce_id'), 'vehicle_inside',
  'car drivers still need vehicle photos (outside and inside)');
reset role;
select t.ok((select kyc from public.captains where id = :'cd_id') = 'approved',
  'boda riders are approved with profile photo, licence and National ID only — no bike photos');
select test_login(:'R1'); set role authenticated;
select t.ok((select count(*) from storage.objects where name like '%profile_photo%') = 0, 'riders never see captain profile photos');
reset role;
select test_login(:'CD'); set role authenticated;
select public.captain_safety_check(true, true, true);
select t.expect_error('select public.captain_set_status(''online'', -0.5446, 30.1380)', 'at least ugx 1,000',
  'a boda rider needs UGX 1,000 float to go online');
select public.captain_update_location(-0.5446, 30.1380);
reset role;
select test_login(:'AD'); set role authenticated; select public.admin_adjust_wallet(:'cd_id', 1000, 'Float paid at office'); reset role;
select t.ok((select status from public.captains where id = :'cd_id') = 'online', 'topping up to UGX 1,000 puts the rider online automatically');
select test_login(:'CE'); set role authenticated;
select t.upload_docs(array['vehicle_outside','vehicle_inside']);
select public.captain_safety_check(true, true, true);
select public.captain_update_location(-0.5385, 30.1850);
reset role;
select test_login(:'AD'); set role authenticated;
select public.admin_set_kyc(:'ce_id', 'approved');
select public.admin_adjust_wallet(:'ce_id', 3000, 'Part float');
reset role;
select t.ok((select status from public.captains where id = :'ce_id') = 'offline', 'a car driver below UGX 5,000 stays offline');
select test_login(:'AD'); set role authenticated; select public.admin_adjust_wallet(:'ce_id', 2000, 'Rest of float'); reset role;
select t.ok((select status from public.captains where id = :'ce_id') = 'online', 'reaching UGX 5,000 puts the car driver online');

\echo '--- v4: Host deletes profiles and clears trips into the archive'
select test_login(:'AD'); set role authenticated;
select t.expect_error(format('select public.admin_delete_captain(%L)', :'cf_id'), 'on a trip', 'a captain on a trip cannot be deleted');
reset role;
select test_login(:'CF'); set role authenticated;
select public.advance_trip(:'v7', 'arrived'); select public.advance_trip(:'v7', 'in_progress'); select public.advance_trip(:'v7', 'completed');
reset role;
select count(*) as finished from public.trips where status in ('completed','cancelled','no_captains') \gset
select test_login(:'R1'); set role authenticated;
select t.expect_error('select public.admin_archive_trips()', 'admins only', 'riders cannot clear trips');
reset role;
select test_login(:'AD'); set role authenticated;
select t.ok(jsonb_array_length(public.admin_archive_trips()) = :finished, format('Host clears all %s finished trips into the archive', :finished));
select t.ok((public.admin_snapshot() ->> 'archive_count')::int = :finished, 'the archive (backup) keeps every cleared trip');
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'trips') = 0, 'the dashboard trip list is clear');
reset role;
select t.ok((select data -> 'messages' from public.trip_archive where trip_id = :'v3') @> '[{"from":"rider"}]',
  'archived trips keep their chat');
select t.ok((select count(*) from public.wallet_ledger) > 0, 'wallet history is kept');
select test_login(:'AD'); set role authenticated;
select public.admin_delete_rider((select id from public.riders where user_id = :'R2'), 'test');
select public.admin_delete_captain(:'cb_id', 'test');
reset role;
select t.ok((select count(*) from public.riders where user_id = :'R2') = 0, 'Host can delete a rider profile');
select t.ok((select count(*) from public.captains where id = :'cb_id') = 0, 'Host can delete a captain profile');
select t.ok((select count(*) from public.deleted_profiles) = 2, 'deleted profiles are kept in the backup log');
select test_login(:'AD'); set role authenticated;
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'deleted_profiles') = 2, 'Host sees the deleted-profiles log');
reset role;
\echo '--- v5: estimated fare at booking, final fare from the real drop-off point'
select test_login(:'R1'); set role authenticated;
select (public.request_trip('boda', -0.5440, 30.1375, 'Ishaka Town', -0.5385, 30.1850, 'Bushenyi Town', 'momo')).id as f1 \gset
reset role;
select offer_captain_id as f1_cap, estimated_fare as f1_est, surge as f1_surge from public.trips where id = :'f1' \gset
select user_id as f1_user from public.captains where id = :'f1_cap' \gset
select t.ok(:f1_est = (select fare from public.trips where id = :'f1'), 'the booking price is kept as the estimate');
select test_login(:'f1_user'); set role authenticated;
select public.accept_trip(:'f1'); select public.advance_trip(:'f1', 'arrived'); select public.advance_trip(:'f1', 'in_progress');
reset role;
select test_login(:'R1'); set role authenticated;
select t.expect_error(format('select public.advance_trip(%L, ''completed'', 0, 0)', :'f1'), 'register as an oriwa captain',
  'riders cannot complete trips or set the drop-off');
reset role;
-- The passenger gets off early, at Nyakabirizi instead of Bushenyi Town.
select test_login(:'f1_user'); set role authenticated;
select (public.advance_trip(:'f1', 'completed', -0.5300, 30.1650)).fare as f1_final \gset
reset role;
select (internal.estimate(-0.5440, 30.1375, -0.5300, 30.1650)).distance_m as f1_dist \gset
select (internal.estimate(-0.5440, 30.1375, -0.5300, 30.1650)).duration_s as f1_dur \gset
select t.ok(:f1_final = internal.fare('boda', :f1_dist, :f1_dur, :f1_surge),
  format('final fare is priced to the real drop-off point (UGX %s instead of the UGX %s estimate)', :f1_final, :f1_est));
select t.ok((select final_distance_m = :f1_dist and final_dropoff_lat = -0.5300 and estimated_fare = :f1_est
             from public.trips where id = :'f1'), 'the trip keeps both the estimate and the final drop-off');
select t.ok((select commission from public.trips where id = :'f1') = internal.commission_on(:f1_final),
  'commission is taken from the final fare');
select t.ok((select amount from public.wallet_ledger where trip_id = :'f1' and kind = 'earning') = :f1_final - internal.commission_on(:f1_final),
  'the captain is credited from the final fare');

\echo '--- v6: manual mobile money (send to Oriwa's own numbers, Host confirms)'
select test_login(:'R1'); set role authenticated;
select t.expect_error(format('select public.submit_manual_payment(''fare'', ''MTN'', ''0772000111'', ''MP241114.1200.A1'', null, %L)', :'f1'),
  'has not added its mtn number', 'manual payments need Oriwa''s number first');
select t.expect_error('select public.admin_set_momo(null, ''0772000000'')', 'admins only', 'riders cannot change Oriwa''s numbers');
reset role;
select test_login(:'AD'); set role authenticated;
select public.admin_set_momo('manual', '0772 000 000', '', 'ORIWA RIDES');
reset role;
select test_login(:'R1'); set role authenticated;
select t.ok((public.app_config('rides') ->> 'mtn_number') = '0772 000 000' and (public.app_config('rides') ->> 'airtel_number') is null,
  'the apps receive Oriwa''s MTN number');
select t.expect_error(format('select public.submit_manual_payment(''fare'', ''AIRTEL'', ''0752000111'', ''AB12345678'', null, %L)', :'f1'),
  'airtel number yet', 'Airtel is refused while Oriwa has no Airtel number');
select t.expect_error(format('select public.submit_manual_payment(''fare'', ''MTN'', ''0772000111'', ''12'', null, %L)', :'f1'),
  'transaction id', 'a transaction ID is required');
select (public.submit_manual_payment('fare', 'MTN', '0772 000 111', 'mp241114.1200.a1', 999, :'f1')).id as mp_fare \gset
select t.ok((select status = 'pending' and amount = :f1_final and txn_id = 'MP241114.1200.A1' from public.payments where id = :'mp_fare'),
  'the passenger''s fare deposit waits for Oriwa, at the final fare (not the amount typed)');
select t.ok((select payment_status from public.trips where id = :'f1') = 'pending', 'the trip shows the payment as pending');
select t.ok((select count(*) from public.payments where id = :'mp_fare') = 1, 'passengers can see their own deposits');
select t.expect_error(format('select public.submit_manual_payment(''fare'', ''MTN'', ''0772000111'', ''ZZ99999999'', null, %L)', :'f1'),
  'waiting for oriwa', 'a fare cannot be submitted twice while waiting');
reset role;
select test_login(:'f1_user'); set role authenticated;
select t.expect_error('select public.submit_manual_payment(''topup'', ''MTN'', ''0772000222'', ''MP241114.1200.A1'', 5000)',
  'already been used', 'a transaction ID cannot be claimed twice');
select t.expect_error('select public.submit_manual_payment(''topup'', ''MTN'', ''0772000222'', ''TX55667788'', 500)',
  'between ugx 1,000', 'top-ups have a minimum');
select (public.submit_manual_payment('topup', 'MTN', '0772000222', 'TX55667788', 5000)).id as mp_top \gset
select (public.submit_manual_payment('topup', 'MTN', '0772000222', 'TX00000001', 2000)).id as mp_bad \gset
select t.expect_error(format('select public.admin_review_payment(%L, true)', :'mp_top'), 'admins only', 'captains cannot confirm their own top-ups');
reset role;
select wallet as w_before from public.captain_private where captain_id = :'f1_cap' \gset
select t.ok((select wallet from public.captain_private where captain_id = :'f1_cap') = :w_before, 'the float is not credited before Oriwa confirms');
select test_login(:'AD'); set role authenticated;
select t.ok((public.admin_snapshot() -> 'stats' ->> 'pending_payments')::int = 3, 'Host sees 3 deposits waiting');
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'deposits') = 3, 'Host lists the deposits with who sent them');
select public.admin_review_payment(:'mp_top', true, 'seen on Oriwa phone');
select public.admin_review_payment(:'mp_fare', true);
select public.admin_review_payment(:'mp_bad', false, 'no such SMS');
select t.expect_error(format('select public.admin_review_payment(%L, false)', :'mp_top'), 'already confirmed', 'a deposit is confirmed only once');
select t.ok((public.admin_snapshot() -> 'stats' ->> 'pending_payments')::int = 0, 'nothing left waiting');
reset role;
select t.ok((select wallet from public.captain_private where captain_id = :'f1_cap') = :w_before + 5000,
  'a confirmed top-up credits the captain''s float');
select t.ok((select count(*) from public.wallet_ledger where payment_id = :'mp_top' and kind = 'topup' and amount = 5000) = 1,
  'the top-up is in the wallet history');
select t.ok((select payment_status from public.trips where id = :'f1') = 'paid', 'a confirmed fare marks the trip paid');
select t.ok((select status = 'failed' and review_note = 'no such SMS' from public.payments where id = :'mp_bad'),
  'a rejected deposit is marked failed and credits nothing');
select test_login(:'AD'); set role authenticated;
select public.admin_set_momo('direct');
select t.ok((public.app_config('captain') ->> 'momo_mode') = 'direct', 'Host can switch to direct MTN / Airtel prompts');
select t.expect_error('select public.admin_set_momo(''cheque'')', 'must be manual, direct or flutterwave', 'only known payment modes');
select public.admin_set_momo('flutterwave');
reset role;
select test_login(:'f1_user'); set role authenticated;
select t.expect_error('select public.submit_manual_payment(''topup'', ''MTN'', ''0772000222'', ''TX12121212'', 5000)',
  'mobile-money prompt', 'manual deposits are off when Host switches to Flutterwave');
reset role;

\echo '--- stages, verified ticks, trip counter'
select test_login(:'R1'); set role authenticated;
select t.expect_error($q$select public.admin_save_stage(null, 'Fake Stage', null, 0, 0)$q$, 'admins only', 'riders cannot add stages');
select t.expect_error('insert into public.stages (name, lat, lng) values (''Sneaky'', 0, 0)', 'permission denied',
  'nobody writes the stages table directly');
reset role;
select test_login(:'AD'); set role authenticated;
select (public.admin_save_stage(null, 'Kizinda Stage', 'Bushenyi', -0.4900, 30.2000, true, 1)).id as st1 \gset
select (public.admin_save_stage(null, 'Old Taxi Park', 'Ishaka', -0.5440, 30.1375, false, 2)).id as st_hidden \gset
select t.expect_error($q$select public.admin_save_stage(null, 'kizinda stage', null, 0, 0)$q$, 'already exists', 'stage names are unique');
select t.ok(jsonb_array_length(public.admin_snapshot() -> 'stages') >= 2, 'Host sees every stage, hidden ones too');
reset role;
select test_login(:'CN'); set role authenticated;
select t.expect_error(format('select public.captain_set_stage(%L)', :'st_hidden'), 'choose a stage', 'captains cannot pick a hidden stage');
select public.captain_set_stage(:'st1');
select t.ok((select stage_name from public.captains where id = :'cn_id') = 'Kizinda Stage', 'a captain picks a stage from the list');
select t.ok(exists (select 1 from jsonb_array_elements(public.app_config('captain') -> 'stages') e where e ->> 'name' = 'Kizinda Stage')
  and not exists (select 1 from jsonb_array_elements(public.app_config('captain') -> 'stages') e where e ->> 'name' = 'Old Taxi Park'),
  'apps get only the active stages');
select t.expect_error(format('select public.captain_set_stage(%L, %L)', :'st1', :'cf_id'), 'admins only',
  'a captain cannot change another captain''s stage');
reset role;
select test_login(:'AD'); set role authenticated;
select public.admin_save_stage(:'st1', 'Kizinda Main Stage', 'Bushenyi', -0.4900, 30.2000, true, 1);
reset role;
select t.ok((select stage_name from public.captains where id = :'cn_id') = 'Kizinda Main Stage', 'renaming a stage updates its captains');
select t.ok((select stage from public.captain_private where captain_id = :'cn_id') = 'Kizinda Stage',
  'the old stage text field is filled for older app versions');
select t.ok((select verified_at is not null from public.captains where id = :'cn_id') = ((select kyc from public.captains where id = :'cn_id') = 'approved'),
  'the verified tick follows KYC approval');
update public.captains set kyc = 'rejected' where id = :'cf_id';
select t.ok((select verified_at is null from public.captains where id = :'cf_id'), 'a rejected captain loses the tick');
update public.captains set kyc = 'approved' where id = :'cf_id';
select t.ok((select verified_at is not null from public.captains where id = :'cf_id'), 'approval gives the tick back');
select t.ok(not exists (
  select 1 from public.captains c where c.completed_trips <>
    (select count(*) from public.trips t where t.captain_id = c.id and t.status = 'completed')
  + (select count(*) from public.trip_archive a where (a.data ->> 'captain_id')::uuid = c.id and a.status = 'completed'
       and not exists (select 1 from public.trips t2 where t2.id = a.trip_id))),
  'each captain''s trip count matches their completed trips');
select t.ok((select sum(completed_trips) from public.captains) > 0, 'completed trips are counted');
select test_login(:'AD'); set role authenticated;
select public.admin_delete_stage(:'st1');
reset role;
select t.ok((select stage_id is null and stage_name is null from public.captains where id = :'cn_id'), 'deleting a stage clears it from captains');

\echo '--- captain profile and rider feedback'
select t.ok(exists (select 1 from public.captain_feedback where trip_id = :'t1' and stars = 4), 'a rating is kept as feedback');
-- A completed trip that is still live (t1 is archived earlier on).
insert into public.trips (rider_id, rider_name, captain_id, product, status, payment_method, pickup_lat, pickup_lng,
  dropoff_lat, dropoff_lng, fare, completed_at, distance_m, duration_s, pickup_label, dropoff_label)
select r.id, r.name, :'cn_id', 'boda', 'completed', 'cash', -0.544, 30.1375, -0.5465, 30.141, 3000, now(), 600, 180, 'Ishaka', 'KIU'
from public.riders r where r.user_id = :'R1'
returning id as fb_trip \gset
select test_login(:'R1'); set role authenticated;
select public.rate_trip(:'fb_trip', 5, '  Polite captain, safe riding  ');
select t.expect_error(format('select public.rate_trip(%L, 5, %L)', :'fb_trip', repeat('x', 301)), 'under 300', 'long comments are refused');
select public.rate_trip(:'fb_trip', 4);
reset role;
select t.ok((select stars = 4 and comment = 'Polite captain, safe riding' from public.captain_feedback where trip_id = :'fb_trip'),
  'riders can comment, and re-rating keeps their comment');
select test_login(:'R1'); set role authenticated;
select public.captain_profile(:'cn_id') as prof \gset
reset role;
select t.ok((:'prof'::jsonb ->> 'positive')::int >= 1 and jsonb_array_length(:'prof'::jsonb -> 'feedback') >= 1,
  'the profile counts positive feedback');
select t.ok(not (:'prof'::jsonb ? 'phone') and position(' ' in :'prof'::jsonb ->> 'name') = 0,
  'riders see a first name only and no phone number');
select t.ok(exists (select 1 from jsonb_array_elements(:'prof'::jsonb -> 'feedback') e
  where e ->> 'comment' = 'Polite captain, safe riding' and e ->> 'who' = 'Amooti'), 'comments show with the rider''s first name');
select t.ok((select rating from public.captains where id = :'cn_id') =
  (select round(avg(stars)::numeric, 1) from public.captain_feedback where captain_id = :'cn_id'), 'the rating is the average of all feedback');
update public.captains set kyc = 'pending' where id = :'cf_id';
select test_login(:'R1'); set role authenticated;
select t.expect_error(format('select public.captain_profile(%L)', :'cf_id'), 'not found', 'unverified captains have no public profile');
reset role;
update public.captains set kyc = 'approved' where id = :'cf_id';
select test_login(:'R1'); set role authenticated;
select t.expect_error('select * from public.captain_feedback', 'permission denied', 'feedback is not readable directly');
reset role;

\echo 'PASS: all Oriwa Supabase database checks'
