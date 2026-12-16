import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/app_constants.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/database/app_database.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/repositories/academic_repository.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/moodle/spada_course_image_helper.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';

class _StubAcademicRepo extends AcademicRepository {
  _StubAcademicRepo() : super(AppDatabase());

  final Map<String, String?> updatedPaths = <String, String?>{};

  @override
  Future<void> updateCourseImagePath(String courseId, String? localPath) async {
    updatedPaths[courseId] = localPath;
  }
}

class _StubSiteRepo extends SiteRepository {
  _StubSiteRepo() : super(AppDatabase(), SecureVaultService());

  @override
  Future<Map<String, dynamic>?> readSessionMeta(String siteId) async =>
      const <String, dynamic>{};

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  group('SpadaCourseImageHelper & SpadaParser metadata', () {
    test('normalizeCourseImageUrl menerima foto raster SPADA & menolak SVG bawaan', () {
      expect(
        SpadaCourseImageHelper.normalizeCourseImageUrl(
          'https://spada.upnyk.ac.id/pluginfile.php/9876/course/overviewfiles/banner.jpg',
        ),
        'https://spada.upnyk.ac.id/pluginfile.php/9876/course/overviewfiles/banner.jpg',
      );
      expect(
        SpadaCourseImageHelper.normalizeCourseImageUrl(
          '/pluginfile.php/9876/course/overviewfiles/cover.png?forcedownload=0',
          baseUrl: 'https://spada.upnyk.ac.id/course/view.php?id=101',
        ),
        'https://spada.upnyk.ac.id/pluginfile.php/9876/course/overviewfiles/cover.png?forcedownload=0',
      );
      expect(
        SpadaCourseImageHelper.normalizeCourseImageUrl(
          'data:image/svg+xml;base64,PHN2ZyB4bWxucz0iaHR0cDovL3d3dy53My5vcmcvMjAwMC9zdmciLz4=',
        ),
        isNull,
      );
      expect(
        SpadaCourseImageHelper.normalizeCourseImageUrl(
          'https://spada.upnyk.ac.id/theme/image.php/boost/core/1700/course/defaultimage.svg',
        ),
        isNull,
      );
      expect(SpadaCourseImageHelper.normalizeCourseImageUrl(''), isNull);
    });

    test('tryDecodeDataUriRaster mendekode PNG base64 valid & menolak korup', () {
      const tinyPngB64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final decoded = SpadaCourseImageHelper.tryDecodeDataUriRaster(
        'data:image/png;base64,$tinyPngB64',
      );
      expect(decoded, isNotNull);
      expect(decoded!.length, greaterThan(12));

      expect(
        SpadaCourseImageHelper.tryDecodeDataUriRaster(
          'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
        ),
        isNull,
      );
      expect(
        SpadaCourseImageHelper.tryDecodeDataUriRaster(
          'data:image/png;base64,NOT_BASE64!!!',
        ),
        isNull,
      );
    });

    test('parseEnrolledCoursesResponse mengekstrak courseimage, coursecategory, dan progress', () {
      final raw = jsonEncode([
        {
          'error': false,
          'data': {
            'courses': [
              {
                'id': 321,
                'fullname': 'Pengembangan Aplikasi Mobile (20261)',
                'shortname': 'IF-261-PAM',
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=321',
                'coursecategory': 'Informatika',
                'courseimage':
                    'https://spada.upnyk.ac.id/pluginfile.php/1234/course/overviewfiles/mobile.webp',
                'hasprogress': true,
                'progress': 65.4,
                'startdate': 1770000000,
              },
              {
                'id': 322,
                'fullname': 'Kecerdasan Buatan (20261)',
                'shortname': 'IF-261-AI',
                'viewurl': 'https://spada.upnyk.ac.id/course/view.php?id=322',
                'coursecategory': 'Informatika',
                'courseimage': 'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
                'hasprogress': false,
                'progress': 0,
              },
            ],
          },
        },
      ]);

      final res = SpadaParser.parseEnrolledCoursesResponse('spada_1', raw);
      expect(res.ok, isTrue);
      expect(res.courses, hasLength(2));

      final c1 = res.courses[0];
      expect(
        c1.courseImageUrl,
        'https://spada.upnyk.ac.id/pluginfile.php/1234/course/overviewfiles/mobile.webp',
      );
      expect(c1.courseCategory, 'Informatika');
      expect(c1.completionProgress, 65);

      final c2 = res.courses[1];
      expect(c2.courseImageUrl, isNull);
      expect(c2.courseCategory, 'Informatika');
      expect(c2.completionProgress, isNull);
    });

    test('SiteCourse toMap/fromMap/copyWith & databaseVersion >= v5 menjaga metadata banner utuh', () {
      expect(AppConstants.databaseVersion, greaterThanOrEqualTo(5));
      const course = SiteCourse(
        id: 's1:55',
        siteId: 's1',
        remoteCourseId: 55,
        shortname: 'IF-55',
        fullname: 'Rekayasa Perangkat Lunak',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=55',
        courseImageUrl:
            'https://spada.upnyk.ac.id/pluginfile.php/55/course/overviewfiles/rpl.jpg',
        courseImagePath: '/tmp/course_s1_55.img',
        courseCategory: 'Informatika',
        completionProgress: 80,
      );
      final restored = SiteCourse.fromMap(course.toMap());
      expect(restored.courseImageUrl, course.courseImageUrl);
      expect(restored.courseImagePath, course.courseImagePath);
      expect(restored.courseCategory, 'Informatika');
      expect(restored.completionProgress, 80);

      final cleared = restored.copyWith(courseImagePath: null);
      expect(cleared.courseImagePath, isNull);
      expect(cleared.courseImageUrl, course.courseImageUrl);
    });

    test('syncCourseImagesToLocalCache menyimpan gambar ke disk, skip bila sudah ada, dan clearCachedCourseImages membersihkannya', () async {
      final tmpDir = await Directory.systemTemp.createTemp('spada_course_img');
      addTearDown(() => tmpDir.delete(recursive: true));

      const tinyPngB64 =
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=';
      final site = SpadaPreset.createProfile(id: 'spada_test');
      final academic = _StubAcademicRepo();
      final sites = _StubSiteRepo();

      const course = SiteCourse(
        id: 'spada_test:77',
        siteId: 'spada_test',
        remoteCourseId: 77,
        shortname: 'IF-77',
        fullname: 'Sistem Operasi',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=77',
        courseImageUrl: 'data:image/png;base64,$tinyPngB64',
      );

      final savedCount = await SpadaCourseImageHelper.syncCourseImagesToLocalCache(
        site: site,
        sites: sites,
        academic: academic,
        courses: const <SiteCourse>[course],
        cacheDirOverride: tmpDir.path,
      );
      expect(savedCount, 1);
      final savedPath = academic.updatedPaths[course.id];
      expect(savedPath, isNotNull);
      expect(File(savedPath!).existsSync(), isTrue);

      // Panggilan kedua saat file sudah ada -> 0 unduhan ulang.
      final skippedCount =
          await SpadaCourseImageHelper.syncCourseImagesToLocalCache(
        site: site,
        sites: sites,
        academic: academic,
        courses: <SiteCourse>[course.copyWith(courseImagePath: savedPath)],
        cacheDirOverride: tmpDir.path,
      );
      expect(skippedCount, 0);

      // Bersihkan saat logout / ganti akun.
      await SpadaCourseImageHelper.clearCachedCourseImages(
        site.id,
        cacheDirOverride: tmpDir.path,
      );
      expect(File(savedPath).existsSync(), isFalse);
    });
  });
}
