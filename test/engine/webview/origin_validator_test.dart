import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/engine/webview/origin_validator.dart';

void main() {
  group('OriginValidator', () {
    final validator = OriginValidator(
      baseUrl: 'https://spada.upnyk.ac.id',
      loginUrlPattern: '/login/index.php',
    );

    test('mengizinkan host persis dan subdomain sah', () {
      expect(validator.isAllowed('https://spada.upnyk.ac.id'), isTrue);
      expect(validator.isAllowed('https://SPADA.UPNYK.AC.ID/my/'), isTrue);
      expect(validator.isAllowed('https://cdn.spada.upnyk.ac.id'), isTrue);
      expect(validator.isAllowed('https://auth.spada.upnyk.ac.id:8443/cb'), isTrue);
    });

    test('mengizinkan host absolut dari loginUrlPattern', () {
      final ssoValidator = OriginValidator(
        baseUrl: 'https://portal.kampus.ac.id',
        loginUrlPattern: r'https://sso\.kampus\.ac\.id/auth',
      );
      expect(ssoValidator.isAllowed('https://sso.kampus.ac.id'), isTrue);
      expect(ssoValidator.isAllowed('https://sub.sso.kampus.ac.id'), isTrue);
      expect(ssoValidator.isAllowed('https://portal.kampus.ac.id'), isTrue);
    });

    test('menolak domain asing, iframe iklan, dan tiruan suffix', () {
      expect(validator.isAllowed('https://ads.doubleclick.net'), isFalse);
      expect(validator.isAllowed('https://evil-spada.upnyk.ac.id'), isFalse);
      expect(validator.isAllowed('https://spada.upnyk.ac.id.attacker.com'), isFalse);
      expect(validator.isAllowed('https://upnyk.ac.id'), isFalse);
      expect(validator.isAllowed('https://google.com'), isFalse);
    });

    test('menolak penurunan skema HTTP jika baseUrl HTTPS serta origin non-HTTP', () {
      expect(validator.isAllowed('http://spada.upnyk.ac.id'), isFalse);
      expect(validator.isAllowed(null), isFalse);
      expect(validator.isAllowed(''), isFalse);
      expect(validator.isAllowed('null'), isFalse);
      expect(validator.isAllowed('javascript:alert(1)'), isFalse);
      expect(validator.isAllowed('data:text/html,<h1>x</h1>'), isFalse);
      expect(validator.isAllowed('file:///etc/passwd'), isFalse);
    });
  });
}

