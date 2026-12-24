import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_token_budget.dart';
import 'package:smart_wrong_notebook/src/data/repositories/ai_usage_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/ai_usage_recorder.dart';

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

class _RecordingUsageRecorder implements AiUsageRecorder {
  final List<AiUsageRecord> records = <AiUsageRecord>[];
  bool fail = false;

  @override
  Future<void> record(AiUsageRecord record) async {
    if (fail) throw StateError('usage db unavailable');
    records.add(record);
  }
}

AiJsonClient _client(MockAiServer server, AiUsageRecorder recorder) =>
    AiJsonClient(
      settingsRepository: InMemorySettingsRepository(),
      dio: dioWith(server),
      maxRetries: 0,
      retryDelay: Duration.zero,
      usageRecorder: recorder,
    );

ResponseBody _jsonBody(Map<String, dynamic> body, {int status = 200}) =>
    MockAiServer.raw(jsonEncode(body), status: status);

Map<String, dynamic> _usageResponse(
  String content,
  Map<String, dynamic>? usage, {
  String finishReason = 'stop',
}) =>
    <String, dynamic>{
      'choices': [
        {
          'finish_reason': finishReason,
          'message': {'content': content},
        },
      ],
      if (usage != null) 'usage': usage,
    };

ResponseBody _sseResponse(String body) {
  final bytes = utf8.encode(body);
  return ResponseBody(
    Stream<Uint8List>.value(Uint8List.fromList(bytes)),
    200,
    headers: {
      Headers.contentTypeHeader: ['text/event-stream; charset=utf-8'],
    },
  );
}

