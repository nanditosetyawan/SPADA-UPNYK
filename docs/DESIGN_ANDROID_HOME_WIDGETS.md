# Blueprint: Android Homescreen Widgets (SPADA UPNYK)

**Status**: Implementasi V2 Aktif (`Scrollable + Live Reload + Picker Preview + Dynamic Icon`)
**Lingkup**: Android Native Homescreen Widgets (`AppWidgetProvider` + `RemoteViews` + `RemoteViewsService`) terintegrasi dengan State Tema, Ikon Aplikasi Aktif, Bahasa, Sinkronisasi Latar, & Kunci Aplikasi Flutter
**Design Read**: *Android Homescreen Glance Widgets (Operate Mode) untuk mahasiswa aktif UPNYK, dalam bahasa Soft-UI Minimalist SPADA UPNYK + inspirasi GoPay / Pengelolaan Perangkat, dial `ENERGY 2 / RHYTHM 2 / MOTION 0` (dengan native indeterminate spinner deterministik khusus saat muat ulang aktif).*

---

## 1. Goal (Tujuan Utama)

Menghadirkan **3 widget layar utama Android** yang memberi informasi akademik kritis dalam sekali pandang (*at-a-glance*) tanpa perlu membuka aplikasi terlebih dahulu, sambil menjaga 4 prinsip inti SPADA UPNYK:

1. **Zero Friction saat Melihat, Strict Security saat Masuk Aplikasi**: Pengguna dapat memantau tenggat, jadwal kuliah hari ini, dan ringkasan presensi langsung di *homescreen* tanpa prompt kunci PIN/biometrik. Namun begitu pengguna mengetuk widget untuk masuk ke dalam aplikasi dan jendela bebas kunci (*grace window*, default `10 menit`) telah lewat, gerbang keamanan `AuthLockScreen` wajib menahan akses terlebih dahulu sebelum membuka halaman tujuan.
2. **Dinamis Mengikuti Tema & Bahasa Aplikasi**: Tampilan widget otomatis mengikuti pengaturan **Terang / Gelap** dan **Indonesia / Inggris** yang sedang aktif di aplikasi secara *real-time* (bukan dipaksa mengikuti tema sistem HP secara terpisah).
3. **Nol Tambahan Beban Baterai & Ukuran APK**: Menggunakan `AppWidgetProvider` + `RemoteViews` Kotlin bawaan Android (API 26+) tanpa library ekstra dan tanpa *polling* jaringan tambahan.
4. **Kualitas Visual *Crafted***: Tetap konsisten dengan identitas visual SPADA UPNYK, lolos kontras WCAG AA di Mode Terang maupun Gelap, bebas ornamen dekoratif tanpa fungsi (*anti-slop*), dan tahan penskalaan teks aksesibilitas (`font_scale 1.3x`).

---

## 2. Sistem Desain (*Antislop* + *Impeccable*)

### A. Dials & Levers
- **ENERGY 1 (Tenang & Fungsional)**: Kartu matte berbingkai rambut halus, keterbacaan instan di bawah sinar matahari maupun malam hari.
- **RHYTHM 2 (Terstruktur & Bervariasi per Peran)**: Tiap widget punya proporsi dan fokus berbeda (daftar tenggat berurut waktu pada 4x2, jadwal harian + aksi presensi kondisional pada 4x2, metrik tunggal dominan pada 2x2) agar tidak terlihat seperti 3 kartu *copy-paste*.
- **MOTION 0 (Statis Native)**: `RemoteViews` Android dirender instan tanpa animasi berulang atau *looping pulse*.
- **One Focal Point per Widget**:
  1. Widget 1: Sisa waktu tenggat tugas paling dekat.
  2. Widget 2: Sesi kuliah hari ini (atau tombol CTA `Isi Presensi` hanya saat ada sesi benar-benar dibuka).
  3. Widget 3: Persentase kehadiran total yang mendominasi visual kartu `2x2`.
- **Anti-Slop Guardrails**:
  - Tidak ada gradien pelangi, *glassmorphism* buram berlapis, bayangan mengambang berlebihan, maupun kapsul dekoratif (`Live`, `AI`, `Hot`).
  - Tidak ada garis vertikal warna di pinggir kartu sekadar dekorasi: indikator titik/kapsul hanya muncul untuk status fungsional nyata (`Lewat batas`, `Kurang dari 24 jam`, `Presensi Dibuka`).
  - Minimum *tap target* setiap item & tombol muat ulang: `>= 48dp x 48dp` dengan celah nyaman.
  - Seluruh ukuran font memakai **`sp`** dan dimensi wadah memakai **`dp`**.

