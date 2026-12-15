import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:smart_wrong_notebook/src/app/database_error_screen.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/local/database_open_exception.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/shared_prefs_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/data/services/ai_key_migration_service.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late InMemorySecretStore secretStore;

  setUp(() {
    db = AppDatabase.memory();
    secretStore = InMemorySecretStore();
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> putSetting(String key, String value) async {
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion(
            key: Value(key),
            value: Value(value),
            updatedAt: Value(DateTime(2026, 12, 15)),
          ),
        );
  }

  Future<void> putMetadata() async {
    await putSetting('ai_provider_id', 'deepseek');
    await putSetting('ai_provider_display_name', 'DeepSeek');
    await putSetting('ai_base_url', 'https://api.deepseek.com/v1');
    await putSetting('ai_model', 'deepseek-flash');
    await putSetting('ai_thinking_enabled', '1');
    await putSetting('ai_reasoning_effort', 'high');
  }

  Future<String> exportPayloadText() async {
    final tempDir = await Directory.systemTemp.createTemp('aiwn_key_backup_');
    try {
      final service = BackupService(
        db,
        imageDirectoryProvider: () async => tempDir,
      );
      final exported = await service.exportBackup();
      return utf8.decode(gzip.decode(exported.bytes));
    } finally {
      await tempDir.delete(recursive: true);
    }
  }

  test('迁移 Drift 与 SharedPreferences 明文 Key 后删除全部明文副本，AI 配置仍可读取', () async {
    await putMetadata();
    await putSetting('ai_api_key', 'sk-drift-secret-123');
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ai_provider_config': jsonEncode(<String, dynamic>{
        'id': 'deepseek',
        'displayName': 'DeepSeek',
        'baseUrl': 'https://api.deepseek.com/v1',
        'model': 'deepseek-flash',
        'apiKey': 'sk-prefs-secret-456',
      }),
      'ai_api_key': 'sk-raw-secret-789',
      'setting_ai_api_key': 'sk-raw-secret-000',
    });

    final report = await AiKeyMigrationService(
      db,
      secretStore: secretStore,
    ).migrate();

    expect(report.migrated, isTrue);
    expect(report.migratedFromDrift, isTrue);
    expect(await secretStore.read(aiApiKeySecretKey), 'sk-drift-secret-123');

    final rows = await db.select(db.settingsEntries).get();
    expect(rows.any((row) => row.key == 'ai_api_key'), isFalse);
    expect(
      rows.any((row) => row.value.contains('sk-')),
      isFalse,
      reason: '数据库不应残留任何明文 Key',
    );

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_provider_config'), isNull);
    expect(prefs.getString('ai_api_key'), isNull);
    expect(prefs.getString('setting_ai_api_key'), isNull);

    final repo = DriftSettingsRepository(db, secretStore: secretStore);
    final config = await repo.getAiProviderConfig();
    expect(config, isNotNull);
    expect(config!.apiKey, 'sk-drift-secret-123');
    expect(config.id, 'deepseek');
    expect(config.baseUrl, 'https://api.deepseek.com/v1');
    expect(config.model, 'deepseek-flash');
    expect(config.thinkingEnabled, isTrue);
    expect(config.reasoningEffort, 'high');

    final payloadText = await exportPayloadText();
    expect(payloadText, isNot(contains('sk-drift-secret-123')));
    expect(payloadText, isNot(contains('sk-prefs-secret-456')));
    expect(payloadText, isNot(contains('sk-raw-secret-789')));
    expect(payloadText, isNot(contains('sk-raw-secret-000')));
    expect(payloadText, isNot(contains('ai_api_key')));
  });

  test('仅 SharedPreferences 有旧 Key 时迁移 Key 并补齐 AI 元数据', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ai_provider_config': jsonEncode(<String, dynamic>{
        'id': 'deepseek',
        'displayName': 'DeepSeek',
        'baseUrl': 'https://api.deepseek.com/v1',
        'model': 'deepseek-flash',
        'apiKey': 'sk-prefs-only-999',
        'thinkingEnabled': true,
        'reasoningEffort': 'high',
      }),
    });

    final report = await AiKeyMigrationService(
      db,
      secretStore: secretStore,
    ).migrate();

    expect(report.migratedFromSharedPreferences, isTrue);
    expect(await secretStore.read(aiApiKeySecretKey), 'sk-prefs-only-999');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_provider_config'), isNull);

    final repo = DriftSettingsRepository(db, secretStore: secretStore);
    final config = await repo.getAiProviderConfig();
    expect(config, isNotNull);
    expect(config!.apiKey, 'sk-prefs-only-999');
    expect(config.displayName, 'DeepSeek');
    expect(config.model, 'deepseek-flash');
    expect(config.thinkingEnabled, isTrue);
    expect(config.reasoningEffort, 'high');
  });

  test('已有加密 Key 时不覆盖，仍删除全部明文副本', () async {
    await putMetadata();
    await putSetting('ai_api_key', 'sk-legacy-db');
    await secretStore.write(aiApiKeySecretKey, 'sk-existing-secret');
    SharedPreferences.setMockInitialValues(<String, Object>{
      'ai_provider_config': jsonEncode(<String, dynamic>{
        'id': 'deepseek',
        'apiKey': 'sk-legacy-prefs',
      }),
    });

    await AiKeyMigrationService(db, secretStore: secretStore).migrate();

    expect(await secretStore.read(aiApiKeySecretKey), 'sk-existing-secret');
    final rows = await db.select(db.settingsEntries).get();
    expect(rows.any((row) => row.key == 'ai_api_key'), isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('ai_provider_config'), isNull);

    final payloadText = await exportPayloadText();
    expect(payloadText, isNot(contains('sk-legacy-db')));
    expect(payloadText, isNot(contains('sk-legacy-prefs')));
    expect(payloadText, isNot(contains('sk-existing-secret')));
  });

  test('保存配置只写加密存储，数据库、SharedPreferences 与备份均无明文 Key', () async {
    final driftRepo = DriftSettingsRepository(db, secretStore: secretStore);
    await driftRepo.saveAiProviderConfig(
      const AiProviderConfig(
        id: 'deepseek',
        displayName: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-flash',
        apiKey: 'sk-saved-secret-777',
        thinkingEnabled: true,
        reasoningEffort: 'high',
      ),
    );

    expect(await secretStore.read(aiApiKeySecretKey), 'sk-saved-secret-777');
    final rows = await db.select(db.settingsEntries).get();
    expect(rows.any((row) => row.key == 'ai_api_key'), isFalse);
    expect(rows.any((row) => row.value.contains('sk-saved')), isFalse);
    expect((await driftRepo.getAiProviderConfig())!.apiKey, 'sk-saved-secret-777');

    final prefsRepo = SharedPrefsSettingsRepository.forTesting(
      secretStore: InMemorySecretStore(),
    );
    await prefsRepo.saveAiProviderConfig(
      const AiProviderConfig(
        id: 'deepseek',
        displayName: 'DeepSeek',
        baseUrl: 'https://api.deepseek.com/v1',
        model: 'deepseek-flash',
        apiKey: 'sk-prefs-saved-888',
      ),
    );
    final prefs = await SharedPreferences.getInstance();
    final storedPrefs = prefs.getString('ai_provider_config') ?? '';
    expect(storedPrefs, isNotEmpty);
    expect(storedPrefs, isNot(contains('sk-prefs-saved-888')));
    expect((await prefsRepo.getAiProviderConfig())!.apiKey, 'sk-prefs-saved-888');

    final payloadText = await exportPayloadText();
    expect(payloadText, isNot(contains('sk-saved-secret-777')));
    expect(payloadText, isNot(contains('sk-prefs-saved-888')));
  });

  test('诊断信息不包含 API Key', () {
    final time = DateTime(2026, 12, 15, 12);
    final text = buildDatabaseDiagnostics(
      const DatabaseOpenException('数据库损坏'),
      time,
    );
    expect(text, isNot(contains('sk-')));
    expect(text, contains('数据库损坏'));
    expect(text, contains(time.toIso8601String()));
  });
}
