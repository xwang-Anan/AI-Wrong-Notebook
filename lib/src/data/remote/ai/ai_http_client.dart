import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

/// 6.7：集中复用 Dio 连接池，避免每次 AI 调用都新建客户端导致重复握手。
///
/// 同一 (baseUrl, apiKey) 组合共享一个 Dio 实例（连接复用 / keep-alive），
/// 另有 [prewarm] 在真正发请求前先建立 TCP 连接。
class AiHttpClient {
  AiHttpClient();

  static final AiHttpClient shared = AiHttpClient();

  final Map<String, Dio> _pool = <String, Dio>{};
  final Map<String, HttpClient> _httpClients = <String, HttpClient>{};
  final Map<String, Future<void>> _warmups = <String, Future<void>>{};

  HttpClient _httpClientFor(String key) {
    return _httpClients.putIfAbsent(key, () => HttpClient());
  }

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
    // 让 Dio 与 prewarm 复用同一个 HttpClient，预热建立的连接才能真正回到
    // 后续请求使用的连接池，而不是只热了一次 DNS/握手。
    final httpClient = _httpClientFor(key);
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => httpClient,
    );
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
    final future = _doPrewarm(key, baseUrl, timeout);
    _warmups[key] = future;
    try {
      await future;
    } finally {
      _warmups.remove(key);
    }
  }

  Future<void> _doPrewarm(String key, String baseUrl, Duration timeout) async {
    try {
      final uri = Uri.tryParse(baseUrl);
      if (uri == null ||
          uri.host.isEmpty ||
          (uri.scheme != 'http' && uri.scheme != 'https')) {
        return;
      }
      // 向服务域发一个不带计费内容的 HEAD 请求并读完响应，使底层 socket
      // 以 keep-alive 状态回到共享 HttpClient 的连接池中供后续 Dio 请求复用。
      final client = _httpClientFor(key);
      final request = await client.openUrl('HEAD', uri).timeout(timeout);
      request.headers.set(HttpHeaders.connectionHeader, 'keep-alive');
      final response = await request.close().timeout(timeout);
      await response.drain<void>().timeout(timeout);
    } catch (_) {
      // 预热失败不影响正常请求，后续请求会自行建立连接并给出真实错误。
    }
  }

  void clear() {
    for (final dio in _pool.values) {
      dio.close(force: true);
    }
    for (final client in _httpClients.values) {
      client.close(force: true);
    }
    _pool.clear();
    _httpClients.clear();
    _warmups.clear();
  }
}
