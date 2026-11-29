-- Runs after the migrations on `pnpm exec supabase db reset`.
-- Reference data (districts, areas) and sample users and sessions go here.
-- Categories come from a migration, because the hosted project runs no seed files.

-- Districts and areas: a development subset of 10 kecamatan and all their
-- kelurahan/desa (docs/backend/database.md § Seed data). Generated from:
--   Codes and names: https://github.com/cahyadsn/wilayah, db/wilayah.sql at
--     commit c2eff0881e3c75b8822f8c84ea9d23affc11aadb (Kepmendagri No 300.2.2-2430 Tahun 2025
--     per the README; the file header still names 300.2.2-2138).
--   Centre points (lat, lng): https://github.com/cahyadsn/wilayah_boundaries at
--     commit 2c0d8c791af7ca55ee06d17b8f34813e8e6bf1b1, db/kec/wilayah_boundaries_kec_{31,36}.sql
--     and db/kel/{31,36}/wilayah_boundaries_kel_{31.74,36.03,36.71,36.74}.sql.
-- Both sources: MIT License, Copyright (c) 2017-2025 Cahya DSN (wilayah) and
-- Copyright (c) 2024 Cahya DSN (wilayah_boundaries).
--   Permission is hereby granted, free of charge, to any person obtaining a copy
--   of this software and associated documentation files (the "Software"), to deal
--   in the Software without restriction, including without limitation the rights
--   to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
--   copies of the Software, and to permit persons to whom the Software is
--   furnished to do so, subject to the following conditions:
--   The above copyright notice and this permission notice shall be included in all
--   copies or substantial portions of the Software.
--   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
--   IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
--   FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
--   AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
--   LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
--   OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
--   SOFTWARE.
-- city is the kota/kabupaten name without its prefix; city_type keeps the
-- prefix's meaning. areas.district and areas.city are copied from the district.

insert into public.districts (code, name, city, city_type, city_label, center) values
  ('31.74.03', 'Mampang Prapatan', 'Jakarta Selatan', 'kota', 'South Jakarta', extensions.st_point(106.82098630073784, -6.2523139926038285, 4326)::extensions.geography),
  ('31.74.05', 'Kebayoran Lama', 'Jakarta Selatan', 'kota', 'South Jakarta', extensions.st_point(106.78007755677423, -6.249501734838234, 4326)::extensions.geography),
  ('31.74.06', 'Cilandak', 'Jakarta Selatan', 'kota', 'South Jakarta', extensions.st_point(106.79333338631108, -6.2926711592312525, 4326)::extensions.geography),
  ('31.74.07', 'Kebayoran Baru', 'Jakarta Selatan', 'kota', 'South Jakarta', extensions.st_point(106.8014416777701, -6.244730147721967, 4326)::extensions.geography),
  ('36.74.01', 'Serpong', 'Tangerang Selatan', 'kota', 'South Tangerang', extensions.st_point(106.68070274031491, -6.31127087775037, 4326)::extensions.geography),
  ('36.74.02', 'Serpong Utara', 'Tangerang Selatan', 'kota', 'South Tangerang', extensions.st_point(106.66298740074015, -6.253609978211459, 4326)::extensions.geography),
  ('36.74.03', 'Pondok Aren', 'Tangerang Selatan', 'kota', 'South Tangerang', extensions.st_point(106.71144062269322, -6.266424648877923, 4326)::extensions.geography),
  ('36.03.23', 'Cisauk', 'Tangerang', 'kabupaten', 'Tangerang Regency', extensions.st_point(106.63017415979184, -6.339095430802579, 4326)::extensions.geography),
  ('36.03.28', 'Kelapa Dua', 'Tangerang', 'kabupaten', 'Tangerang Regency', extensions.st_point(106.60937152017014, -6.242571564482785, 4326)::extensions.geography),
  ('36.71.06', 'Ciledug', 'Tangerang', 'kota', 'Tangerang City', extensions.st_point(106.70586807144207, -6.238620708060258, 4326)::extensions.geography);

