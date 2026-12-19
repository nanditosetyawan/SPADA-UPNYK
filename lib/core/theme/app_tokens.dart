import 'package:flutter/material.dart';

/// Token warna terpusat berdasarkan `docs/design_system_ui_specification.md`
/// dengan penyesuaian kontras WCAG AA untuk keterbacaan teks.
abstract final class AppColors {
  // Latar & Permukaan
  static const Color bgCanvas = Color(0xFFF7F9FC);
  static const Color surfaceCard = Color(0xFFFFFFFF);
  static const Color surfaceCanvasButton = Color(0xFFF3F6FB);
  static const Color surfaceInput = Color(0xFFEAECEF);
  static const Color searchSurfaceTop = Color(0xFFFFFFFF);
  static const Color searchSurfaceBottom = Color(0xFFFAFBFD);
  static const Color searchBorder = Color(0xFFDCE4EF);
  static const Color searchBorderFocused = Color(0x731464FF);
  static const Color trackEmpty = Color(0xFFEDF1F7);
  static const Color progressTrack = Color(0xFFE2E8F0);
  static const Color dividerSoft = Color(0xFFF1F5F9);

  // Teks
  static const Color textPrimary = Color(0xFF1E293B);
  static const Color textSecondary = Color(0xFF64748B);
  static const Color textOnInput = Color(0xFF475569);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color inkDark = Color(0xFF0F172A);

  // Aksen Kategori & Navigasi
  static const Color accentBlue = Color(0xFF1464FF);
  static const Color accentBlueLight = Color(0xFF2575FC);
  static const Color accentBlueDark = Color(0xFF0E56E8);
  static const Color accentOrange = Color(0xFFFF7A00);
  static const Color accentOrangeLight = Color(0xFFFF8E1C);
  static const Color accentOrangeDark = Color(0xFFFF6B00);
  static const Color accentPurple = Color(0xFF9D50FF);
  static const Color accentPurpleFg = Color(0xFF7E22CE);
  static const Color accentPink = Color(0xFFFF3B7F);
  static const Color accentPinkFg = Color(0xFFC2185B);
  static const Color accentOrangeFg = Color(0xFFC2410C);
  static const Color accentSky = Color(0xFF0084FF);
  static const Color accentSkyFg = Color(0xFF0369A1);

  // Pasangan Semantik Lencana Status (terverifikasi >= 4.5:1)
  static const Color successBg = Color(0xFFECFDF5);
  static const Color successFg = Color(0xFF047857);
  static const Color warningBg = Color(0xFFFFF7ED);
  static const Color warningFg = Color(0xFFB45309);
  static const Color dangerBg = Color(0xFFFFF1F2);
  static const Color dangerFg = Color(0xFFBE123C);
  static const Color infoBg = Color(0xFFEFF6FF);
  static const Color infoFg = Color(0xFF1D4ED8);

  // Telemetri Baterai & Grafik
  static const Color chargingLine = Color(0xFF10B981);
  static const Color chargingGlow = Color(0x3310B981);
  static const Color dischargingLine = accentBlue;
  static const Color dischargingGlow = Color(0x2B1464FF);
  static const Color heavyDrainLine = Color(0xFFE11D48);
  static const Color heavyDrainGlow = Color(0x2EE11D48);
  static const Color chartInactiveLine = Color(0xFFCBD5E1);
  static const Color wakeLockBar = Color(0xFFD97706);

  // Aura Cahaya Chipset (Spesifikasi Perangkat)
  static const Color chipAuraAppleCore = Color(0xFF334155);
  static const Color chipAuraAppleHalo = Color(0xFF38BDF8);
  static const Color chipAuraMediaTekCore = Color(0xFFFF7A00);
  static const Color chipAuraMediaTekHalo = Color(0xFF9D50FF);
  static const Color chipAuraQualcommCore = Color(0xFFE11D48);
  static const Color chipAuraQualcommHalo = Color(0xFF1464FF);
  static const Color chipAuraSamsungCore = Color(0xFF1464FF);
  static const Color chipAuraSamsungHalo = Color(0xFF38BDF8);
  static const Color chipAuraGoogleCore = Color(0xFF0D9488);
  static const Color chipAuraGoogleHalo = Color(0xFF38BDF8);
  static const Color chipAuraUnisocCore = Color(0xFF06B6D4);
  static const Color chipAuraUnisocHalo = Color(0xFF1464FF);
  static const Color chipAuraHiSiliconCore = Color(0xFFBE123C);
  static const Color chipAuraHiSiliconHalo = Color(0xFFD97706);
  static const Color chipAuraGenericCore = Color(0xFF2575FC);
  static const Color chipAuraGenericHalo = Color(0xFF9D50FF);
  static const Color chipBezelEdge = Color(0x38FFFFFF);

  // Banner Portal Website (Beranda) — dasar putih bersih + aksen pastel harmonis
  static const Color portalBannerBorder = Color(0xFFEAF0F8);
  static const Color portalIconBg = Color(0xFFEFF6FF);
  static const Color portalIconRing = Color(0xFFDCEBFF);
  static const Color portalTopBase = Color(0xFFE6F3FF);
  static const Color portalWashSky = Color(0xFF93D5FA);
  static const Color portalWashPeriwinkle = Color(0xFFB9C6FE);
  static const Color portalWashApricot = Color(0xFFFCC892);
  static const Color portalWashBlueGlow = Color(0xFF7CB8FA);

  // Kartu Deadline Prioritas (Beranda & Tab Deadline)
  static const Color deadlineBorderWarm = Color(0xFFF6E6DA);
  static const Color deadlineBorderUrgent = Color(0xFFF7DCE1);
  static const Color deadlineBorderSuccess = Color(0xFFD6F5E3);
  static const Color deadlineWashAmber = Color(0xFFFED7AA);
  static const Color deadlineWashCoral = Color(0xFFFECDD3);
  static const Color deadlineWashInfo = Color(0xFFDBEAFE);
  static const Color deadlineWashSuccess = Color(0xFFDCFCE7);
  static const Color deadlineWashMint = Color(0xFFD1FAE5);
  static const Color deadlineWarningIcon = Color(0xFFEA580C);
  static const Color deadlineSuccessIcon = Color(0xFF16A34A);
  static const Color deadlineSuccessText = Color(0xFF15803D);

  // Layar Kunci Biometrik (Editorial Academic Vault)
  static const Color lockCrestRing = Color(0xFFD5E6FF);
  static const Color lockCrestRingOuter = Color(0xFFDDE6F4);
  static const Color lockCrestPlateFill = Color(0xFFEAF3FF);
  static const Color lockCrestPaperFill = Color(0xFFF3F8FF);
  static const Color lockCrestApricotFill = Color(0xFFFFF3E6);
  static const Color lockCrestPeriwinkleFill = Color(0xFFEEF1FF);

