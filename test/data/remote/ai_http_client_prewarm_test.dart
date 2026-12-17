import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_http_client.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

void main() {
  test('prewarm 建立的连接会被后续 Dio 请求复用同一连接池', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(server.close);
    final ports = <int>[];
    final methods = <String>[];
    server.listen((request) async {
      ports.add(request.connectionInfo!.remotePort);
      methods.add(request.method);
      await request.drain<void>();
      request.response.statusCode = 200;
      request.response.headers.contentLength = 0;
      await request.response.close();
    });

    final client = AiHttpClient();
    addTearDown(client.clear);
    final config = AiProviderConfig(
      id: 'local',
      displayName: 'local',
      baseUrl: 'http://127.0.0.1:${server.port}',
      model: 'test-model',
      apiKey: '',
    );

    await client.prewarm(config);
    final dio = client.dioFor(
      config,
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
    );
    final response = await dio.get<Object?>('/');

    expect(response.statusCode, 200);
    expect(methods, ['HEAD', 'GET']);
    expect(ports.length, 2);
    expect(ports[0], ports[1]);
  });

  test('prewarm 对不可达地址不抛出、不阻断后续请求', () async {
    final client = AiHttpClient();
    addTearDown(client.clear);
    final config = const AiProviderConfig(
      id: 'local',
      displayName: 'local',
      baseUrl: 'http://127.0.0.1:1',
      model: 'test-model',
      apiKey: '',
    );

    await expectLater(client.prewarm(config), completes);
  });
}
