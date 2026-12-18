import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Asal notifikasi di kotak masuk terpadu (`notification_inbox`).
enum NotificationOrigin {
  spadaOfficial('spada_official'),
  appScanner('app_scanner'),
  appReminder('app_reminder');

  const NotificationOrigin(this.value);
  final String value;

  static NotificationOrigin parse(String? raw) =>
      NotificationOrigin.values.firstWhere(
        (e) => e.value == raw,
        orElse: () => NotificationOrigin.appScanner,
      );

  bool get isOfficial => this == NotificationOrigin.spadaOfficial;
}

/// Kategori semantik notifikasi untuk penataan visual & navigasi pintar.
enum NotificationCategory {
  receipt('receipt'),
  forum('forum'),
  grade('grade'),
  task('task'),
  material('material'),
  attendance('attendance'),
  system('system');

  const NotificationCategory(this.value);
  final String value;

  static NotificationCategory parse(String? raw) =>
      NotificationCategory.values.firstWhere(
        (e) => e.value == raw,
        orElse: () => NotificationCategory.system,
      );
}

/// Entri riwayat notifikasi terpadu (`notification_inbox`) yang menggabungkan
/// notifikasi resmi SPADA (lonceng Moodle) dengan pengingat/pemindai aplikasi.
@immutable
class NotificationInboxItem {
  NotificationInboxItem({
    required this.id,
    required this.siteId,
    required this.origin,
    required this.category,
    required this.externalId,
    this.cmid,
    this.courseId,
    this.courseName,
    required this.title,
    required this.body,
    this.targetUrl,
    this.remoteNotificationId,
    this.isRead = false,
    required this.createdAt,
    required this.receivedAt,
    int? expiresAt,
  }) : expiresAt = (expiresAt != null && expiresAt > 0)
            ? expiresAt
            : computeOneMonthExpiryMs(receivedAt);

  static const int _maxStoredBodyChars = 2400;

  /// Menghitung waktu kedaluwarsa tepat 1 bulan kalender setelah [fromMs]
  /// (mis. masuk tgl 1 Des -> terhapus tgl 1 Jan di jam yang sama; tanggal
  /// akhir bulan seperti 31 Jan aman diclamp ke hari terakhir Februari).
  static int computeOneMonthExpiryMs(int fromMs) {
    if (fromMs <= 0) return 0;
    final dt = DateTime.fromMillisecondsSinceEpoch(fromMs);
    final nextYear = dt.month == 12 ? dt.year + 1 : dt.year;
    final nextMonth = dt.month == 12 ? 1 : dt.month + 1;
    final maxDay = DateTime(nextYear, nextMonth + 1, 0).day;
    final day = dt.day <= maxDay ? dt.day : maxDay;
    return DateTime(
      nextYear,
      nextMonth,
      day,
      dt.hour,
      dt.minute,
      dt.second,
      dt.millisecond,
    ).millisecondsSinceEpoch;
  }

