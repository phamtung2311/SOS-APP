/// Tài khoản người dùng.
///
/// Public key (X25519) lưu dạng base64 trong MySQL qua Backend API — đây là phần công khai.
/// Private key **không bao giờ** hiện diện trong model này (nằm ở Android Keystore / Secure Storage).
class User {
  const User({
    required this.uid,
    required this.displayName,
    required this.email,
    required this.publicKeyB64,
    this.phoneVerified = false,
    this.createdAt,
  });

  final String uid;
  final String displayName;
  final String email;

  /// Khóa công khai X25519 (32 bytes → 44 chars base64).
  final String publicKeyB64;

  final bool phoneVerified;
  final DateTime? createdAt;

  String get publicId => 'users/$uid';

  static DateTime? _parseDate(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) return DateTime.tryParse(value);
    return null;
  }

  factory User.fromJson(Map<String, dynamic> d, {String? uid}) {
    return User(
      uid: uid ?? (d['uid'] as String? ?? ''),
      displayName: d['displayName'] as String? ?? 'Người dùng',
      email: d['email'] as String? ?? '',
      publicKeyB64: d['publicKey'] as String? ?? '',
      phoneVerified: d['phoneVerified'] as bool? ?? false,
      createdAt: _parseDate(d['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'uid': uid,
        'displayName': displayName,
        'email': email,
        'publicKey': publicKeyB64,
        'phoneVerified': phoneVerified,
        if (createdAt != null) 'createdAt': createdAt!.toIso8601String(),
      };
}
