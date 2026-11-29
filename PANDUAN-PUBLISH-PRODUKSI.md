# Panduan Publikasi Tio Martani Kios V2.4.0

Repository aplikasi utama: `https://github.com/ganstio16-hue/tio-martani-kios`

## 1. Terapkan migrasi database terlebih dahulu

1. Backup database Supabase.
2. Jalankan `supabase/migrations/20261128_v2_4_0_operating_expenses.sql` satu kali pada Supabase SQL Editor.
3. Jalankan `CEK-MIGRASI-V2.4.0.sql` dan pastikan tabel serta dua RPC berstatus `OK`.
4. Jika terjadi error, hentikan proses dan periksa pesan error. Jangan menjalankan SQL berulang kali.

Migrasi V2.4.0 hanya menambahkan tabel pengeluaran dan fungsi create/void. Data produk, foto, stok, FIFO, penjualan, pembayaran, piutang, dan retur lama tidak diubah.

## 2. Perbarui GitHub Pages

1. Unduh/cadangkan repository lama jika diperlukan.
2. Ekstrak ZIP V2.4.0.
3. Unggah isi folder hasil ekstraksi ke root repository `tio-martani-kios` pada branch `main`.
4. Ganti file yang sama dengan versi baru.
5. Pertahankan `.github/`, `CNAME`, dan workflow backup yang masih digunakan. Jangan menghapus repository backup.
6. Pastikan `index.html` berada langsung di root, bukan di folder pembungkus.
7. Commit perubahan.

GitHub Pages tetap menggunakan Settings → Pages → branch `main` → folder `/(root)`.

## 3. Verifikasi aplikasi

1. Buka URL GitHub Pages dengan HTTPS dan lakukan hard refresh.
2. Login dengan akun Supabase yang sudah ada.
3. Pastikan katalog dan foto produk tampil.
4. Buka menu Keuangan. Jika migrasi benar, halaman akan membaca data dan menampilkan form pengeluaran.
5. Jangan membuat transaksi palsu pada database produksi. Gunakan data biaya operasional yang benar-benar terjadi.
6. Periksa riwayat transaksi, stok, dan laporan lama tetap dapat dibuka.

## 4. Pasang PWA

Pada Android, buka situs melalui Chrome, menu ⋮ → **Install app** atau **Add to Home screen** (nama menu dapat berbeda). PWA memakai koneksi internet untuk login dan data Supabase.

## 5. Build Android APK

Lihat `ANDROID-BUILD-GUIDE.md`. APK harus dibuat melalui Android Studio dengan Android SDK. File ZIP ini menyertakan proyek Capacitor dan salinan web di `www/`, tetapi tidak menyertakan APK biner yang belum dikompilasi.

## 6. Keamanan

- Jangan pernah menaruh service-role key atau Supabase Secret Key di frontend.
- Aplikasi memakai login Supabase dan RLS.
- Backup Supabase tetap terpisah dari ekspor katalog produk.
- PWA cache hanya shell aplikasi; tidak menyimpan sesi atau data transaksi offline.
