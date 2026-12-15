import 'package:flutter/foundation.dart';

const Object _unset = Object();

/// Sumber deteksi notifikasi.
enum NotificationSource {
  jsApi('js_api'),
  dom('dom_observer'),
  rest('rest_poll'),
  websocket('websocket');

  const NotificationSource(this.value);
  final String value;

  static NotificationSource parse(String? raw) => NotificationSource.values
      .firstWhere((e) => e.value == raw, orElse: () => NotificationSource.jsApi);
}

/// Payload notifikasi seragam dari seluruh sumber. Aman dikirim lintas isolate.
@immutable
class WebNotificationPayload {
  const WebNotificationPayload({
    required this.siteId,
    required this.source,
    this.externalId,
    required this.title,
    required this.body,
    this.targetUrl,
    this.tag,
    required this.receivedAt,
  });

  final String siteId;
  final NotificationSource source;
  final String? externalId;
  final String title;
  final String body;
  final String? targetUrl;
  final String? tag;

  /// Epoch milidetik.
  final int receivedAt;

  factory WebNotificationPayload.fromMap(Map<String, Object?> map) {
    return WebNotificationPayload(
      siteId: (map['siteId'] as String?) ?? '',
      source: NotificationSource.parse(map['source'] as String?),
      externalId: map['externalId']?.toString(),
      title: (map['title'] as String?) ?? '',
      body: (map['body'] as String?) ?? '',
      targetUrl: map['targetUrl'] as String?,
      tag: map['tag'] as String?,
      receivedAt: (map['receivedAt'] as num?)?.toInt() ??
          DateTime.now().millisecondsSinceEpoch,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'siteId': siteId,
        'source': source.value,
        'externalId': externalId,
        'title': title,
        'body': body,
        'targetUrl': targetUrl,
        'tag': tag,
        'receivedAt': receivedAt,
      };

  WebNotificationPayload copyWith({
    String? siteId,
    NotificationSource? source,
    Object? externalId = _unset,
    String? title,
    String? body,
    Object? targetUrl = _unset,
    Object? tag = _unset,
    int? receivedAt,
  }) {
    return WebNotificationPayload(
      siteId: siteId ?? this.siteId,
      source: source ?? this.source,
      externalId: identical(externalId, _unset)
          ? this.externalId
          : externalId as String?,
      title: title ?? this.title,
      body: body ?? this.body,
      targetUrl: identical(targetUrl, _unset)
          ? this.targetUrl
          : targetUrl as String?,
      tag: identical(tag, _unset) ? this.tag : tag as String?,
      receivedAt: receivedAt ?? this.receivedAt,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is WebNotificationPayload && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  @override
  String toString() =>
      'WebNotificationPayload(site: $siteId, source: ${source.value}, id: $externalId)';
}

