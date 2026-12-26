# Pengujian kasir dan keuangan (26 Desember 2026)

Semua simulasi SQL dijalankan dalam transaksi yang di-rollback; tidak ada transaksi atau produk uji tersisa.
- FIFO 10 kg @12000 + 10 kg @14000; penjualan kredit 12 kg @15000: omset 180000, HPP 148000, laba kotor 32000, pengeluaran 5000, laba bersih 27000, stok tersisa 8 kg senilai 112000.
- Piutang 180000; cicilan 60000 transfer; pelunasan 120000 dari 125000 tunai; kembali 5000. Permintaan berulang dan saldo usang dicegah.
- Pemeriksaan koneksi di tingkat database: ID permintaan yang sama menghasilkan hasil yang sama; permintaan dibatalkan tidak boleh dieksekusi kembali; backup JSON terisolasi sesuai pemilik. RLS aktif pada tabel aplikasi; akun simulasi lain tidak dapat membaca produk, penjualan, pembayaran, maupun backup pemilik.
- Barang rusak 2 kg dari kelompok baru @14000: kerugian 28000, kelompok lama tetap 10 kg, kelompok baru 8 kg. Permintaan stale dan duplikasi ditolak.
- Produk hanya dapat diarsipkan saat stok nol, lalu dipulihkan. Harga jual nol ditolak oleh database.
- Tes logika frontend lulus pada zona WIB dan America/Montevideo: hari laporan, harga dan berat, FIFO, grafik rugi, retur, peringkat produk, serta pilihan batch.
- Browser perangkat fisik belum diuji; Chromium lokal tidak tersedia. Foto dan tampilan responsif perlu uji visual setelah login pada HP/laptop.
- Temuan advisor: fungsi SECURITY DEFINER yang dapat dipanggil authenticated dan proteksi password bocor perlu ditinjau terpisah. Tidak ada klaim audit keamanan menyeluruh.
