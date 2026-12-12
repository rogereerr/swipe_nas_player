import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Encrypted key-value vault backed by OS Keystore / Keychain.
///
/// Stores SMB passwords, PIN hashes, and optional local-LLM API keys outside
/// SQLite so sensitive credentials are never persisted in plaintext.
class CredentialVault {
  CredentialVault({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  static const _pinHashKey = 'privacy_pin_hash';
  static const _llmApiKeyKey = 'local_llm_api_key';
  static const _lastWebDavUrlKey = 'last_webdav_url';
  static const _lastWebDavUserKey = 'last_webdav_user';
  static const _lastWebDavPwdKey = 'last_webdav_pwd';

  String _sourcePwdKey(String sourceId) => 'source_pwd_$sourceId';

  /// Remembers the most recently entered WebDAV server URL, username and
  /// password so adding another folder source does not require retyping them.
  /// All three values live in the OS keystore, never in plaintext SQLite.
  Future<void> saveLastWebDav({
    required String url,
    required String username,
    required String password,
  }) async {
    if (url.trim().isEmpty) return;
    await _storage.write(key: _lastWebDavUrlKey, value: url.trim());
    await _storage.write(key: _lastWebDavUserKey, value: username.trim());
    if (password.isNotEmpty) {
      await _storage.write(key: _lastWebDavPwdKey, value: password);
    }
  }

  Future<String?> readLastWebDavUrl() =>
      _storage.read(key: _lastWebDavUrlKey);

  Future<String?> readLastWebDavUser() =>
      _storage.read(key: _lastWebDavUserKey);

  Future<String?> readLastWebDavPassword() =>
      _storage.read(key: _lastWebDavPwdKey);

  Future<void> saveSourcePassword(String sourceId, String password) async {
    if (password.isEmpty) {
      await _storage.delete(key: _sourcePwdKey(sourceId));
      return;
    }
    await _storage.write(key: _sourcePwdKey(sourceId), value: password);
  }

  Future<String?> readSourcePassword(String sourceId) {
    return _storage.read(key: _sourcePwdKey(sourceId));
  }

  Future<void> deleteSourcePassword(String sourceId) {
    return _storage.delete(key: _sourcePwdKey(sourceId));
  }

  Future<void> savePin(String pin) async {
    final hash = sha256.convert(utf8.encode('swipe_nas_pin::$pin')).toString();
    await _storage.write(key: _pinHashKey, value: hash);
  }

  Future<bool> hasPin() async {
    final stored = await _storage.read(key: _pinHashKey);
    return stored != null && stored.isNotEmpty;
  }

  Future<bool> verifyPin(String pin) async {
    final stored = await _storage.read(key: _pinHashKey);
    if (stored == null || stored.isEmpty) return true;
    final candidate =
        sha256.convert(utf8.encode('swipe_nas_pin::$pin')).toString();
    return candidate == stored;
  }

  Future<void> clearPin() => _storage.delete(key: _pinHashKey);

  Future<void> saveLlmApiKey(String apiKey) async {
    if (apiKey.trim().isEmpty) {
      await _storage.delete(key: _llmApiKeyKey);
      return;
    }
    await _storage.write(key: _llmApiKeyKey, value: apiKey.trim());
  }

  Future<String?> readLlmApiKey() => _storage.read(key: _llmApiKeyKey);

  Future<void> saveAppPref(String key, String value) =>
      _storage.write(key: 'pref_$key', value: value);

  Future<String?> readAppPref(String key) => _storage.read(key: 'pref_$key');
}
