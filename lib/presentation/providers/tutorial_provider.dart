import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/security/secure_vault_service.dart';
import '../providers/app_providers.dart';
import 'service_status_provider.dart';

/// Fase tutorial interaktif dua tahap:
/// - [preLogin]: saat aplikasi pertama kali siap dan user belum masuk akun SPADA.
/// - [postLogin]: setelah user berhasil masuk dan kembali ke layar utama.
enum TutorialPhase {
  none,
  preLogin,
  postLogin,
}

/// Urutan langkah paksa-klik dari awal hingga selesai per fase.
enum TutorialStep {
  // Fase 1 — Sebelum Login
  preNavHome,
  preNavAttendance,
  preNavServices,
  preNavProfile,
  preReturnHome,
  prePortalWeb,

  // Fase 2 — Sesudah Login
  postGoProfile,
  postTapCredentials,
  postCredLongPress,
  postBackFromCredentials,
  postTapSetting,
  postAutoSyncSwitch,
  postEngineModes,
  postTapNotifRow,
  postNotifPickCategory,
  postNotifPickSound,
  postBackFromSetting,
  postTapProfileCard,
  postBackFromProfileDetail,
  postGoAttendance,
  postGoHome,
  postHomeDeadlineLongPress,
  postHomeCourseCard,
}

/// Identifikasi unik setiap widget target yang mendapat spotlight tutorial.
enum TutorialTargetId {
  navHome,
  navAttendance,
  navServices,
  navProfile,
  homePortalCard,
  homeDeadlineTarget,
  homeCourseTarget,
  profileDataCard,
  profileCredentialsRow,
  profileSettingsRow,
  credentialsItemTarget,
  credentialsBackBtn,
  settingsAutoSyncSwitch,
  settingsEngineSection,
  settingsNotifRow,
  settingsBackBtn,
  notifCategoryExample,
  soundPickerExampleItem,
  profileDetailBackBtn,
}

/// Registry terpusat GlobalKey untuk elemen target agar overlay tutorial bisa
/// membaca koordinat layar nyata di sub-halaman maupun modal sheet.
abstract final class TutorialTargets {
  static final Map<TutorialTargetId, GlobalKey> _keys =
      <TutorialTargetId, GlobalKey>{
    for (final id in TutorialTargetId.values)
      id: GlobalKey(debugLabel: 'tutorial_${id.name}'),
  };

  static GlobalKey keyOf(TutorialTargetId id) => _keys[id]!;
}

class TutorialStepSpec {
  const TutorialStepSpec({
    required this.phase,
    required this.targetId,
    required this.title,
    required this.description,
    this.requiresLongPress = false,
    this.cutoutRadius = 20.0,
    this.cutoutPadding = const EdgeInsets.all(4),
  });

  final TutorialPhase phase;
  final TutorialTargetId targetId;
  final String title;
  final String description;
  final bool requiresLongPress;
  final double cutoutRadius;
  final EdgeInsets cutoutPadding;
}

class TutorialState {
  const TutorialState({
    this.phase = TutorialPhase.none,
    this.step,
    this.pausedForModal = false,
    this.isRootRouteActive = true,
    this.hasSavedCredential = true,
    this.hasPendingDeadline = true,
    this.hasCourseCard = true,
  });

  final TutorialPhase phase;
  final TutorialStep? step;
  final bool pausedForModal;
  final bool isRootRouteActive;
  final bool hasSavedCredential;
  final bool hasPendingDeadline;
  final bool hasCourseCard;

  bool get isActive =>
      phase != TutorialPhase.none &&
      step != null &&
      step != TutorialStep.postNotifPickSound &&
      !pausedForModal;

  TutorialStepSpec? get spec {
    final s = step;
    if (s == null) return null;
    return specFor(
      s,
      hasSavedCredential: hasSavedCredential,
      hasPendingDeadline: hasPendingDeadline,
      hasCourseCard: hasCourseCard,
    );
  }

