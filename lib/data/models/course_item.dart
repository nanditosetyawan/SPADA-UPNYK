import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Kategori aktivitas/materi mata kuliah.
enum CourseItemCategory {
  material('material'),
  task('task'),
  attendance('attendance'),
  forum('forum'),
  other('other');

  const CourseItemCategory(this.value);
  final String value;

  static CourseItemCategory parse(String? raw) =>
      CourseItemCategory.values.firstWhere(
        (e) => e.value == raw,
        orElse: () => CourseItemCategory.other,
      );

  static CourseItemCategory fromModuleType(String moduleType) {
    switch (moduleType.toLowerCase()) {
      case 'assign':
      case 'quiz':
        return CourseItemCategory.task;
      case 'resource':
      case 'url':
      case 'folder':
      case 'page':
      case 'book':
      case 'lesson':
      case 'lti':
      case 'imscp':
        return CourseItemCategory.material;
      case 'attendance':
        return CourseItemCategory.attendance;
      case 'forum':
      case 'chat':
        return CourseItemCategory.forum;
      default:
        return CourseItemCategory.other;
    }
  }
}

/// Item aktivitas, materi, atau tugas dalam satu mata kuliah (`course_items`).
@immutable
class CourseItem {
  const CourseItem({
    required this.id,
    required this.siteId,
    required this.courseId,
    required this.remoteCmid,
    required this.moduleType,
    required this.category,
    this.sectionName,
    required this.title,
    this.itemUrl,
    this.dueAt,
    this.isSubmitted = false,
    this.submissionStatus,
    this.manualCompleted = false,
    this.canToggleCompletion = false,
    this.reminded5hAt,
    this.remindedClosedAt,
    required this.firstSeenAt,
    required this.updatedAt,
  });

  final String id;
  final String siteId;
  final String courseId;
  final String remoteCmid;
  final String moduleType;
  final CourseItemCategory category;
  final String? sectionName;
  final String title;
  final String? itemUrl;
  final int? dueAt;
  final bool isSubmitted;
  final String? submissionStatus;

  /// Status checklist `Mark as done` Moodle (`course_modules_completion`),
  /// terpisah sepenuhnya dari [isSubmitted] agar tidak pernah menyentuh
  /// pengiriman tugas (`mod_assign`).
  final bool manualCompleted;

  /// Apakah aktivitas memiliki tombol `toggle-manual-completion` di Moodle.
  final bool canToggleCompletion;

  final int? reminded5hAt;
  final int? remindedClosedAt;
  final int firstSeenAt;
  final int updatedAt;

  /// Tugas dianggap tuntas di daftar aktif jika benar-benar dikumpulkan/ditutup
  /// ATAU ditandai selesai (`Mark as done`) oleh mahasiswa.
  bool get isCompleted => isSubmitted || manualCompleted;

  /// Benar jika selesai khusus lewat checklist `Mark as done` (bukan upload).
  bool get isMarkedDoneOnly => manualCompleted && !isSubmitted;

  static String makeId(String siteId, String remoteCmid) =>
      '$siteId:$remoteCmid';

  bool isDueSoon({required int nowMs, required int leadMs}) {
    final due = dueAt;
    if (due == null || isCompleted) return false;
    return nowMs >= due - leadMs && nowMs < due;
  }

  factory CourseItem.fromMap(Map<String, Object?> map) {
    return CourseItem(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      courseId: map['course_id']! as String,
      remoteCmid: map['remote_cmid']! as String,
      moduleType: map['module_type']! as String,
      category: CourseItemCategory.parse(map['category'] as String?),
      sectionName: map['section_name'] as String?,
      title: map['title']! as String,
      itemUrl: map['item_url'] as String?,
      dueAt: (map['due_at'] as num?)?.toInt(),
      isSubmitted: ((map['is_submitted'] as num?)?.toInt() ?? 0) != 0,
      submissionStatus: map['submission_status'] as String?,
      manualCompleted: ((map['manual_completed'] as num?)?.toInt() ?? 0) != 0,
      canToggleCompletion:
          ((map['can_toggle_completion'] as num?)?.toInt() ?? 0) != 0,
      reminded5hAt: (map['reminded_5h_at'] as num?)?.toInt(),
      remindedClosedAt: (map['reminded_closed_at'] as num?)?.toInt(),
      firstSeenAt: (map['first_seen_at']! as num).toInt(),
      updatedAt: (map['updated_at']! as num).toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'course_id': courseId,
        'remote_cmid': remoteCmid,
        'module_type': moduleType,
        'category': category.value,
        'section_name': sectionName,
        'title': title,
        'item_url': itemUrl,
        'due_at': dueAt,
        'is_submitted': isSubmitted ? 1 : 0,
        'submission_status': submissionStatus,
        'manual_completed': manualCompleted ? 1 : 0,
        'can_toggle_completion': canToggleCompletion ? 1 : 0,
        'reminded_5h_at': reminded5hAt,
        'reminded_closed_at': remindedClosedAt,
        'first_seen_at': firstSeenAt,
        'updated_at': updatedAt,
      };

  CourseItem copyWith({
    String? id,
    String? siteId,
    String? courseId,
    String? remoteCmid,
    String? moduleType,
    CourseItemCategory? category,
    Object? sectionName = _unset,
    String? title,
    Object? itemUrl = _unset,
    Object? dueAt = _unset,
    bool? isSubmitted,
    Object? submissionStatus = _unset,
    bool? manualCompleted,
    bool? canToggleCompletion,
    Object? reminded5hAt = _unset,
    Object? remindedClosedAt = _unset,
    int? firstSeenAt,
    int? updatedAt,
  }) {
    return CourseItem(
      id: id ?? this.id,
      siteId: siteId ?? this.siteId,
      courseId: courseId ?? this.courseId,
      remoteCmid: remoteCmid ?? this.remoteCmid,
      moduleType: moduleType ?? this.moduleType,
      category: category ?? this.category,
      sectionName: identical(sectionName, _unset)
          ? this.sectionName
          : sectionName as String?,
      title: title ?? this.title,
      itemUrl: identical(itemUrl, _unset) ? this.itemUrl : itemUrl as String?,
      dueAt: identical(dueAt, _unset) ? this.dueAt : dueAt as int?,
      isSubmitted: isSubmitted ?? this.isSubmitted,
      submissionStatus: identical(submissionStatus, _unset)
          ? this.submissionStatus
          : submissionStatus as String?,
      manualCompleted: manualCompleted ?? this.manualCompleted,
      canToggleCompletion: canToggleCompletion ?? this.canToggleCompletion,
      reminded5hAt: identical(reminded5hAt, _unset)
          ? this.reminded5hAt
          : reminded5hAt as int?,
      remindedClosedAt: identical(remindedClosedAt, _unset)
          ? this.remindedClosedAt
          : remindedClosedAt as int?,
      firstSeenAt: firstSeenAt ?? this.firstSeenAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

