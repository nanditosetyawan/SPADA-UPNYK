import 'package:flutter/foundation.dart';

/// Skema proxy yang didukung.
enum ProxyScheme {
  http('http'),
  https('https'),
  socks5('socks5');

  const ProxyScheme(this.value);
  final String value;

  static ProxyScheme parse(String? raw) => ProxyScheme.values
      .firstWhere((e) => e.value == raw, orElse: () => ProxyScheme.http);
}

/// Konfigurasi proxy cadangan (tabel `proxy_profiles`). Kredensial proxy
/// disimpan terpisah di brankas terenkripsi.
@immutable
class ProxyProfile {
  const ProxyProfile({
    required this.id,
    required this.name,
    this.scheme = ProxyScheme.http,
    required this.host,
    required this.port,
    this.requiresAuth = false,
    required this.createdAt,
  });

  final String id;
  final String name;
  final ProxyScheme scheme;
  final String host;
  final int port;
  final bool requiresAuth;
  final int createdAt;

  factory ProxyProfile.fromMap(Map<String, Object?> map) {
    return ProxyProfile(
      id: map['id']! as String,
      name: map['name']! as String,
      scheme: ProxyScheme.parse(map['scheme'] as String?),
      host: map['host']! as String,
      port: (map['port']! as num).toInt(),
      requiresAuth: ((map['requires_auth'] as num?)?.toInt() ?? 0) != 0,
      createdAt: (map['created_at']! as num).toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'name': name,
        'scheme': scheme.value,
        'host': host,
        'port': port,
        'requires_auth': requiresAuth ? 1 : 0,
        'created_at': createdAt,
      };

  ProxyProfile copyWith({
    String? id,
    String? name,
    ProxyScheme? scheme,
    String? host,
    int? port,
    bool? requiresAuth,
    int? createdAt,
  }) {
    return ProxyProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      scheme: scheme ?? this.scheme,
      host: host ?? this.host,
      port: port ?? this.port,
      requiresAuth: requiresAuth ?? this.requiresAuth,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is ProxyProfile && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  @override
  String toString() => 'ProxyProfile(${scheme.value}://$host:$port)';
}

