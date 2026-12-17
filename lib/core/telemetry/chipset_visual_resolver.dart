import 'package:flutter/material.dart';

import '../../data/models/power_telemetry.dart';
import '../theme/app_tokens.dart';

/// Profil visual chipset perangkat:
/// - `onlineImageUrl`: PNG/WebP transparan resmi khusus model chipset perangkat
///   (diunduh 1x lalu disimpan di cache lokal perangkat agar APK tetap ringan).
/// - `assetPath`: fallback offline WebP terkompres lokal bila perangkat offline
///   atau chipset belum tersedia di katalog online.
@immutable
class ChipsetVisualProfile {
  const ChipsetVisualProfile({
    required this.familyKey,
    required this.vendorLabel,
    required this.assetPath,
    required this.auraCore,
    required this.auraHalo,
    required this.onlineCacheKey,
    this.onlineImageUrl,
    this.onlineScale = 1.0,
  });

  final String familyKey;
  final String vendorLabel;
  final String assetPath;
  final Color auraCore;
  final Color auraHalo;
  final String onlineCacheKey;
  final String? onlineImageUrl;

  /// Pengali skala untuk menyeimbangkan padding transparan pada sebagian aset
  /// resmi (mis. PNG Brand Portal MediaTek berkanvas lebar) agar ukuran fisik
  /// chip yang terlihat di pusat aura konsisten antar vendor.
  final double onlineScale;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ChipsetVisualProfile &&
          familyKey == other.familyKey &&
          onlineCacheKey == other.onlineCacheKey &&
          onlineImageUrl == other.onlineImageUrl;

  @override
  int get hashCode => Object.hash(familyKey, onlineCacheKey, onlineImageUrl);
}

/// Memetakan identitas SoC Android (`Build.SOC_MANUFACTURER`, `SOC_MODEL`,
/// `chipsetName`, `boardPlatform`) ke aset resmi online (transparan, khusus
/// seri SoC perangkat) + fallback WebP offline + aura cahaya khas vendor.
abstract final class ChipsetVisualResolver {
  static const String _dir = 'assets/images/chipsets';

  static const String _mtkDimBase =
      'https://www.mediatek.com/hs-fs/hubfs/Mediatek_Corporate_Assets_June2025/Brand_Logos_Chips_june2025/CHIPS%20IMAGE/DIMENSITY%20PNG';
  static const String _mtkCorpBase =
      'https://www.mediatek.com/hs-fs/hubfs/Mediatek_Corporate_Assets_June2025/Brand_Logos_Chips_june2025/CHIPS%20IMAGE/CORPORATE%20MASTER%20PNG';
  static const String _mtkProdBase =
      'https://www.mediatek.com/hs-fs/hubfs/MediaTek%20Assets/Images/ChipSets';
  static const String _qcmScene7Base =
      'https://s7d1.scene7.com/is/image/dmqualcommprod';
  static const String _samsungExynosUrl =
      'https://image.semiconductor.samsung.com/image/samsung/p6/semiconductor/products/mobile-processor/5-exynos-brand-chip-front@2x.png';
  static const String _googleTensorUrl =
      'https://upload.wikimedia.org/wikipedia/commons/thumb/7/7b/Representaci%C3%B3n_vectorial_referencial_del_chip_google_tensor.svg/500px-Representaci%C3%B3n_vectorial_referencial_del_chip_google_tensor.svg.png';

  static const ChipsetVisualProfile mediaTek = ChipsetVisualProfile(
    familyKey: 'mediatek',
    vendorLabel: 'MediaTek',
    assetPath: '$_dir/chip_mediatek.webp',
    auraCore: AppColors.chipAuraMediaTekCore,
    auraHalo: AppColors.chipAuraMediaTekHalo,
    onlineCacheKey: 'mtk_master',
    onlineImageUrl:
        '$_mtkCorpBase/MediaTek_MasterBrand_EN_Transparent_Front_0923.png?width=420',
    onlineScale: 1.55,
  );

  static const ChipsetVisualProfile qualcomm = ChipsetVisualProfile(
    familyKey: 'qualcomm',
    vendorLabel: 'Qualcomm Snapdragon',
    assetPath: '$_dir/chip_qualcomm.webp',
    auraCore: AppColors.chipAuraQualcommCore,
    auraHalo: AppColors.chipAuraQualcommHalo,
    onlineCacheKey: 'qcm_snapdragon_chip',
    onlineImageUrl: '$_qcmScene7Base/snapdragon-chip?fmt=webp-alpha&qlt=85&wid=420',
    onlineScale: 1.15,
  );

