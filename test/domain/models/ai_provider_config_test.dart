import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

void main() {
  test('migrates removed legacy presets to custom while keeping all fields',
      () {
    for (final legacyId in AiProviderConfig.removedPresetIds) {
      final legacy = AiProviderConfig(
        id: legacyId,
        displayName: 'Legacy Provider',
        baseUrl: 'https://legacy.example.com/v1',
        model: 'legacy-model',
        apiKey: 'secret-key',
        thinkingEnabled: true,
        reasoningEffort: 'high',
      );
      expect(legacy.isRemovedPreset, isTrue);

      final migrated = legacy.migrateRemovedPresetToCustom();
      expect(migrated.id, 'custom');
      expect(migrated.displayName, '自定义服务');
      expect(migrated.baseUrl, legacy.baseUrl);
      expect(migrated.model, legacy.model);
      expect(migrated.apiKey, legacy.apiKey);
      expect(migrated.thinkingEnabled, isTrue);
      expect(migrated.reasoningEffort, 'high');
      expect(migrated.isRemovedPreset, isFalse);
    }
  });

  test('keeps custom provider endpoints unchanged apart from trailing slashes',
      () {
    const config = AiProviderConfig(
      id: 'custom',
      displayName: 'Custom',
      baseUrl: 'https://example.com/v1/',
      model: 'vision-model',
      apiKey: 'test-key',
    );

    expect(config.effectiveBaseUrl, 'https://example.com/v1');
  });

  test('migrates legacy Kimi coding endpoint while keeping key and model', () {
    const legacy = AiProviderConfig(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.moonshot.com/coding/v1',
      model: 'kimi-k2',
      apiKey: 'sk-kimi',
    );

    expect(legacy.effectiveBaseUrl, 'https://api.kimi.com/coding/v1');
    expect(legacy.isKimiCoding, isTrue);
    expect(legacy.apiKey, 'sk-kimi');
    expect(legacy.model, 'kimi-k2');
  });

  test('migrates the legacy Kimi endpoint without the v1 suffix', () {
    const legacy = AiProviderConfig(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.kimi.com/coding',
      model: 'kimi-k2',
      apiKey: 'sk-kimi',
    );

    expect(legacy.effectiveBaseUrl, 'https://api.kimi.com/coding/v1');
    expect(legacy.isKimiCoding, isTrue);
    expect(legacy.apiKey, 'sk-kimi');
    expect(legacy.model, 'kimi-k2');
  });

  test('migrates the legacy moonshot endpoint without the v1 suffix', () {
    const legacy = AiProviderConfig(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.moonshot.com/coding/',
      model: 'kimi-k2',
      apiKey: 'sk-kimi',
    );

    expect(legacy.effectiveBaseUrl, 'https://api.kimi.com/coding/v1');
    expect(legacy.isKimiCoding, isTrue);
    expect(legacy.apiKey, 'sk-kimi');
    expect(legacy.model, 'kimi-k2');
  });
}
