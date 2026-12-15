import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../../engine/webview/origin_validator.dart';
import '../constants/app_constants.dart';

/// Callback pembaca sertifikat leaf terverifikasi ketat (tanpa `onBadCertificate`).
typedef StrictTlsLeafFetcher = Future<Uint8List?> Function(
  String host,
  int port,
);

/// Pembantu verifikasi TLS ketat untuk menangani situs dengan rantai sertifikat
/// intermediate yang tidak lengkap di wire (seperti `spada.upnyk.ac.id`), tanpa
/// pernah menonaktifkan validasi sertifikat atau hostname.
///
/// Menyertakan sertifikat intermediate **Sectigo Public Server Authentication CA
/// DV R36** (terverifikasi ditandatangani oleh Sectigo Root R46 yang sudah ada
/// di trust store Android) pada `SecurityContext(withTrustedRoots: true)`.
class TlsTrustHelper {
  TlsTrustHelper._();

  static const Duration _probeTimeout = Duration(seconds: 6);

  /// Intermediate CA terverifikasi untuk `*.upnyk.ac.id` (AIA:
  /// `http://crt.sectigo.com/SectigoPublicServerAuthenticationCADVR36.crt`,
  /// SHA-256: `8C:54:C3:34:B6:6B:A4:E4:26:77:2A:F4:A3:F9:13:6C:19:A1:AE:C7:29:FD:B2:8C:53:5C:07:A5:A4:EF:22:E0`).
  static const String _sectigoDvR36Pem = '''
-----BEGIN CERTIFICATE-----
MIIGTDCCBDSgAwIBAgIQOXpmzCdWNi4NqofKbqvjsTANBgkqhkiG9w0BAQwFADBf
MQswCQYDVQQGEwJHQjEYMBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTYwNAYDVQQD
Ey1TZWN0aWdvIFB1YmxpYyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gUm9vdCBSNDYw
HhcNMjEwMzIyMDAwMDAwWhcNMzYwMzIxMjM1OTU5WjBgMQswCQYDVQQGEwJHQjEY
MBYGA1UEChMPU2VjdGlnbyBMaW1pdGVkMTcwNQYDVQQDEy5TZWN0aWdvIFB1Ymxp
YyBTZXJ2ZXIgQXV0aGVudGljYXRpb24gQ0EgRFYgUjM2MIIBojANBgkqhkiG9w0B
AQEFAAOCAY8AMIIBigKCAYEAljZf2HIz7+SPUPQCQObZYcrxLTHYdf1ZtMRe7Yeq
RPSwygz16qJ9cAWtWNTcuICc++p8Dct7zNGxCpqmEtqifO7NvuB5dEVexXn9RFFH
12Hm+NtPRQgXIFjx6MSJcNWuVO3XGE57L1mHlcQYj+g4hny90aFh2SCZCDEVkAja
EMMfYPKuCjHuuF+bzHFb/9gV8P9+ekcHENF2nR1efGWSKwnfG5RawlkaQDpRtZTm
M64TIsv/r7cyFO4nSjs1jLdXYdz5q3a4L0NoabZfbdxVb+CUEHfB0bpulZQtH1Rv
38e/lIdP7OTTIlZh6OYL6NhxP8So0/sht/4J9mqIGxRFc0/pC8suja+wcIUna0HB
pXKfXTKpzgis+zmXDL06ASJf5E4A2/m+Hp6b84sfPAwQ766rI65mh50S0Di9E3Pn
2WcaJc+PILsBmYpgtmgWTR9eV9otfKRUBfzHUHcVgarub/XluEpRlTtZudU5xbFN
xx/DgMrXLUAPaI60fZ6wA+PTAgMBAAGjggGBMIIBfTAfBgNVHSMEGDAWgBRWc1hk
lfmSGrASKgRieaFAFYghSTAdBgNVHQ4EFgQUaMASFhgOr872h6YyV6NGUV3LBycw
DgYDVR0PAQH/BAQDAgGGMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0lBBYwFAYI
KwYBBQUHAwEGCCsGAQUFBwMCMBsGA1UdIAQUMBIwBgYEVR0gADAIBgZngQwBAgEw
VAYDVR0fBE0wSzBJoEegRYZDaHR0cDovL2NybC5zZWN0aWdvLmNvbS9TZWN0aWdv
UHVibGljU2VydmVyQXV0aGVudGljYXRpb25Sb290UjQ2LmNybDCBhAYIKwYBBQUH
AQEEeDB2ME8GCCsGAQUFBzAChkNodHRwOi8vY3J0LnNlY3RpZ28uY29tL1NlY3Rp
Z29QdWJsaWNTZXJ2ZXJBdXRoZW50aWNhdGlvblJvb3RSNDYucDdjMCMGCCsGAQUF
BzABhhdodHRwOi8vb2NzcC5zZWN0aWdvLmNvbTANBgkqhkiG9w0BAQwFAAOCAgEA
YtOC9Fy+TqECFw40IospI92kLGgoSZGPOSQXMBqmsGWZUQ7rux7cj1du6d9rD6C8
ze1B2eQjkrGkIL/OF1s7vSmgYVafsRoZd/IHUrkoQvX8FZwUsmPu7amgBfaY3g+d
q1x0jNGKb6I6Bzdl6LgMD9qxp+3i7GQOnd9J8LFSietY6Z4jUBzVoOoz8iAU84OF
h2HhAuiPw1ai0VnY38RTI+8kepGWVfGxfBWzwH9uIjeooIeaosVFvE8cmYUB4TSH
5dUyD0jHct2+8ceKEtIoFU/FfHq/mDaVnvcDCZXtIgitdMFQdMZaVehmObyhRdDD
4NQCs0gaI9AAgFj4L9QtkARzhQLNyRf87Kln+YU0lgCGr9HLg3rGO8q+Y4ppLsOd
unQZ6ZxPNGIfOApbPVf5hCe58EZwiWdHIMn9lPP6+F404y8NNugbQixBber+x536
WrZhFZLjEkhp7fFXf9r32rNPfb74X/U90Bdy4lzp3+X1ukh1BuMxA/EEhDoTOS3l
7ABvc7BYSQubQ2490OcdkIzUh3ZwDrakMVrbaTxUM2p24N6dB+ns2zptWCva6jzW
r8IWKIMxzxLPv5Kt3ePKcUdvkBU/smqujSczTzzSjIoR5QqQA6lN1ZRSnuHIWCvh
JEltkYnTAH41QJ6SAWO66GrrUESwN/cgZzL4JLEqz1Y=
-----END CERTIFICATE-----''';

