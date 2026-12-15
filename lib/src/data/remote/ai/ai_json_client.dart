import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/ai_timing.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_http_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

/// 分类 / 追问 / 组卷等结构化 JSON 调用的错误类别。
enum AiJsonErrorKind {
  config,
  auth,
  rateLimited,
  timeout,
  network,
  server,
  invalidJson,
  unknown,
}

class AiJsonException implements Exception {
  const AiJsonException(this.kind, this.message, {this.statusCode});

  final AiJsonErrorKind kind;
  final String message;
  final int? statusCode;

  @override
  String toString() => 'AiJsonException(${kind.name}, $message)';
}

/// 面向 JSON 输出的最小 OpenAI 兼容客户端。
/// 统一负责：请求构造、DeepSeek 思考模式开关、重试、错误归类与 JSON 解析。
///
/// 6.6 可靠性约定：
/// - 仅对可能未计费的成功路径重试：429 / 5xx / 连接错误 / 连接超时。
///   一旦请求已发出（sendTimeout / receiveTimeout）不再重试，避免重复计费。
/// - 429 优先遵守 Retry-After，其余指数退避并加入随机抖动。
/// - baseUrl 允许用户填写完整 `/chat/completions`，内部规范化为 API 根地址。
/// - 按服务商能力发送 response_format=json_object，不支持时回退纯提示词 JSON。
class AiJsonClient {
  AiJsonClient({
    required this.settingsRepository,
    Dio? dio,
    AiHttpClient? httpClient,
    this.maxRetries = 2,
    this.retryDelay = const Duration(milliseconds: 800),
    Random? random,
    Future<void> Function(Duration duration)? sleep,
    DateTime Function()? now,
  })  : _dioOverride = dio,
        _httpClient = httpClient ?? AiHttpClient.shared,
        _random = random ?? Random(),
        _sleep = sleep ?? Future<void>.delayed,
        _now = now ?? DateTime.now;

  final SettingsRepository settingsRepository;
  final Dio? _dioOverride;
  final AiHttpClient _httpClient;
  final int maxRetries;
  final Duration retryDelay;
  final Random _random;
  final Future<void> Function(Duration duration) _sleep;
  final DateTime Function() _now;

  static const connectTimeout = Duration(seconds: 30);
  static const receiveTimeout = Duration(seconds: 180);

  Dio _client(AiProviderConfig config) {
    final override = _dioOverride;
    if (override != null) {
      override.options = override.options.copyWith(
        baseUrl: config.apiBaseUrl,
        headers: <String, String>{
          'Content-Type': 'application/json',
          if (config.apiKey.trim().isNotEmpty)
            'Authorization': 'Bearer ${config.apiKey.trim()}',
        },
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
      );
      return override;
    }
    return _httpClient.dioFor(
      config,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
    );
  }

  static bool _isDeepSeek(AiProviderConfig config) =>
      config.id == 'deepseek' ||
      config.effectiveBaseUrl.toLowerCase().contains('deepseek');

