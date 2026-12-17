import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';

/// D4：所有 AI 请求共用的重试策略。
///
/// 仅对以下情况自动重试，避免可能已经计费的请求被重复发送：
/// - HTTP 429（服务端明确限流，未产生生成费用）；
/// - 连接超时（TCP 尚未建立，请求未送达服务端）。
///
/// 发送超时/接收超时、网络中断、5xx、400 等响应一律不自动重试，
/// 也不通过“回退请求”再次发送 POST。
class AiRetryPolicy {
  AiRetryPolicy._();

  static const int defaultMaxRetries = 2;
  static const Duration defaultBaseDelay = Duration(seconds: 1);

  static bool isRetryable(DioException error) {
    final status = error.response?.statusCode;
    if (status != null) return status == 429;
    return error.type == DioExceptionType.connectionTimeout;
  }

  static Future<Response<T>> post<T>(
    Dio dio,
    String path, {
    required Map<String, dynamic> data,
    int maxRetries = defaultMaxRetries,
    Duration baseDelay = defaultBaseDelay,
    Random? random,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
  }) {
    return _send<T>(
      () => dio.post<T>(path, data: data),
      maxRetries: maxRetries,
      baseDelay: baseDelay,
      random: random,
      sleep: sleep,
      now: now,
    );
  }

  static Future<Response<T>> get<T>(
    Dio dio,
    String path, {
    int maxRetries = defaultMaxRetries,
    Duration baseDelay = defaultBaseDelay,
    Random? random,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
  }) {
    return _send<T>(
      () => dio.get<T>(path),
      maxRetries: maxRetries,
      baseDelay: baseDelay,
      random: random,
      sleep: sleep,
      now: now,
    );
  }

  static Future<Response<T>> _send<T>(
    Future<Response<T>> Function() request, {
    required int maxRetries,
    required Duration baseDelay,
    Random? random,
    Future<void> Function(Duration)? sleep,
    DateTime Function()? now,
  }) async {
    var attempt = 0;
    while (true) {
      try {
        return await request();
      } on DioException catch (error) {
        if (!isRetryable(error) || attempt >= maxRetries) rethrow;
        attempt++;
        final delay = delayFor(
          attempt,
          error,
          baseDelay: baseDelay,
          random: random,
          now: now,
        );
        await (sleep ?? Future<void>.delayed)(delay);
      }
    }
  }

  static Duration delayFor(
    int attempt,
    DioException error, {
    Duration baseDelay = defaultBaseDelay,
    Random? random,
    DateTime Function()? now,
  }) {
    final retryAfter = parseRetryAfter(error, now: now);
    if (retryAfter != null) return retryAfter;
    final shift = (attempt - 1).clamp(0, 5);
    final exp = baseDelay * (1 << shift);
    final factor = 0.75 + (random ?? Random()).nextDouble() * 0.5;
    return Duration(microseconds: (exp.inMicroseconds * factor).round());
  }

  static Duration? parseRetryAfter(
    DioException error, {
    DateTime Function()? now,
  }) {
    final headers = error.response?.headers;
    if (headers == null) return null;
    final raw = headers.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(0, 120));
    }
    try {
      final date = HttpDate.parse(raw);
      final diff = date.difference((now ?? DateTime.now)());
      if (diff.isNegative) return Duration.zero;
      return diff > const Duration(seconds: 120)
          ? const Duration(seconds: 120)
          : diff;
    } catch (_) {
      return null;
    }
  }
}
