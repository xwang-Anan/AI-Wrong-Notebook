import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_retry_policy.dart';

import '../../support/mock_ai_server.dart';

DioException _statusError(int status, {Map<String, List<String>>? headers}) {
  final options = RequestOptions(path: '/chat/completions');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response<dynamic>(
      requestOptions: options,
      statusCode: status,
      headers: Headers.fromMap(headers ?? const <String, List<String>>{}),
    ),
  );
}

DioException _typeError(DioExceptionType type) {
  return DioException(
    requestOptions: RequestOptions(path: '/chat/completions'),
    type: type,
  );
}

void main() {
  test('仅 429 与连接超时被视为可重试', () {
    expect(AiRetryPolicy.isRetryable(_statusError(429)), isTrue);
    expect(
      AiRetryPolicy.isRetryable(_typeError(DioExceptionType.connectionTimeout)),
      isTrue,
    );
    for (final status in <int>[400, 408, 500, 502, 503, 504, 524]) {
      expect(AiRetryPolicy.isRetryable(_statusError(status)), isFalse,
          reason: 'status $status');
    }
    for (final type in <DioExceptionType>[
      DioExceptionType.connectionError,
      DioExceptionType.receiveTimeout,
      DioExceptionType.sendTimeout,
      DioExceptionType.unknown,
    ]) {
      expect(AiRetryPolicy.isRetryable(_typeError(type)), isFalse,
          reason: type.name);
    }
  });

  test('429 重试至上限后成功', () async {
    var calls = 0;
    final server = MockAiServer((options) {
      calls++;
      if (calls <= 2) {
        throw _statusError(429, headers: const {'retry-after': ['0']});
      }
      return MockAiServer.completion('{"ok":true}');
    });
    final response = await AiRetryPolicy.post<dynamic>(
      dioWith(server),
      '/chat/completions',
      data: const {'model': 'm'},
      maxRetries: 2,
      sleep: (_) async {},
    );
    expect(response.data, isA<Map>());
    expect(calls, 3);
  });

  test('429 超过上限时停止并抛出', () async {
    var calls = 0;
    final server = MockAiServer((options) {
      calls++;
      throw _statusError(429);
    });
    var sleeps = 0;
    await expectLater(
      AiRetryPolicy.post<dynamic>(
        dioWith(server),
        '/chat/completions',
        data: const {'model': 'm'},
        maxRetries: 2,
        sleep: (_) async => sleeps++,
      ),
      throwsA(isA<DioException>()),
    );
    expect(calls, 3);
    expect(sleeps, 2);
  });

  test('500/400/网络错误/超时只发送一次 POST', () async {
    final errors = <Object>[
      _statusError(500),
      _statusError(400),
      _typeError(DioExceptionType.connectionError),
      _typeError(DioExceptionType.receiveTimeout),
      _typeError(DioExceptionType.sendTimeout),
    ];
    for (final error in errors) {
      var calls = 0;
      final server = MockAiServer((options) {
        calls++;
        throw error;
      });
      await expectLater(
        AiRetryPolicy.post<dynamic>(
          dioWith(server),
          '/chat/completions',
          data: const {'model': 'm'},
          maxRetries: 2,
          sleep: (_) async {},
        ),
        throwsA(isA<DioException>()),
      );
      expect(calls, 1, reason: '$error');
    }
  });

  test('Retry-After 秒数与 HTTP 日期解析', () {
    final now = DateTime.utc(2026, 1, 1);
    final seconds = AiRetryPolicy.parseRetryAfter(
      _statusError(429, headers: const {'retry-after': ['3']}),
    );
    expect(seconds, const Duration(seconds: 3));
    final date = AiRetryPolicy.parseRetryAfter(
      _statusError(429, headers: {
        'retry-after': [HttpDate.format(now.add(const Duration(seconds: 5)))],
      }),
      now: () => now,
    );
    expect(date, const Duration(seconds: 5));
  });
}
