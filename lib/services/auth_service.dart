import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../models/auth_user.dart';

/// Abstraction over encrypted key-value storage (Android Keystore / in-memory for tests).
abstract class SecureKeyValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Production secure store backed by Android EncryptedSharedPreferences / Keystore.
class FlutterSecureKeyValueStore implements SecureKeyValueStore {
  FlutterSecureKeyValueStore([FlutterSecureStorage? storage])
      : _storage = storage ??
            const FlutterSecureStorage(
              aOptions: AndroidOptions(encryptedSharedPreferences: true),
            );

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: key);

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: key, value: value);

  @override
  Future<void> delete(String key) => _storage.delete(key: key);
}

/// Deterministic in-memory secure store for unit and widget tests.
class InMemorySecureStore implements SecureKeyValueStore {
  final Map<String, String> values = {};

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

/// Manages local operator authentication and encrypted session tokens (ISO/IEC 27400).
class AuthService extends ChangeNotifier {
  AuthService({
    SecureKeyValueStore? store,
    AuthUser? initialUser,
  })  : _store = store ?? FlutterSecureKeyValueStore(),
        _currentUser = initialUser;

  static const String _sessionTokenKey = 'demeter_session_token';
  static const String _sessionEmailKey = 'demeter_session_email';
  static const String _salt = 'Demeter-ISO27400-Salt-v1';
  static const String _genericAuthError =
      'Credenciales inválidas. Verifica tu usuario y contraseña.';

  // Pre-hashed demo operator credential: admin / 12345
  static final Map<String, String> _defaultCredentialHashes = {
    'admin': _hashPassword('admin', '12345'),
  };

  final SecureKeyValueStore _store;
  final Map<String, String> _credentialHashes = Map.of(_defaultCredentialHashes);

  AuthUser? _currentUser;
  String? _lastError;

  AuthUser? get currentUser => _currentUser;
  bool get isAuthenticated => _currentUser != null;
  String? get lastError => _lastError;

  static String _hashPassword(String email, String password) {
    final normalized = email.trim().toLowerCase();
    final bytes = utf8.encode('$_salt:$normalized:$password');
    return sha256.convert(bytes).toString();
  }

  static bool _constantTimeEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<void> restoreSession() async {
    try {
      final token = await _store.read(_sessionTokenKey);
      final email = await _store.read(_sessionEmailKey);
      if (token != null && token.isNotEmpty && email != null && email.isNotEmpty) {
        _currentUser = AuthUser(
          email: email,
          role: 'Operador',
          deviceId: 'ESP32-Nodo1',
        );
        _lastError = null;
        notifyListeners();
      }
    } catch (_) {
      // Ignore storage read errors on startup and require fresh login.
    }
  }

  Future<bool> login(String username, String password) async {
    final normalizedUser = username.trim().toLowerCase();
    if (!_isValidUsername(normalizedUser) || password.isEmpty) {
      _lastError = _genericAuthError;
      notifyListeners();
      return false;
    }

    final expectedHash = _credentialHashes[normalizedUser];
    final providedHash = _hashPassword(normalizedUser, password);
    if (expectedHash == null || !_constantTimeEquals(expectedHash, providedHash)) {
      _lastError = _genericAuthError;
      notifyListeners();
      return false;
    }

    final sessionToken = sha256
        .convert(
          utf8.encode(
            '$normalizedUser:${DateTime.now().microsecondsSinceEpoch}:$_salt',
          ),
        )
        .toString();

    await _store.write(_sessionTokenKey, sessionToken);
    await _store.write(_sessionEmailKey, normalizedUser);

    _currentUser = AuthUser(
      email: normalizedUser,
      role: 'Operador',
      deviceId: 'ESP32-Nodo1',
    );
    _lastError = null;
    notifyListeners();
    return true;
  }

  Future<void> logout() async {
    await _store.delete(_sessionTokenKey);
    await _store.delete(_sessionEmailKey);
    _currentUser = null;
    _lastError = null;
    notifyListeners();
  }

  static bool _isValidUsername(String username) {
    return username.isNotEmpty && !username.contains(RegExp(r'\s'));
  }
}
