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
  static ThemeData light() {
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
    );
  }
}

