# Audit iDeDroid 1.0.0

Cakupan: seluruh kode di `core/`, `ios/`, `helper/`, skrip build, dan workflow. Audit dikerjakan oleh pembuat kodenya sendiri (Claude), bukan pihak independen.

## Yang ditemukan dan diperbaiki

| # | Tingkat | Masalah | Perbaikan |
|---|---|---|---|
| 1 | Tinggi | Bila router memberi alamat IP tersimpan ke Android lain yang juga sudah dipasangkan, iDeDroid mengendalikan device yang salah | Nomor seri dicocokkan setelah tersambung; alamat yang salah dibuang |
| 2 | Tinggi | Sekitar 1 dari 4 sambungan ulang yang cepat gagal, karena adbd masih membereskan sesi lama | Dicoba lagi dengan jeda bertahap. Sesudahnya 12/12 dan 8/8 berhasil |
| 3 | Sedang | Android palsu bisa menghabiskan memori iPhone dengan mengabaikan kendali alir ADB | Koneksi diputus pada pelanggaran pertama |
| 4 | Sedang | Aplikasi kadang tidak terbuka di layar baru karena perintahnya mendahului layar | Perintah ditahan sampai layar siap |
| 5 | Sedang | Alamat Tailscale bisa terhapus setelah berpindah-pindah Wi-Fi | Alamat yang masih dimiliki Android tidak pernah dibuang |
| 6 | Sedang | Saat berganti device, aplikasi device lama masih tampil dan bisa diketuk | Daftar dikosongkan lebih dulu |
| 7 | Sedang | Menutup layar saat server Android sedang mulai bisa menggantung sampai 60 detik | Pembatalan langsung |
| 8 | Sedang | Buka kunci gagal di ponsel lambat, karena PIN diketik sebelum kolomnya muncul | Batas waktu lebih longgar; jeda mengikuti kecepatan ponsel |
| 9 | Rendah | Suara tidak kembali setelah telepon atau alarm | Audio dinyalakan lagi |
| 10 | Rendah | Izin Jaringan Lokal yang ditolak hanya terlihat sebagai "tidak ditemukan" | Pesan yang menunjuk ke Pengaturan |
| 11 | Rendah | Teks diskalakan dua kali pada ukuran huruf Aksesibilitas; papan klip panjang bisa terpotong di tengah karakter | Diperbaiki |
| 12 | **Kritis** | Aplikasi crash saat pertama kali tersambung, ketika ikon mulai berdatangan (memori yang sudah dilepas dipakai lagi) | Variabel disalin ke blok yang memakainya |
| 13 | Tinggi | Di Android 14, PIN yang benar ditolak bila dimasukkan setelah PIN salah | Layar kunci dimulai ulang sebelum mengetik |
| 14 | Sedang | Layar baru kadang tidak ikut berputar | Permintaan ukuran diulang, paling banyak tiga kali |
| 15 | Rendah | Panduan pairing menyempit jadi kolom tak terbaca; nama aplikasi kurang kontras di bagian bawah wallpaper | Tata letak dan warna diperbaiki |

## Pengujian

| Di mana | Yang diuji |
|---|---|
| Emulator Android 11, 14, 16 (otomatis di GitHub Actions) | Info device, daftar aplikasi dan ikon, cermin, papan klip, aliran suara, layar baru, putar layar, aplikasi terbuka saat ponsel padam dan terkunci, PIN benar dan salah, tidak ada berkas atau proses tertinggal |
| Emulator Android 13 (manual) | Pairing dengan kode benar dan salah, kunci yang belum dipasangkan ditolak, TLS 1.3, sambung ulang beruntun, pindah ke port 5555, sentuhan |
| Simulator iPhone (otomatis) | Setiap layar utama dibuka terhadap rekaman dari Android asli; gagal bila aplikasi crash |
| Tes unit | AddressSanitizer, UndefinedBehaviorSanitizer, dan ThreadSanitizer |

**Belum diuji:** iPhone fisik, ponsel Android fisik (Samsung, Xiaomi, dan lainnya bisa berbeda), pairing lewat pemindaian QR dari Android, pencarian Bonjour antara dua perangkat, Tailscale, dan bunyi yang benar-benar terdengar.

## Yang diterima sebagai batas

- **Identitas Android tidak bisa dipastikan saat menyambung.** adbd membuat sertifikat TLS baru setiap kali mulai, jadi tidak ada yang bisa disematkan; `adb` resmi pun begitu.
  Penyerang di jaringan yang sama bisa menyamar sebagai Android-mu dan menangkap yang kamu ketik, termasuk PIN, tetapi tidak bisa masuk ke Android aslimu. Pakai di jaringan yang dipercaya.
- **Port 5555 tidak terenkripsi di Wi-Fi lokal.** Karena itu mati secara bawaan dan dijelaskan di layar setelannya. Di dalam Tailscale lalu lintasnya terenkripsi.
- PIN tidak disimpan. Selama sepersekian detik PIN menjadi argumen perintah `input` di Android, yang hanya terbaca oleh shell dan root.
- Kunci ADB disimpan di folder pribadi aplikasi, dikecualikan dari cadangan, dan terkunci sampai iPhone dibuka pertama kali setelah menyala.

