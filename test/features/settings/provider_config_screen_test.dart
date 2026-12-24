import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/provider_config_screen.dart';

class _RecordingSettingsRepository implements SettingsRepository {
  _RecordingSettingsRepository([this.config]);

  AiProviderConfig? config;
  final Map<String, String> _values = <String, String>{};

  @override
  Future<AiProviderConfig?> getAiProviderConfig() async => config;

  @override
  Future<String?> getString(String key) async => _values[key];

  @override
  Future<void> saveAiProviderConfig(AiProviderConfig next) async {
    config = next;
  }

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }
}

class _ProviderConfigTestService extends AiAnalysisService {
  _ProviderConfigTestService()
      : super(settingsRepository: InMemorySettingsRepository());

  final List<AiProviderConfig> testedConfigurations = <AiProviderConfig>[];
  Object? connectionFailure;

  @override
  Future<List<String>> fetchAvailableModels(AiProviderConfig config) async {
    if (config.baseUrl.contains('deepseek')) {
      return <String>['deepseek-flash', 'deepseek-v4-pro'];
    }
    return <String>['gpt-5.4-mini', 'gpt-5.5', 'gpt-5.6-terra'];
  }

  @override
  Future<void> testConnection(AiProviderConfig config) async {
    testedConfigurations.add(config);
    if (connectionFailure != null) throw connectionFailure!;
  }
}

