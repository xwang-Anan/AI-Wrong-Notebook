import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

typedef MockAiResponder = FutureOr<ResponseBody> Function(RequestOptions options);

/// 可编程的假 AI 服务端（Dio HttpClientAdapter），用于离线集成测试。
/// 不依赖真实网络与 API Key，可注入超时、限流、畸形 JSON 等场景。
class MockAiServer implements HttpClientAdapter {
  MockAiServer(this._responder);

  MockAiResponder _responder;
  final List<RequestOptions> requests = [];

  void respond(MockAiResponder responder) => _responder = responder;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    requests.add(options);
    return _responder(options);
  }

  @override
  void close({bool force = false}) {}

  /// 成功返回 chat/completions 的 JSON 文本。
  static ResponseBody completion(String content, {int status = 200}) {
    return ResponseBody.fromString(
      jsonEncode({
        'choices': [
          {
            'message': {'role': 'assistant', 'content': content},
          }
        ],
      }),
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  static ResponseBody raw(String body, {int status = 200}) {
    return ResponseBody.fromString(
      body,
      status,
      headers: {
        Headers.contentTypeHeader: ['application/json; charset=utf-8'],
      },
    );
  }

  static ResponseBody error(int status, String message) {
    return raw(jsonEncode({'error': {'message': message}}), status: status);
  }
}

Dio dioWith(MockAiServer server) {
  final dio = Dio();
  dio.httpClientAdapter = server;
  return dio;
}
