# ADN Cashier Android
ADN Cashier adalah aplikasi Android Capacitor dengan kamera barcode/QR native CameraX dan ML Kit. Menggunakan data dan autentikasi yang sama dengan versi web, tanpa mengubah database. File web disalin dari index.html terbaru pada setiap build dan dependensi JavaScript disimpan lokal di APK.

## Build
Node.js 22, JDK 21, Android SDK 35, Android Build Tools 35.0.0.
```sh
cd apk-project
npm ci
npm run android:prepare
npm run android:add
npm run android:sync
cd android
./gradlew assembleDebug
```
Hasil: android/app/build/outputs/apk/debug/app-debug.apk. Debug APK untuk uji perangkat; untuk distribusi jangka panjang gunakan signing key release yang disimpan dengan aman dan konsisten. Setelah setiap perubahan web, ulangi android:sync dan build. Tidak perlu menginstal Chrome PWA.

## Uji perangkat
Login dengan akun toko, cek daftar produk, pindai barcode EAN-13 dan QR kecil pada barang nyata, tes zoom 1–3x serta fokus sentuh, lampu, izin kamera ditolak, pembatalan, barcode tidak dikenal, konfirmasi barang yang sudah ada, barang timbang, dan penutupan pemindai. Pembacaan native membuka kamera satu kali per tombol pemindaian agar kode yang sama tidak menambah barang tanpa tindakan kasir. Performa fokus dan zoom tergantung perangkat.

## Version 2.6.2
Continuous cashier scanner is a compact native dialog over the checkout with real-time cart totals, manual confirmation for repeat products, and weight entry in the existing app. Android's print dialog supports receipt sizes 58 and 80 mm and PDF. Native selection/tap highlighting is disabled outside editable form fields. Application ID is now id.adncashier.pos so this build can be installed beside old test builds signed with a different certificate. Existing web app and database remain unchanged. Keep the same private signing key for later APK updates; ADN_DEBUG_KEYSTORE may point to a standard Android debug keystore. Never commit a signing key.

## Versi 2.6.3 — cetak langsung Bluetooth
- APK tetap menggunakan application ID `id.adncashier.pos` dan signing key dari v2.6.2 (jangan masukkan signing key ke GitHub).
- Plugin `NativePrinter` mendukung printer thermal Bluetooth Classic SPP yang kompatibel dengan ESC/POS, seperti target RPP02N 58 mm. Tidak menjanjikan dukungan printer BLE-only, Wi-Fi, atau printer non-ESC/POS.
- Daftarkan printer melalui **Pengaturan > Printer Bluetooth**, atau pertama kali menekan **Cetak nota**. Aplikasi meminta izin perangkat sekitar (dan izin pencarian sesuai versi Android), serta meminta aktivasi Bluetooth jika mati. Pilih perangkat, ukuran 58/80 mm, tes cetak, dan simpan. Pairing/PIN mengikuti dialog Android.
- Printer, ukuran kertas, dan opsi logo disimpan lokal pada HP, bukan di Supabase. Klik cetak berikutnya membuka sambungan ke printer tersimpan, mengirim ESC/POS, lalu menutup sambungan. Coba koneksi ulang hanya sebelum data dikirim; bila gagal sesudah pengiriman mulai, periksa kertas sebelum cetak ulang agar tidak terjadi nota ganda.
- PDF tetap tersedia melalui tombol terpisah. Transaksi dan perhitungan keuangan tidak diubah oleh proses cetak.
- Pengujian formatter dan integrasi JS bukan pengganti uji perangkat fisik RPP02N.
