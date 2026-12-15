import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';

/// 4.1：首次升级时把 Drift/SharedPreferences 里的明文 API Key 迁移到加密存储，
/// 确认加密存储写入成功后再删除全部明文副本。
class AiKeyMigrationService {
  AiKeyMigrationService(
    this._db, {
    required SecretStore secretStore,
    Future<SharedPreferences> Function()? preferencesLoader,
  })  : _secretStore = secretStore,
        _preferencesLoader = preferencesLoader ?? SharedPreferences.getInstance;

  final AppDatabase _db;
  final SecretStore _secretStore;
  final Future<SharedPreferences> Function() _preferencesLoader;

  static const String legacySharedPrefsConfigKey = 'ai_provider_config';
  static const String legacySharedPrefsConfigKeyAlt = 'setting_ai_provider_config';
  static const String legacySharedPrefsRawKey = 'ai_api_key';
  static const String legacySharedPrefsSettingKey = 'setting_ai_api_key';
  static const String _metaPrefix = 'ai_';

  /// 返回是否从任一明文来源迁移了 Key。
  Future<AiKeyMigrationReport> migrate() async {
    var fromDrift = false;
    var fromSharedPrefs = false;

    var secret = (await _secretStore.read(aiApiKeySecretKey))?.trim();
    if (secret != null && secret.isEmpty) secret = null;

    // 1) Drift settings_entries 中的明文 ai_api_key。
    final driftKey = await _readSetting('ai_api_key');
    if (driftKey != null) {
      final trimmed = driftKey.trim();
      if (trimmed.isNotEmpty && secret == null) {
        await _storeSecretVerified(trimmed);
        secret = trimmed;
        fromDrift = true;
      }
      await _deleteSetting('ai_api_key');
    }

    // 2) SharedPreferences 中的旧配置 JSON 或裸 key。
    try {
      final prefs = await _preferencesLoader();
      final rawConfig = prefs.getString(legacySharedPrefsConfigKey) ??
          prefs.getString(legacySharedPrefsConfigKeyAlt);
      Map<String, dynamic>? configMap;
      if (rawConfig != null && rawConfig.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawConfig);
          if (decoded is Map<String, dynamic>) configMap = decoded;
        } catch (_) {
          configMap = null;
        }
      }
      final configKey = (configMap?['apiKey'] as String?)?.trim();
      final rawKey = (prefs.getString(legacySharedPrefsRawKey) ??
              prefs.getString(legacySharedPrefsSettingKey))
          ?.trim();
      final candidate = (configKey != null && configKey.isNotEmpty)
          ? configKey
          : (rawKey != null && rawKey.isNotEmpty ? rawKey : null);
      if (candidate != null && secret == null) {
        await _storeSecretVerified(candidate);
        secret = candidate;
        fromSharedPrefs = true;
      }
      if (configMap != null) {
        await _migrateMetadataIfAbsent(configMap);
      }
      // 加密存储已可用（或本来就没有 Key）时，清除全部明文副本。
      if (secret != null || candidate == null) {
        await prefs.remove(legacySharedPrefsConfigKey);
        await prefs.remove(legacySharedPrefsConfigKeyAlt);
        await prefs.remove(legacySharedPrefsRawKey);
        await prefs.remove(legacySharedPrefsSettingKey);
      }
    } on MissingPluginException {
      // SharedPreferences 平台插件不可用（如纯单元测试未初始化插件）；跳过。
    }

    return AiKeyMigrationReport(
      migratedFromDrift: fromDrift,
      migratedFromSharedPreferences: fromSharedPrefs,
    );
  }

  Future<void> _storeSecretVerified(String value) async {
    await _secretStore.write(aiApiKeySecretKey, value);
    final stored = await _secretStore.read(aiApiKeySecretKey);
    if (stored != value) {
      throw StateError('API Key 加密存储校验失败');
    }
  }

  Future<void> _migrateMetadataIfAbsent(Map<String, dynamic> map) async {
    if (await _readSetting('ai_provider_id') != null) return;
    await _upsertSetting('ai_provider_id', map['id'] as String? ?? 'default');
    await _upsertSetting(
      'ai_provider_display_name',
      map['displayName'] as String? ?? '默认',
    );
    await _upsertSetting('ai_base_url', map['baseUrl'] as String? ?? '');
    await _upsertSetting('ai_model', map['model'] as String? ?? '');
    final thinking = map['thinkingEnabled'];
    if (thinking is bool) {
      await _upsertSetting('ai_thinking_enabled', thinking ? '1' : '0');
    }
    final effort = map['reasoningEffort'];
    if (effort is String && effort.isNotEmpty) {
      await _upsertSetting('ai_reasoning_effort', effort);
    }
  }

  Future<String?> _readSetting(String key) async {
    final row = await (_db.select(_db.settingsEntries)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  Future<void> _upsertSetting(String key, String value) async {
    await _db.into(_db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion(
            key: Value(key),
            value: Value(value),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  Future<void> _deleteSetting(String key) async {
    await (_db.delete(_db.settingsEntries)..where((t) => t.key.equals(key)))
        .go();
  }

  /// 兼容诊断/清理：返回数据库中是否还残留明文 Key 设置项或非加密的 AI 元数据项。
  static bool isAiSettingKey(String key) => key.startsWith(_metaPrefix);
}

class AiKeyMigrationReport {
  const AiKeyMigrationReport({
    required this.migratedFromDrift,
    required this.migratedFromSharedPreferences,
  });

  final bool migratedFromDrift;
  final bool migratedFromSharedPreferences;

  bool get migrated => migratedFromDrift || migratedFromSharedPreferences;
}
