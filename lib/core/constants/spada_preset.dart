import '../../data/models/site_profile.dart';
import '../utils/user_agent_helper.dart';

/// Konfigurasi bawaan portal SPADA UPNYK (hasil inspeksi Fase 0 & pasca-login).
abstract final class SpadaPreset {
  static const String name = 'SPADA UPNYK';
  static const String baseUrl = 'https://spada.upnyk.ac.id';
  static const String loginUrlPattern = '/login/index.php';
  static const String usernameSelector = '#username';
  static const String passwordSelector = '#password';
  static const String submitSelector = '#loginbtn';
  // Terverifikasi: GET /my/ mengembalikan 200 saat login dan 303 ke
  // /login/index.php saat sesi habis.
  static const String keepAliveUrl = 'https://spada.upnyk.ac.id/my/';
  static const int keepAliveIntervalSec = 900;
  static const NotificationMode notificationMode = NotificationMode.restPoll;
  static const String notificationEndpoint =
      'https://spada.upnyk.ac.id/lib/ajax/service.php?sesskey={{sesskey}}&info=message_popup_get_popup_notifications';
  static const String notificationMethod = 'POST';
  static const int notificationPollIntervalSec = 120;
  static const String notificationDomSelector =
      '#nav-notification-popover-container .count-container';
  static const String notificationJsonMapping = '''{
  "itemsPath": "0.data.notifications",
  "id": "id",
  "title": "subject",
  "body": "smallmessage",
  "url": "contexturl",
  "tag": "component",
  "timestamp": "timecreated",
  "skipRead": true,
  "unreadCountPreflight": true,
  "requestBody": [
    {
      "index": 0,
      "methodname": "message_popup_get_popup_notifications",
      "args": {
        "limit": 20,
        "offset": 0,
        "useridto": "{{userid}}"
      }
    }
  ]
}''';

  static SiteProfile createProfile({
    required String id,
    int? nowMs,
    String? userAgent,
  }) {
    final ts = nowMs ?? DateTime.now().millisecondsSinceEpoch;
    return SiteProfile(
      id: id,
      name: name,
      baseUrl: baseUrl,
      loginUrlPattern: loginUrlPattern,
      usernameSelector: usernameSelector,
      passwordSelector: passwordSelector,
      submitSelector: submitSelector,
      userAgent: userAgent ?? UserAgentHelper.defaultUserAgent,
      keepAliveUrl: keepAliveUrl,
      keepAliveIntervalSec: keepAliveIntervalSec,
      notificationMode: notificationMode,
      notificationEndpoint: notificationEndpoint,
      notificationHttpMethod: notificationMethod,
      notificationJsonMapping: notificationJsonMapping,
      notificationDomSelector: notificationDomSelector,
      notificationPollIntervalSec: notificationPollIntervalSec,
      createdAt: ts,
      updatedAt: ts,
    );
  }
}
