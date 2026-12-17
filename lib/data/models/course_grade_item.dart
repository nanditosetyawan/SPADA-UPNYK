/// Jenis baris pada laporan nilai SPADA (`table.user-grade`).
enum CourseGradeRowKind {
  category,
  item,
  categoryTotal,
  courseTotal,
}

/// Satu baris nilai pada laporan nilai mata kuliah SPADA
/// (`/grade/report/user/index.php?id=<courseId>`).
class CourseGradeRow {
  const CourseGradeRow({
    required this.id,
    required this.title,
    required this.kind,
    required this.level,
    this.moduleType,
    this.itemUrl,
    this.calculatedWeight,
    this.weightIsEmpty = false,
    this.grade,
    this.range,
    this.percentage,
    this.feedback,
    this.feedbackImageUrls = const <String>[],
    this.contributionToCourseTotal,
    this.letterGrade,
    this.rank,
    this.average,
  });

  final String id;
  final String title;
  final CourseGradeRowKind kind;
  final int level;
  final String? moduleType;
  final String? itemUrl;
  final String? calculatedWeight;
  final bool weightIsEmpty;
  final String? grade;
  final String? range;
  final String? percentage;
  final String? feedback;
  final List<String> feedbackImageUrls;
  final String? contributionToCourseTotal;
  final String? letterGrade;
  final String? rank;
  final String? average;

  bool get hasScore {
    final g = grade?.trim();
    return g != null && g.isNotEmpty && g != '-';
  }

  bool get hasFeedback {
    final f = feedback?.trim();
    return (f != null && f.isNotEmpty && f != '-') ||
        feedbackImageUrls.isNotEmpty;
  }

  /// Nilai persentase numerik (`0.0..1.0`) untuk progress bar visual, atau `null`.
  double? get percentageRatio {
    final raw = percentage?.trim();
    if (raw == null || raw.isEmpty || raw == '-') return null;
    final cleaned = raw
        .replaceAll('%', '')
        .replaceAll(',', '.')
        .replaceAll(RegExp(r'\s+'), '');
    final parsed = double.tryParse(cleaned);
    if (parsed == null) return null;
    return (parsed / 100.0).clamp(0.0, 1.0);
  }
}

/// Hasil lengkap pembacaan laporan nilai satu mata kuliah dari SPADA.
class CourseGradeReport {
  const CourseGradeReport({
    required this.courseId,
    required this.courseName,
    required this.rows,
    required this.fetchedAt,
    this.courseTotal,
    this.availableColumns = const <String>[],
  });

  final int courseId;
  final String courseName;
  final List<CourseGradeRow> rows;
  final int fetchedAt;
  final CourseGradeRow? courseTotal;
  final List<String> availableColumns;

  List<CourseGradeRow> get gradeItems => rows
      .where((r) => r.kind == CourseGradeRowKind.item)
      .toList(growable: false);

  int get gradedItemCount => gradeItems.where((r) => r.hasScore).length;

  int get feedbackCount => rows.where((r) => r.hasFeedback).length;
}

/// Hasil pemuatan laporan nilai mata kuliah dari SPADA secara on-demand.
class CourseGradeFetchResult {
  const CourseGradeFetchResult({
    required this.ok,
    this.authExpired = false,
    this.report,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final CourseGradeReport? report;
  final String? errorMessage;
}