  // Skeleton Shimmer (Soft-UI Porcelain Sheen)
  static const Color skeletonBase = Color(0xFFE7EEF7);
  static const Color skeletonSoft = Color(0xFFF1F5FB);
  static const Color skeletonHighlight = Color(0xFFFAFDFE);

  // Scrim tutorial interaktif (putih lembut semi-transparan mengecualikan area klik)
  static const Color tutorialScrim = Color(0xDCF7F9FC);

  static const LinearGradient primaryButtonGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[accentBlueLight, accentBlueDark],
  );

  static const LinearGradient navbarActiveGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: <Color>[accentOrangeLight, accentOrangeDark],
  );

  static const List<Color> categoryPalette = <Color>[
    accentBlue,
    accentPurple,
    accentPink,
    accentOrange,
    accentSky,
  ];

  static Color categoryAt(int index) =>
      categoryPalette[index.abs() % categoryPalette.length];

  /// Mengembalikan versi kontras AA (minimal 4.8:1 pada permukaan putih
  /// `#FFFFFF`) dari warna kategori mata kuliah untuk teks persentase tanpa latar.
  static Color categoryTextFor(Color accent) {
    if (accent == accentPurple) return accentPurpleFg;
    if (accent == accentPink) return accentPinkFg;
    if (accent == accentOrange) return accentOrangeFg;
    if (accent == accentSky) return accentSkyFg;
    return accentBlue;
  }
}

/// Master Color Palette terpusat untuk Search Bar "05 GLOW" hasil ekstraksi
/// frame-per-frame video referensi (`docs/DESIGN_SEARCHBAR_05_GLOW.md`).
abstract final class GlowSearchColors {
  // [A] State Idle (Latar Gelap)
  static const Color glassIdleLeft = Color(0xAD0E1624);
  static const Color glassIdleRight = Color(0x9E122A36);
  static const Color hairlineIdle = Color(0x29FFFFFF);
  static const Color foregroundIdle = Color(0x9EFFFFFF);

  // [B] Adaptasi Latar Terang/Putih (`AppColors.bgCanvas = #F7F9FC`)
  //     Idle putih bersih seperti sebelumnya; Active frosted white semi-transparan.
  static const Color lightBgGlassIdle = Color(0xFFFFFFFF);
  static const Color lightBgGlassActive = Color(0xF0FFFFFF);
  static const Color lightBgBorderIdle = Color(0xFFDCE4EF);
  static const Color lightBgForegroundIdle = Color(0xFF1E293B);
  static const Color lightBgPlaceholderIdle = Color(0xFF64748B);
  static const Color lightBgForegroundActive = Color(0xFF0F172A);

  // [C] Gradien Horizontal 5-Stop Simetris Atas-Bawah dari Video "05 Glow":
  //     Kiri Violet -> Kiri-Tengah Sky Blue -> Tengah Atas & Bawah Cyan ->
  //     Kanan-Tengah Orchid -> Kanan Hot Pink / Magenta.
  static const Color gradViolet = Color(0xFF7A5CF0);
  static const Color gradSky = Color(0xFF5A9DE0);
  static const Color gradCyan = Color(0xFF3FD0CB);
  static const Color gradOrchid = Color(0xFFA87AD8);
  static const Color gradMagenta = Color(0xFFDF52A8);

  // [D] Core Border Aktif (Saturated Luminous Violet -> Cyan -> Pink, video f=32)
  static const Color borderViolet = Color(0xFF7458D8);
  static const Color borderSky = Color(0xFF5E9FD8);
  static const Color borderCyan = Color(0xFF4AC9C5);
  static const Color borderOrchid = Color(0xFF9C7AC8);
  static const Color borderPink = Color(0xFFD654A6);

  // [E] Foreground Dark Mode & Ripple
  static const Color foregroundActive = Color(0xFFFFFFFF);
  static const Color tapRipple = Color(0x2EFFFFFF);
}

abstract final class AppShadows {
  static const List<BoxShadow> card = <BoxShadow>[
    BoxShadow(
      color: Color(0x0D1E293B),
      offset: Offset(0, 10),
      blurRadius: 30,
    ),
  ];

  static const List<BoxShadow> cardPressed = <BoxShadow>[
    BoxShadow(
      color: Color(0x0A1E293B),
      offset: Offset(0, 5),
      blurRadius: 16,
    ),
  ];

  static const List<BoxShadow> elevatedCard = <BoxShadow>[
    BoxShadow(
      color: Color(0x121E293B),
      offset: Offset(0, 14),
      blurRadius: 35,
    ),
  ];

  static const List<BoxShadow> primaryButton = <BoxShadow>[
    BoxShadow(
      color: Color(0x471464FF),
      offset: Offset(0, 8),
      blurRadius: 20,
    ),
  ];

  static const List<BoxShadow> floatingNavbar = <BoxShadow>[
    BoxShadow(
      color: Color(0x1F0F172A),
      offset: Offset(0, 12),
      blurRadius: 32,
    ),
    BoxShadow(
      color: Color(0x0A0F172A),
      offset: Offset(0, 2),
      blurRadius: 8,
    ),
  ];

  /// Bayangan halus untuk tombol menyatu kanvas (`Check Perangkat`).
  static const List<BoxShadow> canvasButton = <BoxShadow>[
    BoxShadow(
      color: Color(0x170F172A),
      offset: Offset(0, 8),
      blurRadius: 22,
    ),
    BoxShadow(
      color: Color(0x0A0F172A),
      offset: Offset(0, 2),
      blurRadius: 6,
    ),
  ];

  /// Kedalaman 3D lembut untuk Search Bar putih agar kontras tegas di atas bgCanvas.
  static const List<BoxShadow> searchBar3d = <BoxShadow>[
    BoxShadow(
      color: Color(0x120F172A),
      offset: Offset(0, 1),
      blurRadius: 1,
    ),
    BoxShadow(
      color: Color(0x170F172A),
      offset: Offset(0, 4),
      blurRadius: 10,
      spreadRadius: -2,
    ),
    BoxShadow(
      color: Color(0x121E293B),
      offset: Offset(0, 10),
      blurRadius: 24,
      spreadRadius: -4,
    ),
  ];

  /// Bayangan aktif saat Search Bar difokuskan.
  static const List<BoxShadow> searchBar3dFocused = <BoxShadow>[
    BoxShadow(
      color: Color(0x241464FF),
      offset: Offset(0, 0),
      blurRadius: 0,
      spreadRadius: 3,
    ),
    BoxShadow(
      color: Color(0x1A0F172A),
      offset: Offset(0, 8),
      blurRadius: 20,
      spreadRadius: -3,
    ),
  ];
}

