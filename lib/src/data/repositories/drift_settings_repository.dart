import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

class DriftSettingsRepository implements SettingsRepository {
  DriftSettingsRepository(this._db, {SecretStore? secretStore})
      : _secretStore = secretStore ?? FlutterSecureSecretStore();

  final AppDatabase _db;
  final SecretStore _secretStore;

  @override
  Future<AiProviderConfig?> getAiProviderConfig() async {
    final id = await getString('ai_provider_id');
    final displayName = await getString('ai_provider_display_name');
    final baseUrl = await getString('ai_base_url');
    final model = await getString('ai_model');
    if (id == null || displayName == null || baseUrl == null || model == null) {
      return null;
    }
    var apiKey = await _secretStore.read(aiApiKeySecretKey);
    if (apiKey == null || apiKey.isEmpty) {
      // 兜底：若启动迁移未执行/失败而数据库仍残留明文 Key，则迁移后使用。
      final legacy = await getString('ai_api_key');
      if (legacy != null && legacy.isNotEmpty) {
        await _secretStore.write(aiApiKeySecretKey, legacy);
        await _remove('ai_api_key');
        apiKey = legacy;
      }
    }
    final thinking = await getString('ai_thinking_enabled');
    final reasoningEffort = await getString('ai_reasoning_effort');
    var config = AiProviderConfig(
      id: id,
      displayName: displayName,
      baseUrl: baseUrl,
      apiKey: apiKey ?? '',
      model: model,
      thinkingEnabled: thinking == null ? null : thinking == '1',
      reasoningEffort: reasoningEffort,
    );
    // W4：旧预设迁移只看预设 id，空 Key 不得在迁移判断前返回；
    // 迁移保留地址/模型，Key 为空保持为空，界面明示需补 Key。
    if (config.isRemovedPreset) {
      final legacyName = config.displayName;
      config = config.migrateRemovedPresetToCustom();
      await saveAiProviderConfig(config);
      await setString(
        AiProviderConfig.legacyPresetMigrationSettingKey,
        legacyName,
      );
    }
    if (apiKey == null && !config.allowsEmptyKey && config.id != 'custom') {
      return null;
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
    // 4.1：明文 Key 只写加密存储；同时清除可能残留的旧明文行。
    // 6.6：元数据写入放进同一事务，避免中途失败留下半个配置。
    await _secretStore.write(aiApiKeySecretKey, config.apiKey);
    await _db.transaction(() async {
      await _remove('ai_api_key');
      await setString('ai_provider_id', config.id);
      await setString('ai_provider_display_name', config.displayName);
      await setString('ai_base_url', config.baseUrl);
      await setString('ai_model', config.model);
      final thinking = config.thinkingEnabled;
      if (thinking == null) {
        await _remove('ai_thinking_enabled');
      } else {
        await setString('ai_thinking_enabled', thinking ? '1' : '0');
      }
      final effort = config.reasoningEffort;
      if (effort == null || effort.isEmpty) {
        await _remove('ai_reasoning_effort');
      } else {
        await setString('ai_reasoning_effort', effort);
      }
    });
  }

  Future<void> _remove(String key) async {
    await (_db.delete(_db.settingsEntries)..where((t) => t.key.equals(key)))
        .go();
  }

  @override
  Future<String?> getString(String key) async {
    final row = await (_db.select(_db.settingsEntries)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    return row?.value;
  }

  @override
  Future<void> setString(String key, String value) async {
    await _db.into(_db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion(
            key: Value(key),
            value: Value(value),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }
}
