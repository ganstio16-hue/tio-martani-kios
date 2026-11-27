# Tio Martani Kios — V2.3.3 Produksi

Paket ini adalah versi rilis produksi berbasis ZIP V2.3.3 yang dikirim pemilik. File `index.html` berada langsung di root agar dapat dipublikasikan melalui GitHub Pages.

## Apa yang berubah untuk paket produksi

- Di hosting HTTPS (misalnya GitHub Pages), aplikasi menggunakan Supabase produksi dan perubahan disimpan ke database Supabase.
- Mode uji lokal hanya aktif saat aplikasi dibuka melalui `localhost` atau `127.0.0.1`.
- Parameter `?localPreview=1` tidak lagi mengaktifkan mode uji pada situs publik.
- Aplikasi menampilkan label `PRODUKSI · DATA SUPABASE` saat dijalankan di hosting HTTPS.
- Aplikasi menolak dibuka langsung melalui `file://` atau HTTP non-localhost.
- Ekspor JSON diberi keterangan yang jelas bahwa isinya hanya katalog produk, bukan backup penuh database/transaksi.
- Ditambahkan `noindex, nofollow` karena aplikasi ini merupakan aplikasi internal.

## Publikasi GitHub Pages

Lihat [PANDUAN-PUBLISH-PRODUKSI.md](PANDUAN-PUBLISH-PRODUKSI.md).

## Koneksi Supabase

Aplikasi menggunakan:
- Project URL: `https://oaaryktbzjftkptoebzo.supabase.co`
- Supabase Publishable Key yang tertanam pada frontend.

Publishable Key memang dirancang untuk dipakai di browser. Jangan pernah menaruh `sb_secret_...`, `service_role`, password database, atau `GEMINI_API_KEY` pada `index.html`, repository publik, atau GitHub Pages.

`SUPABASE_DB_URL`, `BACKUP_ENCRYPTION_KEY`, dan `SUPABASE_SECRET_KEY` yang dipakai workflow backup berada di repository backup terpisah. Ketiganya bukan kredensial frontend aplikasi.

## Persiapan database wajib

1. Buka Supabase Dashboard → SQL Editor.
2. Jalankan isi `CEK-KESIAPAN-DATABASE.sql`. Query ini hanya membaca metadata; tidak mengubah data toko.
3. Jika semua objek menunjukkan `OK`, database sudah memiliki objek utama yang dibutuhkan aplikasi.
4. Jika ada `MISSING` atau `CHECK`, jangan langsung menjalankan semua SQL. Periksa migrasi yang belum diterapkan dan jalankan hanya yang memang belum ada, sesuai urutan pada panduan rilis.
5. `supabase.sql` adalah skema dasar untuk proyek Supabase baru/kosong. **Jangan jalankan ulang file ini pada database toko yang sudah berisi data** tanpa pemeriksaan dan rencana migrasi.

## Supabase Edge Function AI

Kode fungsi AI tersedia di `supabase/functions/recognize-product/index.ts`. Untuk mengaktifkan versi AI yang disertakan:

- Deploy fungsi `recognize-product` ke project Supabase `oaaryktbzjftkptoebzo`.
- Pastikan Supabase Secret `GEMINI_API_KEY` sudah tersedia.
- Pertahankan `verify_jwt = true` pada `supabase/config.toml`.

Perintah CLI dan urutan persiapan tersedia di panduan rilis. Fitur selain pencarian AI tidak memerlukan Gemini API Key.

## Pengujian yang tersedia dan batasannya

- `HASIL-PENGUJIAN-V2.3.3.txt` dan `TEST-OUTPUT-V2.3.3.json` adalah hasil uji yang disertakan bersama ZIP sumber.
- Pengujian V2.3.3 dilakukan dengan Chromium dan data uji terisolasi/in-memory.
- Pengujian tersebut **bukan** bukti bahwa database Supabase produksi, migrasi, Storage, Edge Function, jaringan nyata, dan sinkronisasi antarperangkat sudah tervalidasi.
- Sebelum transaksi toko sungguhan, selesaikan pemeriksaan database dan uji login/baca data. Uji perubahan stok/penjualan hanya menggunakan produk uji yang disepakati.

## Struktur paket

- `index.html` — aplikasi web.
- `supabase.sql` — skema dasar untuk proyek baru/kosong.
- `supabase/migrations/` — migrasi database berurutan.
- `supabase/functions/recognize-product/` — Edge Function AI.
- `CEK-KESIAPAN-DATABASE.sql` — pemeriksaan read-only objek database.
- `PANDUAN-PUBLISH-PRODUKSI.md` — panduan publikasi dan persiapan produksi.
