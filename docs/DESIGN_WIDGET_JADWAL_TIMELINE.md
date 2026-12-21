# Desain Widget Jadwal SPADA — Konsep 02 "Flowing Timeline Rail" (Adaptasi Android Native)

**Status**: Spesifikasi Implementasi Aktif  
**Target**: Widget Android `Jadwal & Presensi` (`ScheduleAttendanceWidgetProvider` + `ScheduleRemoteViewsService`)

---

## 1. Prinsip & Perubahan Inti Desain

1. **Hapus Duplikasi & Banner Bertumpuk**: Menghilangkan banner `"Presensi Dibuka"` terpisah di atas daftar agar mata kuliah yang membuka presensi hanya tampil 1 kali terintegrasi langsung pada baris waktunya di garis timeline.
2. **Alur Garis Waktu Vertikal (Flowing Timeline Rail)**: Menghubungkan seluruh jam kuliah hari ini menggunakan garis vertikal `1.5dp` yang menembus tepat di tengah titik *node* selebar kolom `16dp`.
3. **Tombol Refresh Polos Minimalis**: Menghapus background lingkaran pada tombol muat ulang di kanan atas dan memakai ikon SVG Coolicons `redo` + pivot dot (`ic_wd_pivot_refresh.xml`, `20dp x 20dp`) dengan `ProgressBar` spinner minimal 850ms saat sinkronisasi aktif, dipisah di luar `header_brand` agar klik tidak bertabrakan.
4. **Cahaya Ambient Sudut Kanan-Bawah**: Pendar lembut (`RadialGradient` XML drawable) di sudut kanan bawah kartu yang warnanya menyesuaikan state prioritas hari ini:
   - `open` (ada presensi terbuka): `#34D399` (`0x2934D399` -> transparan)
   - `done` (ada presensi tercatat hari ini): `#60A5FA` (`0x2460A5FA` -> transparan)
   - `idle` (normal): `#CBD5E1` (`0x33CBD5E1` -> transparan) / slate halus di Mode Gelap
5. **Warna Bawaan Mata Kuliah + Sorotan Non-Card-Layer + Auto-Scroll Berbasis Jam**:
   - Setiap jadwal mewarisi warna kategori bawaan aplikasi (`AppColors.categoryPalette`: `#1464FF`, `#9D50FF`, `#FF3B7F`, `#FF7A00`, `#0084FF`) melalui `accentArgb` di snapshot agar daftar jadwal tidak terlihat flat (mewarnai *ring node*, garis/penanda aksen waktu, maupun jam mulai).
   - **Sorotan hanya pada 1 mata kuliah aktif tanpa membanjiri layer kartu**: Hanya 1 baris aktif (`isOpen` lalu `isOngoing`) yang menyala (jam mulai tebal berwarna, *node* solid bercahaya `16dp`, subteks status, dan tombol pill `"Presensi"` hanya saat terbuka). Baris yang sudah lewat maupun belum waktunya tetap bersih tanpa lencana `"Hadir ✓"` dan tanpa panah chevron `>` di kanan.
   - **Scroll Manual + Otomatis Berpindah Mengikuti Jam (beserta ruang kosong bawah)**: `ScheduleRemoteViewsFactory` memakai `getViewTypeCount() = 2` dengan trailing spacer transparan (`widget_schedule_spacer.xml`) saat jadwal `>= 2`. `AlarmManager` menjadwalkan *boundary wakeup* pada tiap jam mulai/selesai kelas (+ `00:01` tengah malam) sehingga `SpadaWidgetRenderer` menggeser jadwal aktif otomatis ke baris paling atas (`setScrollPosition` + `partiallyUpdateAppWidget` +240ms) sambil tetap menjaga histori kelas sebelumnya di atasnya untuk digulir manual ke atas/bawah.

---

## 2. Token Warna (`Light` & `Dark`)

- **Permukaan Kartu**: Light `#FFFFFF` (`border #E2E8F0`, radius `30dp`) | Dark `#161B26` (`border #232D3F`, radius `30dp`).
- **Teks Utama & Jam**: `#0F172A` / `#1E293B` (Light) | `#F8FAFC` / `#E2E8F0` (Dark); jam selesai `#94A3B8`.
- **Rail Vertikal**: atas `openRailTop #6EE7B7` / `doneRailTop #93C5FD` / `idleRailTop #93C5FD` (atau `accentArgb`), tengah `#E2E8F0`, bawah `#F1F5F9` (di Mode Gelap memakai `#283347` -> `#1E2534`).
- **3 State Baris**:
  - `open`: jam mulai `#047857` (Dark `#34D399`), titik inti `#10B981` + halo `0x4D34D399`, subteks `"Presensi dibuka sekarang"`, pill tombol `"Presensi"` (`#059669` teks putih).
  - `done`: jam mulai `#1D4ED8` (Dark `#60A5FA`), titik inti `#3B82F6`, subteks `"Kehadiran tercatat"`, lencana `"Hadir ✓"` (`#047857` dengan border `#A7F3D0` / `#1F4D3B`).
  - `idle / ongoing`: jam mulai berwarna `accentArgb` saat berlangsung (`isLit`) atau netral saat belum berlangsung; *node* berlubang berbintang `accentArgb` tanpa chevron kanan.

---

## 3. Aset Ikon SVG & Checklist Verifikasi

- **Coolicons Redo Refresh (`20dp x 20dp`)** -> `res/drawable/ic_wd_pivot_refresh.xml`
- **Trailing Scroll Spacer** -> `res/layout/widget_schedule_spacer.xml`

Checklist:
- [ ] Tidak ada duplikasi nama mata kuliah (banner atas dilebur ke baris timeline).
- [ ] Garis vertikal timeline (`1.5dp`) lurus menyambung menembus pusat seluruh titik node.
- [ ] Tombol refresh kanan atas polos tanpa lingkaran dengan ikon Pivot-Dot Clockwise.
- [ ] Ambient glow kanan bawah berubah sesuai state (`open`, `done`, `idle`).
- [ ] Warna bawaan mata kuliah tampil tanpa membanjiri background layer kartu.
- [ ] Scroll manual + perpindahan fokus otomatis per batas jam kuliah berjalan normal.
