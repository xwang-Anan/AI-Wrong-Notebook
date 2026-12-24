import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

class SharedPrefsSettingsRepository implements SettingsRepository {
  SharedPrefsSettingsRepository._({SecretStore? secretStore})
      : _secretStore = secretStore ?? FlutterSecureSecretStore();

  @visibleForTesting
  factory SharedPrefsSettingsRepository.forTesting(
          {SecretStore? secretStore}) =>
      SharedPrefsSettingsRepository._(secretStore: secretStore);

  static final SharedPrefsSettingsRepository _instance =
      SharedPrefsSettingsRepository._();
  static SharedPrefsSettingsRepository get instance => _instance;

  final SecretStore _secretStore;
  SharedPreferences? _prefs;

  Future<SharedPreferences> get _preferences async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  @override
  Future<AiProviderConfig?> getAiProviderConfig() async {
    final prefs = await _preferences;
    final json = prefs.getString('ai_provider_config');
    Map<String, dynamic>? map;
    if (json != null && json.isNotEmpty) {
      try {
        map = jsonDecode(json) as Map<String, dynamic>;
      } catch (_) {
        map = null;
      }
    }
    // 旧版本把 Key 写在 JSON 里：迁移到加密存储并立即清除明文。
    final legacyConfigKey = (map?['apiKey'] as String?)?.trim();
    if (legacyConfigKey != null && legacyConfigKey.isNotEmpty) {
      final existing = await _secretStore.read(aiApiKeySecretKey);
      if (existing == null || existing.isEmpty) {
        await _secretStore.write(aiApiKeySecretKey, legacyConfigKey);
      }
      if (map != null) {
        map.remove('apiKey');
        await prefs.setString('ai_provider_config', jsonEncode(map));
      }
    }
    // 清除裸明文 key 副本。
    await prefs.remove('ai_api_key');
    await prefs.remove('setting_ai_api_key');

    if (map == null) return null;
    final apiKey = await _secretStore.read(aiApiKeySecretKey) ?? '';
    final thinking = map['thinkingEnabled'];
    final effort = map['reasoningEffort'];
    var config = AiProviderConfig(
      id: map['id'] as String? ?? 'default',
      displayName: map['displayName'] as String? ?? '默认',
      baseUrl: map['baseUrl'] as String? ?? '',
      model: map['model'] as String? ?? '',
      apiKey: apiKey,
      thinkingEnabled: thinking is bool ? thinking : null,
      reasoningEffort: effort is String && effort.isNotEmpty ? effort : null,
    );
    if (config.isRemovedPreset) {
      final legacyName = config.displayName;
      config = config.migrateRemovedPresetToCustom();
      await saveAiProviderConfig(config);
      await setString(
        AiProviderConfig.legacyPresetMigrationSettingKey,
        legacyName,
      );
    }
    if (config.effectiveBaseUrl != config.baseUrl) {
      final migrated = config.copyWith(baseUrl: config.effectiveBaseUrl);
      await saveAiProviderConfig(migrated);
      return migrated;
    }
    return config;
  }

  @override
  Future<void> saveAiProviderConfig(AiProviderConfig config) async {
    final prefs = await _preferences;
    // 4.1：明文 Key 只写加密存储；元数据单独存 JSON，不再含 apiKey。
    await _secretStore.write(aiApiKeySecretKey, config.apiKey);
    await prefs.remove('ai_api_key');
    await prefs.remove('setting_ai_api_key');
    await prefs.setString(
      'ai_provider_config',
      jsonEncode({
        'id': config.id,
        'displayName': config.displayName,
        'baseUrl': config.baseUrl,
        'model': config.model,
        'thinkingEnabled': config.thinkingEnabled,
        'reasoningEffort': config.reasoningEffort,
      }),
    );
  }

  @override
  Future<String?> getString(String key) async {
    return _getString('setting_$key');
  }

  @override
  Future<void> setString(String key, String value) async {
    await _setString('setting_$key', value);
  }

  Future<String?> _getString(String key) async {
    return (await _preferences).getString(key);
  }

  Future<void> _setString(String key, String value) async {
    await (await _preferences).setString(key, value);
  }
}
