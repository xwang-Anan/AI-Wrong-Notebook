import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_token_budget.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/services/answer_equivalence.dart';

import '../../support/mock_ai_server.dart';

const _deepseek = AiProviderConfig(
  id: 'deepseek',
  displayName: 'DeepSeek',
  baseUrl: 'https://api.deepseek.com/v1',
  model: 'deepseek-flash',
  apiKey: 'sk-test',
);

const _kimi = AiProviderConfig(
  id: 'kimi-coding',
  displayName: 'Kimi 订阅会员',
  baseUrl: 'https://api.kimi.com/coding/v1',
  model: 'kimi-k2',
  apiKey: 'sk-kimi',
);

const _messages = [
  {'role': 'user', 'content': 'hello'}
];

AiJsonClient _client(MockAiServer server) => AiJsonClient(
      settingsRepository: InMemorySettingsRepository(),
      dio: dioWith(server),
      maxRetries: 2,
      retryDelay: Duration.zero,
    );

ResponseBody _jsonBody(Map<String, dynamic> body) =>
    MockAiServer.raw(jsonEncode(body));

ResponseBody _lengthBody(String content) => _jsonBody(<String, dynamic>{
      'choices': [
        {
          'finish_reason': 'length',
          'message': {'content': content},
        },
      ],
    });

ResponseBody _stopBody(String content) => _jsonBody(<String, dynamic>{
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {'content': content},
        },
      ],
    });

ResponseBody _reasoningOnlyBody() => _jsonBody(<String, dynamic>{
      'choices': [
        {
          'finish_reason': 'stop',
          'message': {
            'content': '',
            'reasoning_content': '只想到了过程',
          },
        },
      ],
    });

ResponseBody _sse(List<String> lines) {
  final bytes = utf8.encode(lines.map((l) => 'data: $l\n\n').join());
  final chunks = <Uint8List>[];
  for (var i = 0; i < bytes.length; i += 3) {
    chunks.add(Uint8List.fromList(
        bytes.sublist(i, i + 3 > bytes.length ? bytes.length : i + 3)));
  }
  return ResponseBody(
    Stream<Uint8List>.fromIterable(chunks),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream; charset=utf-8'],
    },
  );
}

String _delta(String piece) =>
    '{"choices":[{"delta":{"content":${jsonEncode(piece)}}}]}';

String _reasoningDelta(String piece) =>
    '{"choices":[{"delta":{"reasoning_content":${jsonEncode(piece)}}}]}';

String _finish(String reason) =>
    '{"choices":[{"delta":{},"finish_reason":"$reason"}]}';

