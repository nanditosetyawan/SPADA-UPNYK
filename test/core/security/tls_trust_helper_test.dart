import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/security/tls_trust_helper.dart';
import 'package:webvault/engine/webview/origin_validator.dart';

void main() {
  final sampleLeafDer = Uint8List.fromList(<int>[0x30, 0x82, 0x01, 0x0A, 0x02]);
  final swappedLeafDer = Uint8List.fromList(<int>[0x30, 0x82, 0x01, 0x0A, 0x99]);

  group('TlsTrustHelper', () {
    test('configureDio memasang IOHttpClientAdapter dengan SecurityContext ketat',
        () {
      final dio = Dio();
      TlsTrustHelper.configureDio(dio);
      expect(dio.httpClientAdapter, isA<IOHttpClientAdapter>());

      final client = TlsTrustHelper.createHttpClient();
      expect(client, isA<HttpClient>());
      client.close(force: true);
    });

    test('menerima UNTRUSTED hanya jika leaf DER persis cocok dgn probe ketat',
        () async {
      String? probedHost;
      int? probedPort;

      final ok = await TlsTrustHelper.verifyUntrustedChallenge(
        host: 'spada.upnyk.ac.id',
        port: -1,
        protocol: 'https',
        errorCode: SslErrorType.UNTRUSTED,
        leafDerBytes: sampleLeafDer,
        leafFetcher: (host, port) async {
          probedHost = host;
          probedPort = port;
          return Uint8List.fromList(sampleLeafDer);
        },
      );

      expect(ok, isTrue);
      expect(probedHost, 'spada.upnyk.ac.id');
      expect(probedPort, 443);
    });

    test('menolak galat selain UNTRUSTED tanpa menyentuh jaringan', () async {
      var invoked = false;
      Future<Uint8List?> unexpectedProbe(String host, int port) async {
        invoked = true;
        return sampleLeafDer;
      }

      for (final code in <SslErrorType?>[
        SslErrorType.EXPIRED,
        SslErrorType.IDMISMATCH,
        SslErrorType.NOT_YET_VALID,
        SslErrorType.DATE_INVALID,
        SslErrorType.INVALID,
        null,
      ]) {
        final ok = await TlsTrustHelper.verifyUntrustedChallenge(
          host: 'spada.upnyk.ac.id',
          port: 443,
          protocol: 'https',
          errorCode: code,
          leafDerBytes: sampleLeafDer,
          leafFetcher: unexpectedProbe,
        );
        expect(ok, isFalse, reason: 'Harus menolak $code');
      }

      expect(invoked, isFalse);
    });

    test('menolak protokol non-https, leaf kosong, leaf beda, atau probe gagal',
        () async {
      expect(
        await TlsTrustHelper.verifyUntrustedChallenge(
          host: 'spada.upnyk.ac.id',
          port: 80,
          protocol: 'http',
          errorCode: SslErrorType.UNTRUSTED,
          leafDerBytes: sampleLeafDer,
          leafFetcher: (_, __) async => sampleLeafDer,
        ),
        isFalse,
      );

      expect(
        await TlsTrustHelper.verifyUntrustedChallenge(
          host: 'spada.upnyk.ac.id',
          port: 443,
          protocol: 'https',
          errorCode: SslErrorType.UNTRUSTED,
          leafDerBytes: null,
          leafFetcher: (_, __) async => sampleLeafDer,
        ),
        isFalse,
      );

      expect(
        await TlsTrustHelper.verifyUntrustedChallenge(
          host: 'spada.upnyk.ac.id',
          port: 443,
          protocol: 'https',
          errorCode: SslErrorType.UNTRUSTED,
          leafDerBytes: sampleLeafDer,
          leafFetcher: (_, __) async => swappedLeafDer,
        ),
        isFalse,
      );

      expect(
        await TlsTrustHelper.verifyUntrustedChallenge(
          host: 'spada.upnyk.ac.id',
          port: 443,
          protocol: 'https',
          errorCode: SslErrorType.UNTRUSTED,
          leafDerBytes: sampleLeafDer,
          leafFetcher: (_, __) async =>
              throw const HandshakeException('Self-signed cert rejected'),
        ),
        isFalse,
      );
    });

    test('handleServerTrustAuthRequest memvalidasi origin & memanggil onRejected',
        () async {
      final validator = OriginValidator(
        baseUrl: 'https://spada.upnyk.ac.id',
        loginUrlPattern: '/login/index.php',
      );
      final rejected = <String>[];
      var probeCalled = false;

      // 1. Domain asing ditolak oleh OriginValidator sebelum probe dijalankan.
      final foreignResp = await TlsTrustHelper.handleServerTrustAuthRequest(
        validator: validator,
        challenge: URLAuthenticationChallenge(
          protectionSpace: URLProtectionSpace(
            host: 'evil.attacker.example',
            protocol: 'https',
            port: -1,
            sslError: SslError(code: SslErrorType.UNTRUSTED),
            sslCertificate: SslCertificate(
              x509Certificate: X509Certificate()..encoded = sampleLeafDer,
            ),
          ),
        ),
        leafFetcher: (_, __) async {
          probeCalled = true;
          return sampleLeafDer;
        },
        onRejected: (host, code) => rejected.add(host),
      );
      expect(foreignResp.action, ServerTrustAuthResponseAction.CANCEL);
      expect(probeCalled, isFalse);
      expect(rejected, ['evil.attacker.example']);

      // 2. Origin SPADA sah dengan UNTRUSTED & leaf cocok -> PROCEED.
      final spadaResp = await TlsTrustHelper.handleServerTrustAuthRequest(
        validator: validator,
        challenge: URLAuthenticationChallenge(
          protectionSpace: URLProtectionSpace(
            host: 'spada.upnyk.ac.id',
            protocol: 'https',
            port: -1,
            sslError: SslError(code: SslErrorType.UNTRUSTED),
            sslCertificate: SslCertificate(
              x509Certificate: X509Certificate()..encoded = sampleLeafDer,
            ),
          ),
        ),
        leafFetcher: (_, __) async => sampleLeafDer,
        onRejected: (host, code) => rejected.add(host),
      );
      expect(spadaResp.action, ServerTrustAuthResponseAction.PROCEED);
      expect(rejected, ['evil.attacker.example']);
    });
  });
}