void main() {
  Widget buildSubject({
    required _RecordingSettingsRepository settings,
    required _ProviderConfigTestService service,
  }) {
    return ProviderScope(
      overrides: <Override>[
        settingsRepositoryProvider.overrideWithValue(settings),
        aiAnalysisServiceProvider.overrideWithValue(service),
      ],
      child: const MaterialApp(home: ProviderConfigScreen()),
    );
  }

  testWidgets('preset selection clears an API key from another provider',
      (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'deepseek',
      displayName: 'DeepSeek 深度求索',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-flash',
      apiKey: 'deepseek-key',
    ));
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    expect(find.text('DeepSeek 深度求索'), findsOneWidget);
    await tester.tap(find.byKey(const Key('provider-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Kimi 订阅会员'));
    await tester.pumpAndSettle();

    expect(find.text('Kimi 订阅会员'), findsOneWidget);
    final apiKeyField = tester.widget<TextFormField>(
      find.byKey(const Key('provider-api-key-field')),
    );
    expect(apiKeyField.controller!.text, isEmpty);
  });

  testWidgets('preset switch shows unsaved warning and overwrites model',
      (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.kimi.com/coding/v1',
      model: 'kimi-k2',
      apiKey: 'kimi-key',
    ));
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('provider-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('DeepSeek 深度求索'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const Key('provider-unsaved-switch-warning')),
      findsOneWidget,
    );
    expect(find.textContaining('尚未保存并测试'), findsOneWidget);
    final baseUrlField = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const Key('provider-base-url-field')),
        matching: find.byType(TextField),
      ),
    );
    expect(baseUrlField.controller!.text, 'https://api.deepseek.com/v1');
    expect(find.text('deepseek-flash'), findsOneWidget);
  });

  testWidgets('clears remembered model parameter restrictions', (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'deepseek',
      displayName: 'DeepSeek 深度求索',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-flash',
      apiKey: 'test-key',
    ));
    final service = _ProviderConfigTestService();
    const key = 'ai_model_param_restrictions::'
        'deepseek|https://api.deepseek.com/v1|deepseek-flash';
    await settings.setString(key, '["temperature"]');

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();
    final clearButton =
        find.byKey(const Key('clear-model-parameter-restrictions'));
    await tester.ensureVisible(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(clearButton);
    await tester.pumpAndSettle();

    expect(await settings.getString(key), '[]');
    expect(find.textContaining('已清除该模型记住的参数限制记录'), findsOneWidget);
  });

  testWidgets('clears restrictions for the saved config, not the draft',
      (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'deepseek',
      displayName: 'DeepSeek 深度求索',
      baseUrl: 'https://api.deepseek.com/v1',
      model: 'deepseek-flash',
      apiKey: 'test-key',
    ));
    final service = _ProviderConfigTestService();
    const draftKey = 'ai_model_param_restrictions::'
        'deepseek|https://api.deepseek.com/v1|deepseek-flash';
    const savedKey = 'ai_model_param_restrictions::'
        'deepseek|https://api.deepseek.com/v1|deepseek-v4-pro';
    await settings.setString(draftKey, '["temperature"]');
    await settings.setString(savedKey, '["temperature"]');

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();
    // 模拟已保存配置在别处被改为新模型，当前界面仍是旧草稿。
    settings.config = settings.config!.copyWith(model: 'deepseek-v4-pro');
    final clearButton =
        find.byKey(const Key('clear-model-parameter-restrictions'));
    await tester.ensureVisible(clearButton);
    await tester.pumpAndSettle();
    await tester.tap(clearButton);
    await tester.pumpAndSettle();

    expect(await settings.getString(savedKey), '[]');
    expect(await settings.getString(draftKey), '["temperature"]');
  });

  testWidgets('preset locks Base URL while custom service makes it editable',
      (tester) async {
    final settings = _RecordingSettingsRepository();
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    final baseUrlFinder = find.byKey(const Key('provider-base-url-field'));
    var baseUrlField = tester.widget<TextField>(
      find.descendant(of: baseUrlFinder, matching: find.byType(TextField)),
    );
    expect(baseUrlField.readOnly, isTrue);
    expect(baseUrlField.controller!.text, 'https://api.deepseek.com/v1');
    expect(find.text('高级设置'), findsNothing);

    await tester.tap(find.byKey(const Key('provider-selector')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义服务'));
    await tester.pumpAndSettle();

    baseUrlField = tester.widget<TextField>(
      find.descendant(of: baseUrlFinder, matching: find.byType(TextField)),
    );
    expect(baseUrlField.readOnly, isFalse);
    await tester.enterText(
      find.byKey(const Key('provider-base-url-field')),
      'https://example.com/v1',
    );
    expect(baseUrlField.controller!.text, 'https://example.com/v1');
  });

  testWidgets('manual model ID returns to the main configuration flow',
      (tester) async {
    final settings = _RecordingSettingsRepository();
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();
    final manualModelButton = find.byKey(const Key('manual-model-id-button'));
    await tester.drag(
      find.byKey(const Key('provider-config-scroll')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(manualModelButton);
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('manual-model-id-field')),
      'vision-model-custom',
    );
    await tester.tap(find.byKey(const Key('confirm-manual-model-id-button')));
    await tester.pumpAndSettle();

    expect(find.textContaining('vision-model-custom'), findsOneWidget);
  });

  testWidgets('migrates removed presets to custom and shows a notice',
      (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'vbcode',
      displayName: 'VBcode.io',
      baseUrl: 'https://www.vbcode.io/v1',
      model: 'gpt-5.5',
      apiKey: 'vbcode-key',
    ));
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    expect(settings.config?.id, 'custom');
    expect(settings.config?.displayName, '自定义服务');
    expect(settings.config?.baseUrl, 'https://www.vbcode.io/v1');
    expect(settings.config?.model, 'gpt-5.5');
    expect(settings.config?.apiKey, 'vbcode-key');
    expect(
      find.byKey(const Key('provider-legacy-preset-migration-notice')),
      findsOneWidget,
    );
    expect(find.textContaining('已下线'), findsOneWidget);
    expect(find.textContaining('已保留'), findsOneWidget);
    final baseUrlField = tester.widget<TextField>(
      find.descendant(
        of: find.byKey(const Key('provider-base-url-field')),
        matching: find.byType(TextField),
      ),
    );
    expect(baseUrlField.controller!.text, 'https://www.vbcode.io/v1');
    expect(baseUrlField.readOnly, isFalse);
  });

  testWidgets('migrates legacy Kimi endpoint keeping key and model',
      (tester) async {
    final settings = _RecordingSettingsRepository(const AiProviderConfig(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.kimi.com/coding',
      model: 'kimi-k2',
      apiKey: 'sk-kimi',
    ));
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    expect(settings.config?.baseUrl, 'https://api.kimi.com/coding/v1');
    expect(settings.config?.apiKey, 'sk-kimi');
    expect(settings.config?.model, 'kimi-k2');
  });

  testWidgets('loads models, selects a model, and saves after test',
      (tester) async {
    final settings = _RecordingSettingsRepository();
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('provider-api-key-field')),
      'sk-deepseek-key',
    );
    await tester.ensureVisible(find.byKey(const Key('fetch-models-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('fetch-models-button')));
    await tester.pumpAndSettle();

    expect(find.text('选择模型'), findsOneWidget);
    expect(find.text('推荐用于图片识题'), findsNothing);
    expect(find.text('图片识题能力未验证'), findsNothing);
    await tester.tap(find.text('deepseek-flash'));
    await tester.pumpAndSettle();

    final saveButton = find.byKey(const Key('save-and-test-button'));
    await tester.ensureVisible(saveButton);
    await tester.pumpAndSettle();
    await tester.tap(saveButton);
    await tester.pumpAndSettle();

    expect(settings.config?.id, 'deepseek');
    expect(settings.config?.baseUrl, 'https://api.deepseek.com/v1');
    expect(settings.config?.model, 'deepseek-flash');
    expect(settings.config?.apiKey, 'sk-deepseek-key');
    // 6.6：思考模式默认关闭；未开启时不保存推理强度。
    expect(settings.config?.thinkingEnabled, isFalse);
    expect(settings.config?.reasoningEffort, isNull);
    expect(service.testedConfigurations, hasLength(1));
    expect(find.text('连接正常，配置已保存', skipOffstage: false), findsOneWidget);
  });

  testWidgets('saves DeepSeek with thinking mode disabled', (tester) async {
    final settings = _RecordingSettingsRepository();
    final service = _ProviderConfigTestService();

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('provider-api-key-field')),
      'sk-deepseek-key',
    );
    await tester.drag(
      find.byKey(const Key('provider-config-scroll')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    // 默认关闭，开启后显示推理强度，再关闭隐藏。
    expect(find.byKey(const Key('reasoning-effort-selector')), findsNothing);
    await tester.tap(find.byKey(const Key('thinking-mode-switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reasoning-effort-selector')), findsOneWidget);
    await tester.tap(find.byKey(const Key('thinking-mode-switch')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('reasoning-effort-selector')), findsNothing);

    await tester.tap(find.byKey(const Key('manual-model-id-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('manual-model-id-field')),
      'deepseek-flash',
    );
    await tester.tap(find.byKey(const Key('confirm-manual-model-id-button')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const Key('provider-config-scroll')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-and-test-button')));
    await tester.pumpAndSettle();

    expect(settings.config?.id, 'deepseek');
    expect(settings.config?.model, 'deepseek-flash');
    expect(settings.config?.thinkingEnabled, isFalse);
    expect(settings.config?.reasoningEffort, isNull);
  });

  testWidgets('keeps a configuration when connection verification fails',
      (tester) async {
    final settings = _RecordingSettingsRepository();
    final service = _ProviderConfigTestService()
      ..connectionFailure = Exception('HTTP 502');

    await tester.pumpWidget(buildSubject(settings: settings, service: service));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byKey(const Key('provider-api-key-field')),
      'sk-deepseek-key',
    );
    await tester.drag(
      find.byKey(const Key('provider-config-scroll')),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('manual-model-id-button')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('manual-model-id-field')),
      'deepseek-flash',
    );
    await tester.tap(find.byKey(const Key('confirm-manual-model-id-button')));
    await tester.pumpAndSettle();

    await tester.drag(
      find.byKey(const Key('provider-config-scroll')),
      const Offset(0, -800),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('save-and-test-button')));
    await tester.pumpAndSettle();

    expect(settings.config?.baseUrl, 'https://api.deepseek.com/v1');
    expect(settings.config?.apiKey, 'sk-deepseek-key');
    expect(settings.config?.model, 'deepseek-flash');
    expect(service.testedConfigurations, hasLength(1));
    expect(
      find.textContaining('配置已保存，但连接失败', skipOffstage: false),
      findsOneWidget,
    );
  });
}
