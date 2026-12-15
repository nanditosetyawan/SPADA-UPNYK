import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Cookie tersinkronisasi, aman diserialisasi lintas isolate.
@immutable
class SyncedCookie {
  const SyncedCookie({
    required this.name,
    required this.value,
    required this.domain,
    this.path = '/',
    this.expiresDate,
    this.isSecure = false,
    this.isHttpOnly = false,
  });

  final String name;
  final String value;
  final String domain;
  final String path;

  /// Epoch milidetik; null berarti cookie sesi.
  final int? expiresDate;
  final bool isSecure;
  final bool isHttpOnly;

  factory SyncedCookie.fromMap(Map<String, Object?> map) {
    return SyncedCookie(
      name: map['name']! as String,
      value: (map['value'] as String?) ?? '',
      domain: (map['domain'] as String?) ?? '',
      path: (map['path'] as String?) ?? '/',
      expiresDate: (map['expiresDate'] as num?)?.toInt(),
      isSecure: (map['isSecure'] as bool?) ?? false,
      isHttpOnly: (map['isHttpOnly'] as bool?) ?? false,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'name': name,
        'value': value,
        'domain': domain,
        'path': path,
        'expiresDate': expiresDate,
        'isSecure': isSecure,
        'isHttpOnly': isHttpOnly,
      };

  SyncedCookie copyWith({
    String? name,
    String? value,
    String? domain,
    String? path,
    Object? expiresDate = _unset,
    bool? isSecure,
    bool? isHttpOnly,
  }) {
    return SyncedCookie(
      name: name ?? this.name,
      value: value ?? this.value,
      domain: domain ?? this.domain,
      path: path ?? this.path,
      expiresDate: identical(expiresDate, _unset)
          ? this.expiresDate
          : expiresDate as int?,
      isSecure: isSecure ?? this.isSecure,
      isHttpOnly: isHttpOnly ?? this.isHttpOnly,
    );
  }

  bool isExpired({int? nowMs}) {
    final exp = expiresDate;
    if (exp == null) return false;
    return exp <= (nowMs ?? DateTime.now().millisecondsSinceEpoch);
  }

  /// Apakah cookie berlaku untuk [uri] (domain, path, skema, kedaluwarsa).
  bool appliesTo(Uri uri, {int? nowMs}) {
    if (isExpired(nowMs: nowMs)) return false;
    if (isSecure && uri.scheme != 'https') return false;
    final host = uri.host.toLowerCase();
    final d = domain.toLowerCase();
    final bare = d.startsWith('.') ? d.substring(1) : d;
    final domainOk = host == bare || (d.startsWith('.') && host.endsWith('.$bare'));
    if (!domainOk) return false;
    final reqPath = uri.path.isEmpty ? '/' : uri.path;
    final cp = path.isEmpty ? '/' : path;
    if (cp == '/' || reqPath == cp) return true;
    return reqPath.startsWith(cp.endsWith('/') ? cp : '$cp/');
  }

  /// Menyusun nilai header `Cookie`. Jika [uri] diberikan, hanya cookie yang
  /// berlaku untuk URI tersebut. Mengembalikan string kosong bila tidak ada.
  static String buildCookieHeader(
    Iterable<SyncedCookie> cookies, {
    Uri? uri,
    int? nowMs,
  }) {
    final seen = <String>{};
    final parts = <String>[];
    for (final c in cookies) {
      if (uri != null ? !c.appliesTo(uri, nowMs: nowMs) : c.isExpired(nowMs: nowMs)) {
        continue;
      }
      if (!seen.add(c.name)) continue;
      parts.add('${c.name}=${c.value}');
    }
    return parts.join('; ');
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SyncedCookie && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  /// Nilai cookie tidak pernah dicetak.
  @override
  String toString() => 'SyncedCookie($name=****, domain: $domain)';
}

/// Sekumpulan cookie hasil sinkronisasi (format `cookies_[siteId]`).
@immutable
class SyncedCookieSet {
  const SyncedCookieSet({
    required this.syncedAt,
    required this.domain,
    required this.cookies,
  });

  final int syncedAt;
  final String domain;
  final List<SyncedCookie> cookies;

  factory SyncedCookieSet.fromMap(Map<String, Object?> map) {
    final raw = (map['cookies'] as List<Object?>?) ?? const <Object?>[];
    return SyncedCookieSet(
      syncedAt: (map['syncedAt'] as num?)?.toInt() ?? 0,
      domain: (map['domain'] as String?) ?? '',
      cookies: raw
          .whereType<Map<Object?, Object?>>()
          .map((m) => SyncedCookie.fromMap(m.cast<String, Object?>()))
          .toList(growable: false),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'syncedAt': syncedAt,
        'domain': domain,
        'cookies': cookies.map((c) => c.toMap()).toList(),
      };

  SyncedCookieSet copyWith({
    int? syncedAt,
    String? domain,
    List<SyncedCookie>? cookies,
  }) {
    return SyncedCookieSet(
      syncedAt: syncedAt ?? this.syncedAt,
      domain: domain ?? this.domain,
      cookies: cookies ?? this.cookies,
    );
  }

  String toCookieHeader({Uri? uri}) =>
      SyncedCookie.buildCookieHeader(cookies, uri: uri);

  @override
  String toString() =>
      'SyncedCookieSet(domain: $domain, count: ${cookies.length}, values: ****)';
}

