import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../engine/webview/cookie_sync_manager.dart';
import 'app_providers.dart';

/// Pengelola sinkronisasi cookie (Main Isolate saja).
final cookieSyncManagerProvider = Provider<CookieSyncManager>(
  (ref) => CookieSyncManager(ref.watch(secureVaultProvider)),
);

/// State sesi browser untuk satu situs.
class BrowserSessionState {
  const BrowserSessionState({
    this.isLoading = false,
    this.progress = 0,
    this.currentUrl,
    this.errorMessage,
    this.isSyncingCookies = false,
    this.lastCookieSync,
    this.lastSyncResult,
  });

  final bool isLoading;

  /// 0.0 sampai 1.0.
  final double progress;
  final String? currentUrl;
  final String? errorMessage;
  final bool isSyncingCookies;
  final DateTime? lastCookieSync;
  final CookieSyncResult? lastSyncResult;

  BrowserSessionState copyWith({
    bool? isLoading,
    double? progress,
    Object? currentUrl = _unset,
    Object? errorMessage = _unset,
    bool? isSyncingCookies,
    Object? lastCookieSync = _unset,
    Object? lastSyncResult = _unset,
  }) {
    return BrowserSessionState(
      isLoading: isLoading ?? this.isLoading,
      progress: progress ?? this.progress,
      currentUrl:
          identical(currentUrl, _unset) ? this.currentUrl : currentUrl as String?,
      errorMessage: identical(errorMessage, _unset)
          ? this.errorMessage
          : errorMessage as String?,
      isSyncingCookies: isSyncingCookies ?? this.isSyncingCookies,
      lastCookieSync: identical(lastCookieSync, _unset)
          ? this.lastCookieSync
          : lastCookieSync as DateTime?,
      lastSyncResult: identical(lastSyncResult, _unset)
          ? this.lastSyncResult
          : lastSyncResult as CookieSyncResult?,
    );
  }
}

const Object _unset = Object();

class BrowserSessionNotifier extends Notifier<BrowserSessionState> {
  BrowserSessionNotifier(this.siteId);

  final String siteId;

  @override
  BrowserSessionState build() => const BrowserSessionState();

  void loadStarted(String? url) {
    state = state.copyWith(
      isLoading: true,
      progress: 0,
      currentUrl: url,
      errorMessage: null,
    );
  }

  void progressChanged(int percent) {
    state = state.copyWith(progress: (percent / 100).clamp(0.0, 1.0));
  }

  void loadFinished(String? url) {
    state = state.copyWith(isLoading: false, progress: 1, currentUrl: url);
  }

  void failed(String message) {
    state = state.copyWith(isLoading: false, errorMessage: message);
  }

  void clearError() => state = state.copyWith(errorMessage: null);

  void syncStarted() => state = state.copyWith(isSyncingCookies: true);

  void syncFinished(CookieSyncResult result) {
    state = state.copyWith(
      isSyncingCookies: false,
      lastSyncResult: result,
      lastCookieSync:
          result == CookieSyncResult.savedToVault ? DateTime.now() : state.lastCookieSync,
    );
  }
}

final browserSessionProvider = NotifierProvider.autoDispose
    .family<BrowserSessionNotifier, BrowserSessionState, String>(
  BrowserSessionNotifier.new,
);

