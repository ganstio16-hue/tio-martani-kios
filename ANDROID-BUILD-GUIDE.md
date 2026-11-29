# Membuat APK Tio Martani Kios V2.4.0

Paket ini sudah disiapkan sebagai web app installable (PWA) dan proyek pembungkus Capacitor. APK belum dikompilasi di lingkungan pembuatan karena Android SDK/Android Studio tidak tersedia di sini.

## Prasyarat di komputer pembuat APK

- Node.js 20 atau lebih baru
- Android Studio dan Android SDK
- JDK 17 (umumnya disediakan/diatur melalui Android Studio)

## Langkah membuat proyek Android

1. Ekstrak ZIP V2.4.0 ke folder komputer.
2. Buka terminal pada folder hasil ekstrak.
3. Jalankan:

   ```bash
   npm install
   npx cap add android
   npx cap sync android
   npx cap open android
   ```

4. Android Studio akan membuka proyek Android. Tunggu Gradle selesai melakukan sinkronisasi.
5. Untuk APK uji: pilih **Build → Build Bundle(s) / APK(s) → Build APK(s)**.
6. Untuk rilis: pilih **Build → Generate Signed Bundle / APK** dan buat/ pilih signing key yang disimpan aman.

## Memperbarui file web di proyek Android

Setelah `index.html` atau aset web diperbarui:

1. Salin `index.html`, `manifest.webmanifest`, `sw.js`, dan folder `icons/` versi terbaru ke folder `www/`.
2. Jalankan `npx cap sync android`.
3. Build ulang APK dari Android Studio.

## Catatan penting

- Aplikasi menggunakan Supabase produksi saat berjalan di wrapper Capacitor; deteksi mode uji lokal telah dikecualikan untuk native Capacitor.
- Login dan transaksi memerlukan koneksi internet karena database tetap berada di Supabase.
- Service worker PWA menyediakan cache shell aplikasi, bukan mode transaksi offline.
- Jangan memasukkan Supabase Secret Key atau service-role key ke frontend atau paket Android.

## Izin kamera untuk pemindai barcode

Jika fitur pemindai barcode menggunakan kamera pada APK, periksa `android/app/src/main/AndroidManifest.xml`. Di dalam elemen `<manifest>` dan sebelum `<application>`, pastikan ada:

```xml
<uses-permission android:name="android.permission.CAMERA" />
<uses-feature android:name="android.hardware.camera" android:required="false" />
```

Uji pemindai pada perangkat Android fisik dan berikan izin kamera ketika diminta. Izin kamera harus diuji terpisah dari proses build APK; jangan menganggap pemindai berfungsi sebelum diuji pada perangkat.
