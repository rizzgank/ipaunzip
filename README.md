# StreamUnzip (iOS)

Aplikasi iOS untuk mengunduh file `.zip` (termasuk ZIP64 di atas 4GB) dari Gofile, MediaFire, atau direct link dan langsung mengekstraknya secara *streaming* di RAM tanpa menyimpan file `.zip` mentahnya ke penyimpanan iPhone.

## Struktur File
- `Sources/StreamUnzipApp.swift` — Kode utama aplikasi (Browser Mini penangkap download + mesin Streaming ZIP/ZIP64).
- `project.yml` — Konfigurasi XcodeGen (mengaktifkan folder aplikasi di aplikasi Files iOS).
- `.github/workflows/build.yml` — Script otomatis GitHub Actions untuk merakit file `StreamUnzip.ipa`.

## Cara Build `.ipa` di GitHub (Langsung dari iPhone)
1. Ekstrak file `StreamUnzip-GitHub.zip` ini di aplikasi **Files** iPhone.
2. Buat repository baru di GitHub (misalnya bernama `StreamUnzip`).
3. Upload file `project.yml` dan folder `Sources` (beserta `StreamUnzipApp.swift`) ke repository tersebut.
4. Pastikan file `.github/workflows/build.yml` juga ter-upload (jika Safari melewati folder titik `.github`, buat file baru di GitHub lewat tombol **Add file -> Create new file**, ketik namanya `.github/workflows/build.yml`, lalu tempel isinya).
5. Buka tab **Actions** di repository GitHub, tunggu workflow **Build iOS IPA** selesai (centang hijau ~1-2 menit), lalu unduh **StreamUnzip-IPA** di bagian **Artifacts**.
6. Ekstrak hasil unduhan artifact tersebut untuk mendapatkan `StreamUnzip.ipa`, lalu import dan sign menggunakan **ESign**.