  TutorialState copyWith({
    TutorialPhase? phase,
    TutorialStep? step,
    bool clearStep = false,
    bool? pausedForModal,
    bool? isRootRouteActive,
    bool? hasSavedCredential,
    bool? hasPendingDeadline,
    bool? hasCourseCard,
  }) {
    return TutorialState(
      phase: phase ?? this.phase,
      step: clearStep ? null : (step ?? this.step),
      pausedForModal: pausedForModal ?? this.pausedForModal,
      isRootRouteActive: isRootRouteActive ?? this.isRootRouteActive,
      hasSavedCredential: hasSavedCredential ?? this.hasSavedCredential,
      hasPendingDeadline: hasPendingDeadline ?? this.hasPendingDeadline,
      hasCourseCard: hasCourseCard ?? this.hasCourseCard,
    );
  }

  static TutorialStepSpec specFor(
    TutorialStep step, {
    bool hasSavedCredential = true,
    bool hasPendingDeadline = true,
    bool hasCourseCard = true,
  }) {
    return switch (step) {
      TutorialStep.preNavHome => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.navHome,
          title: 'Beranda',
          description: 'Ketuk menu Home untuk ringkasan tugas & matkul.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.preNavAttendance => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.navAttendance,
          title: 'Presensi',
          description: 'Ketuk Presensi untuk cek absensi aktif & jadwal.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.preNavServices => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.navServices,
          title: 'Layanan',
          description: 'Ketuk Layanan untuk memantau baterai & perangkat.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.preNavProfile => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.navProfile,
          title: 'Akun & Login',
          description: 'Ketuk Akun untuk masuk, kredensial, dan setelan.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.preReturnHome => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.navHome,
          title: 'Kembali ke Beranda',
          description: 'Ketuk Home untuk membuka pintu masuk SPADA.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.prePortalWeb => const TutorialStepSpec(
          phase: TutorialPhase.preLogin,
          targetId: TutorialTargetId.homePortalCard,
          title: 'Portal SPADA',
          description: 'Ketuk portal ini untuk masuk ke akun SPADA dulu.',
          cutoutRadius: 22,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postGoProfile => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.navProfile,
          title: 'Menu Profil',
          description: 'Ketuk Profil untuk atur kredensial dan setting.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.postTapCredentials => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.profileCredentialsRow,
          title: 'Kredensial',
          description: 'Ketuk Kredensial untuk kelola akun anti logout.',
          cutoutRadius: 24,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postCredLongPress => TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.credentialsItemTarget,
          title: hasSavedCredential
              ? 'Tekan & Tahan Kartu'
              : 'Tambah Kredensial',
          description: hasSavedCredential
              ? 'Tekan agak lama kartu ini untuk edit atau hapus akun.'
              : 'Ketuk kotak ini jika ingin menyimpan akun SPADA.',
          requiresLongPress: hasSavedCredential,
          cutoutRadius: 24,
          cutoutPadding: const EdgeInsets.all(4),
        ),
      TutorialStep.postBackFromCredentials => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.credentialsBackBtn,
          title: 'Kembali',
          description: 'Ketuk tombol kembali menuju menu Profil.',
          cutoutRadius: 24,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postTapSetting => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.profileSettingsRow,
          title: 'Setting',
          description: 'Ketuk Setting untuk mesin latar dan notifikasi.',
          cutoutRadius: 24,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postAutoSyncSwitch => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.settingsAutoSyncSwitch,
          title: 'Auto-Cek Latar',
          description: 'Ketuk sakelar untuk menyalakan cek otomatis di latar.',
          cutoutRadius: 14,
          cutoutPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        ),
      TutorialStep.postEngineModes => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.settingsEngineSection,
          title: 'Mesin Pemindai',
          description: 'Pilih kecepatan cek latar yang diinginkan.',
          cutoutRadius: 16,
          cutoutPadding: EdgeInsets.all(6),
        ),
      TutorialStep.postTapNotifRow => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.settingsNotifRow,
          title: 'Notifikasi',
          description: 'Ketuk Notifikasi untuk lihat contoh setelan suara.',
          cutoutRadius: 14,
          cutoutPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        ),
      TutorialStep.postNotifPickCategory => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.notifCategoryExample,
          title: 'Contoh Kategori',
          description: 'Ketuk Materi Baru Masuk untuk buka pilihan suaranya.',
          cutoutRadius: 14,
          cutoutPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        ),
      TutorialStep.postNotifPickSound => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.soundPickerExampleItem,
          title: 'Atur Suara',
          description: 'Lihat opsi audio di sini, lalu kembali untuk lanjut.',
          cutoutRadius: 14,
          cutoutPadding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        ),
      TutorialStep.postBackFromSetting => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.settingsBackBtn,
          title: 'Kembali ke Profil',
          description: 'Ketuk kembali ke Profil untuk buka Data Diri.',
          cutoutRadius: 24,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postTapProfileCard => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.profileDataCard,
          title: 'Data Diri',
          description: 'Ketuk kartu profil ini untuk lihat data diri Anda.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postBackFromProfileDetail => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.profileDetailBackBtn,
          title: 'Kembali',
          description: 'Data Diri lengkap ada di sini. Ketuk kembali.',
          cutoutRadius: 24,
          cutoutPadding: EdgeInsets.all(4),
        ),
      TutorialStep.postGoAttendance => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.navAttendance,
          title: 'Presensi',
          description: 'Ketuk Presensi untuk melihat sesi & jadwal aktif.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.postGoHome => const TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.navHome,
          title: 'Beranda',
          description: 'Kembali ke Home untuk cek deadline & matkul.',
          cutoutRadius: 26,
          cutoutPadding: EdgeInsets.all(2),
        ),
      TutorialStep.postHomeDeadlineLongPress => TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.homeDeadlineTarget,
          title: hasPendingDeadline
              ? 'Mark Done Deadline'
              : 'Bagian Deadline',
          description: hasPendingDeadline
              ? 'Tekan & tahan kartu deadline untuk menandai selesai.'
              : 'Tugas mendesak akan muncul di sini. Ketuk untuk lanjut.',
          requiresLongPress: hasPendingDeadline,
          cutoutRadius: 22,
          cutoutPadding: const EdgeInsets.all(4),
        ),
      TutorialStep.postHomeCourseCard => TutorialStepSpec(
          phase: TutorialPhase.postLogin,
          targetId: TutorialTargetId.homeCourseTarget,
          title: 'Mata Kuliah',
          description: hasCourseCard
              ? 'Ketuk kartu matkul untuk materi, tugas, nilai, & peserta.'
              : 'Daftar mata kuliah tampil di sini. Ketuk untuk selesai.',
          cutoutRadius: 24,
          cutoutPadding: const EdgeInsets.all(4),
        ),
    };
  }
}