### B. Token Warna Dinamis (Terverifikasi WCAG AA)

Widget membaca preferensi tema langsung dari `SharedPreferences("webvault_theme_prefs")` kunci `"is_dark_mode"` (`false` = Mode Terang, `true` = Mode Gelap) agar 100% sinkron dengan `ThemeChannel` di `MainActivity.kt` dan `AppPalette` di `lib/core/theme/app_tokens.dart`:

| Peran Elemen | Mode Terang (`is_dark_mode = false`) | Kontras | Mode Gelap (`is_dark_mode = true`) | Kontras |
| :--- | :--- | :--- | :--- | :--- |
| **Latar Utama Widget** | `#FFFFFF` (`border #E2E8F0`) | - | `#161B26` (`border #232D3F`) | - |
| **Permukaan Sekunder (Sub-baris/Kartu)** | `#F3F6FB` (`#F7F9FC` header) | - | `#1E2534` | - |
| **Teks Utama (Judul / Angka Besar)** | `#1E293B` (di `#FFFFFF`) | **14.63:1** | `#F1F5F9` (di `#161B26`) | **15.73:1** |
| **Teks Sekunder di Latar Utama** | `#64748B` (di `#FFFFFF`) | **4.76:1** | `#94A3B8` (di `#161B26`) | **6.72:1** |
| **Teks Sekunder di Permukaan `#F3F6FB` / `#1E2534`** | `#475569` (di `#F3F6FB`) | **7.00:1** | `#94A3B8` (di `#1E2534`) | **5.98:1** |
| **Aksen Biru Primer (Tautan / Angka Donat / Aksi)** | `#1464FF` (di `#FFFFFF`) | **4.89:1** | `#60A5FA` (di `#161B26`) | **6.78:1** |
| **Status Urgent / Terlambat** | `#BE123C` di atas `#FFF1F2` | **5.72:1** | `#FB7185` di atas `#2D141C` | **6.35:1** |
| **Status Mendekati Tenggat (<24j)** | `#B45309` di atas `#FFF7ED` | **4.73:1** | `#FBBF24` di atas `#2B1D0E` | **9.79:1** |
| **Status Aman / Presensi Dibuka** | `#047857` di atas `#ECFDF5` | **5.21:1** | `#34D399` di atas `#102920` | **8.03:1** |

*(Catatan: Pengujian kontras otomatis menemukan `#64748B` di atas `#F3F6FB` hanya `4.39:1`, sehingga di permukaan sekunder terang wajib memakai `#475569` (`7.00:1`) sesuai `AppColors.textOnInput`.)*

### C. Tata Letak 3 Widget

#### 1. Widget `Deadline Prioritas` (`4x2` default, `ListView` dapat digulir vertikal)
- **Header (`44dp`)**: Ikon aplikasi aktif dinamis (`AppIconManager`, bentuk squircle) + judul `DEADLINE PRIORITAS` (`@font/lemon_milk_medium`) di kiri; jumlah tugas aktif (`tnum`) + tombol muat ulang (`44dp x 44dp` dengan ikon Coolicons `reload-alt` serta `ProgressBar` spinner saat menyegarkan) di kanan.
- **Konten (`ListView` + `DeadlineRemoteViewsService`, hingga 20 item)**:
  - Tiap kartu tugas berisi 2 tingkat informasi terpisah bersih: baris atas judul tugas + status tag ringkas berikon Coolicons (`clock` / `circle-warning`: `Terlewat`, `Besok`, `3j lagi`, `4 hari`), dan baris bawah nama mata kuliah (`weight=1`, ellipsize) + **tanggal & jam lengkap tanpa terpotong** (`19 Okt · 23:59`, `wrap_content`, `tnum`).