  static const ChipsetVisualProfile samsung = ChipsetVisualProfile(
    familyKey: 'samsung',
    vendorLabel: 'Samsung Exynos',
    assetPath: '$_dir/chip_samsung.webp',
    auraCore: AppColors.chipAuraSamsungCore,
    auraHalo: AppColors.chipAuraSamsungHalo,
    onlineCacheKey: 'sam_exynos_front',
    onlineImageUrl: _samsungExynosUrl,
    onlineScale: 1.0,
  );

  static const ChipsetVisualProfile google = ChipsetVisualProfile(
    familyKey: 'google',
    vendorLabel: 'Google Tensor',
    assetPath: '$_dir/chip_google.webp',
    auraCore: AppColors.chipAuraGoogleCore,
    auraHalo: AppColors.chipAuraGoogleHalo,
    onlineCacheKey: 'google_tensor_chip',
    onlineImageUrl: _googleTensorUrl,
    onlineScale: 1.0,
  );

  static const ChipsetVisualProfile unisoc = ChipsetVisualProfile(
    familyKey: 'unisoc',
    vendorLabel: 'Unisoc',
    assetPath: '$_dir/chip_unisoc.webp',
    auraCore: AppColors.chipAuraUnisocCore,
    auraHalo: AppColors.chipAuraUnisocHalo,
    onlineCacheKey: 'unisoc_offline',
  );

  static const ChipsetVisualProfile hiSilicon = ChipsetVisualProfile(
    familyKey: 'hisilicon',
    vendorLabel: 'HiSilicon Kirin',
    assetPath: '$_dir/chip_hisilicon.webp',
    auraCore: AppColors.chipAuraHiSiliconCore,
    auraHalo: AppColors.chipAuraHiSiliconHalo,
    onlineCacheKey: 'hisilicon_offline',
  );

  static const ChipsetVisualProfile apple = ChipsetVisualProfile(
    familyKey: 'apple',
    vendorLabel: 'Apple Silicon',
    assetPath: '$_dir/chip_generic.webp',
    auraCore: AppColors.chipAuraAppleCore,
    auraHalo: AppColors.chipAuraAppleHalo,
    onlineCacheKey: 'apple_silicon_vector',
  );

  static const ChipsetVisualProfile generic = ChipsetVisualProfile(
    familyKey: 'generic',
    vendorLabel: 'Mobile SoC',
    assetPath: '$_dir/chip_generic.webp',
    auraCore: AppColors.chipAuraGenericCore,
    auraHalo: AppColors.chipAuraGenericHalo,
    onlineCacheKey: 'generic_offline',
  );

  /// Metadata hasil resolusi chipset iPhone / Apple Silicon (siap lintas platform).
  static AppleChipSpec? resolveAppleChip(PowerSnapshot? snapshot) {
    if (snapshot == null) return null;
    return resolveAppleChipFromMetadata(
      deviceModel: snapshot.deviceModel,
      manufacturer: snapshot.chipsetManufacturer,
      chipsetName: snapshot.chipsetName,
      chipsetModel: snapshot.chipsetModel,
      boardPlatform: snapshot.boardPlatform,
    );
  }

