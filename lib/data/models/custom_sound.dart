import 'package:flutter/foundation.dart';

/// File audio notifikasi kustom yang telah diimpor pengguna (`custom_sounds`).
@immutable
class CustomSound {
  const CustomSound({
    required this.id,
    required this.title,
    required this.uri,
    required this.createdAt,
  });

  final String id;
  final String title;
  final String uri;
  final int createdAt;

  factory CustomSound.fromMap(Map<String, Object?> map) {
    return CustomSound(
      id: map['id']! as String,
      title: map['title']! as String,
      uri: map['uri']! as String,
      createdAt: (map['created_at']! as num).toInt(),
    );
  }

  Map<String, Object?> toMap() => <String, Object?>{
        'id': id,
        'title': title,
        'uri': uri,
        'created_at': createdAt,
      };
}

