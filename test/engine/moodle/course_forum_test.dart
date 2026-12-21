import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/core/theme/app_tokens.dart';
import 'package:webvault/data/models/attendance_schedule.dart';
import 'package:webvault/data/models/attendance_session.dart';
import 'package:webvault/data/models/course_forum.dart';
import 'package:webvault/data/models/course_item.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/data/models/site_profile.dart';
import 'package:webvault/engine/moodle/spada_parser.dart';
import 'package:webvault/engine/moodle/spada_sync_service.dart';
import 'package:webvault/presentation/providers/academic_provider.dart';
import 'package:webvault/presentation/providers/app_providers.dart';
import 'package:webvault/presentation/screens/course_detail_screen.dart';
import 'package:webvault/presentation/screens/course_forum_screen.dart';

class _MemVault extends SecureVaultService {
  @override
  Future<AppSecurityConfig> readSecurityConfig() async =>
      const AppSecurityConfig();
}

SiteProfile _demoSite() => SpadaPreset.createProfile(id: 'spada_forum', nowMs: 1);

SiteCourse _demoCourse() => const SiteCourse(
      id: 'c_forum',
      siteId: 'spada_forum',
      remoteCourseId: 55687,
      shortname: 'IAK',
      fullname: 'Integrasi Aplikasi Korporasi SI-A (20261)',
      semesterCode: '20261',
      viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=55687',
    );