class TutorialNotifier extends Notifier<TutorialState> {
  bool _preLoginSessionDone = false;
  bool _postLoginSessionDone = false;
  bool _pendingSavePreLogin = false;
  bool _pendingSavePostLogin = false;
  bool _saveLoopActive = false;

  @override
  TutorialState build() => const TutorialState();

  void setRootRouteActive(bool active) {
    if (state.isRootRouteActive == active) return;
    state = state.copyWith(isRootRouteActive: active);
  }

  void setPausedForModal(bool paused) {
    if (state.pausedForModal == paused) return;
    state = state.copyWith(pausedForModal: paused);
  }

  void updateHomeContext({
    bool? hasPendingDeadline,
    bool? hasCourseCard,
  }) {
    final nextDeadline = hasPendingDeadline ?? state.hasPendingDeadline;
    final nextCourse = hasCourseCard ?? state.hasCourseCard;
    if (nextDeadline == state.hasPendingDeadline &&
        nextCourse == state.hasCourseCard) {
      return;
    }
    state = state.copyWith(
      hasPendingDeadline: nextDeadline,
      hasCourseCard: nextCourse,
    );
  }

  void updateCredentialsContext({required bool hasSavedCredential}) {
    if (state.hasSavedCredential == hasSavedCredential) return;
    state = state.copyWith(hasSavedCredential: hasSavedCredential);
  }

