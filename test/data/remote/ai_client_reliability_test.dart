import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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

const _local = AiProviderConfig(
  id: 'local',
  displayName: '本地模型',
  baseUrl: 'http://127.0.0.1:11434/v1/chat/completions',
  model: 'qwen2.5',
  apiKey: '',
);

const _messages = [
  {'role': 'user', 'content': 'hello'}
];

AiJsonClient _client(
  MockAiServer server, {
  List<Duration>? sleeps,
  Random? random,
  DateTime Function()? now,
  Duration retryDelay = const Duration(milliseconds: 100),
}) {
  return AiJsonClient(
    settingsRepository: InMemorySettingsRepository(),
    dio: dioWith(server),
    maxRetries: 2,
    retryDelay: retryDelay,
    random: random ?? Random(7),
    sleep: (duration) async {
      sleeps?.add(duration);
    },
    now: now,
  );
}

void main() {
  test('429 遵守 Retry-After 秒数并退避重试', () async {
    final sleeps = <Duration>[];
    var calls = 0;
    final server = MockAiServer((options) {
      calls++;
      if (calls <= 2) {
        return ResponseBody.fromString(
          jsonEncode({
            'error': {'message': 'rate limited'}
          }),
          429,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
            'retry-after': ['2'],
          },
        );
      }
      return MockAiServer.completion('{"ok":true}');
    });
    final result = await _client(server, sleeps: sleeps)
        .chatJson(_deepseek, messages: _messages);
    expect(result['ok'], true);
    expect(calls, 3);
    expect(sleeps, [
      const Duration(seconds: 2),
      const Duration(seconds: 2),
    ]);
  });

  test('Retry-After 支持 HTTP 日期格式', () async {
    final sleeps = <Duration>[];
    final now = DateTime.utc(2026, 1, 1, 0, 0, 0);
    var calls = 0;
    final server = MockAiServer((options) {
      calls++;
      if (calls == 1) {
        return ResponseBody.fromString(
          jsonEncode({
            'error': {'message': 'busy'}
          }),
          429,
          headers: {
            Headers.contentTypeHeader: ['application/json; charset=utf-8'],
            'retry-after': [
              HttpDate.format(now.add(const Duration(seconds: 3)))
            ],
          },
        );
      }
      return MockAiServer.completion('{"ok":true}');
    });
    final result = await _client(server, sleeps: sleeps, now: () => now)
        .chatJson(_deepseek, messages: _messages);
    expect(result['ok'], true);
    expect(sleeps, [const Duration(seconds: 3)]);
  });

  test('429 无 Retry-After 时指数退避带抖动', () async {
    final sleeps = <Duration>[];
    var calls = 0;
    final server = MockAiServer((_) {
      calls++;
      if (calls <= 2) return MockAiServer.error(429, 'rate limited');
      return MockAiServer.completion('{"ok":true}');
    });
    final result = await _client(
      server,
      sleeps: sleeps,
      retryDelay: const Duration(seconds: 1),
    ).chatJson(_deepseek, messages: _messages);
    expect(result['ok'], true);
    expect(calls, 3);
    expect(sleeps.length, 2);
    // 1s * 0.75~1.25，2s * 0.75~1.25
    expect(sleeps[0].inMilliseconds, inInclusiveRange(750, 1250));
    expect(sleeps[1].inMilliseconds, inInclusiveRange(1500, 2500));
  });

  test('T14 服务端 400 点名 response_format 时去参重试一次并记限制', () async {
    var calls = 0;
    final server = MockAiServer((options) {
      calls++;
      return MockAiServer.error(400, 'response_format is not supported');
    });
    await expectLater(
      _client(server).chatJson(_deepseek, messages: _messages),
      throwsA(isA<AiJsonException>()),
    );
    expect(calls, 2);
    final first = Map<String, dynamic>.from(server.requests[0].data as Map);
    final second = Map<String, dynamic>.from(server.requests[1].data as Map);
    expect(first.containsKey('response_format'), isTrue);
    expect(second.containsKey('response_format'), isFalse);
    expect(
        AiJsonClient.lastJsonModeFallbackNotice, contains('response_format'));
  });

  test('完整 /chat/completions 地址会被规范化，不重复路径', () async {
    final server = MockAiServer(
        (_) => MockAiServer.raw('{"data":[{"id":"qwen2.5"},{"id":"llama3"}]}'));
    final config = _local;
    final models = await _client(server).fetchModels(config);
    expect(models, ['qwen2.5', 'llama3']);
    expect(server.requests.single.uri.toString(),
        'http://127.0.0.1:11434/v1/models');
  });

  test('本地无密钥模型允许空 Key 且不发送 Authorization', () async {
    late RequestOptions sent;
    final server = MockAiServer((options) {
      sent = options;
      return MockAiServer.completion('{"ok":true}');
    });
    final result = await _client(server).chatJson(_local, messages: _messages);
    expect(result['ok'], true);
    expect(sent.headers.containsKey('Authorization'), isFalse);
    expect(sent.uri.toString(), 'http://127.0.0.1:11434/v1/chat/completions');
  });

  test('云端服务商空 Key 抛出 config 且不发请求', () async {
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
          baseUrl: 'https://api.deepseek.com/v1',
          model: 'deepseek-flash',
          apiKey: '',
        ),
        messages: _messages,
      ),
      throwsA(isA<AiJsonException>()
          .having((e) => e.kind, 'kind', AiJsonErrorKind.config)),
    );
    expect(calls, 0);
  });

  test('finish_reason=length 显式报截断', () async {
    final server = MockAiServer((_) => MockAiServer.raw(jsonEncode({
          'choices': [
            {
              'finish_reason': 'length',
              'message': {'content': '{"partial":'},
            }
          ]
        })));
    await expectLater(
      _client(server).chatJson(_deepseek, messages: _messages),
      throwsA(isA<AiJsonException>()
          .having((e) => e.kind, 'kind', AiJsonErrorKind.invalidJson)),
    );
  });

  test('流式输出解析 SSE 并回调增量', () async {
    final chunks = <Uint8List>[
      Uint8List.fromList(
          utf8.encode('data: {"choices":[{"delta":{"content":"你"}}]}\n\n')),
      Uint8List.fromList(utf8.encode(
          'data: {"choices":[{"delta":{"content":"好"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n')),
    ];
    final server = MockAiServer((_) => ResponseBody(
          Stream<Uint8List>.fromIterable(chunks),
          200,
          headers: {
            Headers.contentTypeHeader: ['text/event-stream'],
          },
        ));
    final deltas = <String>[];
    final full = await _client(server).chatTextStreaming(
      _deepseek,
      messages: _messages,
      onDelta: (delta, all) => deltas.add('$delta|$all'),
    );
    expect(full, '你好');
    expect(deltas, ['你|你', '好|你好']);
  });
}
