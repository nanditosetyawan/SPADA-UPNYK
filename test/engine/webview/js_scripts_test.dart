import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/engine/webview/js_scripts.dart';

void main() {
  group('JsScripts', () {
    test('autoFill melakukan escaping jsonEncode untuk karakter berbahaya', () {
      const trickyUser = 'nim"2026\\test';
      const trickyPass = 'p\'a"s\\s\nline2\r\n__USERNAME__</script>';
      const trickySel = 'input[name="pass\\"x"]';

      final script = JsScripts.autoFill(
        usernameSelector: '#username',
        passwordSelector: trickySel,
        username: trickyUser,
        password: trickyPass,
      );

      // Mengandung JSON literal hasil jsonEncode, bukan teks mentah tak ter-escape.
      expect(script, contains(jsonEncode(trickyUser)));
      expect(script, contains(jsonEncode(trickyPass)));
      expect(script, contains(jsonEncode(trickySel)));

      // Single-pass template: __USERNAME__ di dalam password tidak ditimpa.
      final passLiteral = RegExp(r'PASSWORD = ("(?:[^"\\]|\\.)*")')
          .firstMatch(script)
          ?.group(1);
      expect(passLiteral, isNotNull);
      expect(jsonDecode(passLiteral!), trickyPass);

      final userLiteral = RegExp(r'USERNAME = ("(?:[^"\\]|\\.)*")')
          .firstMatch(script)
          ?.group(1);
      expect(userLiteral, isNotNull);
      expect(jsonDecode(userLiteral!), trickyUser);
    });

    test('autoFill memakai native value setter SPA-safe dan event input/change', () {
      final script = JsScripts.autoFill(
        usernameSelector: '#username',
        passwordSelector: '#password',
        username: 'u',
        password: 'p',
      );
      expect(script, contains('HTMLInputElement.prototype'));
      expect(script, contains('getOwnPropertyDescriptor'));
      expect(script, contains("new Event('input', { bubbles: true })"));
      expect(script, contains("new Event('change', { bubbles: true })"));
    });

    test('documentStartScripts menyertakan anti-idle, hook 401, dan Notification override', () {
      final scripts = JsScripts.documentStartScripts(
        forbiddenUrlPattern: r'/api/',
      );
      expect(scripts, hasLength(3));
      expect(scripts[0], contains('visibilityState'));
      expect(scripts[0], contains('visibilitychange'));
      expect(scripts[1], contains(JsScripts.authExpiredHandler));
      expect(scripts[1], contains(jsonEncode(r'/api/')));
      expect(scripts[2], contains(JsScripts.webNotificationHandler));
      expect(scripts[2], contains("'granted'"));
    });

    test('domObserver meng-escape selector dengan jsonEncode dan debounce 500ms', () {
      final script = JsScripts.domObserver(selector: '.badge[data-n="1"]');
      expect(script, contains(jsonEncode('.badge[data-n="1"]')));
      expect(script, contains('MutationObserver'));
      expect(script, contains('500'));
    });

    test('loginInteractionHook meng-escape selector dengan jsonEncode dan mendaftarkan handler',
        () {
      const trickySel = 'input[name="user\'x"]';
      final script = JsScripts.loginInteractionHook(
        usernameSelector: trickySel,
        passwordSelector: '#password',
        submitSelector: '#loginbtn',
      );
      expect(script, contains(jsonEncode(trickySel)));
      expect(script, contains(jsonEncode(JsScripts.loginCaptureHandler)));
      expect(script, contains(jsonEncode(JsScripts.loginFocusHandler)));
      expect(script, contains('__wvAutoSubmitting'));
    });
  });
}
