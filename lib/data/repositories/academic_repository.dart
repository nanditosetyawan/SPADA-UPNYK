import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

import '../../core/constants/app_constants.dart';
import '../../core/database/app_database.dart';
import '../models/attendance_schedule.dart';
import '../models/attendance_session.dart';
import '../models/course_item.dart';
import '../models/course_summary.dart';
import '../models/custom_sound.dart';
import '../models/site_course.dart';

/// Hasil pemutakhiran daftar mata kuliah per semester.
class CourseSemesterDiff {
  const CourseSemesterDiff({
    required this.hadPriorCourses,
    required this.addedCourses,
    required this.archivedCount,
    required this.activeCourses,
    this.archivedCourses = const <SiteCourse>[],
  });

  final bool hadPriorCourses;
  final List<SiteCourse> addedCourses;
  final int archivedCount;
  final List<SiteCourse> activeCourses;
  final List<SiteCourse> archivedCourses;
}

/// Hasil penggabungan item (materi/tugas) untuk satu mata kuliah.
class CourseItemDiff {
  const CourseItemDiff({
    required this.newMaterials,
    required this.newTasks,
  });

  final List<CourseItem> newMaterials;
  final List<CourseItem> newTasks;
}

/// Pasangan item tugas dengan info matkul pemiliknya untuk penjadwalan & UI.
class CourseTaskWithCourse {
  const CourseTaskWithCourse({
    required this.course,
    required this.item,
    required this.pendingCountInCourse,
  });

  final SiteCourse course;
  final CourseItem item;
  final int pendingCountInCourse;
}

/// Pasangan sesi presensi SPADA dengan matkul pemiliknya.
class AttendanceSessionWithCourse {
  const AttendanceSessionWithCourse({
    required this.course,
    required this.session,
  });

  final SiteCourse course;
  final AttendanceSession session;
}

/// Pasangan jadwal mingguan independen dengan matkul pemiliknya.
class AttendanceScheduleWithCourse {
  const AttendanceScheduleWithCourse({
    required this.course,
    required this.schedule,
  });

  final SiteCourse course;
  final AttendanceSchedule schedule;
}

/// Repositori terpadu untuk mata kuliah, materi, deadline tugas, dan presensi.
class AcademicRepository {
  AcademicRepository(this._database, {Uuid uuid = const Uuid()}) : _uuid = uuid;

  final AppDatabase _database;
  final Uuid _uuid;

  bool get hasOpenDatabase => _database.isOpen;
  String? get openDatabaseDirectory => _database.databaseDirectory;

  String newId() => _uuid.v4();

  // --- Mata Kuliah & Pergantian Semester ---

