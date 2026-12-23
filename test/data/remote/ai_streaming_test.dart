import 'dart:convert';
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

const _messages = [
  {'role': 'user', 'content': 'hello'}
];

AiJsonClient _client(MockAiServer server) => AiJsonClient(
      settingsRepository: InMemorySettingsRepository(),
      dio: dioWith(server),
      maxRetries: 0,
      retryDelay: Duration.zero,
    );

ResponseBody _sse(List<String> lines) {
  final bytes = utf8.encode(lines.map((l) => 'data: $l\n\n').join());
  // 故意按 3 字节切块，验证多字节 UTF-8 字符跨 chunk 时不会乱码。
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

String _finish(String reason) =>
    '{"choices":[{"delta":{},"finish_reason":"$reason"}]}';

void main() {
  test('流式响应逐块回调并拼接完整内容（中文跨 chunk 不乱码）', () async {
    final server = MockAiServer((_) => _sse(<String>[
          _delta('分析'),
          _delta('结果：'),
          _delta('{"ok":'),
          _delta('true}'),
          _finish('stop'),
          '[DONE]',
        ]));
    final deltas = <String>[];
    final full = await _client(server).chatTextStreaming(
      _deepseek,
      messages: _messages,
      onDelta: (delta, full) => deltas.add(full),
    );
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(full, '分析结果：{"ok":true}');
    expect(deltas, <String>[
      '分析',
      '分析结果：',
      '分析结果：{"ok":',
      '分析结果：{"ok":true}',
    ]);
    expect(server.requests, hasLength(1));
    expect(server.requests.single.data['stream'], isTrue);
  });

  test('流式输出达到最大长度截断后抛错，已收到的部分不当作完整结果', () async {
    final server = MockAiServer((_) => _sse(<String>[
          _delta('{"answer":"残缺'),
          _finish('length'),
          '[DONE]',
        ]));
    final deltas = <String>[];
    await expectLater(
      _client(server).chatTextStreaming(
        _deepseek,
        messages: _messages,
        onDelta: (delta, full) => deltas.add(delta),
      ),
      throwsA(isA<AiJsonException>()
          .having((e) => e.kind, 'kind', AiJsonErrorKind.invalidJson)
          .having((e) => e.message, 'message', contains('截断'))),
    );
    expect(deltas, isNotEmpty);
  });

  test('空流抛 invalidJson 且不重试', () async {
    final server = MockAiServer((_) => _sse(<String>['[DONE]']));
    await expectLater(
      _client(server).chatTextStreaming(_deepseek, messages: _messages),
      throwsA(isA<AiJsonException>()
          .having((e) => e.kind, 'kind', AiJsonErrorKind.invalidJson)),
    );
    expect(server.requests, hasLength(1));
  });

  test('U8 流式请求 400 点名 temperature 时去参重试一次成功', () async {
    var calls = 0;
    final server = MockAiServer((_) {
      calls++;
      if (calls == 1) {
        return MockAiServer.error(400, 'invalid temperature');
      }
      return _sse(<String>[
        _delta('{"ok":true}'),
        _finish('stop'),
        '[DONE]',
      ]);
    });
    final full = await _client(server).chatTextStreaming(
      _deepseek,
      messages: _messages,
    );
    expect(full, '{"ok":true}');
    expect(calls, 2);
    final first = server.requests[0].data as Map<String, dynamic>;
    final second = server.requests[1].data as Map<String, dynamic>;
    expect(first.containsKey('temperature'), isTrue);
    expect(second.containsKey('temperature'), isFalse);
    expect(
      AiJsonClient.lastJsonModeFallbackNotice,
      allOf(contains('temperature'), contains('流式')),
    );
  });
}
