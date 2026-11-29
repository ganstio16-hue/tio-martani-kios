# Panduan Migrasi Database Tio Martani Kios V2.4.0

Migrasi ini hanya menambahkan tabel pencatatan pengeluaran operasional dan dua fungsi aman untuk membuat/membatalkan catatan. Migrasi **tidak** mengubah produk, foto, persediaan, batch FIFO, transaksi penjualan, pembayaran, atau retur yang sudah ada.

## Sebelum mulai

1. Pastikan ZIP V2.4.0 sudah diekstrak di komputer.
2. Buka Supabase project Tio Martani Kios → **SQL Editor**.
3. Buat backup database sesuai prosedur backup toko yang sudah digunakan.
4. Buka file `supabase/migrations/20261128_v2_4_0_operating_expenses.sql`.

## Jalankan migrasi

1. Salin seluruh isi file SQL tersebut.
2. Tempel ke SQL Editor Supabase.
3. Pastikan baris pertama menunjukkan `Tio Martani Kios V2.4.0` dan bagian awal memiliki `begin;`.
4. Klik **Run satu kali**.
5. Jika muncul error, hentikan dan kirim pesan error lengkap. Jangan menjalankan ulang berkali-kali.

## Verifikasi

Jalankan isi `CEK-MIGRASI-V2.4.0.sql`. Tiga objek harus menunjukkan `OK`:

- `operating_expenses`
- `create_operating_expense`
- `void_operating_expense`

## Setelah migrasi

Baru unggah paket web V2.4.0 ke repository GitHub Pages. Setelah website diperbarui, login dan buka menu **Keuangan**. Catat satu pengeluaran kecil yang benar-benar terjadi, lalu periksa apakah catatan tersebut muncul pada daftar dan grafik.

Jangan memasukkan transaksi uji palsu ke database toko produksi. Untuk mencoba form tanpa menyimpan ke Supabase, gunakan mode uji lokal terpisah.
