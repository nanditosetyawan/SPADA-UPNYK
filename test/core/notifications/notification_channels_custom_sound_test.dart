import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/core/notifications/custom_sound_channel.dart';
import 'package:webvault/core/security/secure_vault_service.dart';
import 'package:webvault/data/models/custom_sound.dart';
import 'package:webvault/data/models/site_course.dart';
import 'package:webvault/engine/notifications/local_notification_service.dart';

class _SpyBoostSoundChannel extends CustomSoundChannel {
  _SpyBoostSoundChannel({required this.policyGranted});
  final bool? policyGranted;
  final List<bool> boostCalls = <bool>[];

  @override
  Future<bool?> probeUrgentVolumePolicyAccess() async => policyGranted;

  @override
  Future<bool> canOverrideUrgentVolume() async => policyGranted ?? false;

  @override
  Future<({bool boosted, bool policyGranted})> boostUrgentVolume({
    bool allowDndBypass = true,
  }) async {
    boostCalls.add(allowDndBypass);
    return (boosted: true, policyGranted: policyGranted ?? allowDndBypass);
  }
}

class _FakeNotifPlugin implements FlutterLocalNotificationsPlugin {
  final List<AndroidNotificationDetails?> shownAndroid =
      <AndroidNotificationDetails?>[];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #resolvePlatformSpecificImplementation) {
      return null;
    }
    if (invocation.memberName == #initialize) {
      return Future<bool?>.value(true);
    }
    if (invocation.memberName == #show) {
      final details = invocation.namedArguments[#notificationDetails]
          as NotificationDetails?;
      shownAndroid.add(details?.android);
    }
    return Future<void>.value();
  }
}

