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
