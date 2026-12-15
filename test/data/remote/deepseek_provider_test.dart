import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/ai_provider_preset.dart';

const _deepSeekConfig = AiProviderConfig(
  id: 'deepseek',
  displayName: 'DeepSeek 深度求索',
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-flash',
  apiKey: 'sk-test',
);

void main() {
  final service = AiAnalysisService(
    settingsRepository: InMemorySettingsRepository(),
  );

  group('DeepSeek 预设', () {
    test('DeepSeek 是默认预设，并带推荐模型与 Key 提示', () {
      final preset = AiProviderPreset.supported.first;
      expect(preset.id, 'deepseek');
      expect(preset.baseUrl, 'https://api.deepseek.com/v1');
      expect(preset.defaultModel, 'deepseek-flash');
      expect(preset.supportsThinking, isTrue);
      expect(preset.keyHint, contains('sk-'));
      expect(preset.exampleModels, contains('deepseek-v4-pro'));
    });

    test('fromConfig 能识别带不带 /v1 的 DeepSeek 地址', () {
      final withV1 = AiProviderPreset.fromConfig(_deepSeekConfig);
      expect(withV1?.id, 'deepseek');

      final withoutV1 = AiProviderPreset.fromConfig(_deepSeekConfig.copyWith(
        baseUrl: 'https://api.deepseek.com',
      ));
      expect(withoutV1?.id, 'deepseek');

      final byId = AiProviderPreset.fromConfig(_deepSeekConfig.copyWith(
        baseUrl: 'https://proxy.example.com/v1',
      ));
      expect(byId?.id, 'deepseek');
    });

    test('VBcode 旧地址仍可迁移到规范域名', () {
      final preset = AiProviderPreset.fromConfig(_deepSeekConfig.copyWith(
        id: 'vbcode',
        baseUrl: 'https://vbcode.io/v1',
      ));
      expect(preset?.id, 'vbcode');
    });
  });

  group('DeepSeek 请求参数', () {
    test('默认关闭思考模式：下发 disabled 并保留采样参数', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{
          'model': 'deepseek-flash',
          'temperature': 0.7,
          'max_tokens': 1200,
        },
        _deepSeekConfig,
      );

      expect(payload['thinking'], <String, dynamic>{'type': 'disabled'});
      expect(payload.containsKey('reasoning_effort'), isFalse);
      expect(payload['temperature'], 0.7);
      expect(payload['max_tokens'], 1200);
    });

    test('显式开启思考模式：固定推理强度、移除 temperature、提高输出预算', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{
          'model': 'deepseek-flash',
          'temperature': 0.7,
          'max_tokens': 1200,
        },
        _deepSeekConfig.copyWith(thinkingEnabled: true),
        allowThinking: true,
      );

      expect(payload['thinking'], <String, dynamic>{'type': 'enabled'});
      expect(payload['reasoning_effort'], 'low');
      expect(payload.containsKey('temperature'), isFalse);
      expect(payload['max_tokens'], 8192);
    });

    test('显式关闭思考模式时下发 disabled，并保留采样参数', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{
          'temperature': 0.7,
          'max_tokens': 1200,
        },
        _deepSeekConfig.copyWith(thinkingEnabled: false),
      );

      expect(payload['thinking'], <String, dynamic>{'type': 'disabled'});
      expect(payload['temperature'], 0.7);
      expect(payload['max_tokens'], 1200);
      expect(payload.containsKey('reasoning_effort'), isFalse);
    });

    test('连接探测强制关闭思考模式', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{'max_tokens': 8},
        _deepSeekConfig,
        allowThinking: false,
      );

      expect(payload['thinking'], <String, dynamic>{'type': 'disabled'});
      expect(payload['max_tokens'], 8);
    });

    test('自定义推理强度会透传', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{},
        _deepSeekConfig.copyWith(thinkingEnabled: true, reasoningEffort: 'max'),
        allowThinking: true,
      );

      expect(payload['reasoning_effort'], 'max');
    });

    test('非 DeepSeek 服务商请求体保持不变', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{'temperature': 0.7, 'max_tokens': 1200},
        _deepSeekConfig.copyWith(
          id: 'vbcode',
          baseUrl: 'https://www.vbcode.io/v1',
        ),
      );

      expect(payload.containsKey('thinking'), isFalse);
      expect(payload['temperature'], 0.7);
      expect(payload['max_tokens'], 1200);
    });

    test('isDeepSeekProvider 同时识别 id 与地址', () {
      expect(service.isDeepSeekProvider(_deepSeekConfig), isTrue);
      expect(
        service.isDeepSeekProvider(
            _deepSeekConfig.copyWith(id: 'custom')),
        isTrue,
      );
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(
          id: 'vbcode',
          baseUrl: 'https://www.vbcode.io/v1',
        )),
        isFalse,
      );
    });
  });

  group('配置序列化', () {
    test('copyWith 可以清除思考模式字段', () {
      final config = _deepSeekConfig.copyWith(
        thinkingEnabled: false,
        reasoningEffort: 'max',
      );
      expect(config.thinkingEnabled, isFalse);
      expect(config.reasoningEffort, 'max');

      final cleared = config.copyWith(clearThinking: true);
      expect(cleared.thinkingEnabled, isNull);
      expect(cleared.reasoningEffort, isNull);
    });
  });
}
