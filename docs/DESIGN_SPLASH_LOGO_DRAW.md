# DESIGN_SPLASH_LOGO_DRAW: Spesifikasi Splash Screen 02 Logo Draw

Dokumen ini mencatat arsitektur, sumber aset HD, kontur vektor pra-kompilasi, tata letak tema Terang dan Gelap, serta aturan siklus hidup Splash Screen pada **SPADA UPNYK**.

## 1. Design Read & Alasan Desain (Antislop + Impeccable)

- **Design Read**: *Native Flutter Cold-Start & Lock-Entry Splash Stage untuk mahasiswa UPN Veteran Yogyakarta dalam gaya Soft-Editorial Atmospheric yang selaras dengan identitas ikon `S` serta layar kunci aplikasi, dial ENERGY 2 / RHYTHM 2 / MOTION 3.*
- **Fokus Tunggal**: Hanya satu panggung logo utama (`88x88 px`, corner radius `22 px`) dengan urutan stroke-to-fill dan kemunculan wordmark tipis (`SPADA UPNYK`), bebas dari kartu berlebih, grid latar, maupun loop tak berhenti.
- **Latar Mode Terang & Gelap**:
  - **Mode Terang**: Kanvas bersih penuh `#FFFFFF` dengan garis kontur berwarna aksen biru kobalt asli ikon (`5.08:1 - 6.03:1` kontras WCAG AA).
  - **Mode Gelap**: Dasar obsidian `#0D1117` (seragam dengan `NormalTheme` Android `values-night/styles.xml`) dipadukan wash gradien radial lembut (`portalWashSky`, `portalWashPeriwinkle`, dan `portalWashApricot`) sebagaimana kanvas atmosfer pada `AuthLockScreen`, sehingga transisi ke layar kunci maupun beranda tidak pernah terasa putus. Warna stroke dan tagline otomatis disesuaikan ke rentang terang dengan rona hue identik (`>= 4.5:1` WCAG AA) agar terbaca tajam di atas latar gelap.

## 2. Sumber Aset HD & Pipeline Auto-Trace

Seluruh 8 variasi ikon peluncur aplikasi menggunakan berkas master beresolusi tinggi (`1024x1024 RGBA`) di `assets/images/app_icons/`:

| ID (`AppIconCatalog`) | Path Aset HD | Warna Ekstraksi (`primaryColor`) | Jumlah Kontur | Mode Fallback Sweep |
|---|---|---|---|---|
| `default` | `assets/images/app_icons/app_icon_default.png` | `#1466EB` | 5 | `false` |
| `dark` | `assets/images/app_icons/app_icon_dark.png` | `#1863DB` | 5 | `false` |
| `lebaran` | `assets/images/app_icons/app_icon_lebaran.png` | `#1D68E0` | 12 | `false` |
| `lebaran_dark` | `assets/images/app_icons/app_icon_lebaran_dark.png` | `#165ED2` | 12 | `false` |
| `christmas` | `assets/images/app_icons/app_icon_christmas.png` | `#1F67E0` | 11 | `false` |
| `christmas_dark` | `assets/images/app_icons/app_icon_christmas_dark.png` | `#2465C0` | 12 | `false` |
| `imlek` | `assets/images/app_icons/app_icon_imlek.png` | `#2068E1` | 12 | `false` |
| `imlek_dark` | `assets/images/app_icons/app_icon_imlek_dark.png` | `#2664D4` | 12 | `false` |

- Pipeline build-time dijalankan dengan `tools/trace_icons.py` (`INPUT_DIR = assets/images/app_icons`, `CANVAS_SIZE = 256`, output JSON `tools/logo_draw_registry.json`), menggunakan deteksi tepi multi-kanal BGR+LAB untuk memisahkan huruf `S`, lipatan 3D dalam, serta tiap ornamen musiman (topi Natal & holly, lentera Imlek & `福` & barongsai, lampu Lebaran & bulan sabit & ketupat).
- Goresan **tidak** memakai warna vektor biru solid buatan: saat render, seluruh garis bingkai luar dan kontur dalam dilukis **langsung memakai piksel PNG asli melalui `ui.ImageShader`** (`stageDimension` 1:1) beserta garis kaca netral tipis pada bingkai squircle.
- Parsing SVG path (`M`, `L`, `Q`, `Z` di ruang `0..100`) dilakukan **satu kali saja** di `initState` / `didUpdateWidget`, serta PNG aktif di-`precacheImage` pada `didChangeDependencies` agar fase fill reveal bebas kedipan dan berjalan stabil di 60 FPS.

## 3. Koreografi & Timing Kontinu (~2,95 detik)