void main() {
  group('Simulasi 10x Forum & Pengumuman Dosen SPADA', () {
    test(
        'Skenario 1-3: parseForumIndexHtml, locked/pinned Moodle HTML, dan tabel terstruktur + deduplikasi nama',
        () {
      const indexHtml = '''
      <html><body>
        <nav><a href="/course/view.php?id=55687">Sidebar</a></nav>
        <div id="region-main">
          <table class="generaltable">
            <tbody>
              <tr>
                <td class="cell c0"><a href="view.php?f=77829">Diskusi Umum</a></td>
                <td class="cell c1"><p>Tanya jawab materi</p></td>
                <td class="cell c2"><a href="view.php?f=77829">4</a></td>
              </tr>
              <tr>
                <td class="cell c0"><a href="view.php?f=77827">Pengumuman</a></td>
                <td class="cell c1"><p>Informasi kuliah resmi</p></td>
                <td class="cell c2"><a href="view.php?f=77827">2</a></td>
              </tr>
            </tbody>
          </table>
        </div>
      </body></html>
      ''';
      final idxReport = SpadaParser.parseForumIndexHtml(
        55687,
        'IAK',
        indexHtml,
        nowMs: 1000,
        baseOrigin: 'https://spada.upnyk.ac.id',
      );
      // Pengumuman selalu diprioritaskan di posisi pertama.
      expect(idxReport.forums, hasLength(2));
      expect(idxReport.forums.first.name, 'Pengumuman');
      expect(idxReport.forums.first.forumId, 77827);
      expect(idxReport.forums.first.discussionsCount, 2);
      expect(idxReport.forums.first.isAnnouncementForum, isTrue);

      // Tabel Learning forums Moodle (6 kolom: Section, Forum, Desc, Discussions, Unread, Track)
      const learningForumsHtml = '''
      <div id="region-main">
        <table class="generaltable">
          <tbody>
            <tr>
              <td class="cell c0"><a href="view.php?f=69298">Pengumuman</a></td>
              <td class="cell c1">Berita dan pengumuman</td>
              <td class="cell c2">0</td>
              <td class="cell c3">Yes</td>
              <td class="cell c4">Default</td>
            </tr>
          </tbody>
        </table>
        <table class="generaltable">
          <tbody>
            <tr>
              <td class="cell c0">DEMOKRASI PANCASILA</td>
              <td class="cell c1"><a href="view.php?f=72485">DISKUSI PEMILU</a></td>
              <td class="cell c2"></td>
              <td class="cell c3"><a href="view.php?f=72485">4</a></td>
              <td class="cell c4">No</td>
              <td class="cell c5">Default</td>
            </tr>
          </tbody>
        </table>
      </div>
      ''';
      final learningIdx = SpadaParser.parseForumIndexHtml(
        48569,
        'Pendidikan Kewarganegaraan SI-D',
        learningForumsHtml,
        nowMs: 1000,
        baseOrigin: 'https://spada.upnyk.ac.id',
      );
      expect(learningIdx.forums, hasLength(2));
      expect(learningIdx.forums[0].discussionsCount, 0);
      expect(learningIdx.forums[1].name, 'DISKUSI PEMILU');
      expect(learningIdx.forums[1].discussionsCount, 4);

      const discHtml = '''
      <div id="discussion-list-1" data-cmid="797870" data-name="Pengumuman">
        <div id="intro"><div class="no-overflow"><p>Ikuti info UAS di sini.</p></div></div>
        <table class="discussion-list">
          <tbody>
            <tr data-region="discussion-list-item" data-discussionid="63884" class="pinned">
              <th class="topic">
                <a href="https://spada.upnyk.ac.id/mod/forum/discuss.php?d=63884">Jadwal Responsi UAS</a>
                <span data-region="locked-label" hidden>Locked</span>
              </th>
              <td class="author">
                <img src="https://spada.upnyk.ac.id/theme/image.php/boost/core/1/u/f2" />
                <div class="author-info">
                  <div class="text-truncate">Andi Joko Andi Joko</div>
                </div>
                <time data-timestamp="1765000000">10 Des 2026</time>
              </td>
              <td class="text-center"><span>3</span></td>
            </tr>
            <tr data-region="discussion-list-item" data-discussionid="63885">
              <th class="topic">
                <a href="https://spada.upnyk.ac.id/mod/forum/discuss.php?d=63885">Topik Terkunci</a>
                <span data-region="locked-label">Locked</span>
              </th>
              <td class="author">
                <img src="https://spada.upnyk.ac.id/pluginfile.php/12/user/icon/f1.png" />
                <div class="author-info">
                  <div class="text-truncate">Budi Santoso</div>
                </div>
                <time data-timestamp="1765005000">11 Des 2026</time>
              </td>
              <td class="text-center"><span>0</span></td>
            </tr>
          </tbody>
        </table>
      </div>
      ''';
      final discReport = SpadaParser.parseForumDiscussionsHtml(
        77827,
        'Pengumuman',
        discHtml,
        nowMs: 2000,
        baseOrigin: 'https://spada.upnyk.ac.id',
      );
      expect(discReport.introText, 'Ikuti info UAS di sini.');
      expect(discReport.discussions, hasLength(2));
      expect(discReport.discussions[0].isPinned, isTrue);
      expect(discReport.discussions[0].isLocked, isFalse);
      expect(discReport.discussions[0].authorName, 'Andi Joko');
      expect(discReport.discussions[0].authorAvatarUrl, isNull); // default f2 diabaikan
      expect(discReport.discussions[0].replyCount, 3);
      expect(discReport.discussions[1].isLocked, isTrue);
      expect(discReport.discussions[1].authorName, 'Budi Santoso');
      expect(discReport.discussions[1].authorAvatarUrl,
          'https://spada.upnyk.ac.id/pluginfile.php/12/user/icon/f1.png');

      const threadHtml = '''
      <div id="region-main">
        <h3 class="discussionname">Jadwal Responsi UAS</h3>
        <article data-post-id="201" data-region="post">
          <header>
            <h3 data-region-content="forum-post-core-subject">Jadwal Responsi UAS</h3>
            <a href="https://spada.upnyk.ac.id/user/view.php?id=9">Andi Joko Andi Joko</a>
            <time datetime="2026-12-10T08:00:00+07:00">10 Des 2026, 08:00</time>
          </header>
          <div class="post-content-container">
            <p>Pembagian sesi:</p>
            <table>
              <tr><th>Kelompok</th><th>Jam</th></tr>
              <tr><td>Kelompok 1</td><td>08:00 WIB</td></tr>
            </table>
            <img src="/pluginfile.php/99/mod_forum/post/201/jadwal.png" />
          </div>
          <div class="attachments">
            <a href="/pluginfile.php/99/mod_forum/attachment/201/panduan.pdf?forcedownload=1">panduan.pdf</a>
          </div>
        </article>
        <div class="indent" data-region="replies-container">
          <article data-post-id="202" data-region="post">
            <header>
              <a href="https://spada.upnyk.ac.id/user/view.php?id=10">Siti Aminah</a>
              <time datetime="2026-12-10T09:15:00+07:00">10 Des 2026, 09:15</time>
            </header>
            <div class="post-content-container"><p>Baik Pak, siap.</p></div>
          </article>
        </div>
      </div>
      ''';
      final threadReport = SpadaParser.parseForumDiscussionPostsHtml(
        63884,
        'Jadwal Responsi UAS',
        threadHtml,
        nowMs: 3000,
        baseOrigin: 'https://spada.upnyk.ac.id',
      );
      expect(threadReport.posts, hasLength(2));
      expect(threadReport.posts[0].depth, 0);
      expect(threadReport.posts[0].authorName, 'Andi Joko');
      expect(threadReport.posts[0].bodyText, contains('Kelompok | Jam'));
      expect(threadReport.posts[0].bodyText, contains('Kelompok 1 | 08:00 WIB'));
      expect(threadReport.posts[0].imageUrls, [
        'https://spada.upnyk.ac.id/pluginfile.php/99/mod_forum/post/201/jadwal.png',
      ]);
      expect(threadReport.posts[0].attachments.single.filename, 'panduan.pdf');
      expect(threadReport.posts[1].depth, 1);
      expect(threadReport.posts[1].bodyText, 'Baik Pak, siap.');
    });

    testWidgets(
      'Skenario 4-8: CourseDetailScreen (Nilai | Partisipan | Forum) -> CourseForumScreen -> ForumThreadScreen di 300x640',
      (tester) async {
        final site = _demoSite();
        final course = _demoCourse();

        await tester.binding.setSurfaceSize(const Size(300, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              secureVaultProvider.overrideWithValue(_MemVault()),
              courseDetailProvider(course.id).overrideWith(
                (ref) async => CourseDetailData(
                  course: course,
                  items: const <CourseItem>[],
                  sessions: const <AttendanceSession>[],
                  schedules: const <AttendanceSchedule>[],
                ),
              ),
              courseForumsProvider.overrideWith(
                (ref, arg) async => CourseForumIndexFetchResult(
                  ok: true,
                  report: CourseForumIndexReport(
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                    forums: const [
                      CourseForumInfo(
                        forumId: 77827,
                        name: 'Pengumuman',
                        url: 'https://spada.upnyk.ac.id/mod/forum/view.php?f=77827',
                        isAnnouncementForum: true,
                      ),
                    ],
                    fetchedAt: 1000,
                  ),
                ),
              ),
              forumDiscussionsProvider.overrideWith(
                (ref, arg) async => const CourseForumDiscussionsFetchResult(
                  ok: true,
                  report: CourseForumDiscussionsReport(
                    forumId: 77827,
                    forumName: 'Pengumuman',
                    discussions: [
                      CourseForumDiscussion(
                        discussionId: 63884,
                        forumId: 77827,
                        subject: 'Info Kuliah Minggu 15',
                        url:
                            'https://spada.upnyk.ac.id/mod/forum/discuss.php?d=63884',
                        authorName: 'Dosen Pengampu',
                        createdLabel: '18 Des 2026',
                        replyCount: 1,
                        isPinned: true,
                      ),
                    ],
                    fetchedAt: 1000,
                  ),
                ),
              ),
              forumThreadProvider.overrideWith(
                (ref, arg) async => const CourseForumThreadFetchResult(
                  ok: true,
                  report: CourseForumThreadReport(
                    discussionId: 63884,
                    subject: 'Info Kuliah Minggu 15',
                    posts: [
                      CourseForumPost(
                        postId: 1,
                        subject: 'Info Kuliah Minggu 15',
                        authorName: 'Dosen Pengampu',
                        postedLabel: '18 Des 2026, 09:00',
                        bodyText: 'Kuliah berlangsung sinkron via SPADA.',
                        isInitialPost: true,
                      ),
                    ],
                    fetchedAt: 1000,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: MediaQuery(
                data: const MediaQueryData(
                  size: Size(300, 640),
                  disableAnimations: true,
                ),
                child: CourseDetailScreen(site: site, courseId: course.id),
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('course_detail_grades_btn')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('course_detail_participants_btn')),
          findsOneWidget,
        );
        final forumBtn = find.byKey(const ValueKey('course_detail_forum_btn'));
        expect(forumBtn, findsOneWidget);
        expect(find.text('Nilai'), findsOneWidget);
        expect(find.text('Partisipan'), findsOneWidget);
        expect(find.text('Forum & Pengumuman'), findsOneWidget);

        await tester.tap(forumBtn);
        await tester.pumpAndSettle();

        expect(find.byType(CourseForumScreen), findsOneWidget);
        expect(find.text('Info Kuliah Minggu 15'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('forum_disc_63884')));
        await tester.pumpAndSettle();

        expect(find.byType(ForumThreadScreen), findsOneWidget);
        expect(find.text('Kuliah berlangsung sinkron via SPADA.'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Skenario 9-10: CourseForumScreen state authExpired & forum kosong aman tanpa crash',
      (tester) async {
        final site = _demoSite();
        final course = _demoCourse();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              courseForumsProvider.overrideWith(
                (ref, arg) async => const CourseForumIndexFetchResult(
                  ok: false,
                  authExpired: true,
                  errorMessage: 'Sesi SPADA kedaluwarsa.',
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CourseForumScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Sesi SPADA kedaluwarsa'), findsOneWidget);

        // State kosong.
        await tester.pumpWidget(
          ProviderScope(
            key: UniqueKey(),
            overrides: [
              courseForumsProvider.overrideWith(
                (ref, arg) async => CourseForumIndexFetchResult(
                  ok: true,
                  report: CourseForumIndexReport(
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                    forums: const [],
                    fetchedAt: 1000,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CourseForumScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.text('Belum ada forum'), findsOneWidget);
        expect(find.text('Buka di SPADA Web'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Skenario 11: Relatif view.php?f=... pada index forum diselesaikan ke /mod/forum/ & 404 UI aman di 300x640',
      (tester) async {
        const indexHtmlWithRelativeLink = '''
<div role="main">
  <table class="generaltable">
    <tbody>
      <tr>
        <td class="cell c0"><a href="view.php?f=73505">Announcements</a></td>
        <td class="cell c1">General news and announcements</td>
        <td class="cell c2">0</td>
      </tr>
    </tbody>
  </table>
</div>
''';
        final parsed = SpadaParser.parseForumIndexHtml(
          51365,
          'Audit TI SI-A (20261)',
          indexHtmlWithRelativeLink,
          nowMs: 1000,
          baseOrigin: 'https://spada.upnyk.ac.id',
        );
        expect(parsed.forums, hasLength(1));
        expect(
          parsed.forums.first.url,
          'https://spada.upnyk.ac.id/mod/forum/view.php?f=73505',
        );
        expect(
          SpadaSyncService.normalizeForumUrl(
            'https://spada.upnyk.ac.id',
            'https://spada.upnyk.ac.id/view.php?f=73505',
          ),
          'https://spada.upnyk.ac.id/mod/forum/view.php?f=73505',
        );

        final site = _demoSite();
        final course = _demoCourse();
        await tester.binding.setSurfaceSize(const Size(300, 640));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              courseForumsProvider.overrideWith(
                (ref, arg) async => CourseForumIndexFetchResult(
                  ok: true,
                  report: parsed,
                ),
              ),
              forumDiscussionsProvider.overrideWith(
                (ref, arg) async => const CourseForumDiscussionsFetchResult(
                  ok: false,
                  errorMessage: 'Gagal memuat topik forum (HTTP 404).',
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CourseForumScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Topik forum tidak tersedia'), findsOneWidget);
        expect(find.text('Coba lagi'), findsOneWidget);
        expect(find.text('Buka di SPADA Web'), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Skenario 12: Card intro "Berita dan pengumuman" dihilangkan tanpa menggeser posisi vertikal empty state',
      (tester) async {
        final site = _demoSite();
        final course = _demoCourse();
        await tester.binding.setSurfaceSize(const Size(390, 844));
        addTearDown(() => tester.binding.setSurfaceSize(null));

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              courseForumsProvider.overrideWith(
                (ref, arg) async => CourseForumIndexFetchResult(
                  ok: true,
                  report: CourseForumIndexReport(
                    remoteCourseId: course.remoteCourseId,
                    courseName: course.fullname,
                    forums: const [
                      CourseForumInfo(
                        forumId: 77827,
                        name: 'Pengumuman',
                        url: 'https://spada.upnyk.ac.id/mod/forum/view.php?f=77827',
                        isAnnouncementForum: true,
                      ),
                    ],
                    fetchedAt: 1000,
                  ),
                ),
              ),
              forumDiscussionsProvider.overrideWith(
                (ref, arg) async => const CourseForumDiscussionsFetchResult(
                  ok: true,
                  report: CourseForumDiscussionsReport(
                    forumId: 77827,
                    forumName: 'Pengumuman',
                    introText: 'Berita dan pengumuman',
                    discussions: [],
                    fetchedAt: 1000,
                  ),
                ),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.light(),
              home: CourseForumScreen(site: site, course: course),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.text('Berita dan pengumuman'), findsNothing);
        final titleFinder = find.text('Belum ada topik di Pengumuman');
        final btnFinder = find.text('Buka di SPADA Web');
        expect(titleFinder, findsOneWidget);
        expect(btnFinder, findsOneWidget);

        // Posisi vertikal blok kosong tetap terjaga (tidak naik mepet header):
        // jarak dari bagian atas area scroll ke judul >= 180dp (~8dp + 108dp padding + 60dp ikon + 16dp spasi).
        final scrollTop = tester.getTopLeft(find.byType(Scrollable)).dy;
        final titleTop = tester.getTopLeft(titleFinder).dy;
        expect(titleTop - scrollTop, greaterThanOrEqualTo(180.0));
        expect(tester.takeException(), isNull);
      },
    );
  });
}
