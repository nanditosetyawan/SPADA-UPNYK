import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../../core/constants/notification_channels.dart';

const Object _unset = Object();

/// Bagian notifikasi yang dicocokkan dengan kata kunci.
enum MatchTarget {
  title('title'),
  body('body'),
  both('both'),
  tag('tag');

  const MatchTarget(this.value);
  final String value;

  static MatchTarget parse(String? raw) => MatchTarget.values
      .firstWhere((e) => e.value == raw, orElse: () => MatchTarget.both);
}

/// Aturan pencocokan kata kunci dan kanal audio (tabel `notification_rules`).
@immutable
class NotificationRule {
  const NotificationRule({
    required this.id,
    required this.siteId,
    required this.ruleName,
    required this.keywordPattern,
    this.matchTarget = MatchTarget.both,
    required this.channelBaseId,
    this.channelVersion = 1,
    required this.soundResourceName,
    this.vibrationPattern,
    this.priority = 0,
    this.isEnabled = true,
  });

  final String id;
  final String siteId;
  final String ruleName;
  final String keywordPattern;
  final MatchTarget matchTarget;
  final String channelBaseId;
  final int channelVersion;
  final String soundResourceName;

  /// Pola getar dalam milidetik, mis. [0, 300, 150, 300].
  final List<int>? vibrationPattern;
  final int priority;
  final bool isEnabled;

  /// ID kanal aktif: `channel_base_id` + `_v` + `channel_version`.
  String get channelId =>
      NotificationChannels.versionedChannelId(channelBaseId, channelVersion);

  factory NotificationRule.fromMap(Map<String, Object?> map) {
    return NotificationRule(
      id: map['id']! as String,
      siteId: map['site_id']! as String,
      ruleName: map['rule_name']! as String,
      keywordPattern: map['keyword_pattern']! as String,
      matchTarget: MatchTarget.parse(map['match_target'] as String?),
      channelBaseId: map['channel_base_id']! as String,
      channelVersion: (map['channel_version'] as num?)?.toInt() ?? 1,
      soundResourceName: map['sound_resource_name']! as String,
      vibrationPattern: _decodeVibration(map['vibration_pattern'] as String?),
      priority: (map['priority'] as num?)?.toInt() ?? 0,
      isEnabled: ((map['is_enabled'] as num?)?.toInt() ?? 1) != 0,
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'site_id': siteId,
        'rule_name': ruleName,
        'keyword_pattern': keywordPattern,
        'match_target': matchTarget.value,
        'channel_base_id': channelBaseId,
        'channel_version': channelVersion,
        'sound_resource_name': soundResourceName,
        'vibration_pattern':
            vibrationPattern == null ? null : jsonEncode(vibrationPattern),
        'priority': priority,
        'is_enabled': isEnabled ? 1 : 0,
      };

  NotificationRule copyWith({
    String? id,
    String? siteId,
    String? ruleName,
    String? keywordPattern,
    MatchTarget? matchTarget,
    String? channelBaseId,
    int? channelVersion,
    String? soundResourceName,
    Object? vibrationPattern = _unset,
    int? priority,
    bool? isEnabled,
  }) {
    return NotificationRule(
      id: id ?? this.id,
      siteId: siteId ?? this.siteId,
      ruleName: ruleName ?? this.ruleName,
      keywordPattern: keywordPattern ?? this.keywordPattern,
      matchTarget: matchTarget ?? this.matchTarget,
      channelBaseId: channelBaseId ?? this.channelBaseId,
      channelVersion: channelVersion ?? this.channelVersion,
      soundResourceName: soundResourceName ?? this.soundResourceName,
      vibrationPattern: identical(vibrationPattern, _unset)
          ? this.vibrationPattern
          : vibrationPattern as List<int>?,
      priority: priority ?? this.priority,
      isEnabled: isEnabled ?? this.isEnabled,
    );
  }

  static List<int>? _decodeVibration(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded.whereType<num>().map((e) => e.toInt()).toList();
      }
    } on FormatException {
      return null;
    }
    return null;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is NotificationRule && mapEquals(toMap(), other.toMap()));

  @override
  int get hashCode => Object.hashAll(toMap().values);

  @override
  String toString() =>
      'NotificationRule(id: $id, name: $ruleName, channel: $channelId)';
}