abstract final class AppRadii {
  static const double card = 18.0;
  static const double cardLarge = 20.0;
  static const double cardRound = 24.0;
  static const double cardExtraLarge = 26.0;
  static const double thumb = 12.0;
  static const double button = 10.0;
  static const double pill = 9999.0;
}

abstract final class AppSpacing {
  static const double xxs = 4.0;
  static const double xs = 8.0;
  static const double sm = 12.0;
  static const double md = 16.0;
  static const double lg = 20.0;
  static const double xl = 24.0;
  static const double navbarBottomPadding = 124.0;

  /// Jarak aman paling bawah di seluruh halaman ber-navbar agar konten
  /// terakhir tetap dapat digulir melampaui sisi atas `FloatingDynamicIslandNavbar`.
  static double navbarClearance(BuildContext context) {
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final navbarMarginBottom =
        bottomInset + 10.0 > 18.0 ? bottomInset + 10.0 : 18.0;
    return 64.0 + navbarMarginBottom + 36.0;
  }

  /// Jarak aman paling bawah di sub-halaman tanpa bottom navbar agar konten
  /// terakhir tidak tertutup bilah navigasi sistem Android.
  static double subPageBottomPadding(BuildContext context) {
    return MediaQuery.viewPaddingOf(context).bottom + 28.0;
  }
}

abstract final class AppTextStyles {
  static const String fontFamily = 'PlusJakartaSans';
  static const String brandFontFamily = 'LemonMilk';
  static const String metaTagFamily = 'DMMono';

  /// Gaya penanda hitung halus (`(10)`, `(2 belum selesai)`) menggunakan
  /// DM Mono yang ringan & rapi agar berperan sebagai penanda tenang,
  /// bukan judul utama yang mencolok.
  static const TextStyle sectionMetaTag = TextStyle(
    fontFamily: metaTagFamily,
    fontSize: 11.5,
    fontWeight: FontWeight.w500,
    height: 1.2,
    letterSpacing: -0.2,
    color: AppColors.textSecondary,
    fontFeatures: <FontFeature>[FontFeature.tabularFigures()],
  );

  static const TextStyle homeBrandTitle = TextStyle(
    fontFamily: brandFontFamily,
    fontSize: 25,
    fontWeight: FontWeight.w500,
    height: 1.2,
    color: AppColors.textPrimary,
    letterSpacing: 0.5,
  );

  static const TextStyle displayTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 28,
    fontWeight: FontWeight.w700,
    height: 1.2,
    color: AppColors.textPrimary,
    letterSpacing: -0.4,
  );

  static const TextStyle sectionHeading = TextStyle(
    fontFamily: fontFamily,
    fontSize: 18,
    fontWeight: FontWeight.w600,
    height: 1.3,
    color: AppColors.textPrimary,
  );

  static const TextStyle cardTitle = TextStyle(
    fontFamily: fontFamily,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    height: 1.35,
    color: AppColors.textPrimary,
  );

  static const TextStyle body = TextStyle(
    fontFamily: fontFamily,
    fontSize: 14,
    fontWeight: FontWeight.w400,
    height: 1.5,
    color: AppColors.textSecondary,
  );

  static const TextStyle bodyMedium = TextStyle(
    fontFamily: fontFamily,
    fontSize: 13,
    fontWeight: FontWeight.w500,
    height: 1.45,
    color: AppColors.textSecondary,
  );

  static const TextStyle caption = TextStyle(
    fontFamily: fontFamily,
    fontSize: 12,
    fontWeight: FontWeight.w500,
    height: 1.4,
    color: AppColors.textSecondary,
  );

  static const TextStyle chartBigStat = TextStyle(
    fontFamily: fontFamily,
    fontSize: 30,
    fontWeight: FontWeight.w800,
    height: 1.1,
    color: AppColors.textPrimary,
    letterSpacing: -0.6,
  );
}

abstract final class AppTheme {
  static final ThemeData _lightTheme = _buildLight();
  static final ThemeData _darkTheme = _buildDark();

  static ThemeData light() => _lightTheme;
  static ThemeData dark() => _darkTheme;