  /// 构造 chat/completions 请求体。
  @visibleForTesting
  Map<String, dynamic> buildPayload(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    bool allowJsonMode = true,
  }) {
    final payload = <String, dynamic>{
      'model': config.model,
      'messages': messages,
      'max_tokens': maxTokens ?? 2048,
    };
    if (_isDeepSeek(config)) {
      // DeepSeek 默认开启思考；结构化抽取场景关闭以降低延迟并避免 content 为空。
      payload['thinking'] = {'type': thinking ? 'enabled' : 'disabled'};
      if (!thinking) payload['temperature'] = temperature;
    } else {
      payload['temperature'] = temperature;
    }
    if (json &&
        allowJsonMode &&
        config.supportsJsonMode &&
        !(_isDeepSeek(config) && thinking)) {
      payload['response_format'] = {'type': 'json_object'};
    }
    return payload;
  }

  void _validateConfig(AiProviderConfig config) {
    if (config.baseUrl.trim().isEmpty || config.model.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.config, '请先配置 AI 服务商与模型');
    }
    if (!config.hasValidKey) {
      throw const AiJsonException(
        AiJsonErrorKind.config,
        '请先在设置中填写 API Key（本地无密钥模型可留空）',
      );
    }
  }

  Future<String> chatText(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
  }) async {
    _validateConfig(config);
    final dio = _client(config);
    var allowJsonMode = true;
    var attempt = 0;
    late String content;
    while (true) {
      final payload = buildPayload(
        config,
        messages: messages,
        maxTokens: maxTokens,
        temperature: temperature,
        json: json,
        thinking: thinking,
        allowJsonMode: allowJsonMode,
      );
      try {
        final response = await dio.post<dynamic>('/chat/completions', data: payload);
        content = _extractContent(response.data);
        break;
      } on DioException catch (e) {
        final status = e.response?.statusCode;
        // 6.6：部分兼容服务不支持 response_format，400 时回退纯提示词 JSON 重试一次。
        if (status == 400 &&
            allowJsonMode &&
            payload.containsKey('response_format') &&
            _mentionsResponseFormat(e)) {
          allowJsonMode = false;
          continue;
        }
        final kind = _classify(e);
        final retryable = _isRetryable(e, kind);
        if (retryable && attempt < maxRetries) {
          attempt++;
          await _sleep(_delayFor(attempt, e));
          continue;
        }
        throw AiJsonException(kind, _describeDio(e, kind),
            statusCode: status);
      } catch (e) {
        if (e is AiJsonException) rethrow;
        throw AiJsonException(AiJsonErrorKind.unknown, 'AI 调用失败：$e');
      }
    }
    if (content.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 返回内容为空');
    }
    return content;
  }

  /// 6.7：流式输出（SSE）。首字节前失败可重试；已收到部分内容后中断不重试，
  /// 由调用方决定是否丢弃残缺结果（避免重复计费与重复输出）。
  Future<String> chatTextStreaming(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    CancelToken? cancelToken,
    void Function(String delta, String full)? onDelta,
  }) async {
    _validateConfig(config);
    final dio = _client(config);
    final firstTokenStopwatch = Stopwatch()..start();
    var firstTokenRecorded = false;
    final payload = buildPayload(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: json,
      thinking: thinking,
    )..['stream'] = true;
    try {
      final response = await AiTiming.measure(
        'upload',
        () => dio.post<ResponseBody>(
          '/chat/completions',
          data: payload,
          options: Options(responseType: ResponseType.stream),
          cancelToken: cancelToken,
        ),
      );
      final stream = response.data?.stream;
      if (stream == null) {
        throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应缺少内容流');
      }
      final content = StringBuffer();
      // SSE 行按字节切分：多字节 UTF-8 字符可能被拆到相邻 chunk，逐行解码避免中文乱码。
      final pending = <int>[];
      var truncated = false;
      void handleLine(String rawLine) {
        final line = rawLine.trim();
        if (!line.startsWith('data:')) return;
        final body = line.substring(5).trim();
        if (body.isEmpty || body == '[DONE]') return;
        try {
          final map = jsonDecode(body) as Map<String, dynamic>;
          final choices = map['choices'];
          if (choices is List && choices.isNotEmpty && choices.first is Map) {
            final choice = choices.first as Map;
            if (choice['finish_reason'] == 'length') truncated = true;
            final delta = choice['delta'];
            if (delta is Map && delta['content'] is String) {
              final piece = delta['content'] as String;
              if (piece.isNotEmpty) {
                if (!firstTokenRecorded) {
                  firstTokenRecorded = true;
                  firstTokenStopwatch.stop();
                  AiTiming.record('firstToken', firstTokenStopwatch.elapsed);
                }
                content.write(piece);
                onDelta?.call(piece, content.toString());
              }
            }
          }
        } catch (_) {
          // 忽略无法解析的心跳/注释行。
        }
      }
      await for (final chunk in stream) {
        pending.addAll(chunk);
        var start = 0;
        for (var i = 0; i < pending.length; i++) {
          if (pending[i] == 0x0A) {
            handleLine(utf8.decode(pending.sublist(start, i), allowMalformed: true));
            start = i + 1;
          }
        }
        if (start > 0) pending.removeRange(0, start);
      }
      if (pending.isNotEmpty) {
        handleLine(utf8.decode(pending, allowMalformed: true));
      }
      if (truncated) {
        throw const AiJsonException(
          AiJsonErrorKind.invalidJson,
          'AI 输出达到最大长度被截断，未返回完整结果',
        );
      }
      final full = content.toString();
      if (full.trim().isEmpty) {
        throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 返回内容为空');
      }
      return full;
    } on DioException catch (e) {
      final kind = _classify(e);
      throw AiJsonException(kind, _describeDio(e, kind),
          statusCode: e.response?.statusCode);
    }
  }

  Future<Map<String, dynamic>> chatJson(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
  }) async {
    final text = await chatText(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: true,
    );
    return parseJsonObject(text);
  }

  /// 6.6：获取可用模型列表（GET {baseUrl}/models）。
  Future<List<String>> fetchModels(AiProviderConfig config) async {
    _validateConfig(config);
    final dio = _client(config);
    var attempt = 0;
    while (true) {
      try {
        final response = await dio.get<dynamic>('/models');
        return parseModelIds(response.data);
      } on DioException catch (e) {
        final kind = _classify(e);
        if (_isRetryable(e, kind) && attempt < maxRetries) {
          attempt++;
          await _sleep(_delayFor(attempt, e));
          continue;
        }
        throw AiJsonException(kind, _describeDio(e, kind),
            statusCode: e.response?.statusCode);
      } catch (e) {
        if (e is AiJsonException) rethrow;
        throw AiJsonException(AiJsonErrorKind.unknown, '获取模型列表失败：$e');
      }
    }
  }

  /// 解析 `/models` 响应：兼容 OpenAI `{data:[{id}]}` 与 Gemini `{models:[{name}]}`。
  static List<String> parseModelIds(dynamic data) {
    dynamic payload = data;
    if (payload is String) {
      try {
        payload = jsonDecode(payload.trim());
      } catch (_) {
        throw const AiJsonException(AiJsonErrorKind.invalidJson, '模型列表响应不是有效 JSON');
      }
    }
    if (payload is! Map) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, '模型列表响应格式异常');
    }
    final ids = <String>[];
    final dataList = payload['data'];
    if (dataList is List) {
      for (final item in dataList) {
        if (item is Map && item['id'] is String) {
          ids.add(item['id'] as String);
        } else if (item is String) {
          ids.add(item);
        }
      }
    }
    final models = payload['models'];
    if (models is List) {
      for (final item in models) {
        if (item is Map) {
          final name = item['name'] ?? item['id'];
          if (name is String && name.isNotEmpty) {
            ids.add(name.startsWith('models/') ? name.substring(7) : name);
          }
        }
      }
    }
    final deduped = <String>[];
    for (final id in ids) {
      if (id.trim().isNotEmpty && !deduped.contains(id)) deduped.add(id);
    }
    if (deduped.isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, '服务商没有返回可用模型');
    }
    return deduped;
  }

  /// 从模型输出中解析 JSON 对象：兼容 ```json 围栏与前后说明文字。
  static Map<String, dynamic> parseJsonObject(String text) {
    final trimmed = text.trim();
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```', multiLine: true)
        .firstMatch(trimmed);
    final candidates = <String>[
      if (fenced != null) fenced.group(1)!.trim(),
      trimmed,
    ];
    final firstBrace = trimmed.indexOf('{');
    final lastBrace = trimmed.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      candidates.add(trimmed.substring(firstBrace, lastBrace + 1));
    }
    for (final candidate in candidates) {
      try {
        final decoded = jsonDecode(candidate);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) {
          return decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      } catch (_) {
        continue;
      }
    }
    throw const AiJsonException(
      AiJsonErrorKind.invalidJson,
      'AI 返回的不是有效 JSON 对象',
    );
  }

  static bool _mentionsResponseFormat(DioException e) {
    final data = e.response?.data;
    final text = data is String ? data : jsonEncode(data ?? '');
    final lower = text.toLowerCase();
    return lower.contains('response_format') ||
        lower.contains('json_object') ||
        lower.contains('json mode') ||
        lower.contains('json_mode');
  }

  static String _extractContent(dynamic data) {
    dynamic payload = data;
    if (payload is String) {
      final trimmed = payload.trim();
      if (trimmed.startsWith('data:')) {
        final buffer = StringBuffer();
        for (final line in const LineSplitter().convert(trimmed)) {
          final l = line.trim();
          if (!l.startsWith('data:')) continue;
          final part = l.substring(5).trim();
          if (part.isEmpty || part == '[DONE]') continue;
          try {
            final map = jsonDecode(part);
            final choices = map['choices'] as List?;
            if (choices == null || choices.isEmpty) continue;
            final delta = choices.first['delta'];
            final message = choices.first['message'];
            final content = delta is Map ? delta['content'] : message?['content'];
            if (content is String) buffer.write(content);
          } catch (_) {
            continue;
          }
        }
        return buffer.toString();
      }
      payload = jsonDecode(trimmed);
    }
    if (payload is! Map) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应格式异常');
    }
    final choices = payload['choices'];
    if (choices is List && choices.isNotEmpty) {
      final choice = choices.first;
      if (choice is Map) {
        if (choice['finish_reason'] == 'length') {
          throw const AiJsonException(
            AiJsonErrorKind.invalidJson,
            'AI 输出达到最大长度被截断，未返回完整结果',
          );
        }
        final message = choice['message'];
        if (message is Map) {
          final content = message['content'];
          if (content is String) return content;
          if (content is List) {
            return content
                .whereType<Map>()
                .map((part) => part['text'])
                .whereType<String>()
                .join();
          }
        }
        final text = choice['text'];
        if (text is String) return text;
      }
    }
    final error = payload['error'];
    if (error is Map && error['message'] is String) {
      throw AiJsonException(AiJsonErrorKind.server, 'AI 返回错误：${error['message']}');
    }
    throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应缺少 choices');
  }

  static AiJsonErrorKind _classify(DioException e) {
    final status = e.response?.statusCode;
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return AiJsonErrorKind.timeout;
    }
    if (status != null) {
      if (status == 401 || status == 403) return AiJsonErrorKind.auth;
      if (status == 429) return AiJsonErrorKind.rateLimited;
      if (status >= 500) return AiJsonErrorKind.server;
      return AiJsonErrorKind.unknown;
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is SocketException ||
        e.type == DioExceptionType.unknown && e.response == null) {
      return AiJsonErrorKind.network;
    }
    return AiJsonErrorKind.unknown;
  }

  /// 6.6：区分安全重试与可能已计费的 POST 超时。
  static bool _isRetryable(DioException e, AiJsonErrorKind kind) {
    if (kind == AiJsonErrorKind.rateLimited ||
        kind == AiJsonErrorKind.server ||
        kind == AiJsonErrorKind.network) {
      return true;
    }
    // 连接超时表示请求尚未送达服务端，重试安全；发送/接收超时可能已产生计费。
    return kind == AiJsonErrorKind.timeout &&
        e.type == DioExceptionType.connectionTimeout;
  }

  Duration _delayFor(int attempt, DioException e) {
    final retryAfter = _parseRetryAfter(e);
    Duration base;
    if (retryAfter != null) {
      base = retryAfter;
    } else {
      final exp = retryDelay * (1 << (attempt - 1).clamp(0, 5));
      // 抖动 0.75x ~ 1.25x，避免多设备同时重试造成新的尖峰。
      final factor = 0.75 + _random.nextDouble() * 0.5;
      base = Duration(microseconds: (exp.inMicroseconds * factor).round());
    }
    return base;
  }

  Duration? _parseRetryAfter(DioException e) {
    final headers = e.response?.headers;
    if (headers == null) return null;
    final raw = headers.value('retry-after')?.trim();
    if (raw == null || raw.isEmpty) return null;
    final seconds = int.tryParse(raw);
    if (seconds != null) {
      return Duration(seconds: seconds.clamp(0, 120));
    }
    try {
      final date = HttpDate.parse(raw);
      final diff = date.difference(_now());
      if (diff.isNegative) return Duration.zero;
      return diff > const Duration(seconds: 120)
          ? const Duration(seconds: 120)
          : diff;
    } catch (_) {
      return null;
    }
  }

  static String _describeDio(DioException e, AiJsonErrorKind kind) {
    final status = e.response?.statusCode;
    switch (kind) {
      case AiJsonErrorKind.auth:
        return 'AI 鉴权失败（$status）：API Key 无效或已过期';
      case AiJsonErrorKind.rateLimited:
        return 'AI 请求被限流（429），请稍后再试';
      case AiJsonErrorKind.timeout:
        return e.type == DioExceptionType.receiveTimeout ||
                e.type == DioExceptionType.sendTimeout
            ? 'AI 请求已发送但等待响应超时，为避免重复计费未自动重试'
            : 'AI 连接超时，请检查网络后重试';
      case AiJsonErrorKind.network:
        return '无法连接 AI 服务，请检查网络';
      case AiJsonErrorKind.server:
        return 'AI 服务暂时不可用（${status ?? '5xx'}），请稍后重试';
      default:
        return 'AI 请求失败（${status ?? e.type.name}）${e.message ?? ''}';
    }
  }
}
