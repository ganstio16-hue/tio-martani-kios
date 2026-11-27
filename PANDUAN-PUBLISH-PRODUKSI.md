# Panduan Publikasi Tio Martani Kios V2.3.3 Produksi

Panduan ini memakai ZIP produksi yang disiapkan dari file V2.3.3 terakhir yang dikirim pemilik. Tujuannya memperbarui aplikasi utama, bukan repository backup.

## 1. Perbarui repository aplikasi utama

Repository aplikasi utama:
`https://github.com/ganstio16-hue/tio-martani-kios`

1. Ekstrak ZIP produksi.
2. Buka folder hasil ekstraksi.
3. Pilih **isi foldernya**, bukan folder pembungkusnya.
4. Unggah/ganti `index.html` di root repository dengan `index.html` dari paket ini.
5. Tambahkan/perbarui folder `supabase/`, `supabase.sql`, `.nojekyll`, dan file panduan dari paket ini.
6. Jangan menghapus workflow GitHub lain yang sudah ada di repository. Paket ini tidak mengganti workflow backup.
7. Commit ke branch `main`.

Penting: setelah commit, struktur repository harus seperti ini:
```
tio-martani-kios/
├── index.html
├── .nojekyll
├── README.md
├── PANDUAN-PUBLISH-PRODUKSI.md
├── CEK-KESIAPAN-DATABASE.sql
├── supabase.sql
└── supabase/
    ├── config.toml
    ├── migrations/
    └── functions/
        └── recognize-product/
            └── index.ts
```
Jangan sampai `index.html` berada satu tingkat lebih dalam, misalnya `Tio-Martani-Kios-V2.3.3-PRODUKSI/index.html`.

## 2. Pastikan GitHub Pages aktif

Di repository aplikasi utama:
1. Buka **Settings → Pages**.
2. Jika menggunakan publikasi dari branch, pilih **Deploy from a branch**.
3. Pilih branch `main` dan folder `/(root)`, lalu simpan.
4. Jika Pages sudah aktif dengan pengaturan yang benar, jangan ubah lagi.

Alamat default repository ini biasanya:
`https://ganstio16-hue.github.io/tio-martani-kios/`

Gunakan alamat yang benar-benar ditampilkan di **Settings → Pages** sebagai alamat produksi.

## 3. Periksa database Supabase sebelum aplikasi dipakai

1. Buka project Supabase `oaaryktbzjftkptoebzo`.
2. Buka **SQL Editor**.
3. Buka file `CEK-KESIAPAN-DATABASE.sql` dari paket ini.
4. Salin seluruh query, tempel ke SQL Editor, lalu klik **Run**.
5. Periksa hasilnya. Objek yang ada dan sesuai akan berstatus `OK`. Objek `MISSING` atau `CHECK` harus diperiksa sebelum transaksi produksi.

Query pemeriksaan tersebut hanya membaca metadata database. Query itu tidak menambah/mengubah/menghapus data toko.

### Urutan migrasi untuk database baru/kosong

Jalankan `supabase.sql` satu kali sebagai skema dasar, kemudian migrasi berikut satu per satu dan berurutan:

1. `supabase/migrations/20261121_v1_5_0_product_management.sql`
2. `supabase/migrations/20261121_v1_5_0_r2_price_history_notes.sql`
3. `supabase/migrations/20261121_v1_5_0_r3_cost_price_history.sql`
4. `supabase/migrations/20261122_v1_6_0_inventory_purchases.sql`
5. `supabase/migrations/20261122_v1_7_0_sales_transactions.sql`
6. `supabase/migrations/20261122_v1_7_1_simplified_cashier.sql`
7. `supabase/migrations/20261123_v1_9_9_moving_average_integrity.sql`
8. `supabase/migrations/20261123_v2_0_0_fifo_batch_pricing.sql`
9. `supabase/migrations/20261123_v2_1_0_stock_controls_and_purchase_correction.sql`
10. `supabase/migrations/20261123_v2_3_0_batch_price_edit.sql`
11. `supabase/migrations/20261124_v2_3_1_inventory_realtime.sql`

### Untuk database toko yang sudah berisi data

- Jangan menjalankan `supabase.sql` lagi secara otomatis.
- Jangan mengeksekusi ulang seluruh migrasi secara membabi buta. Beberapa fungsi dibuat dengan `CREATE FUNCTION`, sehingga dapat gagal bila fungsi dengan signature yang sama sudah ada.
- Jalankan backup yang sudah disiapkan terlebih dahulu.
- Gunakan hasil `CEK-KESIAPAN-DATABASE.sql` untuk mengetahui objek yang belum tersedia.
- Terapkan hanya migrasi yang memang belum diterapkan, sesuai urutan dan setelah memastikan isi migrasi aman untuk kondisi database saat ini.
- Jika hasil pemeriksaan menunjukkan objek hilang tetapi riwayat migrasinya tidak jelas, hentikan dulu dan periksa skema sebelum menjalankan SQL apa pun.

## 4. Perbarui Edge Function AI (jika fitur AI dipakai)

Fungsi AI versi paket ini ada di `supabase/functions/recognize-product/index.ts`.

Dari komputer yang sudah memasang Supabase CLI, jalankan:
```
supabase login
supabase link --project-ref oaaryktbzjftkptoebzo
supabase functions deploy recognize-product
```

Pastikan secret `GEMINI_API_KEY` sudah disimpan di **Supabase → Edge Functions → Secrets**. Jangan menulis nilainya di file, GitHub Pages, atau chat.

`supabase/config.toml` mempertahankan `verify_jwt = true`. Jangan menonaktifkannya untuk fungsi ini.

## 5. URL Authentication Supabase

Di Supabase → **Authentication → URL Configuration**:
- Set **Site URL** ke URL GitHub Pages yang benar-benar tampil di Settings → Pages.
- Jika memakai OAuth atau tautan email autentikasi, tambahkan URL tersebut ke **Redirect URLs**.

Aplikasi saat ini menggunakan login email dan password. Jangan mengaktifkan metode login lain kecuali memang dibutuhkan.

## 6. Pemeriksaan setelah publish

1. Buka URL GitHub Pages dengan HTTPS.
2. Pastikan label di header menunjukkan `PRODUKSI · DATA SUPABASE`.
3. Login menggunakan akun yang sudah terdaftar di Supabase.
4. Pastikan katalog dan foto produk termuat.
5. Pastikan menu Stok, Kasir, Riwayat, Piutang, dan Laporan dapat membaca data.
6. Jangan melakukan transaksi percobaan dengan barang/uang sungguhan. Jika perlu menguji simpan, gunakan produk uji dan sepakati lebih dahulu.
7. Pastikan sinkronisasi antarperangkat setelah migrasi Realtime tersedia.

## 7. Catatan keamanan

- Publishable Key pada `index.html` memang merupakan kunci publik untuk frontend. Keamanan data tetap bergantung pada Row Level Security (RLS) dan pemeriksaan kepemilikan di RPC.
- Jangan pernah memasukkan `sb_secret_...`, `service_role`, password database, atau `GEMINI_API_KEY` ke dalam file frontend.
- `SUPABASE_DB_URL`, `BACKUP_ENCRYPTION_KEY`, dan `SUPABASE_SECRET_KEY` untuk backup tetap dikelola pada repository backup yang terpisah.
- `robots.txt`/meta noindex bukan pengamanan akses. Aplikasi tetap harus mengandalkan login Supabase dan RLS.
