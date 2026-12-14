import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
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
class AiJsonClient {
  AiJsonClient({
    required this.settingsRepository,
    Dio? dio,
    this.maxRetries = 2,
    this.retryDelay = const Duration(milliseconds: 800),
  }) : _dioOverride = dio;

  final SettingsRepository settingsRepository;
  final Dio? _dioOverride;
  final int maxRetries;
  final Duration retryDelay;

  static const connectTimeout = Duration(seconds: 30);
  static const receiveTimeout = Duration(seconds: 180);

  Dio _client(AiProviderConfig config) {
    final baseUrl = config.effectiveBaseUrl;
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (config.apiKey.isNotEmpty) 'Authorization': 'Bearer ${config.apiKey}',
    };
    final override = _dioOverride;
    if (override != null) {
      override.options = override.options.copyWith(
        baseUrl: baseUrl,
        headers: headers,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
      );
      return override;
    }
    return Dio(BaseOptions(
      baseUrl: baseUrl,
      headers: headers,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
    ));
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
    if (json && !_isDeepSeek(config)) {
      payload['response_format'] = {'type': 'json_object'};
    }
    return payload;
  }

  Future<String> chatText(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
  }) async {
    if (config.baseUrl.trim().isEmpty || config.model.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.config, '请先配置 AI 服务商与模型');
    }
    final dio = _client(config);
    final payload = buildPayload(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: json,
      thinking: thinking,
    );

    final path = _chatPath(config.effectiveBaseUrl);
    late String content;
    var attempt = 0;
    while (true) {
      try {
        final response = await dio.post<dynamic>(path, data: payload);
        content = _extractContent(response.data);
        break;
      } on DioException catch (e) {
        final kind = _classify(e);
        final retryable = kind == AiJsonErrorKind.rateLimited ||
            kind == AiJsonErrorKind.timeout ||
            kind == AiJsonErrorKind.network ||
            kind == AiJsonErrorKind.server;
        if (retryable && attempt < maxRetries) {
          attempt++;
          await Future<void>.delayed(retryDelay * attempt);
          continue;
        }
        throw AiJsonException(kind, _describeDio(e, kind),
            statusCode: e.response?.statusCode);
      } catch (e) {
        throw AiJsonException(AiJsonErrorKind.unknown, 'AI 调用失败：$e');
      }
    }
    if (content.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 返回内容为空');
    }
    return content;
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

  static String _chatPath(String baseUrl) {
    // Gemini 兼容层使用不同路径需要由调用方处理；这里统一走 OpenAI 兼容接口。
    return '/chat/completions';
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

  static String _describeDio(DioException e, AiJsonErrorKind kind) {
    final status = e.response?.statusCode;
    switch (kind) {
      case AiJsonErrorKind.auth:
        return 'AI 鉴权失败（$status）：API Key 无效或已过期';
      case AiJsonErrorKind.rateLimited:
        return 'AI 请求被限流（429），请稍后再试';
      case AiJsonErrorKind.timeout:
        return 'AI 请求超时，请检查网络后重试';
      case AiJsonErrorKind.network:
        return '无法连接 AI 服务，请检查网络';
      case AiJsonErrorKind.server:
        return 'AI 服务暂时不可用（${status ?? '5xx'}），请稍后重试';
      default:
        return 'AI 请求失败（${status ?? e.type.name}）${e.message ?? ''}';
    }
  }
}
