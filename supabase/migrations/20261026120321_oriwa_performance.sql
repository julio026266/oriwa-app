-- Oriwa on Supabase — 5: performance fixes from the Supabase advisor.
-- 1) Index the foreign keys on payments and wallet_ledger.
-- 2) Evaluate auth.uid() / identity helpers once per query, not once per row,
--    by wrapping them in (select …) inside the row-level-security policies.

create index if not exists payments_captain_idx      on public.payments (captain_id);
create index if not exists payments_trip_idx         on public.payments (trip_id);
create index if not exists wallet_ledger_trip_idx    on public.wallet_ledger (trip_id);
create index if not exists wallet_ledger_payment_idx on public.wallet_ledger (payment_id);

drop policy "admins: self or admin" on public.admins;
create policy "admins: self or admin" on public.admins
  for select to authenticated
  using (user_id = (select auth.uid()) or (select internal.is_admin()));

drop policy "riders: self or admin" on public.riders;
create policy "riders: self or admin" on public.riders
  for select to authenticated
  using (user_id = (select auth.uid()) or (select internal.is_admin()));

drop policy "captains: self, admin, or matched rider" on public.captains;
create policy "captains: self, admin, or matched rider" on public.captains
  for select to authenticated
  using (user_id = (select auth.uid()) or (select internal.is_admin()) or internal.rider_can_see_captain(id));

drop policy "captain_private: self or admin" on public.captain_private;
create policy "captain_private: self or admin" on public.captain_private
  for select to authenticated
  using (captain_id = (select internal.my_captain_id()) or (select internal.is_admin()));

drop policy "trips: rider, assigned/offered captain, or admin" on public.trips;
create policy "trips: rider, assigned/offered captain, or admin" on public.trips
  for select to authenticated
  using (
    rider_id = (select internal.my_rider_id())
    or captain_id = (select internal.my_captain_id())
    or offer_captain_id = (select internal.my_captain_id())
    or (select internal.is_admin())
  );

drop policy "payments: own captain or admin" on public.payments;
create policy "payments: own captain or admin" on public.payments
  for select to authenticated
  using (captain_id = (select internal.my_captain_id()) or (select internal.is_admin()));

drop policy "wallet_ledger: own captain or admin" on public.wallet_ledger;
create policy "wallet_ledger: own captain or admin" on public.wallet_ledger
  for select to authenticated
  using (captain_id = (select internal.my_captain_id()) or (select internal.is_admin()));
