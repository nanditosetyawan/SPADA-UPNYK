import 'package:flutter/foundation.dart';

/// Kredensial situs. Disimpan hanya di flutter_secure_storage.
@immutable
class SiteCredentials {
  const SiteCredentials({
    required this.username,
    required this.password,
    this.displayName,
    this.totpSecret,
    required this.updatedAt,
  });

  final String username;
  final String password;
  final String? displayName;
  final String? totpSecret;
  final int updatedAt;

  factory SiteCredentials.fromMap(Map<String, Object?> map) {
    final rawName = map['displayName']?.toString().trim();
    return SiteCredentials(
      username: (map['username'] as String?) ?? '',
      password: (map['password'] as String?) ?? '',
      displayName: (rawName != null && rawName.isNotEmpty) ? rawName : null,
      totpSecret: map['totpSecret'] as String?,
      updatedAt: (map['updatedAt'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'username': username,
        'password': password,
        if (displayName != null && displayName!.trim().isNotEmpty)
          'displayName': displayName!.trim(),
        'totpSecret': totpSecret,
        'updatedAt': updatedAt,
      };

  SiteCredentials copyWith({
    String? username,
    String? password,
    Object? displayName = _unset,
    Object? totpSecret = _unset,
    int? updatedAt,
  }) {
    return SiteCredentials(
      username: username ?? this.username,
      password: password ?? this.password,
      displayName: identical(displayName, _unset)
          ? this.displayName
          : displayName as String?,
      totpSecret: identical(totpSecret, _unset)
          ? this.totpSecret
          : totpSecret as String?,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SiteCredentials &&
          other.username == username &&
          other.password == password &&
          other.displayName == displayName &&
          other.totpSecret == totpSecret &&
          other.updatedAt == updatedAt);

  @override
  int get hashCode =>
      Object.hash(username, password, displayName, totpSecret, updatedAt);

  /// Selalu tersensor agar tidak pernah bocor ke log.
  @override
  String toString() => 'SiteCredentials(****)';
}

const Object _unset = Object();

