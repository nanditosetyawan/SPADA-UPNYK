import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:webvault/core/security/secure_vault_service.dart';

class _CountingStorage extends FlutterSecureStorage {
  final Map<String, String> data = <String, String>{};
  int readCalls = 0;
  int writeCalls = 0;

  @override
  Future<String?> read({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    readCalls++;
    return data[key];
  }

  @override
  Future<void> write({
    required String key,
    required String? value,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    writeCalls++;
    if (value == null) {
      data.remove(key);
    } else {
      data[key] = value;
    }
  }

  @override
  Future<void> delete({
    required String key,
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.remove(key);
  }

  @override
  Future<void> deleteAll({
    AppleOptions? iOptions,
    AndroidOptions? aOptions,
    LinuxOptions? lOptions,
    WebOptions? webOptions,
    AppleOptions? mOptions,
    WindowsOptions? wOptions,
  }) async {
    data.clear();
  }
}

void main() {
  test('SecureVaultService memakai TTL cache in-memory dan reset saat dikunci', () async {
    var now = 10000;
    final storage = _CountingStorage();
    final vault = SecureVaultService(
      storage: storage,
      cacheTtl: const Duration(seconds: 5),
      clock: () => now,
    );

    // Tulis -> langsung mengisi cache (write-through).
    await vault.writeCookies('s1', <String, dynamic>{
      'syncedAt': 10000,
      'domain': 'spada.upnyk.ac.id',
      'cookies': <dynamic>[],
    });
    expect(storage.writeCalls, 1);

    // Baca berulang dalam TTL -> 0 panggilan Keystore read.
    for (var i = 0; i < 5; i++) {
      final c = await vault.readCookies('s1');
      expect(c?['domain'], 'spada.upnyk.ac.id');
    }
    expect(storage.readCalls, 0);

    // Lewat TTL -> baca ulang dari storage sekali, lalu hit cache lagi.
    now += 6000;
    await vault.readCookies('s1');
    await vault.readCookies('s1');
    expect(storage.readCalls, 1);

    // clearMemoryCache() memaksa baca ulang (saat layar kunci aktif/invalidate).
    vault.clearMemoryCache();
    await vault.readCookies('s1');
    expect(storage.readCalls, 2);

    // Mutasi map hasil baca tidak merusak cache internal.
    final m = await vault.readCookies('s1');
    m!['domain'] = 'mutated';
    final fresh = await vault.readCookies('s1');
    expect(fresh!['domain'], 'spada.upnyk.ac.id');
  });
}