  static SecurityContext? _sharedSecurityContext;

  /// Membentuk [SecurityContext] singleton ter-cache dengan root OS + intermediate
  /// CA terverifikasi sehingga tidak mengurai ulang PEM tiap koneksi.
  static SecurityContext createSecurityContext() {
    final existing = _sharedSecurityContext;
    if (existing != null) return existing;
    final context = SecurityContext(withTrustedRoots: true);
    try {
      context.setTrustedCertificatesBytes(utf8.encode(_sectigoDvR36Pem));
    } on UnsupportedError {
      // Abaikan hanya jika platform tidak mendukung penambahan sertifikat runtime.
    }
    _sharedSecurityContext = context;
    return context;
  }

  /// Membentuk [HttpClient] yang memakai [createSecurityContext] tanpa
  /// `badCertificateCallback`, dengan pool koneksi keep-alive hemat baterai.
  static HttpClient createHttpClient() =>
      HttpClient(context: createSecurityContext())
        ..idleTimeout = const Duration(seconds: 30)
        ..maxConnectionsPerHost = 4;

  /// Mengonfigurasi adapter IO milik [Dio] agar memakai [createHttpClient].
  static void configureDio(Dio dio) {
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: createHttpClient,
    );
  }

  /// Membentuk satu instance [Dio] bersama berstandar TLS ketat + gzip +
  /// persistent keep-alive untuk dipakai lintas worker dalam satu burst.
  static Dio createConfiguredDio() {
    final dio = Dio(
      BaseOptions(
        connectTimeout: AppConstants.connectTimeout,
        receiveTimeout: AppConstants.receiveTimeout,
        sendTimeout: AppConstants.sendTimeout,
        followRedirects: false,
        validateStatus: (s) => s != null && s < 500,
        headers: const <String, Object>{
          'Accept-Encoding': 'gzip, deflate',
        },
      ),
    );
    configureDio(dio);
    return dio;
  }

  /// Memverifikasi tantangan SSL WebView secara ketat.
  ///
  /// Hanya mengembalikan `true` bila:
  /// 1. Protokol adalah `https` dan `host` tidak kosong,
  /// 2. Jenis galat persis [SslErrorType.UNTRUSTED] (bukan kedaluwarsa/salah host),
  /// 3. Byte DER leaf tersedia dari tantangan WebView, dan
  /// 4. Jabat tangan [SecureSocket.connect] ketat menggunakan [createSecurityContext]
  ///    (tanpa `onBadCertificate`) sukses dan menghasilkan byte DER leaf identik.
  static Future<bool> verifyUntrustedChallenge({
    required String host,
    int? port,
    required String? protocol,
    required SslErrorType? errorCode,
    required Uint8List? leafDerBytes,
    StrictTlsLeafFetcher? leafFetcher,
  }) async {
    final trimmedHost = host.trim();
    final scheme = (protocol ?? '').trim().toLowerCase();
    if (scheme != 'https' || trimmedHost.isEmpty) {
      return false;
    }
    if (errorCode != SslErrorType.UNTRUSTED) {
      return false;
    }
    if (leafDerBytes == null || leafDerBytes.isEmpty) {
      return false;
    }

    final effectivePort = (port != null && port > 0) ? port : 443;
    try {
      final verifiedDer = await (leafFetcher ?? _fetchVerifiedLeafDer)(
        trimmedHost,
        effectivePort,
      );
      return verifiedDer != null && listEquals(verifiedDer, leafDerBytes);
    } on Object {
      return false;
    }
  }

  /// Handler terpadu untuk `onReceivedServerTrustAuthRequest` pada WebView.
  static Future<ServerTrustAuthResponse> handleServerTrustAuthRequest({
    required OriginValidator validator,
    required URLAuthenticationChallenge challenge,
    StrictTlsLeafFetcher? leafFetcher,
    void Function(String host, SslErrorType? code)? onRejected,
  }) async {
    final space = challenge.protectionSpace;
    final host = space.host.trim();
    final protocol = (space.protocol ?? '').trim().toLowerCase();
    final port = space.port;
    final errorCode = space.sslError?.code;
    final leafDer = space.sslCertificate?.x509Certificate?.encoded;

    final effectivePort = (port != null && port > 0) ? port : 443;
    final uri = (host.isEmpty || protocol.isEmpty)
        ? null
        : Uri(
            scheme: protocol,
            host: host,
            port: effectivePort == 443 ? null : effectivePort,
          );

    if (uri == null || !validator.isUriAllowed(uri)) {
      onRejected?.call(host, errorCode);
      return ServerTrustAuthResponse(
        action: ServerTrustAuthResponseAction.CANCEL,
      );
    }

    final trusted = await verifyUntrustedChallenge(
      host: host,
      port: port,
      protocol: protocol,
      errorCode: errorCode,
      leafDerBytes: leafDer,
      leafFetcher: leafFetcher,
    );
    if (trusted) {
      return ServerTrustAuthResponse(
        action: ServerTrustAuthResponseAction.PROCEED,
      );
    }

    onRejected?.call(host, errorCode);
    return ServerTrustAuthResponse(
      action: ServerTrustAuthResponseAction.CANCEL,
    );
  }

  static Future<Uint8List?> _fetchVerifiedLeafDer(String host, int port) async {
    final socket = await SecureSocket.connect(
      host,
      port,
      context: createSecurityContext(),
      timeout: _probeTimeout,
    );
    try {
      final der = socket.peerCertificate?.der;
      if (der == null) return null;
      return Uint8List.fromList(der);
    } finally {
      await socket.close();
    }
  }
}