1. **0ms - 25ms (Clean Canvas)**: Layar bersih penuh (`#FFFFFF` pada Light Mode, obsidian atmospheric gradient pada Dark Mode).
2. **25ms - 816ms (Outer Frame Clockwise)**: Bingkai squircle `88x88 px` (radius `22 px`, ketebalan `2.15 px`) digambar searah jarum jam tepat dari titik tengah atas (jam 12) memakai kurva `linearToEaseOut`.
3. **76ms - 1122ms (Inner Mark Self-Draw)**: Kontur simbol `S` dan detail lengkap ornamen (`1.95 px`, `strokeCap: round`, termasuk topi Santa, pohon cemara, lampion, `福`, barongsai, bulan sabit, & ketupat) tergambar utuh tumpang tindih tanpa berhenti.
4. **306ms - 1734ms (Stroke Ink-Bloom Fill)**: Langsung di sepanjang goresan yang sedang dilukis (`partialOuter` & `partialInner`), tinta PNG mekar berbulu lembut (`2px -> 50px`, blur `0.5px -> 9.5px`, `BlendMode.srcIn` ke `ui.ImageShader`) sehingga huruf `S`, dekorasi, dan bidang squircle terisi menyatu terus-menerus tanpa jeda maupun sapuan dari pojok kiri atas.
5. **1402ms - 1938ms (Lossless Cross-Dissolve, Soft Breathe, Optical Lift, & Brand Text)**:
   - `1402ms - 1900ms`: Gambar PNG HD asli masuk lewat cross-dissolve murni (`opacity 0.0 -> 1.0`, `easeInOutSine`) di atas bidang yang sudah mekar penuh.
   - `1071ms - 1912ms`: Skala bernapas halus (`1.00 -> 1.015 -> 1.00`) sementara wrapper logo naik halus `10 px` via GPU `Transform.translate(0, -10)`.
   - `1377ms - 1887ms`: Garis tepi menyatu lembut keluar (`1.0 -> 0.0`).
   - `1402ms - 1938ms`: Judul `SPADA UPNYK` (`26 px`, font `LemonMilk` Medium `500` dari `assets/fonts/LEMONMILK-Medium.otf`, tracking `+0.5 px`) dan tagline (`10.5 px`, `SemiBold 600`, `1.4 px` tracking, uppercase, warna biru aksen kobalt adaptif WCAG AA via `resolveSplashStrokeColor`) muncul halus dengan `opacity 0 -> 1` dan `translateY +12 px -> 0`.
6. **1938ms - 2550ms (Brand Hold & Async Preparation)**: Logo dan teks diam tenang sambil menunggu `appInitFuture` (pemuatan vault dan pengecekan jendela jeda kunci biometrik).
7. **2550ms - 2950ms (Smooth Exit)**: Splash melakukan cross-fade keluar (`opacity 1 -> 0`, `scale 1.00 -> 0.97`, 400 ms) sementara layar tujuan masuk lembut (`opacity 0 -> 1`, `translateY +10 px -> 0`).
8. **Reduced Motion**: Bila `MediaQuery.disableAnimationsOf(context)` aktif, fase gambar garis dilewati dan diganti transisi fade tenang ~250 ms langsung ke PNG asli beserta teks brand.

## 4. Aturan Siklus Hidup & Timeline Aplikasi

1. **Cold Launch / Pembukaan Setelah Ditutup dari Recents**:
   - Splash selalu diputar satu kali sejak Frame 1 memakai `appIconId`, `themeMode`, dan `language` sinkron dari `initialSecurityConfigProvider`.
   - Selama Splash berjalan, prompt biometrik OS, pengecekan izin awal, tautan notifikasi, maupun overlay tutorial interaktif **ditahan** agar tidak menumpuk di atas animasi.
   - Bila pengguna belum menyetujui S&K (`termsAccepted == false`), Splash keluar langsung menuju layar **Syarat & Ketentuan**.
   - Bila S&K sudah disetujui dan kunci biometrik aktif:
     - Jika jendela jeda (`autoLockTimeoutSec`, default 10 menit) masih berlaku, sesi dibuka diam-diam selama fase *Brand Hold* sehingga Splash keluar mulus ke beranda tanpa kilatan layar kunci.
     - Jika jendela jeda sudah habis atau baru terkunci, Splash keluar menuju **Layar Kunci (`AuthLockScreen`)**, lalu dialog sidik jari/PIN/Face ID dipicu tepat setelah Splash selesai.
   - Bila kunci biometrik nonaktif (`biometricEnabled == false`), Splash keluar langsung ke beranda (`AppShell`).
2. **Warm Resume (Keluar ke Aplikasi Lain & Kembali Tanpa Swipe-Up Hapus)**:
   - Jika tidak dalam status terkunci ulang, Splash **tidak pernah diputar ulang**.
   - Jika waktu jeda habis dan aplikasi otomatis mengunci ulang saat `resumed` (`unlocked -> locked`), Splash diputar satu kali sebelum masuk ke `AuthLockScreen`.
3. **Perubahan Setting Tema / Ikon / Bahasa**:
   - Mengganti tema, bahasa, maupun ikon di menu Pengaturan tidak memicu Splash ulang saat itu juga; ikon dan tema baru akan otomatis tampil pada pembukaan atau penguncian berikutnya.