  static ThemeData _buildLight() {
    const scheme = ColorScheme.light(
      primary: AppColors.accentBlue,
      onPrimary: Colors.white,
      primaryContainer: AppColors.infoBg,
      onPrimaryContainer: AppColors.infoFg,
      secondary: AppColors.accentOrange,
      onSecondary: Colors.white,
      secondaryContainer: AppColors.warningBg,
      onSecondaryContainer: AppColors.warningFg,
      tertiary: AppColors.accentPurple,
      surface: AppColors.surfaceCard,
      onSurface: AppColors.textPrimary,
      surfaceContainerLowest: AppColors.surfaceCard,
      surfaceContainerLow: AppColors.bgCanvas,
      surfaceContainer: AppColors.bgCanvas,
      surfaceContainerHigh: AppColors.surfaceInput,
      surfaceContainerHighest: AppColors.trackEmpty,
      onSurfaceVariant: AppColors.textSecondary,
      error: AppColors.dangerFg,
      onError: Colors.white,
      errorContainer: AppColors.dangerBg,
      onErrorContainer: AppColors.dangerFg,
      outline: AppColors.progressTrack,
      outlineVariant: AppColors.dividerSoft,
    );

    final baseText = Typography.englishLike2021.apply(
      fontFamily: AppTextStyles.fontFamily,
      bodyColor: AppColors.textPrimary,
      displayColor: AppColors.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: AppColors.bgCanvas,
      fontFamily: AppTextStyles.fontFamily,
      textTheme: baseText.copyWith(
        headlineMedium: AppTextStyles.displayTitle,
        headlineSmall: AppTextStyles.sectionHeading,
        titleLarge: AppTextStyles.sectionHeading,
        titleMedium: AppTextStyles.cardTitle,
        titleSmall: AppTextStyles.cardTitle.copyWith(fontSize: 14),
        bodyLarge: AppTextStyles.body.copyWith(color: AppColors.textPrimary),
        bodyMedium: AppTextStyles.body,
        bodySmall: AppTextStyles.caption,
        labelLarge: const TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
        ),
        labelMedium: const TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
        labelSmall: const TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppColors.textSecondary,
        ),
      ),
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.bgCanvas,
        foregroundColor: AppColors.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: AppColors.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardLarge),
        ),
      ),
      bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: AppColors.surfaceCard,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.cardLarge),
          ),
        ),
      ),
      dividerTheme: const DividerThemeData(
        color: AppColors.dividerSoft,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceInput,
        hintStyle: AppTextStyles.body.copyWith(color: AppColors.textOnInput),
        labelStyle: AppTextStyles.caption.copyWith(color: AppColors.textOnInput),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: const BorderSide(color: AppColors.accentBlue, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: AppColors.textPrimary,
        contentTextStyle: AppTextStyles.body.copyWith(color: Colors.white),
        actionTextColor: AppPalette.light.snackBarActionFg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.accentBlue,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.textPrimary,
          minimumSize: const Size(0, 44),
          side: const BorderSide(color: AppColors.progressTrack),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: AppColors.accentBlue,
          minimumSize: const Size(44, 44),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      extensions: const <ThemeExtension<dynamic>>[AppPalette.light],
    );
  }

  static ThemeData _buildDark() {
    const p = AppPalette.dark;
    final scheme = ColorScheme.dark(
      primary: p.accentBlue,
      onPrimary: Colors.white,
      primaryContainer: p.infoBg,
      onPrimaryContainer: p.infoFg,
      secondary: p.accentOrangeDark,
      onSecondary: Colors.white,
      secondaryContainer: p.warningBg,
      onSecondaryContainer: p.warningFg,
      tertiary: p.accentPurpleFg,
      surface: p.surfaceCard,
      surfaceContainerLowest: p.bgCanvas,
      surfaceContainerLow: p.surfaceCard,
      surfaceContainer: p.surfaceElevated,
      surfaceContainerHigh: p.surfaceInput,
      surfaceContainerHighest: p.trackEmpty,
      onSurface: p.textPrimary,
      onSurfaceVariant: p.textSecondary,
      error: p.dangerFg,
      onError: const Color(0xFF1F0A10),
      outline: p.borderSubtle,
      outlineVariant: p.dividerSoft,
    );

    final baseText = Typography.englishLike2021.apply(
      fontFamily: AppTextStyles.fontFamily,
      bodyColor: p.textPrimary,
      displayColor: p.textPrimary,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
      scaffoldBackgroundColor: p.bgCanvas,
      fontFamily: AppTextStyles.fontFamily,
      textTheme: baseText.copyWith(
        headlineMedium: AppTextStyles.displayTitle.copyWith(color: p.textPrimary),
        headlineSmall: AppTextStyles.sectionHeading.copyWith(color: p.textPrimary),
        titleLarge: AppTextStyles.sectionHeading.copyWith(color: p.textPrimary),
        titleMedium: AppTextStyles.cardTitle.copyWith(color: p.textPrimary),
        titleSmall: AppTextStyles.cardTitle.copyWith(
          fontSize: 14,
          color: p.textPrimary,
        ),
        bodyLarge: AppTextStyles.body.copyWith(color: p.textPrimary),
        bodyMedium: AppTextStyles.body.copyWith(color: p.textSecondary),
        bodySmall: AppTextStyles.caption.copyWith(color: p.textSecondary),
        labelLarge: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: p.textPrimary,
        ),
        labelMedium: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: p.textSecondary,
        ),
        labelSmall: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: p.textSecondary,
        ),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: p.bgCanvas,
        foregroundColor: p.textPrimary,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
        titleTextStyle: TextStyle(
          fontFamily: AppTextStyles.fontFamily,
          fontSize: 18,
          fontWeight: FontWeight.w700,
          color: p.textPrimary,
        ),
      ),
      cardTheme: CardThemeData(
        color: p.surfaceCard,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        margin: EdgeInsets.zero,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.card),
          side: BorderSide(color: p.cardBorder),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.cardLarge),
          side: BorderSide(color: p.borderSubtle),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadii.cardLarge),
          ),
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: p.surfaceElevated,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.button),
          side: BorderSide(color: p.borderSubtle),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: p.dividerSoft,
        thickness: 1,
        space: 1,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.surfaceInput,
        hintStyle: AppTextStyles.body.copyWith(color: p.textSecondary),
        labelStyle: AppTextStyles.caption.copyWith(color: p.textOnInput),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: BorderSide(color: p.borderSubtle, width: 1),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: BorderSide(color: p.borderSubtle, width: 1),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          borderSide: BorderSide(color: p.accentBlueFg, width: 1.5),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: p.snackBarBg,
        contentTextStyle: AppTextStyles.body.copyWith(color: p.textPrimary),
        actionTextColor: p.snackBarActionFg,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadii.thumb),
          side: BorderSide(color: p.borderSubtle),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: p.accentBlue,
          foregroundColor: Colors.white,
          minimumSize: const Size(0, 44),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: p.textPrimary,
          minimumSize: const Size(0, 44),
          side: BorderSide(color: p.borderSubtle),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadii.button),
          ),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: p.accentBlueFg,
          minimumSize: const Size(44, 44),
          textStyle: const TextStyle(
            fontFamily: AppTextStyles.fontFamily,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      extensions: const <ThemeExtension<dynamic>>[AppPalette.dark],
    );
  }
}

/// Token warna semantik berbasis tema untuk mendukung Mode Terang & Gelap terpusat.
@immutable
class AppPalette extends ThemeExtension<AppPalette> {
  const AppPalette({
    required this.isDark,
    required this.bgCanvas,
    required this.surfaceCard,
    required this.surfaceElevated,
    required this.surfaceCanvasButton,
    required this.surfaceInput,
    required this.searchSurfaceTop,
    required this.searchSurfaceBottom,
    required this.searchBorder,
    required this.searchBorderFocused,
    required this.trackEmpty,
    required this.progressTrack,
    required this.dividerSoft,
    required this.borderSubtle,
    required this.cardBorder,
    required this.textPrimary,
    required this.textSecondary,
    required this.textOnInput,
    required this.textMuted,
    required this.inkDark,
    required this.barrierScrim,
    required this.accentBlue,
    required this.accentBlueFg,
    required this.accentBlueLight,
    required this.accentBlueDark,
    required this.accentOrange,
    required this.accentOrangeLight,
    required this.accentOrangeDark,
    required this.accentOrangeFg,
    required this.accentPurple,
    required this.accentPurpleFg,
    required this.accentPink,
    required this.accentPinkFg,
    required this.accentSky,
    required this.accentSkyFg,
    required this.successBg,
    required this.successFg,
    required this.warningBg,
    required this.warningFg,
    required this.dangerBg,
    required this.dangerFg,
    required this.infoBg,
    required this.infoFg,
    required this.portalBannerBorder,
    required this.portalIconBg,
    required this.portalIconRing,
    required this.portalTopBase,
    required this.portalWashSky,
    required this.portalWashPeriwinkle,
    required this.portalWashApricot,
    required this.portalWashBlueGlow,
    required this.glassHighlight,
    required this.onAccentWhite,
    required this.mediaPlateBg,
    required this.deadlineBorderWarm,
    required this.deadlineBorderUrgent,
    required this.deadlineBorderSuccess,
    required this.deadlineWashAmber,
    required this.deadlineWashCoral,
    required this.deadlineWashInfo,
    required this.deadlineWashSuccess,
    required this.deadlineWashMint,
    required this.deadlineWarningIcon,
    required this.deadlineSuccessIcon,
    required this.deadlineSuccessText,
    required this.lockCrestRing,
    required this.lockCrestRingOuter,
    required this.lockCrestPlateFill,
    required this.lockCrestPaperFill,
    required this.lockCrestApricotFill,
    required this.lockCrestPeriwinkleFill,
    required this.skeletonBase,
    required this.skeletonSoft,
    required this.skeletonHighlight,
    required this.chartInactiveLine,
    required this.tutorialScrim,
    required this.snackBarBg,
    required this.snackBarActionFg,
    required this.navbarBg,
    required this.navbarBorder,
    required this.navbarActiveOrangeStart,
    required this.navbarActiveOrangeEnd,
    required this.cardShadow,
    required this.cardPressedShadow,
    required this.elevatedCardShadow,
    required this.floatingNavbarShadow,
    required this.searchBarShadow,
    required this.searchBarFocusedShadow,
  });