#### 2. Widget `Jadwal Kuliah & Presensi` (`4x2` default, `ListView` dapat digulir vertikal)
- **Header**: Ikon aplikasi aktif + nama hari aktif (`JADWAL SENIN` / `MONDAY SCHEDULE`, `@font/lemon_milk_medium`) di kiri; jumlah matkul + tombol muat ulang berputar di kanan.
- **Blok Kondisional `Presensi Dibuka` (muncul hanya jika `openAttendance != null`)**:
  - Baris sorotan hijau lembut (`#ECFDF5` / `#102920`) dengan ikon Coolicons `bell-ring`, nama matkul, dan tombol CTA `Isi Presensi` yang langsung membuka aplikasi menuju mata kuliah terkait.
- **Daftar Jadwal Hari Ini (`ListView` + `ScheduleRemoteViewsService`, tanpa penghitung `hadir`)**:
  - Kolom jam editorial rapi (`07:25` di atas `08:50`, pembatas vertikal struktural `2dp`) + nama mata kuliah + penanda non-warna `ic_wd_clock` saat kelas sedang berlangsung saat ini + ikon `chevron-right`.

#### 3. Widget `Presensi` (`2x2` Asymmetric Orbital Ring Glance)
- **Header (`44dp`)**: Ikon aplikasi aktif dinamis (`20dp` squircle) + judul `PRESENSI` (`ATTENDANCE`, `@font/lemon_milk_medium`) + tombol muat ulang berbentuk kapsul bundar lembut (`32dp` visual dengan *hit-box* `44dp x 44dp` serta *spinner* internal saat menyegarkan).
- **Komposisi Asimetris Diagonal (`RelativeLayout`)**:
  - **Kanan Atas (`56dp`)**: Cincin orbital penuh tidak terpotong (`Canvas` 210px dengan *core disc* bernuansa tema, trek melingkar utuh, lengkung progres `SweepGradient` adaptif hijau `>=85%` / biru `75..84%` / ambar `<75%`, dan ikon `calendar-check` / `circle-warning` di tengah).
  - **Kiri Atas (Kondisional)**: Terbuka bersih (*negative space*) tanpa label berulang `"Presensi"` di atas angka; hanya memunculkan pil `Dibuka` bila ada sesi presensi aktif.
  - **Kiri Bawah**: Angka persentase besar ber-*alignment* *baseline* (`95` ekstra tebal + simbol `%` aksen warna) diikuti rasio hadir (`158/166 hadir`) di baris bawahnya.

### D. UI States Lengkap (R-27)
Setiap widget wajib menangani 4 keadaan dengan teks Indonesia/Inggris yang jelas serta aksi ketuk:
1. **Ready (Data Tersedia)**: Menampilkan item sesuai aturan slot.
2. **Empty State Wajar**:
   - Deadline: *"Semua tugas selesai."* / *"Belum ada tugas aktif."*
   - Jadwal Hari Ini: *"Tidak ada jadwal kuliah hari ini."* + subteks jumlah jadwal aktif minggu ini.
   - Ringkasan `2x2`: Angka `0%` / `Belum ada sesi` bila semester baru dimulai tanpa sesi presensi.
3. **Belum Login / Akun Dihapus (`isLoggedIn = false` atau `termsAccepted = false`)**:
   - Mengosongkan isi akademik dan menampilkan 1 pesan aman: *"Masuk SPADA untuk melihat info akademik"* + area ketuk membuka halaman utama / login.
4. **Error / Belum Pernah Sync (`snapshot == null`)**:
   - Menampilkan pesan ringan: *"Buka SPADA untuk sinkronisasi awal"* tanpa layar rusak atau kosong total.

---

## 3. Kebutuhan Fungsional (Functional Requirements)

