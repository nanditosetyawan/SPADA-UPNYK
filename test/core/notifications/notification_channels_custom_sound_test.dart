import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/constants/notification_channels.dart';
import 'package:webvault/data/models/custom_sound.dart';
import 'package:webvault/data/models/site_course.dart';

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
        'wv_acad_deadline_notif_urgent',
      );

      final chA = NotificationChannels.academicChannelId('attendance', uriA);
      final chB = NotificationChannels.academicChannelId('attendance', uriB);
      expect(chA, startsWith('wv_acad_attendance_u_'));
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
  });
}