  Future<List<SiteCourse>> getCoursesBySite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableSiteCourses,
      where: currentSemesterOnly
          ? 'site_id = ? AND is_current_semester = 1'
          : 'site_id = ?',
      whereArgs: [siteId],
      orderBy:
          "is_current_semester DESC, COALESCE(semester_code, '') DESC, fullname COLLATE NOCASE ASC",
    );
    return rows.map(SiteCourse.fromMap).toList(growable: false);
  }

  Future<SiteCourse?> getCourseById(String courseId) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableSiteCourses,
      where: 'id = ?',
      whereArgs: [courseId],
      limit: 1,
    );
    return rows.isEmpty ? null : SiteCourse.fromMap(rows.first);
  }

  Future<CourseSemesterDiff> upsertEnrolledCourses(
    String siteId,
    List<SiteCourse> incoming,
  ) async {
    final db = await _database.database;
    final dedupedIncoming = <int, SiteCourse>{
      for (final c in incoming) c.remoteCourseId: c,
    }.values.toList(growable: false);
    final incomingRemoteIds = dedupedIncoming.map((c) => c.remoteCourseId).toSet();

    var hadPrior = false;
    var archivedCount = 0;
    final archived = <SiteCourse>[];
    final added = <SiteCourse>[];
    final active = <SiteCourse>[];

    await db.transaction((txn) async {
      // Baca state eksisting di dalam transaksi agar bebas race antar-worker/isolate.
      final existingRows = await txn.query(
        AppDatabase.tableSiteCourses,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      final existingByRemote = <int, SiteCourse>{
        for (final r in existingRows)
          (r['remote_course_id']! as num).toInt(): SiteCourse.fromMap(r),
      };
      hadPrior = existingByRemote.isNotEmpty;

      // Hanya arsipkan matkul semester lama bila Moodle benar-benar
      // mengembalikan daftar matkul aktif terbaru (cegah hapus massal saat
      // gangguan server sementara).
      if (dedupedIncoming.isNotEmpty) {
        for (final old in existingByRemote.values) {
          if (old.isCurrentSemester &&
              !incomingRemoteIds.contains(old.remoteCourseId)) {
            await txn.update(
              AppDatabase.tableSiteCourses,
              const <String, Object?>{
                'is_current_semester': 0,
                'monitor_enabled': 0,
              },
              where: 'id = ?',
              whereArgs: [old.id],
            );
            // Nonaktifkan jadwal pengingat presensi mingguan matkul semester
            // lama agar tidak pernah membunyikan notifikasi lagi.
            await txn.update(
              AppDatabase.tableAttendanceSchedules,
              const <String, Object?>{'is_enabled': 0},
              where: 'course_id = ?',
              whereArgs: [old.id],
            );
            archived.add(
              old.copyWith(isCurrentSemester: false, monitorEnabled: false),
            );
            archivedCount++;
          }
        }
      }

      for (final c in dedupedIncoming) {
        final prev = existingByRemote[c.remoteCourseId];
        if (prev == null) {
          final created = c.copyWith(
            id: SiteCourse.makeId(siteId, c.remoteCourseId),
            siteId: siteId,
            isCurrentSemester: true,
            monitorEnabled: true,
          );
          await txn.insert(
            AppDatabase.tableSiteCourses,
            created.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          added.add(created);
          active.add(created);
        } else {
          final nextImgUrl = c.courseImageUrl ?? prev.courseImageUrl;
          final keepImgPath = nextImgUrl == prev.courseImageUrl
              ? prev.courseImagePath
              : null;
          // Semua mata kuliah semester aktif selalu wajib dipantau otomatis;
          // saat ganti semester, matkul lama diarsipkan (`monitor_enabled = 0`)
          // dan matkul semester baru langsung aktif dipantau (`monitor_enabled = 1`).
          final merged = prev.copyWith(
            shortname: c.shortname,
            fullname: c.fullname,
            semesterCode: c.semesterCode ?? prev.semesterCode,
            viewUrl: c.viewUrl,
            startDate: c.startDate ?? prev.startDate,
            endDate: c.endDate ?? prev.endDate,
            isCurrentSemester: true,
            monitorEnabled: true,
            attendanceCmid: c.attendanceCmid ?? prev.attendanceCmid,
            attendanceUrl: c.attendanceUrl ?? prev.attendanceUrl,
            courseImageUrl: nextImgUrl,
            courseImagePath: keepImgPath,
            courseCategory: c.courseCategory ?? prev.courseCategory,
            completionProgress: c.completionProgress ?? prev.completionProgress,
          );
          await txn.update(
            AppDatabase.tableSiteCourses,
            merged.toMap(),
            where: 'id = ?',
            whereArgs: [prev.id],
          );
          active.add(merged);
        }
      }
    });

    active.sort(
      (a, b) => a.fullname.toLowerCase().compareTo(b.fullname.toLowerCase()),
    );
    return CourseSemesterDiff(
      hadPriorCourses: hadPrior,
      addedCourses: added,
      archivedCount: archivedCount,
      activeCourses: active,
      archivedCourses: archived,
    );
  }

  /// Menyimpan daftar matkul semester lampau (`classification = past`) secara
  /// dinamis sesuai riwayat akun mahasiswa tanpa mengaktifkan pantauan latar
  /// belakang maupun mengarsipkan matkul semester aktif.
  Future<List<SiteCourse>> upsertPastCourses(
    String siteId,
    List<SiteCourse> pastCourses,
  ) async {
    if (pastCourses.isEmpty) return const <SiteCourse>[];
    final db = await _database.database;
    final dedupedPast = <int, SiteCourse>{
      for (final c in pastCourses) c.remoteCourseId: c,
    }.values.toList(growable: false);

    final saved = <SiteCourse>[];
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        AppDatabase.tableSiteCourses,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      final existingByRemote = <int, SiteCourse>{
        for (final r in existingRows)
          (r['remote_course_id']! as num).toInt(): SiteCourse.fromMap(r),
      };

      for (final c in dedupedPast) {
        final prev = existingByRemote[c.remoteCourseId];
        if (prev == null) {
          final created = c.copyWith(
            id: SiteCourse.makeId(siteId, c.remoteCourseId),
            siteId: siteId,
            isCurrentSemester: false,
            monitorEnabled: false,
          );
          await txn.insert(
            AppDatabase.tableSiteCourses,
            created.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          saved.add(created);
        } else if (!prev.isCurrentSemester) {
          final nextImgUrl = c.courseImageUrl ?? prev.courseImageUrl;
          final keepImgPath = nextImgUrl == prev.courseImageUrl
              ? prev.courseImagePath
              : null;
          final merged = prev.copyWith(
            shortname: c.shortname,
            fullname: c.fullname,
            semesterCode: c.semesterCode ?? prev.semesterCode,
            viewUrl: c.viewUrl,
            startDate: c.startDate ?? prev.startDate,
            endDate: c.endDate ?? prev.endDate,
            isCurrentSemester: false,
            courseImageUrl: nextImgUrl,
            courseImagePath: keepImgPath,
            courseCategory: c.courseCategory ?? prev.courseCategory,
            completionProgress: c.completionProgress ?? prev.completionProgress,
          );
          await txn.update(
            AppDatabase.tableSiteCourses,
            merged.toMap(),
            where: 'id = ?',
            whereArgs: [prev.id],
          );
          saved.add(merged);
        }
      }
    });
    return saved;
  }

  Future<void> setCourseMonitorEnabled(String courseId, bool enabled) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableSiteCourses,
      <String, Object?>{'monitor_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [courseId],
    );
  }

  Future<void> updateCourseAttendanceSettings(
    String courseId, {
    String? sound,
    String? materialSound,
    String? deadlineSound,
    int? leadMinutes,
  }) async {
    final db = await _database.database;
    final patch = <String, Object?>{};
    if (sound != null) patch['attendance_sound'] = sound;
    if (materialSound != null) patch['material_sound'] = materialSound;
    if (deadlineSound != null) patch['deadline_sound'] = deadlineSound;
    if (leadMinutes != null) patch['attendance_lead_minutes'] = leadMinutes;
    if (patch.isEmpty) return;
    await db.update(
      AppDatabase.tableSiteCourses,
      patch,
      where: 'id = ?',
      whereArgs: [courseId],
    );
  }

  // --- Suara Notifikasi Kustom Pengguna ---

  Future<List<CustomSound>> getCustomSounds() async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableCustomSounds,
      orderBy: 'created_at DESC',
    );
    return rows.map(CustomSound.fromMap).toList(growable: false);
  }

  Future<CustomSound> saveCustomSound({
    required String title,
    required String uri,
  }) async {
    final db = await _database.database;
    final existing = await db.query(
      AppDatabase.tableCustomSounds,
      where: 'uri = ?',
      whereArgs: [uri],
      limit: 1,
    );
    if (existing.isNotEmpty) {
      final updated = CustomSound.fromMap(existing.first);
      if (updated.title != title) {
        final renamed = CustomSound(
          id: updated.id,
          title: title,
          uri: updated.uri,
          createdAt: updated.createdAt,
        );
        await db.update(
          AppDatabase.tableCustomSounds,
          renamed.toMap(),
          where: 'id = ?',
          whereArgs: [updated.id],
        );
        return renamed;
      }
      return updated;
    }

    final created = CustomSound(
      id: newId(),
      title: title,
      uri: uri,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    await db.insert(
      AppDatabase.tableCustomSounds,
      created.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return created;
  }

  Future<void> deleteCustomSound(String id) async {
    final db = await _database.database;
    await db.delete(
      AppDatabase.tableCustomSounds,
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> updateCourseSyncMetadata(
    String courseId, {
    int? attendanceCmid,
    String? attendanceUrl,
    int? baselineSyncedAt,
    required int lastSyncedAt,
  }) async {
    final db = await _database.database;
    final patch = <String, Object?>{'last_synced_at': lastSyncedAt};
    if (attendanceCmid != null) patch['attendance_cmid'] = attendanceCmid;
    if (attendanceUrl != null) patch['attendance_url'] = attendanceUrl;
    if (baselineSyncedAt != null) patch['baseline_synced_at'] = baselineSyncedAt;
    await db.update(
      AppDatabase.tableSiteCourses,
      patch,
      where: 'id = ?',
      whereArgs: [courseId],
    );
  }

  Future<void> updateCourseImagePath(String courseId, String? localPath) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableSiteCourses,
      <String, Object?>{'course_image_path': localPath},
      where: 'id = ?',
      whereArgs: [courseId],
    );
  }

  // --- Materi & Tugas (Items + Deadlines) ---

  Future<List<CourseItem>> getItemsByCourse(String courseId) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableCourseItems,
      where: 'course_id = ?',
      whereArgs: [courseId],
      orderBy:
          'CASE WHEN due_at IS NULL THEN 1 ELSE 0 END ASC, due_at ASC, first_seen_at DESC',
    );
    return rows.map(CourseItem.fromMap).toList(growable: false);
  }

  /// Menghapus item mata kuliah (`course_items`) yang sudah benar-benar
  /// dihapus dosen dari SPADA (tidak ada lagi di daftar aktif maupun tertutup)
  /// dan mengembalikan daftar `id` item terhapus agar alarm OS-nya dibatalkan.
  Future<List<String>> pruneMissingCourseItems(
    String courseId,
    Set<String> keepCmids,
  ) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableCourseItems,
      columns: const <String>['id', 'remote_cmid'],
      where: 'course_id = ?',
      whereArgs: <Object?>[courseId],
    );
    final toDeleteIds = <String>[];
    for (final row in rows) {
      final id = row['id'] as String?;
      final cmid = row['remote_cmid'] as String?;
      if (id != null && cmid != null && !keepCmids.contains(cmid)) {
        toDeleteIds.add(id);
      }
    }
    if (toDeleteIds.isNotEmpty) {
      await db.transaction((txn) async {
        for (var i = 0; i < toDeleteIds.length; i += 200) {
          final chunk = toDeleteIds.skip(i).take(200).toList(growable: false);
          final placeholders = List<String>.filled(chunk.length, '?').join(',');
          await txn.delete(
            AppDatabase.tableCourseItems,
            where: 'id IN ($placeholders)',
            whereArgs: chunk,
          );
        }
      });
    }
    return toDeleteIds;
  }

  Future<List<CourseTaskWithCourse>> getAllTasksForSite(
    String siteId, {
    bool currentSemesterOnly = true,
  }) async {
    final courses = await getCoursesBySite(
      siteId,
      currentSemesterOnly: currentSemesterOnly,
    );
    if (courses.isEmpty) return const <CourseTaskWithCourse>[];
    final courseMap = <String, SiteCourse>{
      for (final c in courses) c.id: c,
    };

    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableCourseItems,
      where: 'site_id = ? AND category = ?',
      whereArgs: [siteId, CourseItemCategory.task.value],
    );
    final items = rows
        .map(CourseItem.fromMap)
        .where((it) => courseMap.containsKey(it.courseId))
        .toList(growable: false);

    final pendingByCourse = <String, int>{};
    for (final it in items) {
      if (!it.isCompleted) {
        pendingByCourse[it.courseId] = (pendingByCourse[it.courseId] ?? 0) + 1;
      }
    }

    return items
        .map(
          (it) => CourseTaskWithCourse(
            course: courseMap[it.courseId]!,
            item: it,
            pendingCountInCourse: pendingByCourse[it.courseId] ?? 0,
          ),
        )
        .toList(growable: false);
  }

  /// Menyimpan/memperbarui item dari hasil scan matkul, sekaligus mengembalikan
  /// materi/tugas baru jika matkul sudah punya baseline (`baselineSyncedAt != null`).
  Future<CourseItemDiff> upsertCourseItems(
    SiteCourse course,
    List<CourseItem> incoming,
    int nowMs,
  ) async {
    final db = await _database.database;
    final dedupedIncoming = <String, CourseItem>{
      for (final it in incoming) it.remoteCmid: it,
    }.values.toList(growable: false);

    final newMaterials = <CourseItem>[];
    final newTasks = <CourseItem>[];
    final hasBaseline = course.baselineSyncedAt != null;

    await db.transaction((txn) async {
      final existingRows = await txn.query(
        AppDatabase.tableCourseItems,
        where: 'site_id = ?',
        whereArgs: [course.siteId],
      );
      final existingByCmid = <String, CourseItem>{
        for (final r in existingRows)
          r['remote_cmid']! as String: CourseItem.fromMap(r),
      };

      final batch = txn.batch();
      for (final item in dedupedIncoming) {
        final prev = existingByCmid[item.remoteCmid];
        if (prev == null) {
          final isHistoricClosed = item.category == CourseItemCategory.task &&
              item.dueAt != null &&
              item.dueAt! <= nowMs - const Duration(minutes: 15).inMilliseconds;
          final toInsert = item.copyWith(
            id: CourseItem.makeId(course.siteId, item.remoteCmid),
            siteId: course.siteId,
            courseId: course.id,
            remindedClosedAt: isHistoricClosed ? item.dueAt : null,
            firstSeenAt: nowMs,
            updatedAt: nowMs,
          );
          batch.insert(
            AppDatabase.tableCourseItems,
            toInsert.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          if (hasBaseline && course.monitorEnabled && course.isCurrentSemester) {
            if (toInsert.category == CourseItemCategory.material) {
              newMaterials.add(toInsert);
            } else if (toInsert.category == CourseItemCategory.task) {
              newTasks.add(toInsert);
            }
          }
        } else {
          final effectiveDueAt = item.dueAt ?? prev.dueAt;
          var nextReminded5h = prev.reminded5hAt;
          var nextRemindedClosed = prev.remindedClosedAt;

          // Jika deadline diperpanjang dosen ke masa depan, izinkan pengingat ulang.
          if (prev.dueAt != null &&
              effectiveDueAt != null &&
              effectiveDueAt > prev.dueAt! &&
              effectiveDueAt > nowMs) {
            if (effectiveDueAt >
                nowMs + AppConstants.deadlineLeadNoticeDuration.inMilliseconds) {
              nextReminded5h = null;
            }
            nextRemindedClosed = null;
          } else if (prev.dueAt == null &&
              effectiveDueAt != null &&
              effectiveDueAt <= nowMs - const Duration(minutes: 15).inMilliseconds) {
            nextRemindedClosed ??= effectiveDueAt;
          }

          final nextSubmitted =
              item.submissionStatus != null ? item.isSubmitted : prev.isSubmitted;
          final nextSubStatus = item.submissionStatus ?? prev.submissionStatus;
          final nextCanToggle =
              item.canToggleCompletion || prev.canToggleCompletion;
          final nextManualCompleted = item.canToggleCompletion
              ? item.manualCompleted
              : (item.manualCompleted || prev.manualCompleted);

          final updated = prev.copyWith(
            courseId: course.id,
            moduleType: item.moduleType,
            category: item.category,
            sectionName: item.sectionName ?? prev.sectionName,
            title: item.title.isNotEmpty ? item.title : prev.title,
            itemUrl: item.itemUrl ?? prev.itemUrl,
            dueAt: effectiveDueAt,
            isSubmitted: nextSubmitted,
            submissionStatus: nextSubStatus,
            manualCompleted: nextManualCompleted,
            canToggleCompletion: nextCanToggle,
            reminded5hAt: nextReminded5h,
            remindedClosedAt: nextRemindedClosed,
            updatedAt: nowMs,
          );
          batch.update(
            AppDatabase.tableCourseItems,
            updated.toMap(),
            where: 'id = ?',
            whereArgs: [prev.id],
          );
        }
      }
      await batch.commit(noResult: true);
    });

    return CourseItemDiff(newMaterials: newMaterials, newTasks: newTasks);
  }

  /// Memperbarui deadline dari feed kalender tanpa menimpa status submit
  /// jika item sudah pernah dipindai lewat halaman tugas.
  Future<void> applyCalendarDueEvents(
    String siteId,
    List<CourseItem> events,
    int nowMs,
  ) async {
    if (events.isEmpty) return;
    final courses = await getCoursesBySite(siteId, currentSemesterOnly: true);
    final byId = <String, SiteCourse>{for (final c in courses) c.id: c};
    final grouped = <String, List<CourseItem>>{};
    for (final e in events) {
      if (!byId.containsKey(e.courseId)) continue;
      grouped.putIfAbsent(e.courseId, () => <CourseItem>[]).add(e);
    }
    for (final entry in grouped.entries) {
      await upsertCourseItems(byId[entry.key]!, entry.value, nowMs);
    }
  }

  Future<List<CourseTaskWithCourse>> getTasksNeedingDeadlineCheck(
    String siteId,
  ) async {
    final courses = await getCoursesBySite(siteId, currentSemesterOnly: true);
    final activeCourses = {
      for (final c in courses)
        if (c.monitorEnabled) c.id: c,
    };
    if (activeCourses.isEmpty) return const <CourseTaskWithCourse>[];

    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableCourseItems,
      where:
          'site_id = ? AND category = ? AND is_submitted = 0 AND manual_completed = 0 AND due_at IS NOT NULL',
      whereArgs: [siteId, CourseItemCategory.task.value],
    );
    final items = rows
        .map(CourseItem.fromMap)
        .where((it) => activeCourses.containsKey(it.courseId))
        .toList(growable: false);

    final pendingByCourse = <String, int>{};
    for (final it in items) {
      pendingByCourse[it.courseId] = (pendingByCourse[it.courseId] ?? 0) + 1;
    }

    return items
        .map(
          (it) => CourseTaskWithCourse(
            course: activeCourses[it.courseId]!,
            item: it,
            pendingCountInCourse: pendingByCourse[it.courseId] ?? 0,
          ),
        )
        .toList(growable: false);
  }

  Future<void> markTask5hReminded(String itemId, int timestampMs) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableCourseItems,
      <String, Object?>{'reminded_5h_at': timestampMs},
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  /// Memperbarui status checklist `Mark as done` secara lokal tanpa pernah
  /// menyentuh `is_submitted` maupun `submission_status`.
  Future<void> setItemManualCompleted(
    String itemId, {
    required bool completed,
    required int nowMs,
  }) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableCourseItems,
      <String, Object?>{
        'manual_completed': completed ? 1 : 0,
        'can_toggle_completion': 1,
        'updated_at': nowMs,
      },
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  Future<void> markTaskClosedReminded(String itemId, int timestampMs) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableCourseItems,
      <String, Object?>{'reminded_closed_at': timestampMs},
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  // --- Sesi Presensi SPADA ---

  Future<List<AttendanceSession>> getAttendanceSessionsByCourse(
    String courseId,
  ) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableAttendanceSessions,
      where: 'course_id = ?',
      whereArgs: [courseId],
      orderBy: 'start_at DESC',
    );
    return rows.map(AttendanceSession.fromMap).toList(growable: false);
  }

  Future<void> replaceAttendanceSessionsForCourse(
    SiteCourse course,
    List<AttendanceSession> incoming,
  ) async {
    final db = await _database.database;
    final dedupedIncoming = <String, AttendanceSession>{
      for (final s in incoming) _sessionKey(s.startAt, s.endAt): s,
    };
    final incomingKeys = dedupedIncoming.keys.toSet();

    await db.transaction((txn) async {
      final existingRows = await txn.query(
        AppDatabase.tableAttendanceSessions,
        where: 'course_id = ?',
        whereArgs: [course.id],
      );
      final existingByKey = <String, AttendanceSession>{
        for (final r in existingRows)
          _sessionKey(
            (r['start_at']! as num).toInt(),
            (r['end_at']! as num).toInt(),
          ): AttendanceSession.fromMap(r),
      };

      for (final old in existingByKey.entries) {
        if (!incomingKeys.contains(old.key)) {
          await txn.delete(
            AppDatabase.tableAttendanceSessions,
            where: 'id = ?',
            whereArgs: [old.value.id],
          );
        }
      }
      for (final entry in dedupedIncoming.entries) {
        final key = entry.key;
        final s = entry.value;
        final prev = existingByKey[key];
        final merged = AttendanceSession(
          id: AttendanceSession.makeId(course.id, s.startAt, s.endAt),
          siteId: course.siteId,
          courseId: course.id,
          cmid: s.cmid,
          startAt: s.startAt,
          endAt: s.endAt,
          description: s.description,
          statusText: s.statusText,
          canSubmitNow: s.canSubmitNow,
          submitUrl: s.submitUrl,
          remindedLeadAt: prev?.remindedLeadAt,
          remindedOpenAt: prev?.remindedOpenAt,
        );
        if (prev == null) {
          await txn.insert(
            AppDatabase.tableAttendanceSessions,
            merged.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        } else {
          await txn.update(
            AppDatabase.tableAttendanceSessions,
            merged.toMap(),
            where: 'id = ?',
            whereArgs: [prev.id],
          );
        }
      }
    });
  }

  Future<List<AttendanceSessionWithCourse>> getMonitorableAttendanceSessions(
    String siteId,
  ) =>
      getAttendanceSessionsForSite(
        siteId,
        currentSemesterOnly: true,
        onlyMonitored: true,
      );

  Future<List<AttendanceSessionWithCourse>> getAttendanceSessionsForSite(
    String siteId, {
    bool currentSemesterOnly = true,
    bool onlyMonitored = false,
  }) async {
    final courses = await getCoursesBySite(
      siteId,
      currentSemesterOnly: currentSemesterOnly,
    );
    final activeCourses = {
      for (final c in courses)
        if (!onlyMonitored || c.monitorEnabled) c.id: c,
    };
    if (activeCourses.isEmpty) return const <AttendanceSessionWithCourse>[];

    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableAttendanceSessions,
      where: 'site_id = ?',
      whereArgs: [siteId],
      orderBy: 'start_at ASC',
    );
    return rows
        .map(AttendanceSession.fromMap)
        .where((s) => activeCourses.containsKey(s.courseId))
        .map(
          (s) => AttendanceSessionWithCourse(
            course: activeCourses[s.courseId]!,
            session: s,
          ),
        )
        .toList(growable: false);
  }

  Future<void> markAttendanceSessionLeadReminded(
    String sessionId,
    int timestampMs,
  ) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableAttendanceSessions,
      <String, Object?>{'reminded_lead_at': timestampMs},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  Future<void> markAttendanceSessionOpenReminded(
    String sessionId,
    int timestampMs,
  ) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableAttendanceSessions,
      <String, Object?>{'reminded_open_at': timestampMs},
      where: 'id = ?',
      whereArgs: [sessionId],
    );
  }

  // --- Jadwal Presensi Mingguan Independen Per Matkul ---

  Future<List<AttendanceSchedule>> getSchedulesByCourse(String courseId) async {
    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableAttendanceSchedules,
      where: 'course_id = ?',
      whereArgs: [courseId],
      orderBy: 'weekday ASC, start_minute ASC',
    );
    return rows.map(AttendanceSchedule.fromMap).toList(growable: false);
  }

  Future<List<AttendanceScheduleWithCourse>> getAllEnabledSchedulesForSite(
    String siteId,
  ) async {
    final courses = await getCoursesBySite(siteId, currentSemesterOnly: true);
    final activeCourses = {
      for (final c in courses)
        if (c.monitorEnabled) c.id: c,
    };
    if (activeCourses.isEmpty) return const <AttendanceScheduleWithCourse>[];

    final db = await _database.database;
    final rows = await db.query(
      AppDatabase.tableAttendanceSchedules,
      where: 'site_id = ? AND is_enabled = 1',
      whereArgs: [siteId],
      orderBy: 'weekday ASC, start_minute ASC',
    );
    return rows
        .map(AttendanceSchedule.fromMap)
        .where((s) => activeCourses.containsKey(s.courseId))
        .map(
          (s) => AttendanceScheduleWithCourse(
            course: activeCourses[s.courseId]!,
            schedule: s,
          ),
        )
        .toList(growable: false);
  }

  Future<AttendanceSchedule> saveSchedule(AttendanceSchedule schedule) async {
    final db = await _database.database;
    await db.insert(
      AppDatabase.tableAttendanceSchedules,
      schedule.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return schedule;
  }

  Future<void> setScheduleEnabled(String scheduleId, bool enabled) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableAttendanceSchedules,
      <String, Object?>{'is_enabled': enabled ? 1 : 0},
      where: 'id = ?',
      whereArgs: [scheduleId],
    );
  }

  Future<void> deleteSchedule(String scheduleId) async {
    final db = await _database.database;
    await db.delete(
      AppDatabase.tableAttendanceSchedules,
      where: 'id = ?',
      whereArgs: [scheduleId],
    );
  }

  Future<void> markScheduleLeadNotified(
    String scheduleId,
    String ymdDate,
  ) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableAttendanceSchedules,
      <String, Object?>{'last_notified_date': ymdDate},
      where: 'id = ?',
      whereArgs: [scheduleId],
    );
  }

  Future<void> markScheduleOpenNotified(
    String scheduleId,
    String ymdDate,
  ) async {
    final db = await _database.database;
    await db.update(
      AppDatabase.tableAttendanceSchedules,
      <String, Object?>{'last_open_notified_date': ymdDate},
      where: 'id = ?',
      whereArgs: [scheduleId],
    );
  }

  /// Mendeteksi pola jadwal mingguan dari riwayat sesi SPADA dan menyimpannya
  /// untuk mata kuliah ini tanpa menduplikasi jam yang sudah ada.
  Future<int> importSchedulesFromSessions(SiteCourse course) async {
    final sessions = await getAttendanceSessionsByCourse(course.id);
    if (sessions.isEmpty) return 0;

    final existing = await getSchedulesByCourse(course.id);
    final existingSlots = <(int, int, int)>{
      for (final e in existing) (e.weekday, e.startMinute, e.endMinute),
    };

    final regular = sessions.where((s) {
      final d = s.description.toLowerCase();
      return !d.contains('uas') &&
          !d.contains('uts') &&
          !d.contains('ets') &&
          !d.contains('eas');
    }).toList();
    final pool = regular.isNotEmpty ? regular : sessions;

    // Hitung frekuensi setiap (weekday, startMinute, endMinute).
    final counts = <(int, int, int), int>{};
    for (final s in pool) {
      final st = DateTime.fromMillisecondsSinceEpoch(s.startAt);
      final en = DateTime.fromMillisecondsSinceEpoch(s.endAt);
      final key = (
        st.weekday,
        st.hour * 60 + st.minute,
        en.hour * 60 + en.minute,
      );
      counts[key] = (counts[key] ?? 0) + 1;
    }

    // Ambil pola dominan (minimal 2 kemunculan jika banyak sesi, atau semua jika < 3).
    final minOccurrences = pool.length >= 3 ? 2 : 1;
    var added = 0;
    for (final entry in counts.entries) {
      if (entry.value < minOccurrences) continue;
      if (existingSlots.contains(entry.key)) continue;
      final (weekday, startMin, endMin) = entry.key;
      if (endMin <= startMin) continue;
      await saveSchedule(
        AttendanceSchedule(
          id: newId(),
          siteId: course.siteId,
          courseId: course.id,
          weekday: weekday,
          startMinute: startMin,
          endMinute: endMin,
          leadMinutes: course.attendanceLeadMinutes,
          label: null,
        ),
      );
      existingSlots.add(entry.key);
      added++;
    }
    return added;
  }

  // --- Ringkasan UI ---

  Future<List<CourseSummary>> getCourseSummaries(
    String siteId, {
    bool currentSemesterOnly = true,
    int? nowMs,
  }) async {
    final courses = await getCoursesBySite(
      siteId,
      currentSemesterOnly: currentSemesterOnly,
    );
    if (courses.isEmpty) return const <CourseSummary>[];

    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    final db = await _database.database;

    final itemRows = await db.query(
      AppDatabase.tableCourseItems,
      where: 'site_id = ?',
      whereArgs: [siteId],
    );
    final schedRows = await db.query(
      AppDatabase.tableAttendanceSchedules,
      where: 'site_id = ? AND is_enabled = 1',
      whereArgs: [siteId],
    );
    final sessRows = await db.query(
      AppDatabase.tableAttendanceSessions,
      where: 'site_id = ? AND end_at >= ?',
      whereArgs: [siteId, now],
      orderBy: 'start_at ASC',
    );

    final itemsByCourse = <String, List<CourseItem>>{};
    for (final r in itemRows) {
      final it = CourseItem.fromMap(r);
      itemsByCourse.putIfAbsent(it.courseId, () => <CourseItem>[]).add(it);
    }

    final schedCountByCourse = <String, int>{};
    for (final r in schedRows) {
      final cid = r['course_id']! as String;
      schedCountByCourse[cid] = (schedCountByCourse[cid] ?? 0) + 1;
    }

    final sessByCourse = <String, List<AttendanceSession>>{};
    for (final r in sessRows) {
      final s = AttendanceSession.fromMap(r);
      sessByCourse.putIfAbsent(s.courseId, () => <AttendanceSession>[]).add(s);
    }

    return courses.map((course) {
      final items = itemsByCourse[course.id] ?? const <CourseItem>[];
      var totalTasks = 0;
      var pendingTasks = 0;
      var materialCount = 0;
      int? nextDueAt;
      String? nextDueTitle;

      for (final it in items) {
        if (it.category == CourseItemCategory.task) {
          totalTasks++;
          if (!it.isCompleted) pendingTasks++;
          if (!it.isCompleted &&
              it.dueAt != null &&
              it.dueAt! >= now &&
              (nextDueAt == null || it.dueAt! < nextDueAt)) {
            nextDueAt = it.dueAt;
            nextDueTitle = it.title;
          }
        } else if (it.category == CourseItemCategory.material) {
          materialCount++;
        }
      }

      final activeSessions =
          sessByCourse[course.id] ?? const <AttendanceSession>[];
      AttendanceSession? openSession;
      int? nextAttStart;
      for (final s in activeSessions) {
        if (s.canSubmitNow || s.isOpenAt(now)) {
          openSession ??= s;
        } else if (s.startAt > now &&
            (nextAttStart == null || s.startAt < nextAttStart)) {
          nextAttStart = s.startAt;
        }
      }

      return CourseSummary(
        course: course,
        totalTasks: totalTasks,
        pendingTasks: pendingTasks,
        materialCount: materialCount,
        scheduleCount: schedCountByCourse[course.id] ?? 0,
        nextDueAt: nextDueAt,
        nextDueTitle: nextDueTitle,
        openAttendanceSession: openSession,
        nextAttendanceStartAt: nextAttStart,
      );
    }).toList(growable: false);
  }

  /// Menghapus seluruh data akademik per-akun (matkul, tugas, materi, presensi,
  /// dan jadwal presensi) untuk [siteId] secara atomik saat logout atau ganti akun.
  /// Tidak menyentuh `custom_sounds` maupun kredensial tersimpan.
  Future<void> clearAllAcademicDataForSite(String siteId) async {
    final db = await _database.database;
    await db.transaction((txn) async {
      await txn.delete(
        AppDatabase.tableAttendanceSessions,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      await txn.delete(
        AppDatabase.tableAttendanceSchedules,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      await txn.delete(
        AppDatabase.tableCourseItems,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      await txn.delete(
        AppDatabase.tableSiteCourses,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      await txn.delete(
        AppDatabase.tableNotificationInbox,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
      await txn.delete(
        AppDatabase.tablePendingBackupAlarms,
        where: 'site_id = ?',
        whereArgs: [siteId],
      );
    });
  }

  static String _sessionKey(int startAt, int endAt) => '$startAt:$endAt';
}

