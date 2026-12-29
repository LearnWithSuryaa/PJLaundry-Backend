-- Update kiloan catalog prices and durations to match the 3-tier speed scheme:
-- Reguler = 3 Hari Kerja, Cepat = 1 Hari Kerja (+Rp 3.000/kg), Super Cepat = 6 Jam Kerja (+Rp 7.000/kg)
INSERT INTO public.services (
  id, name, category, price, unit, min_order, max_order,
  duration, icon, is_express, tagline, features, is_active
)
VALUES
(
  'kiloan-komplit',
  'Cuci Setrika Kiloan',
  'kiloan',
  7000.00,
  'kg',
  3,
  50,
  '3 Hari Kerja',
  'Layers',
  false,
  'Cuci bersih, kering menyeluruh, dan setrika uap rapi dengan tarif reguler hemat.',
  ARRAY['Setrika uap halus anti kusut', 'Deterjen ramah serat kain', 'Kemas rapi per pack wangi'],
  true
),
(
  'kiloan-lipat',
  'Cuci Lipat Hemat',
  'kiloan',
  5500.00,
  'kg',
  3,
  50,
  '3 Hari Kerja',
  'Wind',
  false,
  'Pencucian bersih, kering sempurna, dan dilipat rapi untuk pakaian harian.',
  ARRAY['Pencucian dan pengeringan 100%', 'Dipilah dan dilipat rapi', 'Aroma segar tahan lama'],
  true
),
(
  'kiloan-setrika',
  'Setrika Saja',
  'kiloan',
  5000.00,
  'kg',
  3,
  50,
  '3 Hari Kerja',
  'Shirt',
  false,
  'Setrika uap rapi dan wangi khusus pakaian yang sudah dicuci.',
  ARRAY['Setrika uap suhu terkontrol', 'Parfum lembut anti apek', 'Lipat rapi siap simpan di lemari'],
  true
),
(
  'kiloan-express',
  'Cuci Setrika Cepat 1 Hari',
  'kiloan',
  10000.00,
  'kg',
  3,
  50,
  '1 Hari Kerja',
  'WashingMachine',
  true,
  'Prioritas pengerjaan 1 hari kerja selesai bersih, wangi, dan licin.',
  ARRAY['Prioritas pengerjaan 1 hari kerja', 'Setrika uap mendalam', 'Antar jemput terjadwal tepat waktu'],
  true
)
ON CONFLICT (id) DO UPDATE SET
  name = EXCLUDED.name,
  category = EXCLUDED.category,
  price = EXCLUDED.price,
  unit = EXCLUDED.unit,
  min_order = EXCLUDED.min_order,
  max_order = EXCLUDED.max_order,
  duration = EXCLUDED.duration,
  icon = EXCLUDED.icon,
  is_express = EXCLUDED.is_express,
  tagline = EXCLUDED.tagline,
  features = EXCLUDED.features,
  is_active = EXCLUDED.is_active;
