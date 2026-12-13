/// Authenticated operator profile for Demeter access control (ISO/IEC 27400).
class AuthUser {
  const AuthUser({
    required this.email,
    required this.role,
    required this.deviceId,
  });

  final String email;
  final String role;
  final String deviceId;
}
