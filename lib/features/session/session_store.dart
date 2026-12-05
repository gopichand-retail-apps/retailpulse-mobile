import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Holds the one bearer token for this device's signed-in person.
abstract interface class SessionStore {
  Future<String?> read();
  Future<void> write(String token);
  Future<void> clear();
}

/// OS-backed storage: Android Keystore-protected preferences, iOS Keychain
/// available only after first unlock on this device and excluded from backup.
class SecureSessionStore implements SessionStore {
  SecureSessionStore([FlutterSecureStorage? storage, this._key = "retailpulse.session.v1"])
    : _storage =
          storage ??
          const FlutterSecureStorage(
            iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
          );

  final String _key;
  final FlutterSecureStorage _storage;

  @override
  Future<String?> read() => _storage.read(key: _key);

  @override
  Future<void> write(String token) => _storage.write(key: _key, value: token);

  @override
  Future<void> clear() => _storage.delete(key: _key);
}
