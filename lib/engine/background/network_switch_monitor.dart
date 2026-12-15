import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';

/// Pemantau perubahan konektivitas (mis. Wi-Fi <-> seluler) agar watchdog
/// dapat segera memverifikasi ulang seluruh sesi aktif.
class NetworkSwitchMonitor {
  NetworkSwitchMonitor({
    Connectivity? connectivity,
    this.debounce = const Duration(milliseconds: 1500),
  }) : _connectivity = connectivity ?? Connectivity();

  final Connectivity _connectivity;
  final Duration debounce;

  StreamSubscription<List<ConnectivityResult>>? _sub;
  Timer? _debounceTimer;
  Set<ConnectivityResult>? _lastConnected;

  Future<void> start(
    Future<void> Function(List<ConnectivityResult> current) onNetworkSwitched,
  ) async {
    await stop();
    try {
      final initial = await _connectivity.checkConnectivity();
      _lastConnected = _connectedSet(initial);
      _sub = _connectivity.onConnectivityChanged.listen((results) {
        final next = _connectedSet(results);
        if (next.isEmpty) return; // Sedang offline; tunggu hingga terhubung.
        final prev = _lastConnected;
        _lastConnected = next;
        if (prev != null && _sameSet(prev, next)) return;

        _debounceTimer?.cancel();
        _debounceTimer = Timer(debounce, () {
          unawaited(onNetworkSwitched(results));
        });
      });
    } catch (_) {
      // Lingkungan uji tanpa plugin connectivity_plus.
    }
  }

  Future<void> stop() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    await _sub?.cancel();
    _sub = null;
  }

  static Set<ConnectivityResult> _connectedSet(List<ConnectivityResult> list) =>
      list.where((r) => r != ConnectivityResult.none).toSet();

  static bool _sameSet(Set<ConnectivityResult> a, Set<ConnectivityResult> b) =>
      a.length == b.length && a.containsAll(b);
}

