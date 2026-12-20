# Spesifikasi Transisi Stagger Cascade (Skeleton -> Data Asli)

## 1. Tujuan & Prinsip Gerak

Menghilangkan efek pertukaran kaku (*hard-swap*) saat kerangka loading (`SpadaShimmer` / `SkeletonBox`) digantikan oleh data asli, dan menggantinya dengan aliran bertahap yang ringan di GPU serta konsisten di seluruh halaman asinkron aplikasi.

- **Skeleton Fade-Out**: `180ms - 200ms` (`Curves.easeOut`) agar kerangka loading surut bersih tanpa menutupi data.
- **Durasi per Item (`D_item`)**: `320ms` per kartu/baris/seksi.
- **Jeda Mikro Antar Item (`Delta_t`)**: `50ms` agar setiap baris masuk tumpang tindih secara organik.
- **Batas Maksimal Stagger (`N_max`)**: `6` item pertama (`indeks 0..5`). Indeks `>= 6` dirender langsung pada `opacity: 1.0` tanpa overhead maupun keterlambatan saat di-scroll.
- **Total Durasi Controller Induk**: `600ms` (`(6 - 1) * 50ms + 320ms = 570ms <= 600ms`).
- **Gerak & Skala**: Geser vertikal `+12px -> 0px` (`axis: Axis.horizontal`: `+14px -> 0px`), skala halus `0.985 -> 1.000`, kurva `Curves.easeOutCubic` tanpa pantulan (*bounce/elastic*).

## 2. Aturan State Machine (Anti-Bug)

1. **Hanya saat transisi Loading -> Loaded**: Jika data sudah tersedia dari cache pada frame pertama (`isLoading == false`), progres dimulai di `1.0` agar perpindahan halaman/tab instan.
2. **Satu Controller Induk (Anti-Replay saat Scroll)**: Seluruh `StaggerCascadeItem` membaca progres bersama dari `StaggerCascadeScope` (`InheritedWidget`) milik `SkeletonCascadeSwitcher`. Begitu progres mencapai `1.0`, item ke-7 dst. di `ListView.builder` / `SliverList` langsung tampil tanpa memutar ulang animasi saat digulir bolak-balik.
3. **Anti-Wipe saat Pull-to-Refresh / Background Refresh**: Kondisi `isLoading` wajib menjaga data lama tetap tampil selama pull-to-refresh atau sinkronisasi inkremental (`showSkeleton = isLoading && !hasData`).
4. **Zero Layout Jump**: `AnimatedSwitcher` memakai `Alignment.topCenter` pada `layoutBuilder` dan hanya menganimasikan `opacity` dan `transform` (komposit GPU).
5. **Empty State, Error State, & Reduced Motion**: State kosong dan error tetap berada di aliran `child` agar tampil jelas pada kondisi akhir (`opacity: 1.0`). Mode Reduced Motion (`MediaQuery.disableAnimationsOf` / `accessibilityFeatures.disableAnimations`) menonaktifkan stagger dan merender konten langsung.

## 3. Target Penerapan di Repositori

| Layar | Seksi / Komponen Target | File |
| :--- | :--- | :--- |
| Beranda (`HomeScreen`) | `accountAsync`, daftar Deadline Prioritas awal, daftar Mata Kuliah Aktif awal | [home_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/home_screen.dart) |
| Deadline Prioritas (`CoursesScreen`) | Daftar tugas `SoftBounceRefreshScrollView` & empty state | [courses_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/courses_screen.dart) |
| Presensi (`AttendanceHubScreen`) | `accountAsync`, donat Riwayat Presensi, daftar Jadwal Pengingat & Rekam Jejak | [attendance_hub_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/attendance_hub_screen.dart) |
| Profil (`ProfileScreen`) | `accountAsync`, kartu identitas `ProfileIdentityCardSkeleton` & blok pengaturan | [profile_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/profile_screen.dart) |
| Data Diri (`ProfileDetailScreen`) | Pemuatan awal profil & kartu seksi identitas | [profile_detail_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/profile_detail_screen.dart) |
| Layanan (`ServicesHubScreen`) | Telemetri baterai, kartu konsumsi & aktivitas sinkronisasi | [services_hub_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/services_hub_screen.dart) |
| Detail Matkul (`CourseDetailScreen`) | `detailAsync`, sesi presensi, tugas & kuis, materi kuliah | [course_detail_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/course_detail_screen.dart) |
| Nilai Matkul (`CourseGradesScreen`) | Hero total nilai, rincian item penilaian, & state kosong/error | [course_grades_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/course_grades_screen.dart) |
| Partisipan (`CourseParticipantsScreen`) | Bilah cari, filter peran, kartu partisipan, & state kosong/error | [course_participants_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/course_participants_screen.dart) |
| Forum & Utas (`CourseForumScreen` / `ForumThreadScreen`) | Daftar topik diskusi, chip forum horizontal, & postingan utas | [course_forum_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/course_forum_screen.dart) |
| Kotak Notifikasi (`NotificationInboxScreen`) | Daftar notifikasi Resmi SPADA / Pengingat & empty state | [notification_inbox_screen.dart](file:///d:/DITO/project/spada/lib/presentation/screens/notification_inbox_screen.dart) |