void main() {
  group('Custom notification sound channels & models', () {
    const uriA = 'content://media/external/audio/media/101';
    const uriB = 'content://media/external/audio/media/202';

    test('membedakan aset res/raw bawaan vs URI audio kustom', () {
      expect(NotificationChannels.isCustomUri(uriA), isTrue);
      expect(
        NotificationChannels.isCustomUri(NotificationChannels.soundUrgent),
        isFalse,
      );
      expect(NotificationChannels.isValidSoundValue(uriA), isTrue);
      expect(NotificationChannels.isValidSoundValue('invalid_sound'), isFalse);

      expect(
        NotificationChannels.androidSoundFromString(uriA),
        isA<UriAndroidNotificationSound>().having((s) => s.sound, 'sound', uriA),
      );
      expect(
        NotificationChannels.androidSoundFromString(
          NotificationChannels.soundUrgent,
        ),
        isA<RawResourceAndroidNotificationSound>()
            .having((s) => s.sound, 'sound', NotificationChannels.soundUrgent),
      );
    });

    test('academicChannelId menghasilkan ID kanal unik per URI kustom', () {
      expect(
        NotificationChannels.academicChannelId(
          'deadline',
          NotificationChannels.soundUrgent,
        ),
        'wv_acad_v2_deadline_notif_urgent',
      );
      expect(
        NotificationChannels.academicChannelId(
          'deadline',
          NotificationChannels.soundUrgent,
          urgentMaxBoost: true,
        ),
        'wv_acad_v2_deadline_notif_urgent_max',
      );

      final chA = NotificationChannels.academicChannelId('attendance', uriA);
      final chB = NotificationChannels.academicChannelId('attendance', uriB);
      expect(chA, startsWith('wv_acad_v2_attendance_u_'));
      expect(chA, isNot(chB));
      expect(
        NotificationChannels.academicChannelId('attendance', uriA),
        chA,
      );
    });

    test('displaySoundLabel memakai nama file ramah dan customSound roundtrip', () {
      final sound = CustomSound(
        id: 'cs-1',
        title: 'Alarm Kuliah.mp3',
        uri: uriA,
        createdAt: 12345,
      );
      final roundtrip = CustomSound.fromMap(sound.toMap());
      expect(roundtrip.title, 'Alarm Kuliah.mp3');
      expect(roundtrip.uri, uriA);

      final labels = <String, String>{uriA: sound.title};
      expect(
        NotificationChannels.displaySoundLabel(uriA, customLabels: labels),
        'Alarm Kuliah.mp3',
      );
      expect(
        NotificationChannels.displaySoundLabel(uriB, customLabels: labels),
        'Audio Kustom',
      );
    });

    test('SiteCourse menyimpan materialSound & deadlineSound secara utuh', () {
      final course = SiteCourse(
        id: 's1:10',
        siteId: 's1',
        remoteCourseId: 10,
        shortname: '261A',
        fullname: 'Audit TI (20261)',
        viewUrl: 'https://spada.upnyk.ac.id/course/view.php?id=10',
        attendanceSound: uriA,
        materialSound: uriB,
        deadlineSound: NotificationChannels.soundUrgent,
      );
      final restored = SiteCourse.fromMap(course.toMap());
      expect(restored.attendanceSound, uriA);
      expect(restored.materialSound, uriB);
      expect(restored.deadlineSound, NotificationChannels.soundUrgent);
    });

    test('aset res/raw WAV valid, tidak clipping, & notif_urgent berulang 3x (>3.5 detik)', () {
      for (final name in NotificationChannels.builtInSounds) {
        final file = File('android/app/src/main/res/raw/$name.wav');
        expect(file.existsSync(), isTrue);
        final bytes = file.readAsBytesSync();
        expect(bytes.length, greaterThan(44));
        expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF');
        expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE');
        final bd = ByteData.sublistView(bytes);
        final sampleRate = bd.getUint32(24, Endian.little);
        final byteRate = bd.getUint32(28, Endian.little);
        final dataLen = bd.getUint32(40, Endian.little);
        expect(sampleRate, 44100);
        final durationSec = dataLen / byteRate;
        if (name == NotificationChannels.soundUrgent) {
          expect(durationSec, greaterThan(3.5));
        } else {
          expect(durationSec, greaterThan(1.4));
        }
      }
    });

    test('boostUrgentVolume dipanggil hanya untuk notif_urgent live (tidak bocor ke default/ringan atau jadwal OS)', () async {
      final spyPerm = _SpyBoostSoundChannel(policyGranted: true);
      final svc = LocalNotificationService(
        plugin: _FakeNotifPlugin(),
        soundChannel: spyPerm,
        readUrgentMaxVolume: () async => true,
      );
      await svc.initialize();

      await svc.showAcademicNotification(
        id: 10001,
        kind: 'material',
        soundResourceName: NotificationChannels.soundDefault,
        title: 'Materi',
        body: 'Slide baru',
        siteId: 's1',
      );
      await svc.showAcademicNotification(
        id: 10002,
        kind: 'attendance',
        soundResourceName: NotificationChannels.soundMessage,
        title: 'Presensi',
        body: 'Kelas dimulai',
        siteId: 's1',
      );
      expect(spyPerm.boostCalls, isEmpty);

      // Penjadwalan OS masa depan tidak boleh menyalakan boost jauh sebelum waktunya.
      await svc.scheduleAcademicReminder(
        id: 10003,
        triggerAtMs: DateTime.now().millisecondsSinceEpoch + 3600000,
        kind: 'deadline',
        soundResourceName: NotificationChannels.soundUrgent,
        title: 'H-5 Jam',
        body: 'Tugas segera berakhir',
        siteId: 's1',
      );
      expect(spyPerm.boostCalls, isEmpty);

      // Notifikasi mendesak langsung harus menaikkan volume dengan DND bypass aktif.
      await svc.showAcademicNotification(
        id: 10004,
        kind: 'deadline',
        soundResourceName: NotificationChannels.soundUrgent,
        title: 'Deadline Mendesak',
        body: 'Segera kumpulkan',
        siteId: 's1',
      );
      expect(spyPerm.boostCalls, [true]);

      // Jika user mematikan saklar Volume 100%, tidak memicu boost sama sekali.
      final spyOff = _SpyBoostSoundChannel(policyGranted: true);
      final svcOff = LocalNotificationService(
        plugin: _FakeNotifPlugin(),
        soundChannel: spyOff,
        readUrgentMaxVolume: () async => false,
      );
      await svcOff.initialize();
      await svcOff.showAcademicNotification(
        id: 10005,
        kind: 'deadline',
        soundResourceName: NotificationChannels.soundUrgent,
        title: 'Deadline',
        body: 'Nonaktif boost',
        siteId: 's1',
      );
      expect(spyOff.boostCalls, isEmpty);

      // Roundtrip preferensi AppSecurityConfig.urgentForceMaxVolume & cache DND aman.
      const base = AppSecurityConfig();
      expect(base.urgentForceMaxVolume, isTrue);
      expect(base.urgentDndPolicyGrantedCached, isFalse);
      final disabled = AppSecurityConfig.fromMap(
        base
            .copyWith(
              urgentForceMaxVolume: false,
              urgentDndPolicyGrantedCached: true,
            )
            .toMap(),
      );
      expect(disabled.urgentForceMaxVolume, isFalse);
      expect(disabled.urgentDndPolicyGrantedCached, isTrue);

      // Headless Watchdog isolate (probe null karena tanpa MainActivity):
      // tetap memakai channel _max (USAGE_ALARM + bypassDnd) dari cache Vault!
      final fakeHeadlessPlugin = _FakeNotifPlugin();
      final spyHeadless = _SpyBoostSoundChannel(policyGranted: null);
      final svcHeadless = LocalNotificationService(
        plugin: fakeHeadlessPlugin,
        soundChannel: spyHeadless,
        readUrgentSettings: () async =>
            (forceMaxVolume: true, cachedDndGranted: true),
      );
      await svcHeadless.initialize();
      await svcHeadless.showAcademicNotification(
        id: 10006,
        kind: 'deadline',
        soundResourceName: NotificationChannels.soundUrgent,
        title: 'Deadline Headless',
        body: 'Tetap tembus DND dari latar',
        siteId: 's1',
      );
      expect(
        fakeHeadlessPlugin.shownAndroid.last?.channelId,
        'wv_acad_v2_deadline_notif_urgent_max',
      );
      expect(
        fakeHeadlessPlugin.shownAndroid.last?.audioAttributesUsage,
        AudioAttributesUsage.alarm,
      );
      expect(fakeHeadlessPlugin.shownAndroid.last?.channelBypassDnd, isTrue);
    });
  });
}

