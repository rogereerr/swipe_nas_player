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

  String _sourcePwdKey(String sourceId) => 'source_pwd_$sourceId';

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