  final bool isDark;
  final Color bgCanvas;
  final Color surfaceCard;
  final Color surfaceElevated;
  final Color surfaceCanvasButton;
  final Color surfaceInput;
  final Color searchSurfaceTop;
  final Color searchSurfaceBottom;
  final Color searchBorder;
  final Color searchBorderFocused;
  final Color trackEmpty;
  final Color progressTrack;
  final Color dividerSoft;
  final Color borderSubtle;
  final Color cardBorder;
  final Color textPrimary;
  final Color textSecondary;
  final Color textOnInput;
  final Color textMuted;
  final Color inkDark;
  final Color barrierScrim;
  final Color accentBlue;
  final Color accentBlueFg;
  final Color accentBlueLight;
  final Color accentBlueDark;
  final Color accentOrange;
  final Color accentOrangeLight;
  final Color accentOrangeDark;
  final Color accentOrangeFg;
  final Color accentPurple;
  final Color accentPurpleFg;
  final Color accentPink;
  final Color accentPinkFg;
  final Color accentSky;
  final Color accentSkyFg;
  final Color successBg;
  final Color successFg;
  final Color warningBg;
  final Color warningFg;
  final Color dangerBg;
  final Color dangerFg;
  final Color infoBg;
  final Color infoFg;
  final Color portalBannerBorder;
  final Color portalIconBg;
  final Color portalIconRing;
  final Color portalTopBase;
  final Color portalWashSky;
  final Color portalWashPeriwinkle;
  final Color portalWashApricot;
  final Color portalWashBlueGlow;
  final Color glassHighlight;
  final Color onAccentWhite;
  final Color mediaPlateBg;
  final Color deadlineBorderWarm;
  final Color deadlineBorderUrgent;
  final Color deadlineBorderSuccess;
  final Color deadlineWashAmber;
  final Color deadlineWashCoral;
  final Color deadlineWashInfo;
  final Color deadlineWashSuccess;
  final Color deadlineWashMint;
  final Color deadlineWarningIcon;
  final Color deadlineSuccessIcon;
  final Color deadlineSuccessText;
  final Color lockCrestRing;
  final Color lockCrestRingOuter;
  final Color lockCrestPlateFill;
  final Color lockCrestPaperFill;
  final Color lockCrestApricotFill;
  final Color lockCrestPeriwinkleFill;
  final Color skeletonBase;
  final Color skeletonSoft;
  final Color skeletonHighlight;
  final Color chartInactiveLine;
  final Color tutorialScrim;
  final Color snackBarBg;
  final Color snackBarActionFg;
  final Color navbarBg;
  final Color navbarBorder;
  final Color navbarActiveOrangeStart;
  final Color navbarActiveOrangeEnd;
  final List<BoxShadow> cardShadow;
  final List<BoxShadow> cardPressedShadow;
  final List<BoxShadow> elevatedCardShadow;
  final List<BoxShadow> floatingNavbarShadow;
  final List<BoxShadow> searchBarShadow;
  final List<BoxShadow> searchBarFocusedShadow;

  /// Memetakan warna kategori Light Mode atau aksen jenuh menjadi warna lencana
  /// gelap kaya warna agar ikon putih di dalam lingkaran tetap kontras AA >= 4.5:1.
  Color resolveBadgeColor(Color accent) {
    if (!isDark) return accent;
    final argb = accent.toARGB32();
    if (argb == AppColors.accentOrange.toARGB32() ||
        argb == AppColors.accentOrangeLight.toARGB32() ||
        argb == AppColors.accentOrangeDark.toARGB32()) {
      return accentOrange;
    }
    if (argb == AppColors.accentPurple.toARGB32()) {
      return accentPurple;
    }
    if (argb == AppColors.accentPink.toARGB32()) {
      return accentPink;
    }
    if (argb == AppColors.accentSky.toARGB32()) {
      return accentSky;
    }
    if (argb == AppColors.accentBlue.toARGB32() ||
        argb == AppColors.accentBlueLight.toARGB32() ||
        argb == AppColors.accentBlueDark.toARGB32()) {
      return accentBlue;
    }
    return accent;
  }

  /// Memetakan warna kategori jenuh menjadi warna teks yang lulus kontras AA
  /// pada kartu tema aktif.
  Color resolveCategoryFg(Color accent) {
    final argb = accent.toARGB32();
    if (argb == accentPurple.toARGB32() ||
        argb == AppColors.accentPurple.toARGB32() ||
        argb == AppColors.accentPurpleFg.toARGB32()) {
      return accentPurpleFg;
    }
    if (argb == accentPink.toARGB32() ||
        argb == AppColors.accentPink.toARGB32() ||
        argb == AppColors.accentPinkFg.toARGB32()) {
      return accentPinkFg;
    }
    if (argb == accentOrange.toARGB32() ||
        argb == AppColors.accentOrange.toARGB32() ||
        argb == AppColors.accentOrangeDark.toARGB32() ||
        argb == AppColors.accentOrangeFg.toARGB32()) {
      return accentOrangeFg;
    }
    if (argb == accentSky.toARGB32() ||
        argb == AppColors.accentSky.toARGB32() ||
        argb == AppColors.accentSkyFg.toARGB32()) {
      return accentSkyFg;
    }
    if (argb == accentBlue.toARGB32() ||
        argb == AppColors.accentBlue.toARGB32() ||
        argb == AppColors.accentBlueLight.toARGB32() ||
        argb == AppColors.accentBlueDark.toARGB32()) {
      return accentBlueFg;
    }
    return isDark ? Color.lerp(accent, Colors.white, 0.35)! : accent;
  }

