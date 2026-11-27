# Catatan Rilis — Tio Martani Kios V2.3.3 Produksi

Paket ini menggunakan ZIP V2.3.3 terakhir yang diberikan pemilik sebagai sumber. Fitur aplikasi V2.3.3 dipertahankan; perubahan khusus rilis produksi:

1. Mode lokal hanya aktif pada `localhost` dan `127.0.0.1`.
2. URL publik HTTPS selalu memakai backend Supabase; query `?localPreview=1` tidak lagi mengalihkan situs publik ke mode lokal.
3. HTTP non-localhost dan pembukaan langsung melalui `file://` ditolak agar aplikasi tidak salah dipakai tanpa HTTPS.
4. Label runtime membedakan `UJI LOKAL` dan `PRODUKSI · DATA SUPABASE`.
5. Keterangan versi dan keamanan di halaman Pengaturan menyesuaikan mode aplikasi.
6. Ekspor JSON diperjelas sebagai ekspor katalog produk, bukan backup penuh database.
7. Meta `noindex, nofollow` ditambahkan untuk mengurangi pengindeksan mesin pencari.

## Validasi paket

- JavaScript inline diperiksa dengan `node --check`.
- Pemeriksaan pola kredensial privat pada ZIP sumber tidak menemukan service-role JWT, Supabase Secret Key, Gemini API Key, atau private-key header.
- Hasil pengujian interaksi V2.3.3 yang disertakan berasal dari Chromium dan data uji terisolasi/in-memory.

## Belum diverifikasi

- Status migrasi pada database Supabase produksi.
- Deployment Edge Function `recognize-product` pada project produksi.
- Hasil deployment GitHub Pages dan URL final.
- Login, transaksi, Storage, dan sinkronisasi Realtime pada perangkat nyata terhadap database produksi.

Karena itu, paket siap dipublikasikan ke repository, tetapi pemakaian transaksi produksi harus menunggu pemeriksaan database dan pengujian setelah deployment.
