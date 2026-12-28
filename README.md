# iDeDroid

Kontrol Android dari iPhone atau iPad, seolah punya device kedua. Tidak ada aplikasi yang dipasang di Android.

**[Unduh IPA di halaman Releases](https://github.com/BxiiDN/iPhone-Control-Android/releases/latest)** (iOS 14 atau lebih baru)

<p>
  <img src="docs/img/launcher.jpg" width="200" alt="Launcher dengan warna dari Android">
  <img src="docs/img/gelap.jpg" width="200" alt="Tema Hutan, mode gelap">
  <img src="docs/img/tema.jpg" width="200" alt="Pemilih tema">
  <img src="docs/img/aplikasi.jpg" width="200" alt="Setelan Android dibuka di iPhone">
</p>

## Yang bisa dilakukan

- **Launcher**: semua aplikasi Android tampil sebagai ikon di iPhone, dengan pencarian, dock, dan status baterai.
- **Buka aplikasi di layar baru**: aplikasi berjalan di layar virtual seukuran iPhone, tanpa mengganggu layar ponsel Android (Android 10+).
- **Cermin**: lihat dan kendalikan layar Android yang sebenarnya, dengan sentuhan banyak jari, keyboard, papan klip, dan suara (Android 11+).
- **Layar mati tetap bisa**: iDeDroid membangunkan Android yang layarnya padam atau terkunci, dan membuka kuncinya dengan PIN atau sandi.
- **Tema**: tujuh warna termasuk "Ikut Android" yang mengambil warna wallpaper Android, foto sendiri, bentuk ikon, jumlah kolom, mode gelap.
- **Dari luar rumah** lewat Tailscale.

## Memasang di iPhone

IPA ini belum ditandatangani dengan akun Apple mana pun. Pasang dengan Sideloadly, AltStore, SideStore, ESign, atau TrollStore.
Dengan Apple ID gratis, aplikasi perlu disegarkan setiap 7 hari.

## Menyiapkan Android (sekali saja)

1. **Setelan > Tentang ponsel**, ketuk **Nomor build** 7 kali.
2. **Opsi pengembang > Wireless debugging**, nyalakan. Android dan iPhone harus di Wi-Fi yang sama.
3. Di iDeDroid ketuk **Hubungkan Android**, lalu di Android pilih **Pasangkan perangkat dengan kode QR** dan pindai kode di iPhone.
   Kode 6 angka juga bisa.

Android 10 ke bawah tidak punya Wireless debugging. Jalankan `adb tcpip 5555` sekali dari komputer, lalu pakai tab **Alamat IP**.

## Lewat Tailscale

1. Saat masih di Wi-Fi yang sama, buka **Tema & setelan > Akses jarak jauh** dan nyalakan **Izinkan lewat Tailscale**.
2. Android harus bisa dijangkau dari tailnet. Pilih salah satu: pasang Tailscale di Android, atau, supaya Android tetap tanpa aplikasi tambahan,
   aktifkan [subnet router](https://tailscale.com/kb/1019/subnets) Tailscale di PC, NAS, atau router di rumah.
3. Nyalakan Tailscale di iPhone. Dengan subnet router, alamat Android di rumah tetap dipakai apa adanya.

## Batasnya

- Android yang **dimatikan total** tidak bisa dikontrol, karena tidak ada yang berjalan di dalamnya. Yang bisa adalah layar padam atau terkunci.
- Setelah Android **dimulai ulang**, Wireless debugging biasanya harus dinyalakan lagi dan akses port 5555 hilang sampai tersambung lagi di Wi-Fi rumah.
- Kunci **pola** tidak bisa dibuka lewat kolom PIN. Di sebagian ponsel, layar PIN tampil hitam saat dicerminkan; itu perlindungan Android.
- Aplikasi yang melarang tangkapan layar (perbankan, film ber-DRM) tampil hitam.
- iOS memutus koneksi saat iDeDroid di latar belakang. Koneksi disambung lagi saat aplikasi dibuka.

## Keamanan

- Wireless debugging memakai TLS 1.3, dan pairing memakai SPAKE2. Kunci dibuat di iPhone, tidak ikut backup iCloud, dan tidak pernah dikirim ke mana pun.
- Akses ini setara kendali penuh atas Android. Cabut kapan saja di Android lewat **Opsi pengembang > Cabut otorisasi debugging**.
- **Akses jarak jauh mati secara bawaan.** Port 5555 hanya menerima iPhone yang sudah diizinkan, tetapi lalu lintasnya di Wi-Fi lokal tidak dienkripsi.
  Lewat Tailscale lalu lintas itu terenkripsi. Jangan nyalakan di Wi-Fi umum.
- iDeDroid tidak punya server, analitik, atau iklan.

Hasil pemeriksaan ada di [docs/audit.md](docs/audit.md).

## Membangun sendiri

```sh
git clone https://github.com/google/boringssl && git -C boringssl checkout f24cd3cd5e22fcfda0080cfe2da127db5b26e8d3
python3 build.py --boringssl boringssl                       # macOS + Xcode, butuh ninja
python3 build.py --boringssl boringssl --sdk iPhoneOS.sdk    # Linux: clang, lld, ninja
```

| Folder | Isi |
|---|---|
| `core/` | Klien ADB (TLS, pairing), sesi scrcpy, dan pembuka kunci, dalam C++17 tanpa ketergantungan pada iOS |
| `ios/` | Tampilan UIKit |
| `helper/` | Program Java kecil yang membaca daftar aplikasi, ikon, dan warna wallpaper. Dikirim sementara dan menghapus dirinya sendiri |
| `tests/` | Tes unit, uji ke Android sungguhan (`android.sh`), uji simulator (`simulator.sh`) |

Layar dan suara memakai [scrcpy-server](https://github.com/Genymobile/scrcpy). Rincian lisensi ada di [THIRD_PARTY.md](THIRD_PARTY.md).
