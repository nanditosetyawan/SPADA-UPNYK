/// Menghilangkan duplikasi nama bawaan akun SPADA UPNYK secara aman.
///
/// Secara default, impor akun SPADA sering mengisi kolom nama depan dan nama
/// belakang dengan nama lengkap identik sehingga tampil ganda seperti:
/// - `"Andi Joko Andi Joko"` -> `"Andi Joko"`
/// - `"ABELYO GIDHEONI GINTING M ABELYO GIDHEONI GINTING M"` -> `"ABELYO GIDHEONI GINTING M"`
/// - `"Juwairiah Juwairiah"` -> `"Juwairiah"`
///
/// Pengaman ketat: hanya menyingkat apabila jumlah kata genap dan seluruh
/// separuh pertama persis sama (case-insensitive) dengan separuh kedua. Nama
/// yang sudah diperbaiki pemilik akun (mis. `"Luri Ayudia Anjani"`,
/// `"DIMAS FEBRYANSYAH AL GHIFFARY"`, `"Dr. Budi Santoso, S.Kom."`) tidak
/// disentuh sama sekali.
String deduplicateSpadaDisplayName(String raw) {
  final normalized = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (normalized.isEmpty) return '';
  final tokens = normalized.split(' ');
  if (tokens.length < 2 || tokens.length.isOdd) {
    return normalized;
  }
  final half = tokens.length ~/ 2;
  for (var i = 0; i < half; i++) {
    if (tokens[i].toLowerCase() != tokens[i + half].toLowerCase()) {
      return normalized;
    }
  }
  final firstHalf = tokens.sublist(0, half).join(' ');
  final secondHalf = tokens.sublist(half).join(' ');
  // Jika separuh pertama seluruhnya huruf kapital sementara separuh kedua
  // memiliki format huruf campuran yang lebih rapi, pilih yang lebih rapi.
  if (firstHalf == firstHalf.toUpperCase() &&
      secondHalf != secondHalf.toUpperCase()) {
    return secondHalf;
  }
  return firstHalf;
}

/// Kategori warna status akses terakhir partisipan pada mata kuliah:
/// - [recent]: <= 24 jam (hijau)
/// - [moderate]: > 24 jam s.d. 14 hari (merah)
/// - [stale]: > 14 hari atau belum pernah akses (abu-abu)
enum ParticipantActivityRecency {
  recent,
  moderate,
  stale,
}

/// Satu peserta (dosen atau mahasiswa) pada halaman Partisipan SPADA
/// (`/user/index.php?id=<courseId>`).
class CourseParticipant {
  const CourseParticipant({
    required this.rawName,
    required this.displayName,
    this.userId,
    this.profileUrl,
    this.avatarUrl,
    this.roles = const <String>[],
    this.groups = const <String>[],
    this.lastAccess = '',
  });

  final int? userId;
  final String rawName;
  final String displayName;
  final String? profileUrl;

  /// URL foto profil kustom pengguna (`pluginfile.php/.../user/icon/...`),
  /// atau `null` bila pengguna masih memakai avatar bawaan SPADA.
  final String? avatarUrl;
  final List<String> roles;
  final List<String> groups;
  final String lastAccess;

  bool get hasCustomAvatar => avatarUrl != null && avatarUrl!.trim().isNotEmpty;

  /// URL foto beresolusi penuh (`/f3`, 512px) untuk pratinjau lightbox agar
  /// foto yang diperbesar tetap tajam saat diketuk.
  String? get fullResAvatarUrl {
    final url = avatarUrl?.trim();
    if (url == null || url.isEmpty) return null;
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final lower = uri.path.toLowerCase();
    if (lower.contains('/user/icon/') &&
        (lower.endsWith('/f1') || lower.endsWith('/f2'))) {
      final upgradedPath =
          '${uri.path.substring(0, uri.path.length - 1)}3';
      return uri.replace(path: upgradedPath).toString();
    }
    return url;
  }

  /// Klasifikasi kebaruan akses terakhir untuk pewarnaan status riwayat aktif.
  ParticipantActivityRecency get activityRecency =>
      classifyLastAccessRecency(lastAccess);