  /// Mengenali chipset iPhone/Apple Silicon dari `hw.machine` (mis. `iPhone16,1`,
  /// `iPhone17,3`), kode SoC Apple (`T8101`..`T8160`), maupun nama seri `A12`..`A20`
  /// dan `M1`..`M4`.
  static AppleChipSpec? resolveAppleChipFromMetadata({
    String? deviceModel,
    String? manufacturer,
    String? chipsetName,
    String? chipsetModel,
    String? boardPlatform,
  }) {
    final manufUp = (manufacturer ?? '').toUpperCase();
    final isExplicitAndroidVendor = manufUp.contains('MEDIATEK') ||
        manufUp.contains('QUALCOMM') ||
        manufUp.contains('QTI') ||
        manufUp.contains('SAMSUNG') ||
        manufUp.contains('GOOGLE') ||
        manufUp.contains('UNISOC') ||
        manufUp.contains('HISILICON');
    if (isExplicitAndroidVendor) return null;

    final fields = <String>[
      deviceModel ?? '',
      manufacturer ?? '',
      chipsetName ?? '',
      chipsetModel ?? '',
      boardPlatform ?? '',
    ];
    final joined = fields.join(' ');
    final up = joined.toUpperCase();

    // 1. Identifikasi presisi lewat hw.machine (iPhoneXX,Y).
    final machineMatch = RegExp(r'\bIPHONE(\d+),(\d+)\b').firstMatch(up);
    if (machineMatch != null) {
      final major = int.tryParse(machineMatch.group(1)!) ?? 0;
      final minor = int.tryParse(machineMatch.group(2)!) ?? 0;
      return _appleSpecFromIphoneMachine(major, minor);
    }

    // 2. Identifikasi lewat kode part Apple Silicon (T8020..T8160) dengan batas kata ketat
    //    agar tidak bertabrakan dengan kode Android seperti SM-T8130 atau MT8130.
    for (final entry in _applePartCodeMap.entries) {
      final codePattern =
          RegExp('(?<![A-Z0-9-])${entry.key}(?![A-Z0-9])');
      if (codePattern.hasMatch(up)) return entry.value;
    }

    // 3. Identifikasi lewat nama seri (Apple A14..A20 Pro / M1..M4).
    final isAppleHint = up.contains('APPLE') ||
        up.contains('IPHONE') ||
        up.contains('IPAD') ||
        up.contains('BIONIC');
    if (isAppleHint) {
      final aMatch = RegExp(r'\bA(1[2-9]|20)\s*(PRO|BIONIC)?\b').firstMatch(up);
      if (aMatch != null) {
        final gen = aMatch.group(1)!;
        final suffix = (aMatch.group(2) ?? '').trim();
        final key = suffix == 'PRO' ? 'A${gen}PRO' : 'A$gen';
        if (_appleSeriesMap.containsKey(key)) return _appleSeriesMap[key]!;
        if (_appleSeriesMap.containsKey('A$gen')) return _appleSeriesMap['A$gen']!;
      }
      final mMatch = RegExp(r'\bM([1-5])\s*(PRO|MAX|ULTRA)?\b').firstMatch(up);
      if (mMatch != null) {
        final gen = mMatch.group(1)!;
        final tier = (mMatch.group(2) ?? '').trim();
        final tierTitle = switch (tier) {
          'PRO' => 'Pro',
          'MAX' => 'Max',
          'ULTRA' => 'Ultra',
          _ => '',
        };
        final label = tierTitle.isEmpty ? 'Apple M$gen' : 'Apple M$gen $tierTitle';
        final shortBadge = tier.isEmpty ? 'M$gen' : 'M$gen $tier';
        return AppleChipSpec(
          chipName: label,
          shortBadge: shortBadge,
          socCode: 'Apple M$gen',
          cpuCores: tier == 'MAX' || tier == 'ULTRA' ? 14 : (tier == 'PRO' ? 12 : 8),
          abi: 'arm64e',
          defaultRamMb: tier == 'MAX' || tier == 'ULTRA' ? 36864 : 16384,
        );
      }
      return const AppleChipSpec(
        chipName: 'Apple Silicon',
        shortBadge: 'APPLE',
        socCode: 'Apple ARM64',
        cpuCores: 6,
        abi: 'arm64e',
        defaultRamMb: 6144,
      );
    }

    return null;
  }

  static AppleChipSpec _appleSpecFromIphoneMachine(int major, int minor) {
    final marketing = _iphoneMarketingNames['$major,$minor'];
    AppleChipSpec base;
    if (major >= 19) {
      base = _appleSeriesMap['A20PRO']!;
    } else if (major == 18) {
      base = (minor == 1 || minor == 2 || minor == 4)
          ? _appleSeriesMap['A19PRO']!
          : _appleSeriesMap['A19']!;
    } else if (major == 17) {
      base = (minor == 1 || minor == 2)
          ? _appleSeriesMap['A18PRO']!
          : _appleSeriesMap['A18']!;
    } else if (major == 16) {
      base = _appleSeriesMap['A17PRO']!;
    } else if (major == 15) {
      base = _appleSeriesMap['A16']!;
    } else if (major == 14) {
      base = _appleSeriesMap['A15']!;
    } else if (major == 13) {
      base = _appleSeriesMap['A14']!;
    } else if (major == 12) {
      base = _appleSeriesMap['A13']!;
    } else if (major == 11) {
      base = _appleSeriesMap['A12']!;
    } else {
      base = const AppleChipSpec(
        chipName: 'Apple Silicon',
        shortBadge: 'APPLE',
        socCode: 'Apple ARM64',
        cpuCores: 6,
        abi: 'arm64e',
        defaultRamMb: 4096,
      );
    }
    if (marketing == null) return base;
    return base.withMarketingModel(marketing);
  }

