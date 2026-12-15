import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Jenis peristiwa pada tabel `session_logs`.
enum SessionEventType {
  keepAliveOk('KEEP_ALIVE_OK'),
  keepAliveFail('KEEP_ALIVE_FAIL'),
  reauthStart('REAUTH_START'),
  reauthSuccess('REAUTH_SUCCESS'),
  reauthFail('REAUTH_FAIL'),
  circuitOpen('CIRCUIT_OPEN'),
  networkChange('NETWORK_CHANGE'),
  notifDispatched('NOTIF_DISPATCHED');

  const SessionEventType(this.value);
  final String value;

  static SessionEventType parse(String? raw) => SessionEventType.values
      .firstWhere((e) => e.value == raw, orElse: () => SessionEventType.keepAliveFail);
}

/// Entri riwayat aktivitas sesi. Pesan harus sudah disensor sebelum disimpan.
@immutable
class SessionLogEntry {
  const SessionLogEntry({
    this.id,
    required this.siteId,
    required this.eventType,
    this.httpStatus,
    required this.message,
    required this.createdAt,
  });

  /// Null sebelum disimpan (AUTOINCREMENT).
  final int? id;
  final String siteId;
  final SessionEventType eventType;
  final int? httpStatus;
  final String message;
  final int createdAt;

  factory SessionLogEntry.fromMap(Map<String, Object?> map) {
    return SessionLogEntry(
      id: (map['id'] as num?)?.toInt(),
      siteId: map['site_id']! as String,
      eventType: SessionEventType.parse(map['event_type'] as String?),
      httpStatus: (map['http_status'] as num?)?.toInt(),
      message: (map['message'] as String?) ?? '',
      createdAt: (map['created_at']! as num).toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        if (id != null) 'id': id,
        'site_id': siteId,
        'event_type': eventType.value,
        'http_status': httpStatus,
        'message': message,
        'created_at': createdAt,
      };

  SessionLogEntry copyWith({
    Object? id = _unset,
    String? siteId,
    SessionEventType? eventType,
    Object? httpStatus = _unset,
    String? message,
    int? createdAt,
  }) {
    return SessionLogEntry(
      id: identical(id, _unset) ? this.id : id as int?,
      siteId: siteId ?? this.siteId,
      eventType: eventType ?? this.eventType,
      httpStatus:
          identical(httpStatus, _unset) ? this.httpStatus : httpStatus as int?,
      message: message ?? this.message,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is SessionLogEntry && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  @override
  String toString() =>
      'SessionLogEntry(${eventType.value}, site: $siteId, status: $httpStatus)';
}

