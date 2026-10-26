-- Oriwa on Supabase — 4/4: rotate expired 12-second offers every 5 seconds.
-- Uses Supabase Cron (pg_cron). The apps also call public.expire_offers()
-- while waiting, so dispatch keeps moving even if this job is paused.

create extension if not exists pg_cron with schema pg_catalog;

select cron.schedule(
  'oriwa-expire-offers',
  '5 seconds',
  $$ select internal.expire_offers(); $$
);