1. **Penerbitan Snapshot Widget (`WidgetSnapshotBridge`)**:
   - Di sisi Dart, setiap selesai sinkronisasi SPADA (`SpadaSyncService`), perubahan manual *Mark as done* (`CourseItem`), pembaruan daftar akun/logout (`SpadaSessionProvider`), perubahan pengaturan semester (`showAllSemesters`), perubahan bahasa (`AppLanguageNotifier`), maupun baca awal saat `AppShell` siap, aplikasi memanggil `WidgetBridgeChannel.publishFromDb(...)` melalui `MethodChannel("webvault/widget")`.
   - Snapshot yang dikirim berupa JSON ringkas siap pakai (`<= 12 KB`) berisi:
     - `isLoggedIn` (`bool`), `termsAccepted` (`bool`), `languageCode` (`"id"|"en"`), `updatedAtMs` (`long`)
     - `attendancePercent` (`int`), `presentSessions` (`int`), `totalElapsedSessions` (`int`), `pendingTasksCount` (`int`), `unreadInboxCount` (`int`)
     - `openAttendance` (`{courseId, courseName, courseUrl, sessionTitle, startAtMs, endAtMs}?`)
     - `deadlines` (maks. 20 item aktif terurut prioritas: `{itemId, courseId, title, courseName, dueAtMs}`)
     - `schedules` (seluruh jadwal minggu aktif: `{courseId, weekday, startMinute, endMinute, courseName, attendedCount, totalSessions}`)
   - *Mengapa menyimpan seluruh jadwal minggu (maks. 10-15 item)?* Agar ketika jam melewati `00:00` tengah malam, `AppWidgetProvider` Android cukup memfilter `schedules` berdasarkan `Calendar.DAY_OF_WEEK` di lokal **tanpa perlu membangunkan Dart/Flutter engine atau menyentuh jaringan!**

2. **Sinkronisasi Tema Terang/Gelap Seketika**:
   - `MainActivity.kt` pada handler `"setThemeMode"` di `THEME_CHANNEL` memanggil `SpadaWidgetManager.refreshAll(applicationContext)` tepat setelah menulis `THEME_DARK_KEY` ke `SharedPreferences("webvault_theme_prefs")`.
   - Begitu pengguna menekan tombol **Terang/Gelap** di `Setting`, widget di *homescreen* otomatis berubah warna saat itu juga.

3. **Alur Klik Widget & Gerbang Keamanan Session/Kunci (`Lock-on-Entry`)**:
   - Pengguna **Melihat Widget**: Tidak menyentuh `BiometricGate` / `Keystore` sama sekali.
   - Pengguna **Mengetuk Widget**:
     - `PendingIntent` mengirim `Intent` ke `MainActivity` (`launchMode="singleTop"`) dengan extras:
       - `extra_widget_action`: `"open_deadlines"` | `"open_attendance"` | `"open_course"` | `"open_home"`
       - `extra_widget_course_id`: opsional ID mata kuliah (`String?`)
     - `MainActivity` menyimpan payload intent awal (untuk *cold start*) dan menyiarkan `onNewIntent` (untuk *warm resume*) ke Dart melalui `MethodChannel("webvault/widget")`.
     - Di `lib/app.dart` (`_WebVaultAppState`):
       - Disimpan ke antrian `_pendingWidgetNav`.
       - **Cold Start & Biometrik Aktif**: `_prepareAppForSplashExit` mengecek `vault.readLastUnlockedAtMs()`. Jika `awayMs >= autoLockTimeoutSec` (`10 menit`), `appLockProvider` tetap `true` -> `AuthLockScreen` tampil -> prompt biometrik/PIN -> **hanya setelah user berhasil membuka kunci**, `ref.listen(appLockProvider)` mengeksekusi navigasi ke target widget (`CoursesScreen`, tab `Presensi`, atau `CourseDetailScreen`). Jika masih di bawah 10 menit (*grace window*), user langsung mendarat ke halaman target!
       - **Warm Resume**: `_relockIfNeeded(_pausedAt)` berjalan sebelum `appLockProvider` dilepas. Jika sudah lewat 10 menit, layar kunci muncul dulu; baru setelah lolos kunci, target widget terbuka.
       - **S&K Awal (`termsAccepted == false`) atau Belum Login**: `terms_gate` menahan navigasi sampai S&K disetujui; jika target membutuhkan login namun `isLoggedIn == false`, diarahkan ke `AppShell` dengan dialog masuk SPADA (bukan WebView terbuka paksa).

4. **Jadwal Refresh Hemat Baterai**:
   - Event `Sync selesai` (foreground / `BackgroundSyncRunner` / `WatchdogService`).
   - Event `ACTION_TIME_CHANGED`, `ACTION_DATE_CHANGED`, `ACTION_TIMEZONE_CHANGED`, `MY_PACKAGE_REPLACED`, `BOOT_COMPLETED`.
   - Satu *exact/inexact daily alarm* ringan via `AlarmManager` pada pukul `00:01` hanya jika **minimal 1 widget aktif terpasang di homescreen** (`AppWidgetManager.getAppWidgetIds(...).isNotEmpty`). Jika user tidak memasang widget sama sekali, **nol alarm** dan **nol kerja latar tambahan**.

