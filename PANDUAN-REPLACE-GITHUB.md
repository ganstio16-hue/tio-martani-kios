# Panduan Clean Replacement GitHub — Tio Martani Kios V2.3.3

Paket ini mengganti isi aplikasi pada repository:
https://github.com/ganstio16-hue/tio-martani-kios

## Batas penggantian

Yang dibersihkan hanya file aplikasi di repository `tio-martani-kios`, branch `main`.

JANGAN menghapus:
- repository GitHub itu sendiri;
- repository backup `tio-martani-kios-backup` atau workflow backup di sana;
- project/database Supabase, tabel, akun, foto, transaksi, dan data toko;
- folder `.github/` jika berisi workflow yang masih digunakan;
- file `CNAME` jika repository memakai domain khusus.

## Mengapa perlu dibersihkan?

GitHub tidak otomatis menghapus file lama ketika file baru diunggah. File lama yang tidak tertimpa akan tetap ada. Karena itu, lakukan penggantian isi repository, bukan hanya menambahkan file baru.

## Langkah penggantian

1. Buka repository `ganstio16-hue/tio-martani-kios` dan pastikan branch `main`.
2. Jika ingin memiliki cadangan kode lama, unduh ZIP repository terlebih dahulu.
3. Hapus file/folder aplikasi lama yang tidak ada di dalam paket ini. Dari struktur lama yang terlihat, hapus jika masih ada:
   - `SETUP-AI.md`
   - `grant-access.sql`
   - `upgrade-v1.2-barcode.sql`
   - file lama lain yang tidak tercantum dalam struktur paket baru.
4. Bersihkan isi folder `supabase/` lama. Hapus file-file di dalamnya, lalu unggah kembali folder `supabase/` dari paket ini.
5. File bernama sama harus diganti dengan versi dari paket ini, terutama `index.html`, `README.md`, dan `supabase.sql`.
6. Ekstrak ZIP ini di komputer.
7. Unggah **semua isi folder hasil ekstraksi** ke root repository. Jangan mengunggah file ZIP sebagai satu file dan jangan mengunggah folder pembungkusnya.
8. Pastikan `index.html` berada langsung di root repository.
9. Commit seluruh perubahan ke branch `main`.

## Struktur hasil yang diharapkan

- `index.html`
- `.nojekyll`
- `README.md`
- `CHANGELOG-PRODUKSI.md`
- `HASIL-PENGUJIAN-V2.3.3.txt`
- `TEST-OUTPUT-V2.3.3.json`
- `PANDUAN-PUBLISH-PRODUKSI.md`
- `PANDUAN-REPLACE-GITHUB.md`
- `CEK-KESIAPAN-DATABASE.sql`
- `supabase.sql`
- `supabase/config.toml`
- `supabase/functions/recognize-product/index.ts`
- seluruh file migrasi pada `supabase/migrations/`

## Setelah commit

1. Buka **Settings → Pages**.
2. Pastikan sumber publikasi tetap branch `main` dan folder `/(root)`.
3. Buka URL GitHub Pages dan lakukan hard refresh.
4. Pastikan header menampilkan `PRODUKSI · DATA SUPABASE`.

## Database Supabase adalah pekerjaan terpisah

Mengganti file GitHub tidak menjalankan SQL dan tidak mengubah database Supabase.

Untuk database toko yang sudah berisi data:
- jalankan `CEK-KESIAPAN-DATABASE.sql` terlebih dahulu;
- jangan jalankan ulang `supabase.sql` secara otomatis;
- jangan menjalankan semua migrasi secara membabi buta;
- lakukan backup database sebelum perubahan skema;
- terapkan hanya migrasi yang belum tersedia, setelah isi dan urutannya diperiksa.

Jika aplikasi masih menampilkan `public.inventory_movements` tidak ditemukan atau meminta migrasi FIFO V2.0.0, itu masalah skema database Supabase. Membersihkan GitHub saja tidak akan memperbaikinya.
