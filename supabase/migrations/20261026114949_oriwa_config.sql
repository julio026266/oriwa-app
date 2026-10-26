-- Oriwa on Supabase — 3/4: launch configuration for Bushenyi–Ishaka.
-- The Host can change rates and surge later through the admin functions.

insert into public.settings (id) values (1) on conflict (id) do nothing;

insert into public.rates (product, base, per_km, per_min, min_fare) values
  ('boda', 1500, 600,  80, 2000),
  ('car',  3000, 1200, 150, 4000)
on conflict (product) do nothing;

insert into public.zones (id, name, lat, lng, radius_m) values
  ('ishaka',      'Ishaka Town',   -0.5440, 30.1375, 1500),
  ('kiu',         'KIU Western',   -0.5465, 30.1410,  900),
  ('bushenyi',    'Bushenyi Town', -0.5385, 30.1850, 1600),
  ('nyakabirizi', 'Nyakabirizi',   -0.5300, 30.1650, 1400)
on conflict (id) do nothing;