---

## 4. Batasan & Asumsi Teknis (Constraints)

1. **Keamanan & Privasi Data**:
   - JSON snapshot di `SharedPreferences("spada_widget_snapshot")` **dilarang keras** memuat NIM, kata sandi, token Moodle `wstoken`, maupun cookie `MoodleSession`.
   - Saat user mengetuk `Logout` atau menghapus akun, Dart wajib memanggil `WidgetBridge.clear()` dan menimpa snapshot dengan `isLoggedIn: false` agar informasi tugas/matkul tidak tersisa di layar utama.
2. **Batasan Platform `RemoteViews`, Tipografi, & Picker Preview**:
   - `RemoteViews` memanfaatkan `@font/lemon_milk_medium` (judul) dan `@font/plus_jakarta_sans_*` di `res/font/` serta `fontFeatureSettings="tnum"` secara native (`minSdk 26`). Daftar panjang pada widget 4x2 memakai `ListView` terisolasi melalui `DeadlineRemoteViewsService` dan `ScheduleRemoteViewsService` (dengan `PendingIntentTemplate` eksplisit + `fillInIntent`, serta layout loading bertema).
   - Pemilih widget Android (*picker*) menampilkan pratinjau nyata via **`android:previewLayout`** (Android 12+, responsif `values` / `values-night`) sekaligus **`android:previewImage`** PNG resolusi tinggi (`res/drawable-nodpi/`) untuk kompatibilitas ColorOS/MIUI/Android <12.
3. **Tombol Muat Ulang Langsung Tanpa PIN & Aman BAL**:
   - Saat akun terhubung (`isLoggedIn = true`), mengetuk ikon reload memicu `ACTION_WIDGET_REFRESH` pada `WidgetMidnightReceiver`, segera menampilkan `ProgressBar` berputar, dan menjadwalkan `WebVaultScheduler.triggerImmediate(force = true)` ke `WebVaultJobService` (`BackgroundSyncRunner.runWithMeta(forceNetwork: true)`) secara senyap di latar tanpa prompt PIN/biometrik (tetap bekerja walau Auto-Cek Latar mati atau memakai mode Cepat/Agresif).
   - Saat akun keluar (`isLoggedIn = false`), tombol muat ulang diikat langsung ke `PendingIntent.getActivity` (`open_home`) agar bebas pembatasan Background Activity Launch (BAL) Android 10–16.
4. **Pembaruan Harian Bersyarat**:
   - `updatePeriodMillis` pada `appwidget-provider` XML disetel `0` (mengandalkan event-driven update dari aplikasi & sync latar yang sudah ada + alarm pergantian tanggal `00:01` hanya saat widget terpasang) sehingga tidak menimbulkan *wakelock* periodik ekstra.

---

## 5. Tanda Kesuksesan (*Success Criteria*)

Rancangan dianggap berhasil diimplementasikan apabila seluruh kriteria berikut lulus pengujian nyata (*hardware* / emulator Android + test unit/widget):

1. **Kebijakan Kunci Akurat 100%**:
   - Widget langsung terbaca di homescreen **tanpa prompt PIN/sidik jari** saat layar HP dibuka atau saat user menggulir launcher.
   - Mengetuk widget ketika aplikasi belum terkunci dalam batas waktu (<10 mnt) langsung membuka halaman target (`Deadline Prioritas` / `Presensi` / `Detail Matkul`).
   - Mengetuk widget setelah timeout terlewati (>=10 mnt) **wajib memunculkan `AuthLockScreen` terlebih dahulu**, dan baru membuka halaman target sesudah verifikasi biometrik/PIN berhasil (bila dibatalkan/gagal, target tidak terbuka).
2. **Tema & Bahasa Sinkron Seketika**:
   - Menekan sakelar Terang/Gelap di `Setting` langsung mengubah tampilan ketiga widget dalam `< 1 detik` tanpa perlu membuka ulang launcher atau menunggu sync berikutnya.
   - Kontras teks pada kedua tema terukur >= `4.5:1` untuk teks normal dan >= `3.0:1` untuk teks besar (`font_scale 1.3x` tidak ada teks terpotong atau bertabrakan).