  static const Map<String, String> _iphoneMarketingNames = <String, String>{
    '11,2': 'iPhone XS',
    '11,4': 'iPhone XS Max',
    '11,6': 'iPhone XS Max',
    '11,8': 'iPhone XR',
    '12,1': 'iPhone 11',
    '12,3': 'iPhone 11 Pro',
    '12,5': 'iPhone 11 Pro Max',
    '12,8': 'iPhone SE (2nd gen)',
    '13,1': 'iPhone 12 mini',
    '13,2': 'iPhone 12',
    '13,3': 'iPhone 12 Pro',
    '13,4': 'iPhone 12 Pro Max',
    '14,2': 'iPhone 13 Pro',
    '14,3': 'iPhone 13 Pro Max',
    '14,4': 'iPhone 13 mini',
    '14,5': 'iPhone 13',
    '14,6': 'iPhone SE (3rd gen)',
    '14,7': 'iPhone 14',
    '14,8': 'iPhone 14 Plus',
    '15,2': 'iPhone 14 Pro',
    '15,3': 'iPhone 14 Pro Max',
    '15,4': 'iPhone 15',
    '15,5': 'iPhone 15 Plus',
    '16,1': 'iPhone 15 Pro',
    '16,2': 'iPhone 15 Pro Max',
    '17,1': 'iPhone 16 Pro',
    '17,2': 'iPhone 16 Pro Max',
    '17,3': 'iPhone 16',
    '17,4': 'iPhone 16 Plus',
    '17,5': 'iPhone 16e',
    '18,1': 'iPhone 17 Pro',
    '18,2': 'iPhone 17 Pro Max',
    '18,3': 'iPhone 17',
    '18,4': 'iPhone Air',
  };

  static const Map<String, AppleChipSpec> _appleSeriesMap =
      <String, AppleChipSpec>{
    'A12': AppleChipSpec(
      chipName: 'Apple A12 Bionic',
      shortBadge: 'A12',
      socCode: 'T8020',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 4096,
    ),
    'A13': AppleChipSpec(
      chipName: 'Apple A13 Bionic',
      shortBadge: 'A13',
      socCode: 'T8030',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 4096,
    ),
    'A14': AppleChipSpec(
      chipName: 'Apple A14 Bionic',
      shortBadge: 'A14',
      socCode: 'T8101',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 4096,
    ),
    'A15': AppleChipSpec(
      chipName: 'Apple A15 Bionic',
      shortBadge: 'A15',
      socCode: 'T8110',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 6144,
    ),
    'A16': AppleChipSpec(
      chipName: 'Apple A16 Bionic',
      shortBadge: 'A16',
      socCode: 'T8120',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 6144,
    ),
    'A17PRO': AppleChipSpec(
      chipName: 'Apple A17 Pro',
      shortBadge: 'A17 PRO',
      socCode: 'T8130',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 8192,
    ),
    'A18': AppleChipSpec(
      chipName: 'Apple A18',
      shortBadge: 'A18',
      socCode: 'T8140',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 8192,
    ),
    'A18PRO': AppleChipSpec(
      chipName: 'Apple A18 Pro',
      shortBadge: 'A18 PRO',
      socCode: 'T8140P',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 8192,
    ),
    'A19': AppleChipSpec(
      chipName: 'Apple A19',
      shortBadge: 'A19',
      socCode: 'T8150',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 8192,
    ),
    'A19PRO': AppleChipSpec(
      chipName: 'Apple A19 Pro',
      shortBadge: 'A19 PRO',
      socCode: 'T8150P',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 12288,
    ),
    'A20PRO': AppleChipSpec(
      chipName: 'Apple A20 Pro',
      shortBadge: 'A20 PRO',
      socCode: 'T8160',
      cpuCores: 6,
      abi: 'arm64e',
      defaultRamMb: 12288,
    ),
  };

