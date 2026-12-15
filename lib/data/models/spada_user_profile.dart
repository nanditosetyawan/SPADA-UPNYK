/// Kategori pengelompokan informasi data diri mahasiswa dari akun SPADA.
enum SpadaProfileSection {
  identity('identity', 'Identitas'),
  contact('contact', 'Kontak & Alamat'),
  personal('personal', 'Data Pribadi'),
  activity('activity', 'Aktivitas Akun');

  const SpadaProfileSection(this.value, this.label);
  final String value;
  final String label;

  static SpadaProfileSection parse(String? raw) =>
      SpadaProfileSection.values.firstWhere(
        (s) => s.value == raw,
        orElse: () => SpadaProfileSection.personal,
      );
}

/// Satu pasangan label-nilai data diri yang diambil dari profil SPADA/Moodle.
class SpadaProfileField {
  const SpadaProfileField({
    required this.key,
    required this.label,
    required this.value,
    this.section = SpadaProfileSection.personal,
  });

  final String key;
  final String label;
  final String value;
  final SpadaProfileSection section;

  factory SpadaProfileField.fromMap(Map<String, dynamic> map) {
    return SpadaProfileField(
      key: map['key']?.toString() ?? '',
      label: map['label']?.toString() ?? '',
      value: map['value']?.toString() ?? '',
      section: SpadaProfileSection.parse(map['section']?.toString()),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        'key': key,
        'label': label,
        'value': value,
        'section': section.value,
      };
}

/// Ringkasan lengkap data diri pengguna yang diekstrak dari SPADA/Moodle
/// (WS `core_user_get_users_by_field`, `/user/profile.php`, dan `/user/edit.php`).
class SpadaUserProfile {
  const SpadaUserProfile({
    this.fullName,
    this.username,
    this.userid,
    this.email,
    this.avatarUrl,
    this.fields = const <SpadaProfileField>[],
    this.fetchedAtMs,
  });

  final String? fullName;
  final String? username;
  final String? userid;
  final String? email;
  final String? avatarUrl;
  final List<SpadaProfileField> fields;
  final int? fetchedAtMs;

  bool get hasAnyField => fields.isNotEmpty;

  Map<SpadaProfileSection, List<SpadaProfileField>> get groupedFields {
    final result = <SpadaProfileSection, List<SpadaProfileField>>{};
    for (final section in SpadaProfileSection.values) {
      final list = fields.where((f) => f.section == section).toList();
      if (list.isNotEmpty) {
        result[section] = list;
      }
    }
    return result;
  }

  factory SpadaUserProfile.fromMap(Map<String, dynamic> map) {
    final rawFields = map['fields'];
    final parsedFields = <SpadaProfileField>[];
    if (rawFields is List) {
      for (final item in rawFields) {
        if (item is Map) {
          final f = SpadaProfileField.fromMap(item.cast<String, dynamic>());
          if (f.label.trim().isNotEmpty && f.value.trim().isNotEmpty) {
            parsedFields.add(f);
          }
        }
      }
    }
    return SpadaUserProfile(
      fullName: _nonEmpty(map['fullName']),
      username: _nonEmpty(map['username']),
      userid: _nonEmpty(map['userid']),
      email: _nonEmpty(map['email']),
      avatarUrl: _nonEmpty(map['avatarUrl']),
      fields: List<SpadaProfileField>.unmodifiable(parsedFields),
      fetchedAtMs: (map['fetchedAtMs'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toMap() => <String, dynamic>{
        if (fullName != null) 'fullName': fullName,
        if (username != null) 'username': username,
        if (userid != null) 'userid': userid,
        if (email != null) 'email': email,
        if (avatarUrl != null) 'avatarUrl': avatarUrl,
        'fields': fields.map((f) => f.toMap()).toList(growable: false),
        if (fetchedAtMs != null) 'fetchedAtMs': fetchedAtMs,
      };

  static String? _nonEmpty(Object? raw) {
    final s = raw?.toString().trim();
    return (s == null || s.isEmpty) ? null : s;
  }
}