  static AppPalette of(BuildContext context) {
    final ext = Theme.of(context).extension<AppPalette>();
    if (ext != null) return ext;
    return Theme.of(context).brightness == Brightness.dark ? dark : light;
  }

  static const AppPalette light = AppPalette(
    isDark: false,
    bgCanvas: AppColors.bgCanvas,
    surfaceCard: AppColors.surfaceCard,
    surfaceElevated: AppColors.surfaceCard,
    surfaceCanvasButton: AppColors.surfaceCanvasButton,
    surfaceInput: AppColors.surfaceInput,
    searchSurfaceTop: AppColors.searchSurfaceTop,
    searchSurfaceBottom: AppColors.searchSurfaceBottom,
    searchBorder: AppColors.searchBorder,
    searchBorderFocused: AppColors.searchBorderFocused,
    trackEmpty: AppColors.trackEmpty,
    progressTrack: AppColors.progressTrack,
    dividerSoft: AppColors.dividerSoft,
    borderSubtle: AppColors.progressTrack,
    cardBorder: Colors.transparent,
    textPrimary: AppColors.textPrimary,
    textSecondary: AppColors.textSecondary,
    textOnInput: AppColors.textOnInput,
    textMuted: AppColors.textMuted,
    inkDark: AppColors.inkDark,
    barrierScrim: Color(0x660F172A),
    accentBlue: AppColors.accentBlue,
    accentBlueFg: AppColors.accentBlue,
    accentBlueLight: AppColors.accentBlueLight,
    accentBlueDark: AppColors.accentBlueDark,
    accentOrange: AppColors.accentOrange,
    accentOrangeLight: AppColors.accentOrangeLight,
    accentOrangeDark: AppColors.accentOrangeDark,
    accentOrangeFg: AppColors.accentOrangeFg,
    accentPurple: AppColors.accentPurple,
    accentPurpleFg: AppColors.accentPurpleFg,
    accentPink: AppColors.accentPink,
    accentPinkFg: AppColors.accentPinkFg,
    accentSky: AppColors.accentSky,
    accentSkyFg: AppColors.accentSkyFg,
    successBg: AppColors.successBg,
    successFg: AppColors.successFg,
    warningBg: AppColors.warningBg,
    warningFg: AppColors.warningFg,
    dangerBg: AppColors.dangerBg,
    dangerFg: AppColors.dangerFg,
    infoBg: AppColors.infoBg,
    infoFg: AppColors.infoFg,
    portalBannerBorder: AppColors.portalBannerBorder,
    portalIconBg: AppColors.portalIconBg,
    portalIconRing: AppColors.portalIconRing,
    portalTopBase: AppColors.portalTopBase,
    portalWashSky: AppColors.portalWashSky,
    portalWashPeriwinkle: AppColors.portalWashPeriwinkle,
    portalWashApricot: AppColors.portalWashApricot,
    portalWashBlueGlow: AppColors.portalWashBlueGlow,
    glassHighlight: Colors.white,
    onAccentWhite: Colors.white,
    mediaPlateBg: Colors.white,
    deadlineBorderWarm: AppColors.deadlineBorderWarm,
    deadlineBorderUrgent: AppColors.deadlineBorderUrgent,
    deadlineBorderSuccess: AppColors.deadlineBorderSuccess,
    deadlineWashAmber: AppColors.deadlineWashAmber,
    deadlineWashCoral: AppColors.deadlineWashCoral,
    deadlineWashInfo: AppColors.deadlineWashInfo,
    deadlineWashSuccess: AppColors.deadlineWashSuccess,
    deadlineWashMint: AppColors.deadlineWashMint,
    deadlineWarningIcon: AppColors.deadlineWarningIcon,
    deadlineSuccessIcon: AppColors.deadlineSuccessIcon,
    deadlineSuccessText: AppColors.deadlineSuccessText,
    lockCrestRing: AppColors.lockCrestRing,
    lockCrestRingOuter: AppColors.lockCrestRingOuter,
    lockCrestPlateFill: AppColors.lockCrestPlateFill,
    lockCrestPaperFill: AppColors.lockCrestPaperFill,
    lockCrestApricotFill: AppColors.lockCrestApricotFill,
    lockCrestPeriwinkleFill: AppColors.lockCrestPeriwinkleFill,
    skeletonBase: AppColors.skeletonBase,
    skeletonSoft: AppColors.skeletonSoft,
    skeletonHighlight: AppColors.skeletonHighlight,
    chartInactiveLine: AppColors.chartInactiveLine,
    tutorialScrim: AppColors.tutorialScrim,
    snackBarBg: AppColors.textPrimary,
    snackBarActionFg: Color(0xFF7DD3FC),
    navbarBg: AppColors.surfaceCard,
    navbarBorder: AppColors.progressTrack,
    navbarActiveOrangeStart: AppColors.accentOrangeLight,
    navbarActiveOrangeEnd: AppColors.accentOrangeDark,
    cardShadow: AppShadows.card,
    cardPressedShadow: AppShadows.cardPressed,
    elevatedCardShadow: AppShadows.elevatedCard,
    floatingNavbarShadow: AppShadows.floatingNavbar,
    searchBarShadow: AppShadows.searchBar3d,
    searchBarFocusedShadow: AppShadows.searchBar3dFocused,
  );