  static final Map<String, AppleChipSpec> _applePartCodeMap =
      <String, AppleChipSpec>{
    'T8020': _appleSeriesMap['A12']!,
    'T8030': _appleSeriesMap['A13']!,
    'T8101': _appleSeriesMap['A14']!,
    'T8110': _appleSeriesMap['A15']!,
    'T8120': _appleSeriesMap['A16']!,
    'T8130': _appleSeriesMap['A17PRO']!,
    'T8140P': _appleSeriesMap['A18PRO']!,
    'T8140': _appleSeriesMap['A18']!,
    'T8150P': _appleSeriesMap['A19PRO']!,
    'T8150': _appleSeriesMap['A19']!,
    'T8160': _appleSeriesMap['A20PRO']!,
  };

  static ChipsetVisualProfile resolve(PowerSnapshot? snapshot) {
    if (snapshot == null) return generic;
    return resolveFromMetadata(
      deviceModel: snapshot.deviceModel,
      manufacturer: snapshot.chipsetManufacturer,
      chipsetName: snapshot.chipsetName,
      chipsetModel: snapshot.chipsetModel,
      boardPlatform: snapshot.boardPlatform,
    );
  }

  static ChipsetVisualProfile resolveFromMetadata({
    String? deviceModel,
    String? manufacturer,
    String? chipsetName,
    String? chipsetModel,
    String? boardPlatform,
  }) {
    final appleSpec = resolveAppleChipFromMetadata(
      deviceModel: deviceModel,
      manufacturer: manufacturer,
      chipsetName: chipsetName,
      chipsetModel: chipsetModel,
      boardPlatform: boardPlatform,
    );
    if (appleSpec != null) return apple;

    // Jangan masukkan deviceModel ke pencarian Android agar OEM seperti
    // Samsung+Unisoc atau Google Pixel+Snapdragon tidak salah vendor.
    final combined = <String>[
      manufacturer ?? '',
      chipsetName ?? '',
      chipsetModel ?? '',
      boardPlatform ?? '',
    ].join(' ').toUpperCase();

    if (combined.contains('MEDIATEK') ||
        combined.contains('DIMENSITY') ||
        combined.contains('HELIO') ||
        RegExp(r'\bMT\d{4}').hasMatch(combined)) {
      return _resolveMediaTek(combined);
    }
    if (combined.contains('QUALCOMM') ||
        combined.contains('SNAPDRAGON') ||
        combined.contains('QTI') ||
        RegExp(r'\b(SM|SDM|MSM|QCM)\d{3,4}').hasMatch(combined)) {
      return _resolveQualcomm(combined);
    }
    if (combined.contains('SAMSUNG') ||
        combined.contains('EXYNOS') ||
        RegExp(r'\bS5E\d{3,4}').hasMatch(combined)) {
      return samsung;
    }
    if (combined.contains('GOOGLE') ||
        combined.contains('TENSOR') ||
        RegExp(r'\bGS\d{3}').hasMatch(combined)) {
      return google;
    }
    if (combined.contains('UNISOC') ||
        combined.contains('SPREADTRUM') ||
        combined.contains('TIGER') ||
        RegExp(r'\b(UMS|SC)\d{3,4}').hasMatch(combined)) {
      return unisoc;
    }
    if (combined.contains('HISILICON') ||
        combined.contains('KIRIN') ||
        RegExp(r'\bHI\d{4}').hasMatch(combined)) {
      return hiSilicon;
    }
    return generic;
  }