  /// Menghapus label internal lama (`Deteksi SPADA`) serta titik bullet besar
  /// (`•`) dari teks pengingat aplikasi agar riwayat tetap bersih dibaca.
  static String cleanReminderText(String raw) {
    if (raw.isEmpty) return '';
    return raw
        .replaceAll(
          RegExp(r'\s*[•·]?\s*\(?\s*deteksi\s+spada\s*\)?', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s*•\s*'), ', ')
        .replaceAll(RegExp(r',\s*\.'), '.')
        .replaceAll(RegExp(r'^[,\s]+|[,\s]+$'), '')
        .replaceAll(RegExp(r'\s{2,}'), ' ')
        .trim();
  }

  static String capBodyText(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length <= _maxStoredBodyChars) return trimmed;
    return '${trimmed.substring(0, _maxStoredBodyChars - 1).trimRight()}…';
  }

  final String id;
  final String siteId;
  final NotificationOrigin origin;
  final NotificationCategory category;
  final String externalId;
  final String? cmid;
  final String? courseId;
  final String? courseName;
  final String title;
  final String body;
  final String? targetUrl;
  final int? remoteNotificationId;
  final bool isRead;
  final int createdAt;
  final int receivedAt;
  final int expiresAt;

  static String makeId(String siteId, String externalId) =>
      '$siteId::$externalId';

  factory NotificationInboxItem.fromMap(Map<String, Object?> map) {
    final received = (map['received_at']! as num).toInt();
    final rawExpires = (map['expires_at'] as num?)?.toInt() ?? 0;
    return NotificationInboxItem(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      origin: NotificationOrigin.parse(map['origin'] as String?),
      category: NotificationCategory.parse(map['category'] as String?),
      externalId: map['external_id']! as String,
      cmid: map['cmid'] as String?,
      courseId: map['course_id'] as String?,
      courseName: map['course_name'] as String?,
      title: map['title'] as String? ?? '',
      body: map['body'] as String? ?? '',
      targetUrl: map['target_url'] as String?,
      remoteNotificationId: (map['remote_notification_id'] as num?)?.toInt(),
      isRead: ((map['is_read'] as num?)?.toInt() ?? 0) != 0,
      createdAt: (map['created_at']! as num).toInt(),
      receivedAt: received,
      expiresAt: rawExpires > 0 ? rawExpires : computeOneMonthExpiryMs(received),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'origin': origin.value,
        'category': category.value,
        'external_id': externalId,
        'cmid': cmid,
        'course_id': courseId,
        'course_name': courseName,
        'title': title,
        'body': body,
        'target_url': targetUrl,
        'remote_notification_id': remoteNotificationId,
        'is_read': isRead ? 1 : 0,
        'created_at': createdAt,
        'received_at': receivedAt,
        'expires_at': expiresAt,
      };

  NotificationInboxItem copyWith({
    bool? isRead,
    Object? courseId = _unset,
    Object? courseName = _unset,
    Object? targetUrl = _unset,
    int? expiresAt,
  }) {
    return NotificationInboxItem(
      id: id,
      siteId: siteId,
      origin: origin,
      category: category,
      externalId: externalId,
      cmid: cmid,
      courseId: identical(courseId, _unset) ? this.courseId : courseId as String?,
      courseName: identical(courseName, _unset)
          ? this.courseName
          : courseName as String?,
      title: title,
      body: body,
      targetUrl:
          identical(targetUrl, _unset) ? this.targetUrl : targetUrl as String?,
      remoteNotificationId: remoteNotificationId,
      isRead: isRead ?? this.isRead,
      createdAt: createdAt,
      receivedAt: receivedAt,
      expiresAt: expiresAt ?? this.expiresAt,
    );
  }
}

/// Representasi bersih satu notifikasi resmi dari lonceng SPADA Moodle
/// (`message_popup_get_popup_notifications` atau `core_message_get_messages`).
@immutable
class SpadaOfficialNotification {
  const SpadaOfficialNotification({
    required this.remoteId,
    required this.subject,
    required this.body,
    this.contextUrl,
    this.contextUrlName,
    required this.createdAt,
    this.isRead = false,
    this.component = '',
    this.eventType = '',
    this.cmid,
    this.remoteCourseId,
    this.messageType,
    required this.category,
  });

  final int remoteId;
  final String subject;
  final String body;
  final String? contextUrl;
  final String? contextUrlName;
  final int createdAt;
  final bool isRead;
  final String component;
  final String eventType;
  final String? cmid;
  final int? remoteCourseId;
  final String? messageType;
  final NotificationCategory category;

  String get externalId => 'spada:$remoteId';

  /// True jika item resmi SPADA ini memiliki potensi tumpang tindih dengan
  /// pemindai aktivitas baru (`item:$cmid`) atau pengingat H-5 jam lokal.
  bool get overlapsLocalTaskOrMaterialScan {
    if (cmid == null || cmid!.isEmpty) return false;
    if (category == NotificationCategory.receipt ||
        category == NotificationCategory.forum ||
        category == NotificationCategory.grade) {
      return false;
    }
    return component == 'mod_assign' || component == 'mod_quiz';
  }

  NotificationInboxItem toInboxItem({
    required String siteId,
    required int receivedAt,
    String? resolvedCourseId,
    String? resolvedCourseName,
    bool? forceRead,
  }) {
    final cleanTitle =
        subject.trim().isNotEmpty ? subject.trim() : 'Notifikasi SPADA';
    final cleanBodyRaw = body.trim().isNotEmpty
        ? body.trim()
        : (contextUrlName?.trim().isNotEmpty == true
            ? contextUrlName!.trim()
            : cleanTitle);
    final cleanBody = NotificationInboxItem.capBodyText(cleanBodyRaw);
    return NotificationInboxItem(
      id: NotificationInboxItem.makeId(siteId, externalId),
      siteId: siteId,
      origin: NotificationOrigin.spadaOfficial,
      category: category,
      externalId: externalId,
      cmid: cmid,
      courseId: resolvedCourseId,
      courseName: resolvedCourseName ?? contextUrlName,
      title: cleanTitle,
      body: cleanBody,
      targetUrl: contextUrl,
      remoteNotificationId: remoteId,
      isRead: forceRead ?? isRead,
      createdAt: createdAt,
      receivedAt: receivedAt,
    );
  }
}

/// Hasil sinkronisasi notifikasi resmi SPADA.
@immutable
class SpadaOfficialNotifSyncResult {
  const SpadaOfficialNotifSyncResult({
    required this.ok,
    this.authExpired = false,
    this.baselineSeeded = false,
    this.totalFetched = 0,
    this.insertedCount = 0,
    this.pushedCount = 0,
    this.errorMessage,
  });

  final bool ok;
  final bool authExpired;
  final bool baselineSeeded;
  final int totalFetched;
  final int insertedCount;
  final int pushedCount;
  final String? errorMessage;
}
