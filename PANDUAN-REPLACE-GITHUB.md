# Panduan Penggantian GitHub Pages — Tio Martani Kios V2.4.0

Repository aplikasi: `https://github.com/ganstio16-hue/tio-martani-kios`

1. Cadangkan repository lama bila diperlukan.
2. Ekstrak ZIP V2.4.0.
3. Unggah seluruh isi paket ke root repository, bukan ZIP sebagai satu file dan bukan folder pembungkusnya.
4. Ganti `index.html`, `README.md`, file panduan, `manifest.webmanifest`, `sw.js`, folder `icons/`, dan folder `supabase/` dengan versi paket.
5. Pertahankan folder `.github/`, `CNAME`, dan workflow yang masih digunakan. Jangan menghapus repository backup.
6. Pastikan `index.html` berada langsung di root repository.
7. Commit ke branch `main`.
8. Buka Settings → Pages. Pastikan branch `main` dan folder `/(root)`.
9. Buka situs GitHub Pages, lakukan hard refresh, lalu login.

## Database adalah langkah terpisah

Mengunggah ZIP tidak menjalankan SQL. Untuk mengaktifkan halaman Keuangan, jalankan migrasi baru `supabase/migrations/20261128_v2_4_0_operating_expenses.sql` setelah backup, lalu periksa dengan `CEK-MIGRASI-V2.4.0.sql`.

Jangan jalankan ulang `supabase.sql` pada database toko yang sudah berisi data dan jangan mengulang migrasi lama yang sudah berhasil.