  /// Mengevaluasi otomatis apakah Fase 1 atau Fase 2 perlu dimulai atau
  /// dihentikan berdasarkan status S&K, login, kunci layar, dan rute aktif.
  void evaluateAutoStart({
    required AppSecurityConfig? config,
    required bool isLoggedIn,
    required bool appLocked,
    required bool syncRunning,
  }) {
    if (config == null || !config.termsAccepted || appLocked) {
      if (state.phase != TutorialPhase.none) {
        state = state.copyWith(phase: TutorialPhase.none, clearStep: true);
      }
      return;
    }

    if (!isLoggedIn) {
      if (state.phase == TutorialPhase.postLogin) {
        state = state.copyWith(phase: TutorialPhase.none, clearStep: true);
      }
      final preDone = config.preLoginTutorialDone || _preLoginSessionDone;
      if (!preDone &&
          state.phase == TutorialPhase.none &&
          state.isRootRouteActive &&
          !syncRunning) {
        state = state.copyWith(
          phase: TutorialPhase.preLogin,
          step: TutorialStep.preNavHome,
          pausedForModal: false,
        );
      }
      return;
    }

    // Sudah pernah login: fase pra-login dianggap tuntas selamanya agar
    // tidak bocor bila pengguna nanti keluar sesi dan login ulang.
    if (state.phase == TutorialPhase.preLogin) {
      state = state.copyWith(phase: TutorialPhase.none, clearStep: true);
    }
    if (!config.preLoginTutorialDone && !_preLoginSessionDone) {
      _enqueueMarkDone(preLogin: true);
    }

    final postDone = config.postLoginTutorialDone || _postLoginSessionDone;
    if (!postDone &&
        state.phase == TutorialPhase.none &&
        state.isRootRouteActive &&
        !syncRunning) {
      state = state.copyWith(
        phase: TutorialPhase.postLogin,
        step: TutorialStep.postGoProfile,
        pausedForModal: false,
      );
    }
  }

  void onNavTabTapped(int index) {
    final step = state.step;
    if (step == null) return;
    switch (step) {
      case TutorialStep.preNavHome when index == 0:
        state = state.copyWith(step: TutorialStep.preNavAttendance);
      case TutorialStep.preNavAttendance when index == 1:
        state = state.copyWith(step: TutorialStep.preNavServices);
      case TutorialStep.preNavServices when index == 2:
        state = state.copyWith(step: TutorialStep.preNavProfile);
      case TutorialStep.preNavProfile when index == 3:
        state = state.copyWith(step: TutorialStep.preReturnHome);
      case TutorialStep.preReturnHome when index == 0:
        state = state.copyWith(step: TutorialStep.prePortalWeb);
      case TutorialStep.postGoProfile when index == 3:
        state = state.copyWith(step: TutorialStep.postTapCredentials);
      case TutorialStep.postGoAttendance when index == 1:
        state = state.copyWith(step: TutorialStep.postGoHome);
      case TutorialStep.postGoHome when index == 0:
        state = state.copyWith(step: TutorialStep.postHomeDeadlineLongPress);
      default:
        break;
    }
  }

  void completeAutoSyncStep({required bool autoSyncActive}) {
    if (state.step != TutorialStep.postAutoSyncSwitch || !autoSyncActive) {
      return;
    }
    state = state.copyWith(step: TutorialStep.postEngineModes);
  }

  void completeStep(TutorialStep expected) {
    if (state.step != expected) return;
    switch (expected) {
      case TutorialStep.prePortalWeb:
        unawaited(_finishPhase(TutorialPhase.preLogin));
      case TutorialStep.postTapCredentials:
        state = state.copyWith(step: TutorialStep.postCredLongPress);
      case TutorialStep.postCredLongPress:
        state = state.copyWith(
          step: TutorialStep.postBackFromCredentials,
          pausedForModal: false,
        );
      case TutorialStep.postBackFromCredentials:
        state = state.copyWith(step: TutorialStep.postTapSetting);
      case TutorialStep.postTapSetting:
        state = state.copyWith(step: TutorialStep.postAutoSyncSwitch);
      case TutorialStep.postAutoSyncSwitch:
        completeAutoSyncStep(autoSyncActive: true);
      case TutorialStep.postEngineModes:
        state = state.copyWith(step: TutorialStep.postTapNotifRow);
      case TutorialStep.postTapNotifRow:
        state = state.copyWith(step: TutorialStep.postNotifPickCategory);
      case TutorialStep.postNotifPickCategory:
        state = state.copyWith(step: TutorialStep.postNotifPickSound);
      case TutorialStep.postNotifPickSound:
        state = state.copyWith(step: TutorialStep.postBackFromSetting);
      case TutorialStep.postBackFromSetting:
        state = state.copyWith(step: TutorialStep.postTapProfileCard);
      case TutorialStep.postTapProfileCard:
        state = state.copyWith(
          step: TutorialStep.postBackFromProfileDetail,
          pausedForModal: true,
        );
      case TutorialStep.postBackFromProfileDetail:
        state = state.copyWith(step: TutorialStep.postGoAttendance);
      case TutorialStep.postHomeDeadlineLongPress:
        state = state.copyWith(
          step: TutorialStep.postHomeCourseCard,
          pausedForModal: false,
        );
      case TutorialStep.postHomeCourseCard:
        unawaited(_finishPhase(TutorialPhase.postLogin));
      default:
        break;
    }
  }

