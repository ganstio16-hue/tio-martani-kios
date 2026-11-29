# Tio Martani Kios — V2.4.0

Pembaruan aplikasi toko berbasis GitHub Pages + Supabase. File `index.html` berada di root repository.

## Fitur V2.4.0

- Dashboard dan halaman keuangan dengan grafik.
- Pencatatan pengeluaran operasional.
- Analisis keuntungan produk berbasis HPP FIFO.
- Riwayat transaksi dikelompokkan per tanggal seperti aplikasi mobile banking.
- Pembatalan transaksi penuh melalui mekanisme retur dan jejak riwayat.
- Riwayat stok masuk/keluar yang menampilkan saldo sebelum dan sesudah.
- Input kuantitas bebas, misalnya `250 gram` atau `0,25 kg`.
- PWA installable dan persiapan pembungkus Android melalui Capacitor.

## Urutan pembaruan produksi

1. Backup database Supabase terlebih dahulu.
2. Terapkan hanya migrasi baru `supabase/migrations/20261128_v2_4_0_operating_expenses.sql` pada database yang sudah berjalan.
3. Verifikasi menggunakan `CEK-MIGRASI-V2.4.0.sql` sampai tiga objek berstatus `OK`.
4. Ganti file aplikasi di repository GitHub Pages menggunakan isi ZIP V2.4.0. Pertahankan folder `.github/`, `CNAME`, dan workflow backup yang masih dipakai.
5. Hard refresh situs, login, dan buka menu Keuangan.

**Jangan jalankan ulang `supabase.sql` pada database toko yang sudah berisi data. Jangan jalankan ulang seluruh migrasi lama.**

## Android APK

Proyek Capacitor disiapkan di `package.json` dan `capacitor.config.json`; salinan aplikasi Android ada di `www/`. Lihat `ANDROID-BUILD-GUIDE.md` untuk menghasilkan APK melalui Android Studio. APK biner belum disertakan karena proses build membutuhkan Android SDK/Android Studio.

## Koneksi Supabase

Aplikasi menggunakan Supabase project yang sudah dikonfigurasi pada file sumber. Frontend hanya berisi publishable key. Jangan pernah menaruh Supabase Secret Key, service-role key, password database, atau Gemini API Key pada `index.html`/GitHub Pages.

## Batasan laporan

- HPP per produk memakai `unit_cost_snapshot` dari batch FIFO saat penjualan.
- Jika modal batch tidak diketahui, laba tidak ditampilkan sebagai angka pasti.
- Hasil setelah biaya operasional bukan laporan laba bersih akuntansi penuh.
- PWA menyediakan cache shell aplikasi; login, sinkronisasi, transaksi, dan data keuangan tetap memerlukan koneksi internet.