insert into public.areas (code, district_code, name, district, city, center) values
  ('31.74.03.1001', '31.74.03', 'Mampang Prapatan', 'Mampang Prapatan', 'Jakarta Selatan', extensions.st_point(106.82863716352897, -6.242757879816164, 4326)::extensions.geography),
  ('31.74.03.1002', '31.74.03', 'Bangka', 'Mampang Prapatan', 'Jakarta Selatan', extensions.st_point(106.81832238666918, -6.2632169433670635, 4326)::extensions.geography),
  ('31.74.03.1003', '31.74.03', 'Pela Mampang', 'Mampang Prapatan', 'Jakarta Selatan', extensions.st_point(106.81714857603716, -6.248539101296936, 4326)::extensions.geography),
  ('31.74.03.1004', '31.74.03', 'Tegal Parang', 'Mampang Prapatan', 'Jakarta Selatan', extensions.st_point(106.82923126478721, -6.248814501056917, 4326)::extensions.geography),
  ('31.74.03.1005', '31.74.03', 'Kuningan Barat', 'Mampang Prapatan', 'Jakarta Selatan', extensions.st_point(106.82214488056343, -6.235957533348793, 4326)::extensions.geography),
  ('31.74.05.1001', '31.74.05', 'Kebayoran Lama Utara', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.77684872416074, -6.246143666139899, 4326)::extensions.geography),
  ('31.74.05.1002', '31.74.05', 'Pondok Pinang', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.77885740916595, -6.276066026909346, 4326)::extensions.geography),
  ('31.74.05.1003', '31.74.05', 'Cipulir', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.77315512264298, -6.23793520511659, 4326)::extensions.geography),
  ('31.74.05.1004', '31.74.05', 'Grogol Utara', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.78713688768369, -6.217220211571916, 4326)::extensions.geography),
  ('31.74.05.1005', '31.74.05', 'Grogol Selatan', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.78144943114287, -6.22970438547002, 4326)::extensions.geography),
  ('31.74.05.1006', '31.74.05', 'Kebayoran Lama Selatan', 'Kebayoran Lama', 'Jakarta Selatan', extensions.st_point(106.78014848470835, -6.254567622028294, 4326)::extensions.geography),
  ('31.74.06.1001', '31.74.06', 'Cilandak Barat', 'Cilandak', 'Jakarta Selatan', extensions.st_point(106.79715624969658, -6.290514296100265, 4326)::extensions.geography),
  ('31.74.06.1002', '31.74.06', 'Lebak Bulus', 'Cilandak', 'Jakarta Selatan', extensions.st_point(106.778941610399, -6.301123192554507, 4326)::extensions.geography),
  ('31.74.06.1003', '31.74.06', 'Pondok Labu', 'Cilandak', 'Jakarta Selatan', extensions.st_point(106.79702946107001, -6.309275063799206, 4326)::extensions.geography),
  ('31.74.06.1004', '31.74.06', 'Gandaria Selatan', 'Cilandak', 'Jakarta Selatan', extensions.st_point(106.79301033584926, -6.270943723708807, 4326)::extensions.geography),
  ('31.74.06.1005', '31.74.06', 'Cipete Selatan', 'Cilandak', 'Jakarta Selatan', extensions.st_point(106.80505730349216, -6.272776327946096, 4326)::extensions.geography),
  ('31.74.07.1001', '31.74.07', 'Melawai', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.80224665902547, -6.2455926318440556, 4326)::extensions.geography),
  ('31.74.07.1002', '31.74.07', 'Gunung', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.79277512668891, -6.235943886569029, 4326)::extensions.geography),
  ('31.74.07.1003', '31.74.07', 'Kramat Pela', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.79244241906073, -6.244728759745504, 4326)::extensions.geography),
  ('31.74.07.1004', '31.74.07', 'Selong', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.80459451077343, -6.2342158152837905, 4326)::extensions.geography),
  ('31.74.07.1005', '31.74.07', 'Rawa Barat', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.81313901419446, -6.23636215033247, 4326)::extensions.geography),
  ('31.74.07.1006', '31.74.07', 'Senayan', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.81039481739766, -6.22678603219927, 4326)::extensions.geography),
  ('31.74.07.1007', '31.74.07', 'Pulo', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.8020450889087, -6.253309977095582, 4326)::extensions.geography),
  ('31.74.07.1008', '31.74.07', 'Petogogan', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.81119169378869, -6.243198148151567, 4326)::extensions.geography),
  ('31.74.07.1009', '31.74.07', 'Gandaria Utara', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.791041341618, -6.257779730432962, 4326)::extensions.geography),
  ('31.74.07.1010', '31.74.07', 'Cipete Utara', 'Kebayoran Baru', 'Jakarta Selatan', extensions.st_point(106.80436442074578, -6.261730140387474, 4326)::extensions.geography),
  ('36.74.01.1001', '36.74.01', 'Ciater', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.69429042544361, -6.3223089120633365, 4326)::extensions.geography),
  ('36.74.01.1002', '36.74.01', 'Rawabuntu', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.67841120745685, -6.311226487881316, 4326)::extensions.geography),
  ('36.74.01.1003', '36.74.01', 'Rawa Mekar Jaya', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.69042557731052, -6.308187580095823, 4326)::extensions.geography),
  ('36.74.01.1004', '36.74.01', 'Lengkong Gudang', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.66597723699427, -6.293507754120231, 4326)::extensions.geography),
  ('36.74.01.1005', '36.74.01', 'Lengkong Wetan', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.67155465108097, -6.2836632151595015, 4326)::extensions.geography),
  ('36.74.01.1006', '36.74.01', 'Buaran', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.69472319517321, -6.341031592188288, 4326)::extensions.geography),
  ('36.74.01.1007', '36.74.01', 'Lengkong Gudang Timur', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.68456853841187, -6.2941602948598545, 4326)::extensions.geography),
  ('36.74.01.1008', '36.74.01', 'Cilenggang', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.66498903002204, -6.30782043576057, 4326)::extensions.geography),
  ('36.74.01.1009', '36.74.01', 'Serpong', 'Serpong', 'Tangerang Selatan', extensions.st_point(106.66650766451365, -6.320180601442731, 4326)::extensions.geography),
  ('36.74.02.1001', '36.74.02', 'Pakulonan', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.65137083045978, -6.245493918032788, 4326)::extensions.geography),
  ('36.74.02.1002', '36.74.02', 'Pakualam', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.65204261712998, -6.234696244971491, 4326)::extensions.geography),
  ('36.74.02.1003', '36.74.02', 'Pakujaya', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.67727611457171, -6.237367631669798, 4326)::extensions.geography),
  ('36.74.02.1004', '36.74.02', 'Pondok Jagung', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.656230937411, -6.258780445840598, 4326)::extensions.geography),
  ('36.74.02.1005', '36.74.02', 'Pondok Jagung Timur', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.66881599096514, -6.248557431634139, 4326)::extensions.geography),
  ('36.74.02.1006', '36.74.02', 'Jelupang', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.6689770885245, -6.267163053662596, 4326)::extensions.geography),
  ('36.74.02.1007', '36.74.02', 'Lengkong Karya', 'Serpong Utara', 'Tangerang Selatan', extensions.st_point(106.66075939329068, -6.277110499941052, 4326)::extensions.geography),
  ('36.74.03.1001', '36.74.03', 'Pondok Betung', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.74917499597115, -6.263241655177481, 4326)::extensions.geography),
  ('36.74.03.1002', '36.74.03', 'Pondok Pucung', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.71036858601717, -6.283231381164801, 4326)::extensions.geography),
  ('36.74.03.1003', '36.74.03', 'Pondok Karya', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.74128342569581, -6.263758744360106, 4326)::extensions.geography),
  ('36.74.03.1004', '36.74.03', 'Pondok Jaya', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.72020119525297, -6.274953538613657, 4326)::extensions.geography),
  ('36.74.03.1005', '36.74.03', 'Pondok Aren', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.71120250697587, -6.260141703006824, 4326)::extensions.geography),
  ('36.74.03.1006', '36.74.03', 'Pondok Kacang Barat', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.68417575163473, -6.251193386415837, 4326)::extensions.geography),
  ('36.74.03.1007', '36.74.03', 'Pondok Kacang Timur', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.69631377241764, -6.255248348228494, 4326)::extensions.geography),
  ('36.74.03.1008', '36.74.03', 'Parigi', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.69748518331554, -6.275464127798811, 4326)::extensions.geography),
  ('36.74.03.1009', '36.74.03', 'Parigi Baru', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.68621715540209, -6.270464428892049, 4326)::extensions.geography),
  ('36.74.03.1010', '36.74.03', 'Jurangmangu Barat', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.7231892303923, -6.2601797544903155, 4326)::extensions.geography),
  ('36.74.03.1011', '36.74.03', 'Jurangmangu Timur', 'Pondok Aren', 'Tangerang Selatan', extensions.st_point(106.73376039984447, -6.2617619818491494, 4326)::extensions.geography),
  ('36.03.23.1001', '36.03.23', 'Cisauk', 'Cisauk', 'Tangerang', extensions.st_point(106.6254714525229, -6.332570090115764, 4326)::extensions.geography),
  ('36.03.23.2003', '36.03.23', 'Mekar Wangi', 'Cisauk', 'Tangerang', extensions.st_point(106.59823006416023, -6.350598206349986, 4326)::extensions.geography),
  ('36.03.23.2005', '36.03.23', 'Suradita', 'Cisauk', 'Tangerang', extensions.st_point(106.63961058042639, -6.351950422581413, 4326)::extensions.geography),
  ('36.03.23.2006', '36.03.23', 'Sampora', 'Cisauk', 'Tangerang', extensions.st_point(106.65054367728563, -6.30983930958653, 4326)::extensions.geography),
  ('36.03.23.2009', '36.03.23', 'Dangdang', 'Cisauk', 'Tangerang', extensions.st_point(106.61638181727812, -6.35125722464924, 4326)::extensions.geography),
  ('36.03.23.2011', '36.03.23', 'Cibogo', 'Cisauk', 'Tangerang', extensions.st_point(106.64803474359852, -6.330809019387679, 4326)::extensions.geography),
  ('36.03.28.1001', '36.03.28', 'Kelapa Dua', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.61426975848508, -6.236078692826842, 4326)::extensions.geography),
  ('36.03.28.1002', '36.03.28', 'Bencongan', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.60264710508135, -6.21562397641064, 4326)::extensions.geography),
  ('36.03.28.1003', '36.03.28', 'Bencongan Indah', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.59764742809476, -6.23356737831954, 4326)::extensions.geography),
  ('36.03.28.1004', '36.03.28', 'Pakulonan Barat', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.63298341854457, -6.23805088589058, 4326)::extensions.geography),
  ('36.03.28.1005', '36.03.28', 'Bojong Nangka', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.59622441535615, -6.258870536740574, 4326)::extensions.geography),
  ('36.03.28.2006', '36.03.28', 'Curug Sangereng', 'Kelapa Dua', 'Tangerang', extensions.st_point(106.62180543803106, -6.25416360781982, 4326)::extensions.geography),
  ('36.71.06.1001', '36.71.06', 'Paninggilan', 'Ciledug', 'Tangerang', extensions.st_point(106.71320297558935, -6.247093512987518, 4326)::extensions.geography),
  ('36.71.06.1002', '36.71.06', 'Sudimara Barat', 'Ciledug', 'Tangerang', extensions.st_point(106.7053708888567, -6.231348868497415, 4326)::extensions.geography),
  ('36.71.06.1003', '36.71.06', 'Sudimara Timur', 'Ciledug', 'Tangerang', extensions.st_point(106.71756568190949, -6.23223707320752, 4326)::extensions.geography),
  ('36.71.06.1004', '36.71.06', 'Tajur', 'Ciledug', 'Tangerang', extensions.st_point(106.69367226417904, -6.238039632922563, 4326)::extensions.geography),
  ('36.71.06.1005', '36.71.06', 'Parung Serab', 'Ciledug', 'Tangerang', extensions.st_point(106.70245390600776, -6.248366331308966, 4326)::extensions.geography),
  ('36.71.06.1006', '36.71.06', 'Sudimara Jaya', 'Ciledug', 'Tangerang', extensions.st_point(106.71092817777168, -6.231713482193518, 4326)::extensions.geography),
  ('36.71.06.1007', '36.71.06', 'Sudimara Selatan', 'Ciledug', 'Tangerang', extensions.st_point(106.69936077844291, -6.234145734057115, 4326)::extensions.geography),
  ('36.71.06.1008', '36.71.06', 'Paninggilan Utara', 'Ciledug', 'Tangerang', extensions.st_point(106.7116999324844, -6.240410656334121, 4326)::extensions.geography);
