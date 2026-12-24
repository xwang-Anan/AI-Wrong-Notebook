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

const _kimiConfig = AiProviderConfig(
  id: 'kimi-coding',
  displayName: 'Kimi 订阅会员',
  baseUrl: 'https://api.moonshot.com/coding/v1',
  model: 'kimi-k2',
  apiKey: 'sk-kimi',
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

    test('已下线的旧预设不再匹配内置预设', () {
      for (final legacyId in AiProviderConfig.removedPresetIds) {
        final preset = AiProviderPreset.fromConfig(_deepSeekConfig.copyWith(
          id: legacyId,
          displayName: 'Legacy',
          baseUrl: 'https://example.com/v1',
        ));
        expect(preset, isNull);
      }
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
      // V1：DeepSeek 关闭思考时输出预算下限 4096。
      expect(payload['max_tokens'], 4096);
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
      expect(payload['max_tokens'], 4096);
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
          id: 'custom',
          baseUrl: 'https://example.com/v1',
        ),
      );

      expect(payload.containsKey('thinking'), isFalse);
      expect(payload['temperature'], 0.7);
      expect(payload['max_tokens'], 1200);
    });

    test('isDeepSeekProvider 同时识别 id 与地址', () {
      expect(service.isDeepSeekProvider(_deepSeekConfig), isTrue);
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(id: 'custom')),
        isTrue,
      );
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(
          id: 'custom',
          baseUrl: 'https://example.com/v1',
        )),
        isFalse,
      );
      // V6/U8：按 host 判定，不因查询串/路径子串误判。
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(
          id: 'kimi-coding',
          baseUrl: 'https://proxy.example.com/v1?upstream=deepseek',
        )),
        isFalse,
      );
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(
          id: 'deepseek',
          baseUrl: 'https://proxy.example.com/v1?upstream=kimi',
        )),
        isTrue,
      );
      expect(
        service.isDeepSeekProvider(_deepSeekConfig.copyWith(
          id: 'custom',
          baseUrl: 'https://api.deepseek.com/v1?ref=kimi',
        )),
        isTrue,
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

  group('Kimi 订阅会员', () {
    test('T13/U4 Kimi Code 预设使用新订阅地址且不预置模型', () {
      final preset = AiProviderPreset.supported
          .firstWhere((item) => item.id == 'kimi-coding');
      expect(preset.displayName, 'Kimi 订阅会员');
      // U4：旧测试锁定 api.moonshot.com/coding/v1，按新契约同步为 api.kimi.com。
      expect(preset.baseUrl, 'https://api.kimi.com/coding/v1');
      expect(preset.defaultModel, isEmpty);
      expect(preset.keyHint, contains('不互通'));
      expect(preset.keyHint, contains('模型'));
    });

    test('T13 fromConfig 按 id 或订阅地址识别 Kimi', () {
      expect(AiProviderPreset.fromConfig(_kimiConfig)?.id, 'kimi-coding');
      expect(
        AiProviderPreset.fromConfig(
          _deepSeekConfig.copyWith(
            id: 'custom',
            baseUrl: 'https://api.moonshot.com/coding/v1',
          ),
        )?.id,
        'kimi-coding',
      );
      expect(
        AiProviderPreset.fromConfig(
          _deepSeekConfig.copyWith(baseUrl: 'https://api.moonshot.cn/v1'),
        )?.id,
        isNot('kimi-coding'),
      );
    });

    test('T14 Kimi 请求移除固定采样与思考参数，保留 max_tokens', () {
      final payload = service.debugApplyProviderOptions(
        <String, dynamic>{
          'model': 'kimi-k2',
          'temperature': 0.7,
          'top_p': 0.9,
          'presence_penalty': 0.1,
          'frequency_penalty': 0.1,
          'thinking': <String, dynamic>{'type': 'disabled'},
          'reasoning_effort': 'low',
          'max_tokens': 1200,
        },
        _kimiConfig,
      );
      expect(payload['model'], 'kimi-k2');
      // V1：Kimi 业务请求输出预算下限 8192。
      expect(payload['max_tokens'], 8192);
      for (final key in <String>[
        'temperature',
        'top_p',
        'presence_penalty',
        'frequency_penalty',
        'thinking',
        'reasoning_effort',
      ]) {
        expect(payload.containsKey(key), isFalse, reason: key);
      }
    });

    test('T14 isKimiCoding 同时识别 id 与订阅地址', () {
      expect(service.isKimiCoding(_kimiConfig), isTrue);
      expect(
        service.isKimiCoding(
          _kimiConfig.copyWith(id: 'custom'),
        ),
        isTrue,
      );
      expect(service.isKimiCoding(_deepSeekConfig), isFalse);
    });
  });
}
