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
| 8 | Sedang | Buka kunci gagal di ponsel lambat | Batas waktu lebih longgar; jeda mengikuti kecepatan ponsel |
| 9 | Rendah | Suara tidak kembali setelah telepon atau alarm | Audio dinyalakan lagi |
| 10 | Rendah | Izin Jaringan Lokal yang ditolak hanya terlihat sebagai "tidak ditemukan" | Pesan yang menunjuk ke Pengaturan |
| 11 | Rendah | Teks diskalakan dua kali pada ukuran huruf Aksesibilitas; papan klip panjang bisa terpotong di tengah karakter | Diperbaiki |

## Yang diterima sebagai batas

- **Identitas Android tidak bisa dipastikan saat menyambung.** adbd membuat sertifikat TLS baru setiap kali mulai, jadi tidak ada yang bisa disematkan; `adb` resmi pun begitu.
  Penyerang di jaringan yang sama bisa menyamar sebagai Android-mu dan menangkap yang kamu ketik, termasuk PIN, tetapi tidak bisa masuk ke Android aslimu. Pakai di jaringan yang dipercaya.
- **Port 5555 tidak terenkripsi di Wi-Fi lokal.** Karena itu mati secara bawaan dan dijelaskan di layar setelannya. Di dalam Tailscale lalu lintasnya terenkripsi.
- PIN tidak disimpan. Selama sepersekian detik PIN menjadi argumen perintah `input` di Android, yang hanya terbaca oleh shell dan root.
- Kunci ADB disimpan di folder pribadi aplikasi, dikecualikan dari cadangan, dan terkunci sampai iPhone dibuka pertama kali setelah menyala.