void main() {
  setUp(AiJsonClient.resetDiagnostics);

  group('V2 usage 解析', () {
    test('解析标准 prompt/completion/total', () {
      final tokens = AiUsageParser.extract(<String, dynamic>{
        'usage': {
          'prompt_tokens': 12,
          'completion_tokens': 7,
          'total_tokens': 19,
        },
      });
      expect(tokens?.inputTokens, 12);
      expect(tokens?.outputTokens, 7);
      expect(tokens?.totalTokens, 19);
      expect(tokens!.isUnknown, isFalse);
    });

    test('兼容别名、部分缺失和 max_completion_tokens 命名', () {
      final camel = AiUsageParser.extract(<String, dynamic>{
        'usage': {
          'input_tokens': 3,
          'max_completion_tokens': 4,
        },
      });
      expect(camel?.inputTokens, 3);
      expect(camel?.outputTokens, 4);
      expect(camel?.totalTokens, isNull);

      final gemini = AiUsageParser.extract(<String, dynamic>{
        'usageMetadata': {
          'promptTokenCount': 5,
          'candidatesTokenCount': 6,
          'totalTokenCount': 11,
        },
      });
      expect(gemini?.inputTokens, 5);
      expect(gemini?.outputTokens, 6);
      expect(gemini?.totalTokens, 11);
    });

    test('缺失、空对象或畸形 usage 返回 null，不伪造 0', () {
      expect(AiUsageParser.extract(<String, dynamic>{}), isNull);
      expect(AiUsageParser.extract(<String, dynamic>{'usage': {}}), isNull);
      expect(
        AiUsageParser.extract(<String, dynamic>{
          'usage': {'prompt_tokens': -1},
        }),
        isNull,
      );
      expect(AiUsageParser.extract('{"usage":'), isNull);
      expect(AiUsageParser.extract(''), isNull);
    });

    test('SSE 文本取最后一次 usage', () {
      final body = [
        'data: {"usage":{"prompt_tokens":1,"completion_tokens":1,"total_tokens":2}}',
        'data: {"usage":{"prompt_tokens":8,"completion_tokens":9,"total_tokens":17}}',
        'data: [DONE]',
      ].join('\n\n');
      final tokens = AiUsageParser.extract(body);
      expect(tokens?.totalTokens, 17);
    });
  });

  group('V2 客户端落点', () {
    test('非流式成功响应记录用量、服务商、模型与任务类型', () async {
      final recorder = _RecordingUsageRecorder();
      final server = MockAiServer(
        (_) => _jsonBody(_usageResponse(
          '{"ok":true}',
          {'prompt_tokens': 20, 'completion_tokens': 11, 'total_tokens': 31},
        )),
      );
      await _client(server, recorder).chatText(
        _deepseek,
        messages: _messages,
        task: AiBudgetTask.generation,
        usageTask: AiUsageTask.analysis,
      );
      final record = recorder.records.single;
      expect(record.providerId, 'deepseek');
      expect(record.providerName, 'DeepSeek');
      expect(record.model, 'deepseek-flash');
      expect(record.task, AiUsageTask.analysis);
      expect(record.inputTokens, 20);
      expect(record.outputTokens, 11);
      expect(record.totalTokens, 31);
      expect(record.isTruncationRetry, isFalse);
    });

    test('无 usage 时仍落表但 token 全为 null', () async {
      final recorder = _RecordingUsageRecorder();
      final server = MockAiServer(
        (_) => _jsonBody(_usageResponse('ok', null)),
      );
      final result = await _client(server, recorder).chatText(
        _deepseek,
        messages: _messages,
        task: AiBudgetTask.classification,
      );
      expect(result, 'ok');
      final record = recorder.records.single;
      expect(record.task, AiUsageTask.classification);
      expect(record.inputTokens, isNull);
      expect(record.outputTokens, isNull);
      expect(record.totalTokens, isNull);
    });

    test('记录失败不阻塞业务', () async {
      final recorder = _RecordingUsageRecorder()..fail = true;
      final server = MockAiServer(
        (_) => _jsonBody(_usageResponse(
          'ok',
          {'prompt_tokens': 1, 'completion_tokens': 2, 'total_tokens': 3},
        )),
      );
      final result = await _client(server, recorder).chatText(
        _deepseek,
        messages: _messages,
      );
      expect(result, 'ok');
    });

    test('截断双倍重试：两次响应分别记录且第二次标记截断重试', () async {
      final recorder = _RecordingUsageRecorder();
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return _jsonBody(_usageResponse(
            'partial',
            {
              'prompt_tokens': 100,
              'completion_tokens': 50,
              'total_tokens': 150
            },
            finishReason: 'length',
          ));
        }
        return _jsonBody(_usageResponse(
          '{"ok":true}',
          {'prompt_tokens': 120, 'completion_tokens': 80, 'total_tokens': 200},
        ));
      });
      final result = await _client(server, recorder).chatText(
        _deepseek,
        messages: _messages,
        maxTokens: 1200,
      );
      expect(result, '{"ok":true}');
      expect(recorder.records, hasLength(2));
      expect(recorder.records[0].totalTokens, 150);
      expect(recorder.records[0].isTruncationRetry, isFalse);
      expect(recorder.records[1].totalTokens, 200);
      expect(recorder.records[1].isTruncationRetry, isTrue);
      final first = server.requests[0].data as Map<String, dynamic>;
      final second = server.requests[1].data as Map<String, dynamic>;
      expect(second['max_tokens'], (first['max_tokens'] as int) * 2);
    });

    test('400 参数降级：失败请求记未知，降级成功响应再记一条', () async {
      final recorder = _RecordingUsageRecorder();
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return MockAiServer.error(400, 'response_format is not supported');
        }
        return _jsonBody(_usageResponse(
          '{"ok":true}',
          {'prompt_tokens': 9, 'completion_tokens': 4, 'total_tokens': 13},
        ));
      });
      final result = await _client(server, recorder).chatJson(
        _deepseek,
        messages: _messages,
        allowJsonModeFallback: true,
        usageTask: AiUsageTask.generation,
      );
      expect(result['ok'], true);
      expect(recorder.records, hasLength(2));
      expect(recorder.records[0].task, AiUsageTask.generation);
      expect(recorder.records[0].totalTokens, isNull);
      expect(recorder.records[1].totalTokens, 13);
      expect(recorder.records[1].isTruncationRetry, isFalse);
    });

    test('流式请求带 stream_options.include_usage 并记录尾部 usage', () async {
      final recorder = _RecordingUsageRecorder();
      final server = MockAiServer((_) {
        return _sseResponse([
          'data: {"choices":[{"delta":{"content":"hi"}}]}',
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
          'data: {"choices":[],"usage":{"prompt_tokens":10,"completion_tokens":5,"total_tokens":15}}',
          'data: [DONE]',
          '',
        ].join('\n\n'));
      });
      final result = await _client(server, recorder).chatTextStreaming(
        _deepseek,
        messages: _messages,
        usageTask: AiUsageTask.followUp,
      );
      expect(result, 'hi');
      final body = server.requests.single.data as Map<String, dynamic>;
      expect(body['stream'], isTrue);
      expect(body['stream_options'], {'include_usage': true});
      final record = recorder.records.single;
      expect(record.task, AiUsageTask.followUp);
      expect(record.inputTokens, 10);
      expect(record.outputTokens, 5);
      expect(record.totalTokens, 15);
    });

    test('流式无 usage 时记录未知，不伪造数字', () async {
      final recorder = _RecordingUsageRecorder();
      final server = MockAiServer((_) {
        return _sseResponse([
          'data: {"choices":[{"delta":{"content":"hi"}}]}',
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
          'data: [DONE]',
          '',
        ].join('\n\n'));
      });
      await _client(server, recorder).chatTextStreaming(
        _deepseek,
        messages: _messages,
      );
      final record = recorder.records.single;
      expect(record.inputTokens, isNull);
      expect(record.outputTokens, isNull);
      expect(record.totalTokens, isNull);
    });

    test('流式 400 参数降级：首次失败与流式成功分别记录', () async {
      final recorder = _RecordingUsageRecorder();
      var calls = 0;
      final server = MockAiServer((_) {
        calls++;
        if (calls == 1) {
          return MockAiServer.error(400, 'stream_options is not supported');
        }
        return _sseResponse([
          'data: {"choices":[{"delta":{"content":"ok"}}]}',
          'data: {"choices":[{"delta":{},"finish_reason":"stop"}]}',
          'data: {"choices":[],"usage":{"prompt_tokens":2,"completion_tokens":3,"total_tokens":5}}',
          'data: [DONE]',
          '',
        ].join('\n\n'));
      });
      final result = await _client(server, recorder).chatTextStreaming(
        _deepseek,
        messages: _messages,
      );
      expect(result, 'ok');
      expect(calls, 2);
      final first = server.requests[0].data as Map<String, dynamic>;
      final second = server.requests[1].data as Map<String, dynamic>;
      expect(first.containsKey('stream_options'), isTrue);
      expect(second.containsKey('stream_options'), isFalse);
      expect(recorder.records, hasLength(2));
      expect(recorder.records[0].totalTokens, isNull);
      expect(recorder.records[1].totalTokens, 5);
    });
  });

  group('V2 落表', () {
    test('DriftAiUsageRecorder 写入 ai_usage_logs 并按时间倒序读取', () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final recorder = DriftAiUsageRecorder(db);
      final start = DateTime(2026, 12, 24, 20);
      await recorder.record(
        AiUsageRecord(
          createdAt: start,
          providerId: 'deepseek',
          providerName: 'DeepSeek',
          model: 'deepseek-flash',
          task: AiUsageTask.analysis,
          inputTokens: 10,
          outputTokens: 20,
          totalTokens: 30,
          isTruncationRetry: false,
        ),
      );
      await recorder.record(
        AiUsageRecord(
          createdAt: start.add(const Duration(minutes: 1)),
          providerId: 'kimi-coding',
          providerName: 'Kimi 订阅会员',
          model: 'kimi-k2',
          task: AiUsageTask.vision,
          inputTokens: null,
          outputTokens: null,
          totalTokens: null,
          isTruncationRetry: true,
        ),
      );
      final rows = await AiUsageRepository(db).recent();
      expect(rows, hasLength(2));
      expect(rows.first.model, 'kimi-k2');
      expect(rows.first.taskType, 'vision');
      expect(rows.first.inputTokens, isNull);
      expect(rows.first.isTruncationRetry, isTrue);
      expect(rows.last.totalTokens, 30);
      expect(rows.last.taskType, 'analysis');
      final ranged = await AiUsageRepository(db).between(
        start.subtract(const Duration(seconds: 1)),
        start.add(const Duration(seconds: 30)),
      );
      expect(ranged.single.totalTokens, 30);
    });
  });

  group('V2 分析服务直连入口', () {
    test('testConnection 成功响应记录 usage，失败请求记未知', () async {
      final recorder = _RecordingUsageRecorder();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      var fail = false;
      server.listen((request) async {
        if (request.method == 'HEAD') {
          await request.response.close();
          return;
        }
        await request.drain<void>();
        request.response.headers.contentType = ContentType.json;
        if (fail) {
          request.response.statusCode = 400;
          request.response.write(
            jsonEncode({
              'error': {'message': 'invalid request'}
            }),
          );
        } else {
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'OK'},
                },
              ],
              'usage': {
                'prompt_tokens': 6,
                'completion_tokens': 2,
                'total_tokens': 8,
              },
            }),
          );
        }
        await request.response.close();
      });
      final service = AiAnalysisService(
        settingsRepository: InMemorySettingsRepository(),
        usageRecorder: recorder,
      );
      final config = AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://${server.address.address}:${server.port}/v1',
        model: 'gpt-5.5',
        apiKey: 'sk-test',
      );

      await service.testConnection(config);
      expect(recorder.records, hasLength(1));
      expect(recorder.records.single.inputTokens, 6);
      expect(recorder.records.single.outputTokens, 2);
      expect(recorder.records.single.totalTokens, 8);

      fail = true;
      await expectLater(
        service.testConnection(config),
        throwsA(isA<AiAnalysisException>()),
      );
      expect(recorder.records, hasLength(2));
      expect(recorder.records.last.totalTokens, isNull);
    });
  });
}
