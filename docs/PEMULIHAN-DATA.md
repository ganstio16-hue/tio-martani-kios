# Cadangan dan pemulihan data toko

Aplikasi menyediakan unduhan cadangan JSON milik akun toko dan pemeriksaan format file. **Ini bukan tombol pemulihan otomatis ke database aktif.** File katalog Excel/CSV tidak berisi riwayat transaksi dan bukan pengganti cadangan.

## Cadangan rutin
1. Dari Pengaturan > Cadangan data toko, unduh JSON setelah toko selesai beroperasi atau sebelum perubahan besar.
2. Periksa file dengan menu Periksa file cadangan. Catat tanggal, jumlah baris dan tabel. Simpan file pada tempat yang aman dan terpisah; data transaksi dan kontak bersifat pribadi.
3. Simpan cadangan platform database, konfigurasi versi aplikasi/migrasi, akun dan file foto/logo secara terpisah. Ekspor JSON aplikasi tidak berisi berkas foto, kredensial akun atau semua tabel teknis/idempotensi; gunakan cadangan platform untuk pemulihan penuh.
4. Jika ada masalah, hentikan perubahan data yang berpotensi memperparah kerusakan. Jangan impor katalog untuk mencoba memulihkan transaksi.

## Prosedur pemulihan oleh pengelola (belum diuji pada project pemulihan penuh)
- Buat lingkungan pengujian terpisah dengan skema/migrasi yang sesuai. Jangan menggunakan database toko aktif untuk percobaan pemulihan.
- Verifikasi ID pemilik, struktur file, integritas referensi, serta kecocokan versi. Pemulihan akun pada lingkungan terpisah dapat membutuhkan pemetaan ID konsisten; jangan menyebarkan token atau password.
- Untuk pemulihan penuh gunakan cadangan platform dan salinan aset. Jika menggunakan JSON sebagai sumber pemulihan sebagian, susun pemulihan terkontrol sesuai urutan dependensi: produk/kode/kontak, persediaan dan kelompok stok, transaksi, rincian/pembayaran/retur, riwayat stok dan harga, pengeluaran serta catatan lama. Pertahankan UUID dan snapshot harga historis bila pemetaan memungkinkan. Jangan menimpa data tanpa inventaris perbedaan.
- Bandingkan jumlah baris, nilai stok FIFO, HPP, penjualan setelah retur, pengeluaran, piutang, dan laba pada beberapa periode dengan cadangan asli. Uji transaksi, retur, barcode/nota dan isolasi antar-akun.
- Cadangkan kembali data aktif sebelum pemindahan akhir. Hanya lanjut setelah hasil verifikasi dan persetujuan pemilik. Tidak ada tindakan pemulihan ke database aktif yang diotomatisasi oleh UI.

## Pengujian revisi 2.5
- Logika: `node tests/logic-regression.cjs` (jalankan juga dengan `TZ=Asia/Jakarta` dan zona waktu lain).
- UI simulasi offline: `node tests/audit-regression.cjs` memerlukan Playwright dan Chromium. Semua request dialihkan ke dokumen lokal; tidak menggunakan akun asli. Browser executable bisa dipilih melalui CHROMIUM_PATH.
- Uji di perangkat fisik: scan barcode sekali dan ulang; barang timbang 250 gram dan kg bulat; input jumlah manual; pembayaran tunai/QRIS/transfer; koneksi terputus dan verifikasi nomor transaksi; retur layak jual atau rusak; bandingkan laporan dengan data transaksi; periksa tata letak pada HP dan layar desktop.