  static ParticipantActivityRecency classifyLastAccessRecency(String raw) {
    final trimmed = raw.trim().toLowerCase();
    if (trimmed.isEmpty ||
        trimmed == 'never' ||
        trimmed == 'tidak pernah' ||
        trimmed == '-') {
      return ParticipantActivityRecency.stale;
    }
    if (trimmed == 'now' || trimmed == 'sekarang' || trimmed == 'baru saja') {
      return ParticipantActivityRecency.recent;
    }

    var totalHours = 0.0;
    var matchedAny = false;
    final matches = RegExp(
      r'(\d+)\s*(years?|tahun|months?|bulan|weeks?|minggu|days?|hari|hours?|jam|mins?|minutes?|menit|secs?|seconds?|detik)\b',
      caseSensitive: false,
    ).allMatches(trimmed);

    for (final m in matches) {
      final value = int.tryParse(m.group(1) ?? '');
      final unit = (m.group(2) ?? '').toLowerCase();
      if (value == null) continue;
      matchedAny = true;
      if (unit.startsWith('year') || unit == 'tahun') {
        totalHours += value * 365 * 24;
      } else if (unit.startsWith('month') || unit == 'bulan') {
        totalHours += value * 30 * 24;
      } else if (unit.startsWith('week') || unit == 'minggu') {
        totalHours += value * 7 * 24;
      } else if (unit.startsWith('day') || unit == 'hari') {
        totalHours += value * 24;
      } else if (unit.startsWith('hour') || unit == 'jam') {
        totalHours += value;
      } else if (unit.startsWith('min') || unit == 'menit') {
        totalHours += value / 60.0;
      } else if (unit.startsWith('sec') || unit == 'detik') {
        totalHours += value / 3600.0;
      }
    }

    if (!matchedAny) {
      return ParticipantActivityRecency.stale;
    }
    if (totalHours <= 24.0) {
      return ParticipantActivityRecency.recent;
    }
    if (totalHours <= 14 * 24.0) {
      return ParticipantActivityRecency.moderate;
    }
    return ParticipantActivityRecency.stale;
  }

  bool get isTeacher {
    for (final role in roles) {
      final lower = role.toLowerCase();
      if (lower.contains('teacher') ||
          lower.contains('dosen') ||
          lower.contains('pengajar') ||
          lower.contains('instructor') ||
          lower.contains('manager') ||
          lower.contains('admin')) {
        return true;
      }
    }
    return false;
  }

  String get roleLabel {
    if (roles.isEmpty) return 'Peserta';
    return roles.map(_localizeRole).join(', ');
  }

  String get groupLabel => groups.isEmpty ? 'Tanpa grup' : groups.join(', ');

  String get lastAccessLabel => _localizeLastAccess(lastAccess);

  /// Inisial 1-2 huruf untuk avatar kosong tanpa foto profil.
  String get initials {
    final cleaned = displayName
        .replaceAll(
          RegExp(
            r'\b(prof|dr|drs|dra|ir|h|hj|s\.kom|m\.kom|m\.t|s\.t|ph\.d)\b\.?',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[^A-Za-z\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) {
      return displayName.isNotEmpty ? displayName[0].toUpperCase() : '?';
    }
    final parts = cleaned.split(' ');
    if (parts.length == 1) {
      return parts.first[0].toUpperCase();
    }
    return '${parts.first[0]}${parts[1][0]}'.toUpperCase();
  }

  static String _localizeRole(String raw) {
    final lower = raw.trim().toLowerCase();
    switch (lower) {
      case 'student':
        return 'Mahasiswa';
      case 'teacher':
      case 'editingteacher':
        return 'Dosen';
      case 'non-editing teacher':
        return 'Dosen Pengajar';
      case 'manager':
        return 'Pengelola';
      default:
        return raw.trim();
    }
  }

  static String _localizeLastAccess(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return 'Belum tercatat';
    final lower = trimmed.toLowerCase();
    if (lower == 'never' || lower == 'tidak pernah') {
      return 'Belum pernah akses';
    }
    if (lower == 'now' || lower == 'sekarang') {
      return 'Baru saja';
    }
    final localized = trimmed
        .replaceAll(RegExp(r'\byears?\b', caseSensitive: false), 'tahun')
        .replaceAll(RegExp(r'\bmonths?\b', caseSensitive: false), 'bulan')
        .replaceAll(RegExp(r'\bweeks?\b', caseSensitive: false), 'minggu')
        .replaceAll(RegExp(r'\bdays?\b', caseSensitive: false), 'hari')
        .replaceAll(RegExp(r'\bhours?\b', caseSensitive: false), 'jam')
        .replaceAll(RegExp(r'\bmins?\b', caseSensitive: false), 'menit')
        .replaceAll(RegExp(r'\bminutes?\b', caseSensitive: false), 'menit')
        .replaceAll(RegExp(r'\bsecs?\b', caseSensitive: false), 'detik')
        .replaceAll(RegExp(r'\bseconds?\b', caseSensitive: false), 'detik');
    if (localized.toLowerCase().contains('lalu') ||
        localized.toLowerCase().contains('ago')) {
      return localized.replaceAll(RegExp(r'\bago\b', caseSensitive: false), 'lalu');
    }
    return '$localized lalu';
  }
}

/// Laporan daftar partisipan satu mata kuliah dari SPADA.
class CourseParticipantsReport {
  const CourseParticipantsReport({
    required this.courseId,
    required this.courseName,
    required this.participants,
    required this.totalFound,
    required this.fetchedAt,
  });

  final int courseId;
  final String courseName;
  final List<CourseParticipant> participants;
  final int totalFound;
  final int fetchedAt;

  int get teacherCount => participants.where((p) => p.isTeacher).length;
  int get studentCount => participants.where((p) => !p.isTeacher).length;
}

/// Hasil pemuatan daftar partisipan mata kuliah dari SPADA secara on-demand.
class CourseParticipantsFetchResult {
  const CourseParticipantsFetchResult({
    required this.ok,
    this.authExpired = false,
    this.report,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final CourseParticipantsReport? report;
  final String? errorMessage;
}
