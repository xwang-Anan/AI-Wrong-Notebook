import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

import '../../support/mock_ai_server.dart';

const _deepseek = AiProviderConfig(
  id: 'deepseek',
  displayName: 'DeepSeek',
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-flash',
  apiKey: 'sk-test',
);

const _other = AiProviderConfig(
  id: 'custom',
  displayName: 'Custom',
  baseUrl: 'https://custom.example.com/v1',
  model: 'gpt-5.5',
  apiKey: 'sk-other',
);

const _messages = [
  {'role': 'user', 'content': 'hello'}
];

const _kimi = AiProviderConfig(
  id: 'kimi-coding',
  displayName: 'Kimi 订阅会员',
  baseUrl: 'https://api.kimi.com/coding/v1',
  model: 'kimi-k2',
  apiKey: 'sk-kimi',
);

AiJsonClient _client(MockAiServer server) => AiJsonClient(
      settingsRepository: InMemorySettingsRepository(),
      dio: dioWith(server),
      maxRetries: 2,
      retryDelay: Duration.zero,
    );

void main() {
  setUp(() => AiJsonClient.resetDiagnostics());

  group('buildPayload', () {
    test('DeepSeek 关闭思考时按能力发送 JSON mode', () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final payload = _client(server)
          .buildPayload(_deepseek, messages: _messages, maxTokens: 512);
      expect(payload['model'], 'deepseek-flash');
      // V1：DeepSeek 关闭思考时输出预算下限 4096。
      expect(payload['max_tokens'], 4096);
      expect(payload['thinking'], {'type': 'disabled'});
      expect(payload['response_format'], {'type': 'json_object'});
      expect(payload['temperature'], 0.2);
    });

    test('DeepSeek 可开启思考模式，开启时不带 temperature', () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final payload = _client(server).buildPayload(
        _deepseek,
        messages: _messages,
        thinking: true,
      );
      expect(payload['thinking'], {'type': 'enabled'});
      expect(payload.containsKey('temperature'), isFalse);
      expect(payload.containsKey('response_format'), isFalse);
    });

    test('其他服务商保持 OpenAI 兼容字段', () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final payload = _client(server).buildPayload(_other, messages: _messages);
      expect(payload['response_format'], {'type': 'json_object'});
      expect(payload.containsKey('thinking'), isFalse);
      expect(payload['temperature'], 0.2);
    });

    test('Kimi 订阅会员不发送 temperature 等固定采样参数', () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final payload = _client(server).buildPayload(_kimi, messages: _messages);
      expect(payload['model'], 'kimi-k2');
      expect(payload.containsKey('temperature'), isFalse);
      expect(payload.containsKey('top_p'), isFalse);
      expect(payload.containsKey('presence_penalty'), isFalse);
      expect(payload.containsKey('frequency_penalty'), isFalse);
      expect(payload.containsKey('thinking'), isFalse);
      // V6/U8：Kimi 官方文档支持 JSON Mode（response_format=json_object），
      // 只发送该类型，不发送 json_schema。
      expect(payload['response_format'], <String, dynamic>{
        'type': 'json_object',
      });
    });

    test('U8 id 与 URL 冲突时按 URL 判定：DeepSeek id + Kimi 地址不发 sampling/thinking',
        () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final conflict = _deepseek.copyWith(baseUrl: _kimi.baseUrl);
      final payload =
          _client(server).buildPayload(conflict, messages: _messages);
      expect(payload.containsKey('temperature'), isFalse);
      expect(payload.containsKey('thinking'), isFalse);
    });

    test('U8 id 与 URL 冲突时按 URL 判定：Kimi id + DeepSeek 地址发 thinking', () {
      final server = MockAiServer((_) => MockAiServer.completion('{}'));
      final conflict = _kimi.copyWith(baseUrl: _deepseek.baseUrl);
      final payload =
          _client(server).buildPayload(conflict, messages: _messages);
      expect(payload['thinking'], {'type': 'disabled'});
      expect(payload.containsKey('temperature'), isTrue);
    });
  });

  group('chatJson', () {
    test('分类请求 400 疑似 response_format 不兼容时去掉参数重试一次', () async {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        if (calls == 1) {
          return MockAiServer.error(400, 'response_format is not supported');
        }
        return MockAiServer.completion('{"ok":true}');
      });
      final result = await _client(server).chatJson(
        _deepseek,
        messages: _messages,
        allowJsonModeFallback: true,
      );
      expect(result['ok'], true);
      expect(calls, 2);
      final first = server.requests[0].data as Map<String, dynamic>;
      final second = server.requests[1].data as Map<String, dynamic>;
      expect(first.containsKey('response_format'), isTrue);
      expect(second.containsKey('response_format'), isFalse);
      expect(
          AiJsonClient.lastJsonModeFallbackNotice, contains('response_format'));
    });

    test('正常路径即使允许降级也不多发请求', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.completion('{"ok":true}');
      });
      await _client(server).chatJson(
        _deepseek,
        messages: _messages,
        allowJsonModeFallback: true,
      );
      expect(calls, 1);
      expect(AiJsonClient.lastJsonModeFallbackNotice, isNull);
    });

    test('400 与 response_format 无关时不降级', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(400, 'invalid messages');
      });
      await expectLater(
        _client(server).chatJson(
          _deepseek,
          messages: _messages,
          allowJsonModeFallback: true,
        ),
        throwsA(isA<AiJsonException>()),
      );
      expect(calls, 1);
    });

    test('400 只提及参数名但未明确不支持时不降级', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(
          400,
          'invalid request: temperature must be 1 and response_format was sent',
        );
      });
      await expectLater(
        _client(server).chatJson(
          _deepseek,
          messages: _messages,
          allowJsonModeFallback: true,
        ),
        throwsA(isA<AiJsonException>()),
      );
      expect(calls, 1);
      expect(server.requests.single.data, containsPair('temperature', 0.2));
      expect(
        (server.requests.single.data as Map<String, dynamic>)
            .containsKey('response_format'),
        isTrue,
      );
    });

    test('400 明确点名无效参数时只删除被明确点名的参数', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return MockAiServer.error(
            400,
            'Unknown parameter: response_format; temperature was sent',
          );
        }
        return MockAiServer.completion('{"ok":true}');
      });
      final result = await _client(server).chatJson(
        _deepseek,
        messages: _messages,
        allowJsonModeFallback: true,
      );
      expect(result['ok'], true);
      expect(calls, 2);
      final second = server.requests[1].data as Map<String, dynamic>;
      expect(second.containsKey('response_format'), isFalse);
      expect(second['temperature'], 0.2);
    });

    test('400 点名 temperature 时去参重试一次并记住限制', () async {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        if (calls == 1) {
          return MockAiServer.error(400, 'invalid temperature');
        }
        return MockAiServer.completion('{"ok":true}');
      });
      final result =
          await _client(server).chatJson(_other, messages: _messages);
      expect(result['ok'], true);
      expect(calls, 2);
      final first = server.requests[0].data as Map<String, dynamic>;
      final second = server.requests[1].data as Map<String, dynamic>;
      expect(first.containsKey('temperature'), isTrue);
      expect(second.containsKey('temperature'), isFalse);
      expect(AiJsonClient.lastJsonModeFallbackNotice, contains('temperature'));

      await _client(server).chatJson(_other, messages: _messages);
      final third = server.requests[2].data as Map<String, dynamic>;
      expect(third.containsKey('temperature'), isFalse);
    });

    test('Kimi 获取可用模型使用订阅端点', () async {
      final server = MockAiServer(
        (_) => MockAiServer.raw('{"data":[{"id":"kimi-k2"},{"id":"kimi-vl"}]}'),
      );
      final models = await _client(server).fetchModels(_kimi);
      expect(models, <String>['kimi-k2', 'kimi-vl']);
      expect(
        server.requests.single.uri.toString(),
        'https://api.kimi.com/coding/v1/models',
      );
    });

    test('历史限制记录里的 thinking/max_tokens 不再删除关键参数', () async {
      final repository = InMemorySettingsRepository();
      final storageKey = 'ai_model_param_restrictions::'
          '${_deepseek.id}|${_deepseek.effectiveBaseUrl}|${_deepseek.model}';
      await repository.setString(
        storageKey,
        jsonEncode(<String>['thinking', 'max_tokens', 'temperature']),
      );

      final restrictions =
          await AiJsonClient.parameterRestrictionsFor(repository, _deepseek);
      expect(restrictions, <String>{'temperature'});

      await AiJsonClient.clearParameterRestrictions(repository, _deepseek);
      expect(await repository.getString(storageKey), '[]');
      expect(
        await AiJsonClient.parameterRestrictionsFor(repository, _deepseek),
        isEmpty,
      );
    });

    test('400 点名 thinking/max_tokens 时不自动去参也不记忆限制', () async {
      var calls = 0;
      late Map<String, dynamic> sent;
      final server = MockAiServer((options) {
        calls++;
        sent = options.data as Map<String, dynamic>;
        return MockAiServer.error(400, 'thinking and max_tokens are invalid');
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()),
      );
      expect(calls, 1);
      expect(sent['thinking'], {'type': 'disabled'});
      expect(sent['max_tokens'], isNotNull);
    });

    test('降级请求只发送一次，不与自动重试叠乘', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(400, 'response_format is not supported');
      });
      await expectLater(
        _client(server).chatJson(
          _deepseek,
          messages: _messages,
          allowJsonModeFallback: true,
        ),
        throwsA(isA<AiJsonException>()),
      );
      expect(calls, 2);
    });

    test('正常返回 JSON 对象', () async {
      final server = MockAiServer((_) => MockAiServer.completion(
          '{"subject":"math","candidates":["cnm_p001"]}'));
      final result =
          await _client(server).chatJson(_deepseek, messages: _messages);
      expect(result['subject'], 'math');
      expect(server.requests.single.path, '/chat/completions');
      expect(server.requests.single.headers['Authorization'], 'Bearer sk-test');
    });

    test('兼容 ```json 围栏与前后说明文字', () async {
      const content = '分析如下：\n```json\n{"ok": true}\n```\n以上。';
      final server = MockAiServer((_) => MockAiServer.completion(content));
      final result =
          await _client(server).chatJson(_deepseek, messages: _messages);
      expect(result['ok'], true);
    });

    test('畸形 JSON 抛出 invalidJson', () async {
      final server = MockAiServer((_) => MockAiServer.completion('不是 JSON'));
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.invalidJson)),
      );
    });

    test('截断 JSON 抛出 invalidJson', () async {
      final server = MockAiServer(
          (_) => MockAiServer.completion('{"candidates":[{"id":"cnm_p001"'));
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.invalidJson)),
      );
    });

    test('接收超时不重试，避免可能已计费的 POST 重复调用', () async {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.receiveTimeout,
        );
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.timeout)),
      );
      expect(calls, 1);
    });

    test('连接超时可安全重试后抛出 timeout', () async {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionTimeout,
        );
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.timeout)),
      );
      expect(calls, 3); // 1 次 + 2 次重试
    });

    test('429 限流重试后抛出 rateLimited', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(429, 'rate limited');
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.rateLimited)
            .having((e) => e.statusCode, 'statusCode', 429)),
      );
      expect(calls, 3);
    });

    test('网络错误不重试并抛出 network', () async {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.network)),
      );
      expect(calls, 1);
    });

    test('401 不重试并抛出 auth', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(401, 'invalid key');
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.auth)),
      );
      expect(calls, 1);
    });

    test('500 不重试并抛出 server', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.error(500, 'boom');
      });
      await expectLater(
        _client(server).chatJson(_deepseek, messages: _messages),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.server)
            .having((e) => e.statusCode, 'statusCode', 500)),
      );
      expect(calls, 1);
    });

    test('缺少 baseUrl 或 model 时抛出 config 且不发请求', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return MockAiServer.completion('{}');
      });
      await expectLater(
        _client(server).chatJson(
          const AiProviderConfig(
            id: 'deepseek',
            displayName: 'DeepSeek',
            baseUrl: '',
            model: 'deepseek-flash',
            apiKey: 'k',
          ),
          messages: _messages,
        ),
        throwsA(isA<AiJsonException>()
            .having((e) => e.kind, 'kind', AiJsonErrorKind.config)),
      );
      expect(calls, 0);
    });

    test('请求体包含关闭思考模式的 DeepSeek 字段', () async {
      late Map<String, dynamic> sent;
      final server = MockAiServer((options) {
        sent = options.data as Map<String, dynamic>;
        return MockAiServer.completion('{"ok":true}');
      });
      await _client(server)
          .chatJson(_deepseek, messages: _messages, maxTokens: 300);
      expect(sent['model'], 'deepseek-flash');
      expect(sent['thinking'], {'type': 'disabled'});
      expect(sent['max_tokens'], 4096);
      expect(jsonEncode(sent), contains('"messages"'));
    });
  });

  group('parseJsonObject', () {
    test('解析纯 JSON', () {
      expect(AiJsonClient.parseJsonObject('{"a":1}'), {'a': 1});
    });
    test('解析 JSON 数组视为无效', () {
      expect(() => AiJsonClient.parseJsonObject('[1,2]'),
          throwsA(isA<AiJsonException>()));
    });
  });
}