  /// Menyelaraskan langkah saat pengguna menutup sub-halaman/sheet dengan Back
  /// sistem agar overlay tidak terjebak mencari target dari halaman tertutup.
  void recoverAfterSubpagePopped(TutorialStep leftStep, TutorialStep fallback) {
    final s = state.step;
    if (s == null) return;
    if (s == leftStep ||
        (leftStep == TutorialStep.postCredLongPress &&
            s == TutorialStep.postBackFromCredentials) ||
        (leftStep == TutorialStep.postTapNotifRow &&
            (s == TutorialStep.postNotifPickCategory ||
                s == TutorialStep.postNotifPickSound)) ||
        (leftStep == TutorialStep.postAutoSyncSwitch &&
            (s == TutorialStep.postAutoSyncSwitch ||
                s == TutorialStep.postEngineModes ||
                s == TutorialStep.postTapNotifRow ||
                s == TutorialStep.postNotifPickCategory ||
                s == TutorialStep.postNotifPickSound ||
                s == TutorialStep.postBackFromSetting))) {
      state = state.copyWith(step: fallback, pausedForModal: false);
    }
  }

  Future<void> skipActivePhase() async {
    final active = state.phase;
    if (active == TutorialPhase.none) return;
    if (active == TutorialPhase.postLogin) {
      final status = ref.read(serviceStatusProvider);
      if (!status.isRunning) {
        await ref.read(serviceStatusProvider.notifier).startFromTutorialSkip();
      }
    }
    await _finishPhase(active);
  }

  Future<void> _finishPhase(TutorialPhase phase) async {
    state = state.copyWith(
      phase: TutorialPhase.none,
      clearStep: true,
      pausedForModal: false,
    );
    switch (phase) {
      case TutorialPhase.preLogin:
        await _enqueueMarkDone(preLogin: true);
      case TutorialPhase.postLogin:
        await _enqueueMarkDone(postLogin: true);
      case TutorialPhase.none:
        break;
    }
  }

  Future<void> _enqueueMarkDone({
    bool preLogin = false,
    bool postLogin = false,
  }) async {
    if (!preLogin && !postLogin) return;
    if (preLogin) {
      _preLoginSessionDone = true;
      _pendingSavePreLogin = true;
    }
    if (postLogin) {
      _postLoginSessionDone = true;
      _pendingSavePostLogin = true;
    }
    if (_saveLoopActive) return;
    _saveLoopActive = true;
    try {
      final vault = ref.read(secureVaultProvider);
      while (_pendingSavePreLogin || _pendingSavePostLogin) {
        final markPre = _pendingSavePreLogin;
        final markPost = _pendingSavePostLogin;
        _pendingSavePreLogin = false;
        _pendingSavePostLogin = false;

        var changed = false;
        await vault.updateSecurityConfig((current) {
          final nextPre = current.preLoginTutorialDone || markPre;
          final nextPost = current.postLoginTutorialDone || markPost;
          if (nextPre == current.preLoginTutorialDone &&
              nextPost == current.postLoginTutorialDone) {
            return current;
          }
          changed = true;
          return current.copyWith(
            preLoginTutorialDone: nextPre,
            postLoginTutorialDone: nextPost,
          );
        });
        if (changed) {
          ref.invalidate(appSecurityConfigProvider);
        }
      }
    } finally {
      _saveLoopActive = false;
    }
  }
}

final tutorialProvider = NotifierProvider<TutorialNotifier, TutorialState>(
  TutorialNotifier.new,
);

/// Memantau route teratas `Navigator` sehingga fase tutorial baru menyala saat
/// layar utama (`route.isFirst`) atau sub-halaman yang diizinkan aktif.
class TutorialNavigatorObserver extends NavigatorObserver {
  TutorialNavigatorObserver(this._onRootChanged);

  final ValueChanged<bool> _onRootChanged;

  void _notify(Route<dynamic>? top) {
    final isRoot = top == null || top.isFirst;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _onRootChanged(isRoot);
    });
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _notify(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _notify(previousRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _notify(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _notify(newRoute);
  }
}
