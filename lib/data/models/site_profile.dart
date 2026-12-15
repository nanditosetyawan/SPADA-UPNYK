import 'package:flutter/foundation.dart';

import '../../core/constants/app_constants.dart';

const Object _unset = Object();

/// Mode deteksi notifikasi situs.
enum NotificationMode {
  jsApi('js_api'),
  domObserver('dom_observer'),
  restPoll('rest_poll'),
  websocket('websocket'),
  disabled('disabled');

  const NotificationMode(this.value);
  final String value;

  static NotificationMode parse(String? raw) => NotificationMode.values
      .firstWhere((e) => e.value == raw, orElse: () => NotificationMode.jsApi);
}

/// Status autentikasi sesi situs.
enum AuthStatus {
  active('ACTIVE'),
  expired('EXPIRED'),
  reauthInProgress('REAUTH_IN_PROGRESS'),
  manualActionRequired('MANUAL_ACTION_REQUIRED'),
  unknown('UNKNOWN');

  const AuthStatus(this.value);
  final String value;

  static AuthStatus parse(String? raw) => AuthStatus.values
      .firstWhere((e) => e.value == raw, orElse: () => AuthStatus.unknown);
}

/// Profil situs (tabel `site_profiles`). Tidak memuat kredensial.
@immutable
class SiteProfile {
  const SiteProfile({
    required this.id,
    required this.name,
    required this.baseUrl,
    required this.loginUrlPattern,
    required this.usernameSelector,
    required this.passwordSelector,
    required this.submitSelector,
    this.totpSelector,
    required this.userAgent,
    required this.keepAliveUrl,
    this.keepAliveIntervalSec = AppConstants.defaultKeepAliveIntervalSec,
    this.notificationMode = NotificationMode.jsApi,
    this.notificationEndpoint,
    this.notificationHttpMethod = AppConstants.defaultHttpMethod,
    this.notificationJsonMapping,
    this.notificationDomSelector,
    this.notificationPollIntervalSec =
        AppConstants.defaultNotificationPollIntervalSec,
    this.customUserscript,
    this.proxyProfileId,
    this.authStatus = AuthStatus.unknown,
    this.isActive = true,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String baseUrl;
  final String loginUrlPattern;
  final String usernameSelector;
  final String passwordSelector;
  final String submitSelector;
  final String? totpSelector;
  final String userAgent;
  final String keepAliveUrl;
  final int keepAliveIntervalSec;
  final NotificationMode notificationMode;
  final String? notificationEndpoint;
  final String? notificationHttpMethod;
  final String? notificationJsonMapping;
  final String? notificationDomSelector;
  final int notificationPollIntervalSec;
  final String? customUserscript;
  final String? proxyProfileId;
  final AuthStatus authStatus;
  final bool isActive;
  final int createdAt;
  final int updatedAt;

  factory SiteProfile.fromMap(Map<String, Object?> map) {
    return SiteProfile(
      id: map['id']! as String,
      name: map['name']! as String,
      baseUrl: map['base_url']! as String,
      loginUrlPattern: map['login_url_pattern']! as String,
      usernameSelector: map['username_selector']! as String,
      passwordSelector: map['password_selector']! as String,
      submitSelector: map['submit_selector']! as String,
      totpSelector: map['totp_selector'] as String?,
      userAgent: map['user_agent']! as String,
      keepAliveUrl: map['keep_alive_url']! as String,
      keepAliveIntervalSec: (map['keep_alive_interval_sec'] as num?)?.toInt() ??
          AppConstants.defaultKeepAliveIntervalSec,
      notificationMode:
          NotificationMode.parse(map['notification_mode'] as String?),
      notificationEndpoint: map['notification_endpoint'] as String?,
      notificationHttpMethod: map['notification_http_method'] as String?,
      notificationJsonMapping: map['notification_json_mapping'] as String?,
      notificationDomSelector: map['notification_dom_selector'] as String?,
      notificationPollIntervalSec:
          (map['notification_poll_interval_sec'] as num?)?.toInt() ??
              AppConstants.defaultNotificationPollIntervalSec,
      customUserscript: map['custom_userscript'] as String?,
      proxyProfileId: map['proxy_profile_id'] as String?,
      authStatus: AuthStatus.parse(map['auth_status'] as String?),
      isActive: ((map['is_active'] as num?)?.toInt() ?? 1) != 0,
      createdAt: (map['created_at']! as num).toInt(),
      updatedAt: (map['updated_at']! as num).toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'name': name,
        'base_url': baseUrl,
        'login_url_pattern': loginUrlPattern,
        'username_selector': usernameSelector,
        'password_selector': passwordSelector,
        'submit_selector': submitSelector,
        'totp_selector': totpSelector,
        'user_agent': userAgent,
        'keep_alive_url': keepAliveUrl,
        'keep_alive_interval_sec': keepAliveIntervalSec,
        'notification_mode': notificationMode.value,
        'notification_endpoint': notificationEndpoint,
        'notification_http_method': notificationHttpMethod,
        'notification_json_mapping': notificationJsonMapping,
        'notification_dom_selector': notificationDomSelector,
        'notification_poll_interval_sec': notificationPollIntervalSec,
        'custom_userscript': customUserscript,
        'proxy_profile_id': proxyProfileId,
        'auth_status': authStatus.value,
        'is_active': isActive ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };

  /// Field nullable memakai sentinel: kirim `null` untuk mengosongkan nilai.
  SiteProfile copyWith({
    String? id,
    String? name,
    String? baseUrl,
    String? loginUrlPattern,
    String? usernameSelector,
    String? passwordSelector,
    String? submitSelector,
    Object? totpSelector = _unset,
    String? userAgent,
    String? keepAliveUrl,
    int? keepAliveIntervalSec,
    NotificationMode? notificationMode,
    Object? notificationEndpoint = _unset,
    Object? notificationHttpMethod = _unset,
    Object? notificationJsonMapping = _unset,
    Object? notificationDomSelector = _unset,
    int? notificationPollIntervalSec,
    Object? customUserscript = _unset,
    Object? proxyProfileId = _unset,
    AuthStatus? authStatus,
    bool? isActive,
    int? createdAt,
    int? updatedAt,
  }) {
    return SiteProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      loginUrlPattern: loginUrlPattern ?? this.loginUrlPattern,
      usernameSelector: usernameSelector ?? this.usernameSelector,
      passwordSelector: passwordSelector ?? this.passwordSelector,
      submitSelector: submitSelector ?? this.submitSelector,
      totpSelector:
          identical(totpSelector, _unset) ? this.totpSelector : totpSelector as String?,
      userAgent: userAgent ?? this.userAgent,
      keepAliveUrl: keepAliveUrl ?? this.keepAliveUrl,
      keepAliveIntervalSec: keepAliveIntervalSec ?? this.keepAliveIntervalSec,
      notificationMode: notificationMode ?? this.notificationMode,
      notificationEndpoint: identical(notificationEndpoint, _unset)
          ? this.notificationEndpoint
          : notificationEndpoint as String?,
      notificationHttpMethod: identical(notificationHttpMethod, _unset)
          ? this.notificationHttpMethod
          : notificationHttpMethod as String?,
      notificationJsonMapping: identical(notificationJsonMapping, _unset)
          ? this.notificationJsonMapping
          : notificationJsonMapping as String?,
      notificationDomSelector: identical(notificationDomSelector, _unset)
          ? this.notificationDomSelector
          : notificationDomSelector as String?,
      notificationPollIntervalSec:
          notificationPollIntervalSec ?? this.notificationPollIntervalSec,
      customUserscript: identical(customUserscript, _unset)
          ? this.customUserscript
          : customUserscript as String?,
      proxyProfileId: identical(proxyProfileId, _unset)
          ? this.proxyProfileId
          : proxyProfileId as String?,
      authStatus: authStatus ?? this.authStatus,
      isActive: isActive ?? this.isActive,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SiteProfile && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  @override
  String toString() =>
      'SiteProfile(id: $id, name: $name, baseUrl: $baseUrl, status: ${authStatus.value})';
}

