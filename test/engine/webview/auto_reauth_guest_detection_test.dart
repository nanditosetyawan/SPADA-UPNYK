import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:webvault/core/constants/spada_preset.dart';
import 'package:webvault/core/security/circuit_breaker.dart';
import 'package:webvault/data/repositories/site_repository.dart';
import 'package:webvault/engine/webview/auto_reauth_controller.dart';
import 'package:webvault/engine/webview/cookie_sync_manager.dart';
import 'package:webvault/engine/webview/js_scripts.dart';

class _StubSiteRepository implements SiteRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubCookieSyncManager implements CookieSyncManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeWebViewController implements InAppWebViewController {
  _FakeWebViewController(this._onEval);

  final Future<dynamic> Function(String source) _onEval;

  @override
  Future<dynamic> evaluateJavascript({
    required String source,
    ContentWorld? contentWorld,
  }) =>
      _onEval(source);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  group('AutoReauthController & JsScripts deteksi sesi guest SPADA', () {
    final site = SpadaPreset.createProfile(id: 'spada-guest-test');
    final controller = AutoReauthController(
      site: site,
      sites: _StubSiteRepository(),
      cookieSync: _StubCookieSyncManager(),
      circuitBreaker: CircuitBreaker(),
    );

    test('loginUri menyelesaikan pola login relatif dan absolut dengan benar', () {
      expect(
        controller.loginUri.toString(),
        'https://spada.upnyk.ac.id/login/index.php',
      );

      final absSite = site.copyWith(
        id: 'sso',
        name: 'Portal',
        baseUrl: 'https://portal.kampus.ac.id/app/',
        loginUrlPattern: 'https://sso.kampus.ac.id/login',
      );
      final absCtrl = AutoReauthController(
        site: absSite,
        sites: _StubSiteRepository(),
        cookieSync: _StubCookieSyncManager(),
        circuitBreaker: CircuitBreaker(),
      );
      expect(
        absCtrl.loginUri.toString(),
        'https://sso.kampus.ac.id/login',
      );
    });

    test('detectMoodleGuestState memeriksa marker autentikasi Moodle dan tautan masuk', () {
      expect(JsScripts.detectMoodleGuestState, contains('.usermenu .userbutton'));
      expect(JsScripts.detectMoodleGuestState, contains('logout.php'));
      expect(
        JsScripts.detectMoodleGuestState,
        contains('#nav-notification-popover-container'),
      );
      expect(JsScripts.detectMoodleGuestState, contains('notloggedin'));
      expect(JsScripts.detectMoodleGuestState, contains('/login/index.php'));
    });

    test('detectGuestLoginUrl mengembalikan loginUrl saat berada di beranda guest SPADA', () async {
      final web = _FakeWebViewController((source) async {
        expect(source, JsScripts.detectMoodleGuestState);
        return <String, dynamic>{
          'guest': true,
          'loginUrl': 'https://spada.upnyk.ac.id/login/index.php',
        };
      });

      final url = await controller.detectGuestLoginUrl(web);
      expect(url, 'https://spada.upnyk.ac.id/login/index.php');
    });

    test('detectGuestLoginUrl fallback ke loginUri jika loginUrl dari DOM kosong', () async {
      final web = _FakeWebViewController(
        (_) async => '{"guest": true, "loginUrl": ""}',
      );

      final url = await controller.detectGuestLoginUrl(web);
      expect(url, 'https://spada.upnyk.ac.id/login/index.php');
    });

    test('detectGuestLoginUrl mengembalikan null saat sesi sudah login atau konteks JS error', () async {
      final loggedInWeb = _FakeWebViewController(
        (_) async => <String, dynamic>{'guest': false, 'loginUrl': ''},
      );
      expect(await controller.detectGuestLoginUrl(loggedInWeb), isNull);

      final navigatingWeb = _FakeWebViewController(
        (_) async => throw StateError('Context destroyed during navigation'),
      );
      expect(await controller.detectGuestLoginUrl(navigatingWeb), isNull);
    });
  });
}
