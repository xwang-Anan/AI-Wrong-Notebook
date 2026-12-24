import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/shared_prefs_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/ai_provider_preset.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AiProviderConfig legacyConfig(String legacyId) => AiProviderConfig(
        id: legacyId,
        displayName: 'Legacy Preset',
        baseUrl: 'https://legacy.example.com/v1',
        model: 'legacy-model',
        apiKey: 'legacy-secret-key',
        thinkingEnabled: true,
        reasoningEffort: 'high',
      );

  void expectMigrated(AiProviderConfig config) {
    expect(config.id, 'custom');
    expect(config.displayName, '自定义服务');
    expect(config.baseUrl, 'https://legacy.example.com/v1');
    expect(config.model, 'legacy-model');
    expect(config.apiKey, 'legacy-secret-key');
    expect(config.thinkingEnabled, isTrue);
    expect(config.reasoningEffort, 'high');
  }

  test('内置预设列表不再包含已下线的 vbcode/dohoya 条目', () {
    final ids = AiProviderPreset.supported.map((preset) => preset.id).toSet();
    expect(ids, isNot(contains('vbcode')));
    expect(ids, isNot(contains('dohoya')));
    final allCopy = AiProviderPreset.supported
        .map(
          (preset) => <String>[
            preset.id,
            preset.displayName,
            preset.baseUrl,
            preset.signUpUrl,
            preset.defaultModel,
            preset.keyHint,
            ...preset.exampleModels,
          ].join(' '),
        )
        .join(' ')
        .toLowerCase();
    expect(allCopy, isNot(contains('vbcode')));
    expect(allCopy, isNot(contains('dohoya')));
  });

  test('旧预设配置迁移为自定义并保留地址 Key 模型与思考设置', () {
    for (final legacyId in AiProviderConfig.removedPresetIds) {
      final migrated = legacyConfig(legacyId).migrateRemovedPresetToCustom();
      expectMigrated(migrated);
    }
  });

  test('Drift 读取旧预设配置时写回自定义并保留迁移提示标记', () async {
    final db = AppDatabase.memory();
    final secretStore = InMemorySecretStore();
    final repo = DriftSettingsRepository(db, secretStore: secretStore);
    addTearDown(db.close);
    for (final legacyId in AiProviderConfig.removedPresetIds) {
      await repo.saveAiProviderConfig(legacyConfig(legacyId));
      await repo.setString(
        AiProviderConfig.legacyPresetMigrationSettingKey,
        '',
      );

      final loaded = await repo.getAiProviderConfig();

      expect(loaded, isNotNull);
      expectMigrated(loaded!);
      expect(await repo.getString('ai_provider_id'), 'custom');
      expect(
        await repo.getString(
          AiProviderConfig.legacyPresetMigrationSettingKey,
        ),
        'Legacy Preset',
      );
    }
  });

  test('SharedPreferences 读取旧预设配置时写回自定义并保留 Key', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final secretStore = InMemorySecretStore();
    final repo = SharedPrefsSettingsRepository.forTesting(
      secretStore: secretStore,
    );
    for (final legacyId in AiProviderConfig.removedPresetIds) {
      await repo.saveAiProviderConfig(legacyConfig(legacyId));
      await repo.setString(
        AiProviderConfig.legacyPresetMigrationSettingKey,
        '',
      );

      final loaded = await repo.getAiProviderConfig();

      expect(loaded, isNotNull);
      expectMigrated(loaded!);
      expect(await secretStore.read(aiApiKeySecretKey), 'legacy-secret-key');
      final prefs = await SharedPreferences.getInstance();
      final storedConfig = jsonDecode(prefs.getString('ai_provider_config')!)
          as Map<String, dynamic>;
      expect(storedConfig['id'], 'custom');
      expect(storedConfig['displayName'], '自定义服务');
      expect(storedConfig['baseUrl'], 'https://legacy.example.com/v1');
      expect(storedConfig['model'], 'legacy-model');
      expect(storedConfig['thinkingEnabled'], true);
      expect(storedConfig['reasoningEffort'], 'high');
      expect(
        prefs.getString(
          'setting_${AiProviderConfig.legacyPresetMigrationSettingKey}',
        ),
        'Legacy Preset',
      );
    }
  });

  test('自定义服务读取不会被迁移也不写入迁移提示', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ai_provider_config': jsonEncode(<String, dynamic>{
        'id': 'custom',
        'displayName': '自定义服务',
        'baseUrl': 'https://example.com/v1',
        'model': 'example-model',
        'thinkingEnabled': true,
        'reasoningEffort': 'high',
      }),
    });
    final secretStore = InMemorySecretStore();
    await secretStore.write(aiApiKeySecretKey, 'custom-key');
    final repo = SharedPrefsSettingsRepository.forTesting(
      secretStore: secretStore,
    );

    final loaded = await repo.getAiProviderConfig();

    expect(loaded, isNotNull);
    expect(loaded!.id, 'custom');
    expect(loaded.displayName, '自定义服务');
    expect(
      await repo.getString(AiProviderConfig.legacyPresetMigrationSettingKey),
      isNull,
    );
  });
}
