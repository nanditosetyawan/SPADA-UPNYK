import '../constants/app_constants.dart';

/// Status circuit breaker auto-login.
enum CircuitState { closed, open }

/// Pengaman anti-loop auto-login per siteId.
///
/// Maksimal [maxAttempts] upaya dalam jendela geser [window]. Begitu batas
/// tercapai, status menjadi OPEN dan tetap OPEN sampai [reset] dipanggil
/// (login manual berhasil atau tombol reset eksplisit).
///
/// Status berada di memori per isolate: Main Isolate dan Background Isolate
/// masing-masing memiliki instance sendiri.
class CircuitBreaker {
  CircuitBreaker({
    this.maxAttempts = AppConstants.circuitBreakerMaxAttempts,
    this.window = AppConstants.circuitBreakerWindow,
    DateTime Function()? clock,
    this.onOpen,
  }) : _clock = clock ?? DateTime.now;

  final int maxAttempts;
  final Duration window;
  final DateTime Function() _clock;

  /// Dipanggil sekali saat sebuah situs berpindah ke OPEN.
  final void Function(String siteId)? onOpen;

  final Map<String, List<DateTime>> _attempts = <String, List<DateTime>>{};
  final Set<String> _open = <String>{};

  CircuitState stateOf(String siteId) =>
      _open.contains(siteId) ? CircuitState.open : CircuitState.closed;

  /// Jumlah upaya yang masih berada di dalam jendela waktu.
  int attemptsInWindow(String siteId) => _prune(siteId).length;

  /// Memeriksa apakah upaya auto-login boleh dilakukan. Menghapus stempel
  /// yang lebih tua dari [window]; jika sisa upaya sudah mencapai batas,
  /// status berpindah ke OPEN dan upaya diblokir.
  bool canAttempt(String siteId) {
    if (_open.contains(siteId)) return false;
    final recent = _prune(siteId);
    if (recent.length >= maxAttempts) {
      _open.add(siteId);
      onOpen?.call(siteId);
      return false;
    }
    return true;
  }

  /// Mencatat satu upaya auto-login.
  void recordAttempt(String siteId) {
    _prune(siteId).add(_clock());
  }

  /// Mengembalikan ke CLOSED dan menghapus riwayat upaya.
  void reset(String siteId) {
    _attempts.remove(siteId);
    _open.remove(siteId);
  }

  List<DateTime> _prune(String siteId) {
    final list = _attempts.putIfAbsent(siteId, () => <DateTime>[]);
    final cutoff = _clock().subtract(window);
    list.removeWhere((t) => !t.isAfter(cutoff));
    return list;
  }
}