  static const AppPalette dark = AppPalette(
    isDark: true,
    bgCanvas: Color(0xFF0D1117),
    surfaceCard: Color(0xFF161B26),
    surfaceElevated: Color(0xFF1E2534),
    surfaceCanvasButton: Color(0xFF1B2230),
    surfaceInput: Color(0xFF1F2737),
    searchSurfaceTop: Color(0xFF1A2130),
    searchSurfaceBottom: Color(0xFF161B26),
    searchBorder: Color(0xFF2D394E),
    searchBorderFocused: Color(0x9960A5FA),
    trackEmpty: Color(0xFF232D3F),
    progressTrack: Color(0xFF283347),
    dividerSoft: Color(0xFF222B3B),
    borderSubtle: Color(0xFF283449),
    cardBorder: Color(0xFF232D3F),
    textPrimary: Color(0xFFF1F5F9),
    textSecondary: Color(0xFF94A3B8),
    textOnInput: Color(0xFFCBD5E1),
    textMuted: Color(0xFF8494AA),
    inkDark: Color(0xFFF8FAFC),
    barrierScrim: Color(0xB305080F),
    accentBlue: Color(0xFF2563EB),
    accentBlueFg: Color(0xFF60A5FA),
    accentBlueLight: Color(0xFF3B82F6),
    accentBlueDark: Color(0xFF1D4ED8),
    accentOrange: Color(0xFFC94A09),
    accentOrangeLight: Color(0xFFFDBA74),
    accentOrangeDark: Color(0xFFEA580C),
    accentOrangeFg: Color(0xFFFDBA74),
    accentPurple: Color(0xFF7E3AF2),
    accentPurpleFg: Color(0xFFC4B5FD),
    accentPink: Color(0xFFCC1F68),
    accentPinkFg: Color(0xFFF9A8D4),
    accentSky: Color(0xFF0273B5),
    accentSkyFg: Color(0xFF7DD3FC),
    successBg: Color(0xFF102920),
    successFg: Color(0xFF34D399),
    warningBg: Color(0xFF2B1D0E),
    warningFg: Color(0xFFFBBF24),
    dangerBg: Color(0xFF2D141C),
    dangerFg: Color(0xFFFB7185),
    infoBg: Color(0xFF14233E),
    infoFg: Color(0xFF60A5FA),
    portalBannerBorder: Color(0xFF2C3A52),
    portalIconBg: Color(0xFF182947),
    portalIconRing: Color(0xFF2F4D82),
    portalTopBase: Color(0xFF1A3052),
    portalWashSky: Color(0xFF2A7AC0),
    portalWashPeriwinkle: Color(0xFF4F5CC7),
    portalWashApricot: Color(0xFFD97728),
    portalWashBlueGlow: Color(0xFF317EE6),
    glassHighlight: Color(0x2EFFFFFF),
    onAccentWhite: Colors.white,
    mediaPlateBg: Color(0xFFF1F5F9),
    deadlineBorderWarm: Color(0xFF6B4223),
    deadlineBorderUrgent: Color(0xFF6E2D3D),
    deadlineBorderSuccess: Color(0xFF255941),
    deadlineWashAmber: Color(0xFF6B3309),
    deadlineWashCoral: Color(0xFF6E1E34),
    deadlineWashInfo: Color(0xFF204888),
    deadlineWashSuccess: Color(0xFF15593C),
    deadlineWashMint: Color(0xFF125240),
    deadlineWarningIcon: Color(0xFFFFAA4C),
    deadlineSuccessIcon: Color(0xFF4ADE80),
    deadlineSuccessText: Color(0xFF4ADE80),
    lockCrestRing: Color(0xFF335285),
    lockCrestRingOuter: Color(0xFF283D61),
    lockCrestPlateFill: Color(0xFF1A2B4A),
    lockCrestPaperFill: Color(0xFF22314F),
    lockCrestApricotFill: Color(0xFF382619),
    lockCrestPeriwinkleFill: Color(0xFF2B386B),
    skeletonBase: Color(0xFF1E2636),
    skeletonSoft: Color(0xFF252E40),
    skeletonHighlight: Color(0xFF323E54),
    chartInactiveLine: Color(0xFF3B4861),
    tutorialScrim: Color(0xE0070B12),
    snackBarBg: Color(0xFF252F42),
    snackBarActionFg: Color(0xFF7DD3FC),
    navbarBg: Color(0xF51A2232),
    navbarBorder: Color(0xFF33425E),
    navbarActiveOrangeStart: Color(0xFFCC4805),
    navbarActiveOrangeEnd: Color(0xFFB33902),
    cardShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x47000000),
        offset: Offset(0, 8),
        blurRadius: 24,
      ),
    ],
    cardPressedShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x33000000),
        offset: Offset(0, 4),
        blurRadius: 12,
      ),
    ],
    elevatedCardShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x66000000),
        offset: Offset(0, 14),
        blurRadius: 34,
      ),
    ],
    floatingNavbarShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x66000000),
        offset: Offset(0, 12),
        blurRadius: 30,
      ),
      BoxShadow(
        color: Color(0x33000000),
        offset: Offset(0, 2),
        blurRadius: 8,
      ),
    ],
    searchBarShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x4D000000),
        offset: Offset(0, 6),
        blurRadius: 18,
        spreadRadius: -2,
      ),
    ],
    searchBarFocusedShadow: <BoxShadow>[
      BoxShadow(
        color: Color(0x3D3B82F6),
        offset: Offset(0, 0),
        blurRadius: 0,
        spreadRadius: 3,
      ),
      BoxShadow(
        color: Color(0x66000000),
        offset: Offset(0, 8),
        blurRadius: 22,
        spreadRadius: -3,
      ),
    ],
  );

  @override
  AppPalette copyWith({bool? isDark}) {
    if (isDark == null) return this;
    return isDark ? dark : light;
  }

  @override
  AppPalette lerp(ThemeExtension<AppPalette>? other, double t) {
    if (other is! AppPalette) return this;
    return AppPalette(
      isDark: t < 0.5 ? isDark : other.isDark,
      bgCanvas: Color.lerp(bgCanvas, other.bgCanvas, t)!,
      surfaceCard: Color.lerp(surfaceCard, other.surfaceCard, t)!,
      surfaceElevated: Color.lerp(surfaceElevated, other.surfaceElevated, t)!,
      surfaceCanvasButton: Color.lerp(surfaceCanvasButton, other.surfaceCanvasButton, t)!,
      surfaceInput: Color.lerp(surfaceInput, other.surfaceInput, t)!,
      searchSurfaceTop: Color.lerp(searchSurfaceTop, other.searchSurfaceTop, t)!,
      searchSurfaceBottom: Color.lerp(searchSurfaceBottom, other.searchSurfaceBottom, t)!,
      searchBorder: Color.lerp(searchBorder, other.searchBorder, t)!,
      searchBorderFocused: Color.lerp(searchBorderFocused, other.searchBorderFocused, t)!,
      trackEmpty: Color.lerp(trackEmpty, other.trackEmpty, t)!,
      progressTrack: Color.lerp(progressTrack, other.progressTrack, t)!,
      dividerSoft: Color.lerp(dividerSoft, other.dividerSoft, t)!,
      borderSubtle: Color.lerp(borderSubtle, other.borderSubtle, t)!,
      cardBorder: Color.lerp(cardBorder, other.cardBorder, t)!,
      textPrimary: Color.lerp(textPrimary, other.textPrimary, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textOnInput: Color.lerp(textOnInput, other.textOnInput, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      inkDark: Color.lerp(inkDark, other.inkDark, t)!,
      barrierScrim: Color.lerp(barrierScrim, other.barrierScrim, t)!,
      accentBlue: Color.lerp(accentBlue, other.accentBlue, t)!,
      accentBlueFg: Color.lerp(accentBlueFg, other.accentBlueFg, t)!,
      accentBlueLight: Color.lerp(accentBlueLight, other.accentBlueLight, t)!,
      accentBlueDark: Color.lerp(accentBlueDark, other.accentBlueDark, t)!,
      accentOrange: Color.lerp(accentOrange, other.accentOrange, t)!,
      accentOrangeLight: Color.lerp(accentOrangeLight, other.accentOrangeLight, t)!,
      accentOrangeDark: Color.lerp(accentOrangeDark, other.accentOrangeDark, t)!,
      accentOrangeFg: Color.lerp(accentOrangeFg, other.accentOrangeFg, t)!,
      accentPurple: Color.lerp(accentPurple, other.accentPurple, t)!,
      accentPurpleFg: Color.lerp(accentPurpleFg, other.accentPurpleFg, t)!,
      accentPink: Color.lerp(accentPink, other.accentPink, t)!,
      accentPinkFg: Color.lerp(accentPinkFg, other.accentPinkFg, t)!,
      accentSky: Color.lerp(accentSky, other.accentSky, t)!,
      accentSkyFg: Color.lerp(accentSkyFg, other.accentSkyFg, t)!,
      successBg: Color.lerp(successBg, other.successBg, t)!,
      successFg: Color.lerp(successFg, other.successFg, t)!,
      warningBg: Color.lerp(warningBg, other.warningBg, t)!,
      warningFg: Color.lerp(warningFg, other.warningFg, t)!,
      dangerBg: Color.lerp(dangerBg, other.dangerBg, t)!,
      dangerFg: Color.lerp(dangerFg, other.dangerFg, t)!,
      infoBg: Color.lerp(infoBg, other.infoBg, t)!,
      infoFg: Color.lerp(infoFg, other.infoFg, t)!,
      portalBannerBorder: Color.lerp(portalBannerBorder, other.portalBannerBorder, t)!,
      portalIconBg: Color.lerp(portalIconBg, other.portalIconBg, t)!,
      portalIconRing: Color.lerp(portalIconRing, other.portalIconRing, t)!,
      portalTopBase: Color.lerp(portalTopBase, other.portalTopBase, t)!,
      portalWashSky: Color.lerp(portalWashSky, other.portalWashSky, t)!,
      portalWashPeriwinkle: Color.lerp(portalWashPeriwinkle, other.portalWashPeriwinkle, t)!,
      portalWashApricot: Color.lerp(portalWashApricot, other.portalWashApricot, t)!,
      portalWashBlueGlow: Color.lerp(portalWashBlueGlow, other.portalWashBlueGlow, t)!,
      glassHighlight: Color.lerp(glassHighlight, other.glassHighlight, t)!,
      onAccentWhite: Color.lerp(onAccentWhite, other.onAccentWhite, t)!,
      mediaPlateBg: Color.lerp(mediaPlateBg, other.mediaPlateBg, t)!,
      deadlineBorderWarm: Color.lerp(deadlineBorderWarm, other.deadlineBorderWarm, t)!,
      deadlineBorderUrgent: Color.lerp(deadlineBorderUrgent, other.deadlineBorderUrgent, t)!,
      deadlineBorderSuccess: Color.lerp(deadlineBorderSuccess, other.deadlineBorderSuccess, t)!,
      deadlineWashAmber: Color.lerp(deadlineWashAmber, other.deadlineWashAmber, t)!,
      deadlineWashCoral: Color.lerp(deadlineWashCoral, other.deadlineWashCoral, t)!,
      deadlineWashInfo: Color.lerp(deadlineWashInfo, other.deadlineWashInfo, t)!,
      deadlineWashSuccess: Color.lerp(deadlineWashSuccess, other.deadlineWashSuccess, t)!,
      deadlineWashMint: Color.lerp(deadlineWashMint, other.deadlineWashMint, t)!,
      deadlineWarningIcon: Color.lerp(deadlineWarningIcon, other.deadlineWarningIcon, t)!,
      deadlineSuccessIcon: Color.lerp(deadlineSuccessIcon, other.deadlineSuccessIcon, t)!,
      deadlineSuccessText: Color.lerp(deadlineSuccessText, other.deadlineSuccessText, t)!,
      lockCrestRing: Color.lerp(lockCrestRing, other.lockCrestRing, t)!,
      lockCrestRingOuter: Color.lerp(lockCrestRingOuter, other.lockCrestRingOuter, t)!,
      lockCrestPlateFill: Color.lerp(lockCrestPlateFill, other.lockCrestPlateFill, t)!,
      lockCrestPaperFill: Color.lerp(lockCrestPaperFill, other.lockCrestPaperFill, t)!,
      lockCrestApricotFill: Color.lerp(lockCrestApricotFill, other.lockCrestApricotFill, t)!,
      lockCrestPeriwinkleFill: Color.lerp(lockCrestPeriwinkleFill, other.lockCrestPeriwinkleFill, t)!,
      skeletonBase: Color.lerp(skeletonBase, other.skeletonBase, t)!,
      skeletonSoft: Color.lerp(skeletonSoft, other.skeletonSoft, t)!,
      skeletonHighlight: Color.lerp(skeletonHighlight, other.skeletonHighlight, t)!,
      chartInactiveLine: Color.lerp(chartInactiveLine, other.chartInactiveLine, t)!,
      tutorialScrim: Color.lerp(tutorialScrim, other.tutorialScrim, t)!,
      snackBarBg: Color.lerp(snackBarBg, other.snackBarBg, t)!,
      snackBarActionFg: Color.lerp(snackBarActionFg, other.snackBarActionFg, t)!,
      navbarBg: Color.lerp(navbarBg, other.navbarBg, t)!,
      navbarBorder: Color.lerp(navbarBorder, other.navbarBorder, t)!,
      navbarActiveOrangeStart: Color.lerp(navbarActiveOrangeStart, other.navbarActiveOrangeStart, t)!,
      navbarActiveOrangeEnd: Color.lerp(navbarActiveOrangeEnd, other.navbarActiveOrangeEnd, t)!,
      cardShadow: BoxShadow.lerpList(cardShadow, other.cardShadow, t) ?? cardShadow,
      cardPressedShadow: BoxShadow.lerpList(cardPressedShadow, other.cardPressedShadow, t) ?? cardPressedShadow,
      elevatedCardShadow: BoxShadow.lerpList(elevatedCardShadow, other.elevatedCardShadow, t) ?? elevatedCardShadow,
      floatingNavbarShadow: BoxShadow.lerpList(floatingNavbarShadow, other.floatingNavbarShadow, t) ?? floatingNavbarShadow,
      searchBarShadow: BoxShadow.lerpList(searchBarShadow, other.searchBarShadow, t) ?? searchBarShadow,
      searchBarFocusedShadow: BoxShadow.lerpList(searchBarFocusedShadow, other.searchBarFocusedShadow, t) ?? searchBarFocusedShadow,
    );
  }
}

extension AppPaletteBuildContext on BuildContext {
  AppPalette get palette => AppPalette.of(this);
  bool get isDarkMode => Theme.of(this).brightness == Brightness.dark;
}