  static ChipsetVisualProfile _resolveMediaTek(String up) {
    ChipsetVisualProfile build(String key, String url, {double scale = 1.55}) {
      return ChipsetVisualProfile(
        familyKey: 'mediatek',
        vendorLabel: 'MediaTek',
        assetPath: '$_dir/chip_mediatek.webp',
        auraCore: AppColors.chipAuraMediaTekCore,
        auraHalo: AppColors.chipAuraMediaTekHalo,
        onlineCacheKey: key,
        onlineImageUrl: url,
        onlineScale: scale,
      );
    }

    // Dimensity (resmi dari mediatek.com/brand-logos-chips & halaman produk)
    if (up.contains('9400+')) {
      return build('mtk_d9400_plus', '$_mtkDimBase/Dimensity_9400+_EN_Transparent_Front_0125.png?width=420');
    }
    if (up.contains('9400') || up.contains('MT6991')) {
      return build('mtk_d9400', '$_mtkDimBase/Dimensity_9400_EN_Transparent_Front_0924-1.png?width=420');
    }
    if (up.contains('9300+')) {
      return build('mtk_d9300_plus', '$_mtkDimBase/Dimensity_9300+_EN_Transparent_Front_0224.png?width=420');
    }
    if (up.contains('9300') || up.contains('MT6989')) {
      return build('mtk_d9300', '$_mtkDimBase/Dimensity_9300_EN_Transparent_Front_0823.png?width=420');
    }
    if (up.contains('9200+')) {
      return build('mtk_d9200_plus', '$_mtkDimBase/MediaTek_Dimensity_9200_Plus_Chip_Front_Transparent_EN_0223.png?width=420');
    }
    if (up.contains('9200') || up.contains('MT6985')) {
      return build('mtk_d9200', '$_mtkDimBase/Dimensity%209200%20Chip_Front_Transparent%200922.png?width=420');
    }
    if (up.contains('9000') || up.contains('MT6983')) {
      return build('mtk_d9000', '$_mtkDimBase/Dimensity-9000_Front.png?width=420');
    }
    if (up.contains('8450')) {
      return build('mtk_d8450', '$_mtkDimBase/MediaTek_Dimensity_8450_EN_Transparent_Front_0425.png?width=420');
    }
    if (up.contains('8350')) {
      return build('mtk_d8350', '$_mtkDimBase/MediaTek_Dimensity_8350_EN_Transparent_Front_0924.png?width=420');
    }
    if (up.contains('8300') || up.contains('MT6897')) {
      return build('mtk_d8300', '$_mtkDimBase/Dimensity_8300_EN_Transparent_Front_0823.png?width=420');
    }
    if (up.contains('8250')) {
      return build('mtk_d8250', '$_mtkDimBase/MediaTek_Dimensity_8250_EN_Transparent_Front_0324.png?width=420');
    }
    if (up.contains('8200') || up.contains('MT6895')) {
      return build('mtk_d8200', '$_mtkDimBase/MediaTek_Dimensity_8200_EN_Origami_Front%200922.png?width=420');
    }
    if (up.contains('8100')) {
      return build('mtk_d8100', '$_mtkProdBase/Dimensity_8100%20chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('7400')) {
      return build('mtk_d7400', '$_mtkDimBase/MediaTek_Dimensity_7400_EN_Transparent_Front_0225.png?width=420');
    }
    if (up.contains('7350')) {
      return build('mtk_d7350', '$_mtkDimBase/MediaTek_Dimensity_7350_EN_Transparent_Front_0624.png?width=420');
    }
    if (up.contains('7300') || up.contains('MT6878')) {
      return build('mtk_d7300', '$_mtkDimBase/MediaTek_Dimensity_7300_EN_Transparent_Front_0324.png?width=420');
    }
    if (up.contains('7200') || up.contains('MT6886')) {
      return build('mtk_d7200', '$_mtkProdBase/Dimensity_7200%20chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('7060')) {
      return build('mtk_d7060', '$_mtkDimBase/MediaTek_Dimensity_7060_EN_Transparent_Front_0225.png?width=420');
    }
    if (up.contains('7050') || up.contains('MT6877')) {
      return build('mtk_d7050', '$_mtkProdBase/Dimensity_7050%20chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('7025')) {
      return build('mtk_d7025', '$_mtkDimBase/MediaTek_Dimensity_7025_EN_Transparent_Front_0124.png?width=420');
    }
    if (up.contains('7020') || up.contains('MT6855')) {
      return build('mtk_d7020', '$_mtkProdBase/Dimensity_7020%20chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('6400')) {
      return build('mtk_d6400', '$_mtkDimBase/MediaTek_Dimensity_6400_EN_Transparent_Front_0125.png?width=420');
    }
    if (up.contains('6300') || up.contains('MT6835')) {
      return build('mtk_d6300', '$_mtkProdBase/Dimensity_6300%20chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('6020') || up.contains('MT6833')) {
      return build('mtk_d6020', '$_mtkProdBase/Dimensity_6020%20chipset.png?width=420', scale: 1.32);
    }

    // Helio
    if (up.contains('G100')) {
      return build('mtk_helio_g100', '$_mtkProdBase/Mediatek%20Helio%20G100%20Chipset.png?width=420', scale: 1.32);
    }
    if (up.contains('G99') || up.contains('MT6789')) {
      return build('mtk_helio_g99', '$_mtkProdBase/Helio-G99.png?width=420', scale: 1.32);
    }
    if (up.contains('G96') || up.contains('MT6781')) {
      return build('mtk_helio_g96', '$_mtkProdBase/Helio-G96.png?width=420', scale: 1.32);
    }
    if (up.contains('G95') || up.contains('MT6785')) {
      return build('mtk_helio_g95', '$_mtkProdBase/Helio-G95.png?width=420', scale: 1.32);
    }
    if (up.contains('G88')) {
      return build('mtk_helio_g88', '$_mtkProdBase/Helio-G88.png?width=420', scale: 1.32);
    }
    if (up.contains('G85') || up.contains('MT6769')) {
      return build('mtk_helio_g85', '$_mtkProdBase/Helio-G85.png?width=420', scale: 1.32);
    }
    if (up.contains('G80') || up.contains('MT6768')) {
      return build('mtk_helio_g80', '$_mtkProdBase/Helio-G80.png?width=420', scale: 1.32);
    }
    if (up.contains('G36')) {
      return build('mtk_helio_g36', '$_mtkProdBase/Helio-G36.png?width=420', scale: 1.32);
    }

    if (up.contains('DIMENSITY')) {
      return build(
        'mtk_dimensity_master',
        '$_mtkDimBase/MASTER/MediaTek_MASTER_Dimensity_Front_0923.png?width=420',
      );
    }
    return mediaTek;
  }

  static ChipsetVisualProfile _resolveQualcomm(String up) {
    ChipsetVisualProfile build(String key, String slug, {double scale = 1.0}) {
      return ChipsetVisualProfile(
        familyKey: 'qualcomm',
        vendorLabel: 'Qualcomm Snapdragon',
        assetPath: '$_dir/chip_qualcomm.webp',
        auraCore: AppColors.chipAuraQualcommCore,
        auraHalo: AppColors.chipAuraQualcommHalo,
        onlineCacheKey: key,
        onlineImageUrl: '$_qcmScene7Base/$slug?fmt=webp-alpha&qlt=85&wid=420',
        onlineScale: scale,
      );
    }

    if (up.contains('8 ELITE') || up.contains('SM8750')) {
      return build('qcm_8_elite', 'badge-8-elite-smaller-shadow', scale: 1.0);
    }
    if (up.contains('8S GEN 4')) {
      return build('qcm_8s_gen4', 'Snapdragon-8s-Gen-4', scale: 1.0);
    }
    if (up.contains('8S GEN 3') || up.contains('SM8635')) {
      return build('qcm_8s_gen3', '8s-gen-3-smaller-shadow', scale: 1.0);
    }
    if (up.contains('8 GEN 3') || up.contains('SM8650')) {
      return build('qcm_8_gen3', 'snapdragon-8-gen-3', scale: 1.5);
    }
    if (up.contains('7 GEN 4')) {
      return build('qcm_7_gen4', 'Snapdragon-7-Gen-4', scale: 1.0);
    }
    if (up.contains('4 GEN 2')) {
      return build('qcm_4_gen2', 'snapdragon-4-gen-2', scale: 1.2);
    }
    return qualcomm;
  }
}

/// Spesifikasi terstruktur untuk chipset iPhone / Apple Silicon.
@immutable
class AppleChipSpec {
  const AppleChipSpec({
    required this.chipName,
    required this.shortBadge,
    required this.socCode,
    required this.cpuCores,
    required this.abi,
    required this.defaultRamMb,
    this.marketingModel,
  });

  final String chipName;
  final String shortBadge;
  final String socCode;
  final int cpuCores;
  final String abi;
  final int defaultRamMb;
  final String? marketingModel;

  AppleChipSpec withMarketingModel(String model) => AppleChipSpec(
        chipName: chipName,
        shortBadge: shortBadge,
        socCode: socCode,
        cpuCores: cpuCores,
        abi: abi,
        defaultRamMb: defaultRamMb,
        marketingModel: model,
      );
}
