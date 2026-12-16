# Paket stabilisasi Tio Martani Kios (branch stabilitas-kasir)

**Jangan merge ke main atau menjalankan migrasi pada database asli sebelum uji selesai.**

## Uji owner (localhost)
1. Unduh ZIP branch, ekstrak ke folder baru, buka index.html dengan Live Server. Login owner. Pastikan label UJI LOKAL · DATA TERPISAH.
2. Kasir: scan barang A, tahan barcode, jauhkan lalu scan lagi. Batal tidak menambah; Ya menambah sekali. Scan barang timbang 250 g, 1.250 g. Pengaturan jumlah dan ringkasan tetap di kasir, bukan scanner.
3. Pembelian: catat 10 pcs. Klik Simpan dua kali; stok bertambah 10, bukan 20. Kurangi 2 karena rusak; stok berkurang 2. Stok kosong hanya menerima hitung fisik.
4. Retur: transaksi tiga barang. Retur satu yang layak jual, stok bertambah satu; satu rusak, stok tidak bertambah. Nilai refund dan piutang sesuai. Klik Simpan berulang tidak boleh mencatat retur ganda.
5. Keuangan: catat barang rusak dengan modal Rp5.000, jumlah 2. Kerugian Rp10.000. Ubah modal batch setelah itu; kerugian tetap Rp10.000. Kerugian lama tanpa snapshot ditandai belum lengkap.
6. Pengaturan: Unduh cadangan data uji; tambah data uji baru, lalu Pilih file cadangan dan Pulihkan data uji. Data yang ditambahkan sesudah cadangan hilang dari data uji saja. Tes file lain ditolak.
7. Foto: katalog muncul sebelum foto; foto harus muncul bertahap. Coba pencarian dan transaksi sebelum foto seluruhnya muncul.

## Uji staging Supabase (wajib sebelum produksi)
- Buat project/database terpisah dengan struktur dan data sintetis. Terapkan migrasi sebelumnya sesuai urutan lalu file supabase/migrations/20261216_checkout.sql yang sudah diperluas. Jangan menjalankannya pada database asli saat uji.
- Gunakan dua perangkat/browser, akun owner sama. Perubahan stok harus muncul lewat realtime; katalog, harga dan riwayat diperbarui saat kembali ke aplikasi, online kembali atau maksimal sekitar 60 detik saat halaman aktif tanpa dialog. Coba perangkat lain menyimpan hitung fisik berdasarkan stok lama; harus ditolak. 
- Simulasikan respons RPC hilang: setelah permintaan terkirim, putuskan koneksi; sambungkan, gunakan Periksa status. Jika tersimpan, jangan ulangi. Jika belum, permintaan lama dibatalkan. Ulangi request UUID yang sama, hasil harus sama dan stok hanya berubah sekali. Uji checkout, cicilan, retur, pembelian, penyesuaian. Pastikan akun lain tidak bisa membaca data owner.
- Uji backup online dengan data sintetis: 15 tabel harus lengkap. File JSON tidak termasuk foto asli, akun auth, pengaturan server, atau riwayat request teknis. File ini salinan data bisnis, bukan backup penuh.
- Backup produksi: gunakan Supabase Database Backups atau CLI db dump sesuai panduan https://supabase.com/docs/guides/platform/backups. Salin file Storage (foto/logo) secara terpisah. Simpan privat dan terenkripsi; jangan upload backup ke GitHub.
- Pulihkan ke project terpisah terlebih dahulu (database lengkap + Storage), cocokkan jumlah produk, stok, transaksi, retur, piutang dan total keuangan. Gunakan akun yang sesuai. Jangan menimpa produksi sampai owner menyetujui jadwal dan hasil tes. Tidak ada tombol pemulihan produksi otomatis.

## Tes otomatis
node tests/weight-returns.test.cjs
node tests/payments.test.cjs
node tests/scanner-cart.test.cjs
node tests/stabilization.test.cjs

Tes Node menggunakan data sintetis. SQL, perangkat nyata, jaringan nyata, backup penuh dan pemulihan staging belum teruji sampai langkah staging berhasil.