void main() {
  group('V1 预算下限', () {
    test('Kimi 所有业务任务至少 8192，连接探测 8 不抬高', () {
      expect(
        AiTokenBudget.resolve(_kimi, requested: 1200, task: AiBudgetTask.other),
        8192,
      );
      expect(
        AiTokenBudget.resolve(_kimi,
            requested: 1200, task: AiBudgetTask.vision),
        8192,
      );
      expect(
        AiTokenBudget.resolve(_kimi,
            requested: 12000, task: AiBudgetTask.generation),
        12000,
      );
      expect(
        AiTokenBudget.resolve(_kimi,
            requested: 8, task: AiBudgetTask.other, preserveProbeBudget: true),
        8,
      );
    });

    test('DeepSeek 关思考按任务下限，开思考 8192', () {
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.vision),
        4096,
      );
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.analysis),
        8192,
      );
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.generation),
        8192,
      );
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.classification),
        4096,
      );
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.other),
        4096,
      );
      expect(
        AiTokenBudget.resolve(_deepseek,
            requested: 1200, task: AiBudgetTask.other, thinking: true),
        8192,
      );
    });

    test('W6 其他服务商分析预算下限 8192，截断重试双倍且封顶 32768', () {
      final custom = _deepseek.copyWith(
        id: 'custom',
        baseUrl: 'https://proxy.example.com/v1',
      );
      expect(
        AiTokenBudget.resolve(custom,
            requested: 1200, task: AiBudgetTask.analysis),
        8192,
      );
      expect(AiTokenBudget.doubleForRetry(4096), 8192);
      expect(AiTokenBudget.doubleForRetry(20000), 32768);
      expect(AiTokenBudget.doubleForRetry(32768), 32768);
      expect(AiTokenBudget.doubleForRetry(8), 8);
    });

    test('请求体按配置和任务抬预算，Kimi 不发 temperature/thinking', () {
      final server = MockAiServer((_) => _stopBody(''));
      final client = _client(server);
      final kimiPayload = client.buildPayload(
        _kimi,
        messages: _messages,
        maxTokens: 1200,
      );
      expect(kimiPayload['max_tokens'], 8192);
      expect(kimiPayload.containsKey('temperature'), isFalse);
      expect(kimiPayload.containsKey('thinking'), isFalse);

      final deepThinking = client.buildPayload(
        _deepseek,
        messages: _messages,
        maxTokens: 1200,
        thinking: true,
      );
      expect(deepThinking['max_tokens'], 8192);

      final deepVision = client.buildPayload(
        _deepseek,
        messages: _messages,
        maxTokens: 1200,
        task: AiBudgetTask.vision,
      );
      expect(deepVision['max_tokens'], 4096);
      expect(deepVision['thinking'], {'type': 'disabled'});
    });

    test('直接请求改写与探测预算', () {
      final service = AiAnalysisService(
        settingsRepository: InMemorySettingsRepository(),
      );
      final vision = service.debugApplyProviderOptions(
        <String, dynamic>{'max_tokens': 1200, 'temperature': 0.7},
        _deepseek,
        task: AiBudgetTask.vision,
      );
      expect(vision['max_tokens'], 4096);
      expect(vision['temperature'], 0.7);

      final analysis = service.debugApplyProviderOptions(
        <String, dynamic>{'max_tokens': 1200, 'temperature': 0.7},
        _deepseek,
        task: AiBudgetTask.analysis,
      );
      expect(analysis['max_tokens'], 8192);
      expect(analysis['temperature'], 0.7);

      final probe = service.debugApplyProviderOptions(
        <String, dynamic>{'max_tokens': 8},
        _kimi,
        preserveProbeBudget: true,
      );
      expect(probe['max_tokens'], 8);
    });
  });

  group('V1 截断双倍自动重试', () {
    test('普通请求长度截断后预算双倍重试一次成功', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return calls == 1
            ? _lengthBody('{"partial":')
            : _stopBody('{"ok":true}');
      });
      final text = await _client(server).chatText(
        _deepseek,
        messages: _messages,
        maxTokens: 2048,
      );
      expect(text, '{"ok":true}');
      expect(server.requests, hasLength(2));
      expect(server.requests[0].data['max_tokens'], 4096);
      expect(server.requests[1].data['max_tokens'], 8192);
    });

    test('只返回思考过程时预算双倍重试一次成功', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return calls == 1 ? _reasoningOnlyBody() : _stopBody('最终答案');
      });
      final text = await _client(server).chatText(
        _deepseek,
        messages: _messages,
        maxTokens: 1200,
      );
      expect(text, '最终答案');
      expect(server.requests, hasLength(2));
      expect(server.requests[0].data['max_tokens'], 4096);
      expect(server.requests[1].data['max_tokens'], 8192);
    });

    test('两次都截断时只重试一次并保留真实原因', () async {
      final server = MockAiServer((_) => _lengthBody('{"partial":'));
      await expectLater(
        _client(server).chatText(
          _deepseek,
          messages: _messages,
          maxTokens: 1200,
        ),
        throwsA(isA<AiJsonException>()
            .having((e) => e.message, 'message', contains('截断'))),
      );
      expect(server.requests, hasLength(2));
      expect(server.requests.last.data['max_tokens'], 8192);
    });

    test('Kimi 长度截断同样双倍重试且不发送 temperature', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        return calls == 1 ? _lengthBody('缺') : _stopBody('完整');
      });
      final text = await _client(server).chatText(
        _kimi,
        messages: _messages,
        maxTokens: 1200,
      );
      expect(text, '完整');
      expect(server.requests, hasLength(2));
      expect(server.requests[0].data['max_tokens'], 8192);
      expect(server.requests[1].data['max_tokens'], 16384);
      expect(server.requests[1].data.containsKey('temperature'), isFalse);
    });

    test('流式长度截断后预算双倍重试一次成功', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return _sse(<String>[
            _delta('半截'),
            _finish('length'),
            '[DONE]',
          ]);
        }
        return _sse(<String>[
          _delta('完整'),
          _finish('stop'),
          '[DONE]',
        ]);
      });
      final text = await _client(server).chatTextStreaming(
        _deepseek,
        messages: _messages,
        maxTokens: 2048,
      );
      expect(text, '完整');
      expect(server.requests, hasLength(2));
      expect(server.requests[0].data['max_tokens'], 4096);
      expect(server.requests[1].data['max_tokens'], 8192);
    });

    test('流式只返回思考过程时重试一次成功', () async {
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return _sse(<String>[
            _reasoningDelta('思考中'),
            _finish('stop'),
            '[DONE]',
          ]);
        }
        return _sse(<String>[
          _delta('答案'),
          _finish('stop'),
          '[DONE]',
        ]);
      });
      final text = await _client(server).chatTextStreaming(
        _deepseek,
        messages: _messages,
        maxTokens: 1200,
      );
      expect(text, '答案');
      expect(server.requests, hasLength(2));
    });

    test('流式两次都截断时只重试一次并抛真因', () async {
      final server = MockAiServer((_) => _sse(<String>[
            _delta('半截'),
            _finish('length'),
            '[DONE]',
          ]));
      await expectLater(
        _client(server).chatTextStreaming(
          _deepseek,
          messages: _messages,
          maxTokens: 1200,
        ),
        throwsA(isA<AiJsonException>()
            .having((e) => e.message, 'message', contains('截断'))),
      );
      expect(server.requests, hasLength(2));
    });

    test('直接请求（判答）截断时同样双倍预算重试一次', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final sent = <Map<String, dynamic>>[];
      final handler = server.listen((request) async {
        if (request.method == 'HEAD') {
          await request.response.close();
          return;
        }
        final body = await utf8.decoder.bind(request).join();
        sent.add(jsonDecode(body) as Map<String, dynamic>);
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(<String, dynamic>{
          'choices': <Map<String, dynamic>>[
            <String, dynamic>{
              'finish_reason': sent.length == 1 ? 'length' : 'stop',
              'message': <String, dynamic>{
                'content': sent.length == 1 ? '错' : '错误',
              },
            },
          ],
        }));
        await request.response.close();
      });
      addTearDown(() async {
        await handler.cancel();
        await server.close(force: true);
      });
      final settings = InMemorySettingsRepository();
      await settings.saveAiProviderConfig(
        AiProviderConfig(
          id: 'deepseek',
          displayName: 'DeepSeek',
          baseUrl: 'http://${server.address.address}:${server.port}/v1',
          model: 'deepseek-flash',
          apiKey: 'sk-test',
        ),
      );
      final service = AiAnalysisService(settingsRepository: settings);
      final verdict = await service.judgeAnswerVerdict(
        question: '写出解题理由',
        userAnswer: '甲方案',
        correctAnswer: '乙方案',
      );
      expect(verdict, AnswerVerdict.wrong);
      expect(sent, hasLength(2));
      expect(sent[0]['max_tokens'], 4096);
      expect(sent[1]['max_tokens'], 8192);
      expect(sent[1]['thinking'], {'type': 'disabled'});
    });
  });
}
