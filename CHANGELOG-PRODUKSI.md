# Catatan Rilis — Tio Martani Kios V2.4.0

Versi ini dikembangkan dari ZIP V2.3.3 yang diberikan pemilik. Kode dasar, autentikasi Supabase, katalog, Storage foto, persediaan, batch FIFO, transaksi, pembayaran, piutang, retur, dan modul laporan lama dipertahankan.

## Perubahan V2.4.0

1. **Dashboard keuangan** — menampilkan omzet bersih, HPP FIFO, laba kotor, biaya operasional, dan grafik ringkas bulan berjalan.
2. **Halaman Keuangan** — ringkasan omzet, HPP, laba kotor, hasil setelah biaya operasional, tren grafik, dan komposisi biaya berdasarkan kategori.
3. **Pencatatan pengeluaran operasional** — kategori bebas, tanggal, nominal, metode pembayaran, dan keterangan.
4. **Jejak pembatalan pengeluaran** — catatan tidak dihapus; pembatalan menyimpan waktu, pengguna, dan alasan.
5. **Analisis keuntungan produk** — omzet, kuantitas, HPP snapshot FIFO, laba kotor, dan margin per produk. Jika ada HPP yang belum diketahui, laba tidak ditampilkan sebagai angka pasti.
6. **Riwayat transaksi gaya mobile banking** — transaksi dikelompokkan per tanggal, dengan total harian dan nominal bersih.
7. **Pembatalan transaksi penuh** — memanfaatkan alur retur yang sudah ada; barang dikembalikan sebagai layak jual, dan status transaksi/riwayat retur dipertahankan.
8. **Riwayat stok lebih jelas** — dikelompokkan per tanggal, membedakan barang masuk/keluar, dan menampilkan saldo sebelum → sesudah.
9. **Input kuantitas bebas** — menerima format seperti `250 gram`, `0,25 kg`, `1,25 kg`, dan `3 kg`. Nilai dikonversi ke satuan dasar produk dengan presisi maksimum 4 angka desimal sesuai kolom database.
10. **PWA** — manifest, ikon aplikasi, dan cache shell untuk instalasi dari browser. Data transaksi tetap memerlukan koneksi internet.
11. **Persiapan Android** — konfigurasi Capacitor dan folder web siap dibungkus menjadi proyek Android.

## Migrasi database baru

File baru:
`supabase/migrations/20261128_v2_4_0_operating_expenses.sql`

Migrasi ini hanya menambahkan `public.operating_expenses` dan RPC `create_operating_expense` serta `void_operating_expense`. Tidak mengubah data lama. Terapkan setelah backup dan verifikasi melalui `CEK-MIGRASI-V2.4.0.sql`.

## Batasan dan hal yang harus diketahui

- Keuntungan dihitung dari snapshot `unit_cost_snapshot` pada detail penjualan, yaitu biaya batch yang dipakai saat transaksi. Jika modal batch tidak tercatat, laba ditandai belum lengkap agar tidak menyesatkan.
- Angka "hasil setelah biaya operasional" adalah laba kotor dikurangi pengeluaran yang dicatat; bukan laporan laba bersih akuntansi lengkap yang mencakup pajak, penyusutan, dan akun lain.
- Pembatalan transaksi penuh memakai alur retur yang sudah ada. Pemilik harus memastikan seluruh sisa barang benar-benar kembali dan layak dijual sebelum menyetujui.
- Input kuantitas dinormalisasi ke satuan dasar produk. Untuk produk dengan satuan dasar `kg`, `250 gram` disimpan sebagai `0,25 kg`; harga jual dan HPP tetap dihitung per kg.
- APK belum dikompilasi dalam lingkungan ini karena Android SDK/Android Studio tidak tersedia. Proyek Capacitor dan panduan build disertakan.
- Migrasi Supabase belum dieksekusi ke database online oleh paket ini.
