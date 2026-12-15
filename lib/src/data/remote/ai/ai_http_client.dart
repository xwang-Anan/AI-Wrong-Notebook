import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

/// 6.7：集中复用 Dio 连接池，避免每次 AI 调用都新建客户端导致重复握手。
///
/// 同一 (baseUrl, apiKey) 组合共享一个 Dio 实例（连接复用 / keep-alive），
/// 另有 [prewarm] 在真正发请求前先建立 TCP 连接。
class AiHttpClient {
  AiHttpClient();

  static final AiHttpClient shared = AiHttpClient();

  final Map<String, Dio> _pool = <String, Dio>{};
  final Map<String, Future<void>> _warmups = <String, Future<void>>{};

  Dio dioFor(
    AiProviderConfig config, {
    required Duration connectTimeout,
    required Duration receiveTimeout,
    Duration? sendTimeout,
  }) {
    final baseUrl = config.apiBaseUrl;
    final key = '$baseUrl|${config.apiKey}';
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (config.apiKey.trim().isNotEmpty)
        'Authorization': 'Bearer ${config.apiKey.trim()}',
    };
    final existing = _pool[key];
    if (existing != null) {
      existing.options = existing.options.copyWith(
        baseUrl: baseUrl,
        headers: headers,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        sendTimeout: sendTimeout,
      );
      return existing;
    }
    final dio = Dio(BaseOptions(
      baseUrl: baseUrl,
      headers: headers,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
      sendTimeout: sendTimeout,
    ));
    _pool[key] = dio;
    return dio;
  }

  /// 预热到 AI 服务域的 TCP 连接：只做握手，不发送任何可能计费的请求。
  Future<void> prewarm(
    AiProviderConfig config, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final baseUrl = config.apiBaseUrl;
    final key = '$baseUrl|${config.apiKey}';
    final inflight = _warmups[key];
    if (inflight != null) return inflight;
    final future = _doPrewarm(baseUrl, timeout);
    _warmups[key] = future;
    try {
      await future;
    } finally {
      _warmups.remove(key);
    }
  }

  Future<void> _doPrewarm(String baseUrl, Duration timeout) async {
    try {
      final uri = Uri.tryParse(baseUrl);
      if (uri == null || uri.host.isEmpty) return;
      final port = uri.hasPort ? uri.port : (uri.scheme == 'https' ? 443 : 80);
      final socket = await Socket.connect(uri.host, port, timeout: timeout);
      socket.destroy();
    } catch (_) {
      // 预热失败不影响正常请求，后续请求会自行建立连接并给出真实错误。
    }
  }

  void clear() {
    for (final dio in _pool.values) {
      dio.close(force: true);
    }
    _pool.clear();
    _warmups.clear();
  }
}
