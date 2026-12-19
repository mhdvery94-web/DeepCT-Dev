class UserModel {
  final int id;
  final String? firstName;
  final String? lastName;

  /// Optional and not unique — how to reach this researcher, not how to
  /// identify them. Nullable because most accounts will not have one.
  final String? phone;
  final String? institution;
  final String name;
  final String email;
  final String role; // 'admin' or 'user'
  final bool isActive;

  /// True while the account is still on the password an administrator issued.
  /// The app blocks the console behind a password change until it clears.
  final bool mustChangePassword;

  /// Path of the profile photo relative to the API root, e.g.
  /// `/users/3/avatar`. **Null means there is no photo**, which is what tells
  /// the UI to draw an initials frame rather than a broken image.
  final String? avatarPath;

  /// Cache-busting version hash from the server (`avatar_version`).
  final String? avatarVersion;

  final DateTime? lastLoginAt;
  final DateTime? createdAt;

  UserModel({
    required this.id,
    this.firstName,
    this.lastName,
    this.phone,
    this.institution,
    required this.name,
    required this.email,
    required this.role,
    required this.isActive,
    this.mustChangePassword = false,
    this.avatarPath,
    this.avatarVersion,
    this.lastLoginAt,
    this.createdAt,
  });

  static (String, String) _splitName(String fullName) {
    final trimmed = fullName.trim();
    if (trimmed.isEmpty) return ('', '');
    final idx = trimmed.indexOf(RegExp(r'\s+'));
    if (idx < 0) return (trimmed, '');
    return (trimmed.substring(0, idx), trimmed.substring(idx).trim());
  }

  String get resolvedFirstName {
    final f = firstName?.trim();
    if (f != null && f.isNotEmpty) return f;
    return _splitName(name).$1;
  }

  String get resolvedLastName {
    final l = lastName?.trim();
    if (l != null) return l;
    return _splitName(name).$2;
  }

  factory UserModel.fromJson(Map<String, dynamic> json) {
    final fullName = json['name']?.toString() ?? '';
    return UserModel(
      id: json['id'],
      firstName: json['first_name']?.toString(),
      lastName: json['last_name']?.toString(),
      phone: json['phone']?.toString(),
      institution: json['institution']?.toString(),
      name: fullName,
      email: json['email']?.toString() ?? '',
      role: json['role']?.toString() ?? 'user',
      isActive: json['is_active'] == 1 || json['is_active'] == true,
      mustChangePassword: json['must_change_password'] == true,
      avatarPath: json['avatar_url']?.toString(),
      avatarVersion: json['avatar_version']?.toString(),
      lastLoginAt: json['last_login_at'] != null
          ? DateTime.parse(json['last_login_at'])
          : null,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'first_name': firstName,
      'last_name': lastName,
      'phone': phone,
      'institution': institution,
      'name': name,
      'email': email,
      'role': role,
      'is_active': isActive,
      'must_change_password': mustChangePassword,
      'avatar_url': avatarPath,
      'avatar_version': avatarVersion,
      'last_login_at': lastLoginAt?.toIso8601String(),
      'created_at': createdAt?.toIso8601String(),
    };
  }

  bool get hasAvatar => avatarPath != null;

  /// Avatar path decorated with `?v=<version>` so updated avatars bust image caches.
  String? get versionedAvatarPath {
    final p = avatarPath;
    if (p == null || p.isEmpty) return null;
    final v = avatarVersion;
    if (v == null || v.isEmpty) return p;
    final sep = p.contains('?') ? '&' : '?';
    return '$p${sep}v=${Uri.encodeQueryComponent(v)}';
  }

  /// Copy with a new photo path, so a fresh upload shows immediately without
  /// another round trip to `/user`.
  UserModel withAvatarPath(String? path) => _copyWith(
        avatarPath: path,
        avatarPathGiven: true,
        avatarVersion: path == null
            ? null
            : DateTime.now().millisecondsSinceEpoch.toString(),
        avatarVersionGiven: true,
      );

  /// Copy with the forced-change flag cleared, so the gate lets the console
  /// through the moment the new password is accepted.
  UserModel withPasswordChanged() => _copyWith(mustChangePassword: false);

  UserModel _copyWith({
    bool? mustChangePassword,
    String? avatarPath,
    bool avatarPathGiven = false,
    String? avatarVersion,
    bool avatarVersionGiven = false,
  }) => UserModel(
    id: id,
    firstName: firstName,
    lastName: lastName,
    phone: phone,
    institution: institution,
    name: name,
    email: email,
    role: role,
    isActive: isActive,
    mustChangePassword: mustChangePassword ?? this.mustChangePassword,
    avatarPath: avatarPathGiven ? avatarPath : this.avatarPath,
    avatarVersion: avatarVersionGiven ? avatarVersion : this.avatarVersion,
    lastLoginAt: lastLoginAt,
    createdAt: createdAt,
  );

  bool get isAdmin => role == 'admin';
  bool get isUser => role == 'user';
}
