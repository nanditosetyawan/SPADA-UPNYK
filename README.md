<div align="center">
  <img src="docs/icon.png" alt="Logo SPADA UPNYK" width="136" />
  <h1>SPADA UPNYK</h1>
  <p>Aplikasi Pendamping Akademik Android (Non-Resmi) untuk Portal SPADA UPN "Veteran" Yogyakarta</p>
</div>

Aplikasi Android pendamping untuk memantau aktivitas perkuliahan di portal SPADA UPN "Veteran" Yogyakarta secara lebih praktis. Aplikasi ini menjaga sesi login tetap aktif di latar belakang, melacak materi, tugas, tenggat waktu, serta jadwal presensi tanpa perlu membuka peramban secara berulang.

> [!WARNING]
> **Pernyataan Penafian (Disclaimer)**
>
> Repositori dan aplikasi ini **bukan merupakan produk resmi** dari UPN "Veteran" Yogyakarta maupun pengelola SPADA, melainkan proyek pengembangan pribadi (*unofficial*). Seluruh risiko dan akibat yang timbul dari penggunaan aplikasi ini sepenuhnya menjadi tanggung jawab pengguna. Dengan mengunduh, memasang, atau menggunakan aplikasi ini, Anda menyatakan setuju terhadap ketentuan ini dan membebaskan pengembang dari segala bentuk tuntutan atau pertanggungjawaban apa pun.

---

## Ringkasan Fitur

| Area | Fitur Utama |
| :--- | :--- |
| **Sesi & Latar Belakang** | Anti-logout otomatis dengan 4 profil interval (30, 15, 10, dan 5 menit) serta pembekuan animasi UI saat di latar. |
| **Beranda Akademik** | Deadline prioritas, kartu mata kuliah per semester, pencarian teks & suara, serta akses cepat portal web. |
| **Presensi Kuliah** | Rekam persentase kehadiran per mata kuliah dan pengingat jadwal presensi mingguan. |
| **Notifikasi & Suara** | Deteksi materi baru, tugas, tenggat, dan presensi dengan nada kustom global maupun per kategori. |
| **Keamanan & Multi-Akun** | Penyimpanan kredensial terenkripsi, ganti akun terisolasi, kunci biometrik/PIN, dan proteksi layar. |
| **Layanan & Daya** | Grafik riwayat baterai interaktif, estimasi konsumsi daya aplikasi, serta deteksi spesifikasi perangkat & SoC. |
| **Personalisasi** | Penggantian ikon peluncur aplikasi (8 varian terang & gelap) secara permanen langsung dari pengaturan. |

---

## Detail Fitur

### 1. Anti-Logout & Mesin Latar Hemat Daya
- **Penjaga Sesi Otomatis**: Memperbarui sesi SPADA secara berkala di latar belakang sehingga akun tetap terhubung saat aplikasi dibuka kembali.
- **Empat Mode Interval**: Pilihan **Hemat (30 menit)** dan **Sedang (15 menit)** berbasis `JobScheduler` OS tanpa notifikasi menempel, serta **Cepat (10 menit)** dan **Agresif (5 menit)** untuk pemantauan ketat.
- **Pengaman Baterai Otomatis**: Seluruh animasi antarmuka dan proses WebView dihentikan seketika saat aplikasi berada di latar belakang atau daftar *Recents*, sementara layanan sinkronisasi dan notifikasi tetap berjalan normal.

### 2. Beranda Akademik & Pencarian Cerdas
- **Deadline Prioritas**: Menampilkan tugas aktif yang mendekati tenggat waktu secara ringkas; tugas dari semester lampau yang telah lewat otomatis disaring agar tidak menumpuk.
- **Tampilan Semester Fleksibel**: Beralih secara instan antara **Semester Ini** dan **Semua Semester** melalui menu `Setting -> Akademik`, dengan sinkronisasi otomatis ke seluruh halaman.
- **Pencarian Teks & Suara**: Kolom pencarian interaktif untuk menyaring mata kuliah atau tugas menggunakan ketikan maupun **Speech-to-Text**.
- **Portal Web Terintegrasi**: Akses langsung ke halaman web SPADA di dalam aplikasi dengan pemulihan sesi otomatis dan deteksi profil mahasiswa.

### 3. Pelacakan Presensi
- **Ringkasan Kehadiran**: Menampilkan persentase kehadiran total serta rincian sesi hadir dan belum tercatat untuk setiap mata kuliah dalam kartu terpisah.
- **Pengingat Jadwal Mingguan**: Daftar jadwal kuliah terjadwal beserta akses cepat ke halaman presensi mata kuliah terkait.

### 4. Notifikasi & Pengaturan Suara
- **Pemantauan Otomatis**: Memberi peringatan untuk materi baru, tugas baru, tenggat waktu, dan jadwal presensi dengan ikon notifikasi khusus `S`.
- **Kustomisasi Nada Fleksibel**: Fitur **Setel Suara** untuk seluruh notifikasi sekaligus, atau suara berbeda per kategori menggunakan audio bawaan, nada sistem, maupun file audio lokal dengan tombol pratinjau langsung.
- **Notifikasi Progres Sinkronisasi**: Menampilkan progres pengambilan data di panel notifikasi Android yang dapat diketuk untuk membuka kembali jendela progres aktif.

### 5. Multi-Akun & Keamanan Data
- **Brankas Kredensial Terenkripsi**: Kredensial dan cookie sesi disimpan secara lokal memakai enkripsi **Android Keystore**.
- **Multi-Akun Terisolasi**: Mendukung penyimpanan lebih dari satu akun NIM dengan penanda akun **Default** untuk pemulihan sesi otomatis, serta pergantian akun bersih tanpa pencampuran data.
- **Proteksi Akses**: Verifikasi kunci perangkat (sidik jari, PIN, pola, atau sandi layar) saat mengubah kredensial, dilengkapi opsi **Kunci Aplikasi** dan pencegahan tangkapan layar (`FLAG_SECURE`).

### 6. Telemetri Baterai & Spesifikasi Perangkat
- **Grafik Baterai Interaktif**: Grafik riwayat daya yang dapat digeser dan diketuk untuk menyorot persentase baterai, rentang waktu, serta perubahan arus pada tiap interval.
- **Estimasi Konsumsi & Aktivitas**: Memantau perkiraan konsumsi mAh aplikasi, aktivitas jaringan, *wakelock*, dan jumlah sinkronisasi.
- **Check Perangkat**: Menampilkan identitas chipset SoC, arsitektur CPU, total RAM, model perangkat, serta status eksekusi tugas latar terakhir.

### 7. Pilihan Ikon Aplikasi
- **8 Varian Ikon**: Menyediakan pilihan ikon **Default**, **Gelap**, **Lebaran**, **Lebaran Gelap**, **Natal**, **Natal Gelap**, **Imlek**, dan **Imlek Gelap**.
- **Tersimpan Permanen**: Penggantian ikon melalui `Setting -> Icon Aplikasi` langsung mengubah ikon peluncur Android dan tetap bertahan meski aplikasi ditutup, ganti akun, atau diperbarui.