3. **Kesegaran Data & Siklus Hidup**:
   - Menandai tugas selesai manual, sinkronisasi presensi terbuka, atau logout langsung terefleksi di widget (`Empty state` bersih muncul seketika saat logout).
   - Lewat tengah malam (`00:01`), daftar `Jadwal Hari Ini` dan label sisa waktu (`Hari ini` / `Besok`) berganti otomatis walau aplikasi tidak dibuka.
   - Ketika tidak ada widget yang dipasang di homescreen, tidak ada alarm tambahan maupun proses latar yang dijadwalkan.
4. **Stabilitas & Ukuran APK**:
   - `flutter analyze --no-pub` dan `flutter test --no-pub` hijau `100%`, ditambah test unit Kotlin/widget untuk filter jadwal hari ini, pewarnaan tema, dan penahanan deep link saat terkunci.
   - Kenaikan ukuran APK rilis tetap minimal (`< 150 KB` aset XML + class Kotlin, nol library eksternal baru).

---

## 6. Rencana Perubahan File (Saat Tahap Eksekusi Disetujui)

- **Native Android (`android/app/src/main/`)**:
  - `AndroidManifest.xml`: Daftarkan 3 `<receiver>` (`DeadlineWidgetProvider`, `ScheduleAttendanceWidgetProvider`, `SummaryCompactWidgetProvider`) + receiver pergantian tanggal (`WidgetMidnightReceiver`).
  - `res/xml/`: 3 metadata `appwidget-provider` (`widget_deadline_info.xml`, `widget_schedule_info.xml`, `widget_summary_info.xml`).
  - `res/layout/` & `res/drawable/`: layout `RemoteViews` ringan untuk ketiga widget + shape XML dinamis terang/gelap.
  - `kotlin/com/webvault/app/widgets/`: `SpadaWidgetStore.kt`, `SpadaWidgetRenderer.kt`, 3 `AppWidgetProvider`, serta pemanggilan `refreshAll` dari `MainActivity.kt` (`setThemeMode`, `onNewIntent`, `onCreate`).
- **Flutter / Dart (`lib/`)**:
  - `lib/core/utils/widget_bridge_channel.dart`: pembangun snapshot dari DB lokal -> `SharedPreferences` via `MethodChannel("webvault/widget")` + listener intent klik widget.
  - Integrasi bersih di `lib/app.dart` (penahanan deep-link di balik `_prepareAppForSplashExit` / `_relockIfNeeded`), `lib/presentation/providers/app_providers.dart`, `lib/engine/moodle/spada_sync_service.dart`, `lib/presentation/screens/home_screen.dart` / `course_detail_screen.dart` (saat mark done), dan `lib/presentation/providers/spada_session_provider.dart` (saat logout/hapus data).

---

## 7. *Decision Rationale* (R-31 & Craftsmanship Gate)

- **Mengapa `RemoteViews` XML Kotlin + JSON Snapshot alih-alih `home_widget` + SQLite langsung atau Jetpack Glance?**
  Menjaga ukuran APK tetap ramping tanpa dependensi tambahan (`Ponytail`), menghindari *SQLite lock contention* saat sync latar berjalan, dan memastikan rendering deterministik di launcher Android 8–15.
- **Mengapa 3 ukuran widget terpisah (`4x2` Deadline, `4x2` Jadwal/Presensi, `2x2` Ringkasan)?**
  Memenuhi kebiasaan nyata mahasiswa yang bervariasi: sebagian butuh radar tenggat, sebagian butuh jadwal + tombol cepat presensi, dan sebagian hanya punya ruang `2x2` di halaman utama (*R-05, R-14*).
- **Mengapa widget membaca `webvault_theme_prefs.is_dark_mode` alih-alih `@color-night` OS?**
  Pengguna diizinkan memilih Mode Gelap/Terang aplikasi secara independen di `Setting`; membaca prefs aplikasi menjamin widget dan UI dalam aplikasi tidak pernah belang (*R-34*).
- **Mengapa kunci biometrik/PIN dipicu saat klik bukan saat menampilkan widget?**
  Melihat homescreen harus instan (`< 0ms` hambatan), sedangkan masuk ke dalam aplikasi dengan data detail & sesi akun aktif tetap mematuhi batas keamanan `autoLockTimeoutSec` secara *fail-closed*.
