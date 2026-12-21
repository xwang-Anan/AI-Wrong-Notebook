import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

QuestionRecord _question(String text) {
  return QuestionRecord(
    id: 'q-stage-jb',
    imagePath: '/tmp/unused.jpg',
    subject: Subject.math,
    grade: 4,
    semester: '上学期',
    extractedQuestionText: text,
    normalizedQuestionText: text,
    contentFormat: QuestionContentFormat.plain,
    tags: const <String>[],
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    lastReviewedAt: null,
    reviewCount: 0,
    isFavorite: false,
    contentStatus: ContentStatus.ready,
    masteryLevel: MasteryLevel.newQuestion,
    analysisResult: const AnalysisResult(
      subject: Subject.math,
      finalAnswer: '见解析',
      finalAnswerDerivation: '按数量关系逐步计算。',
      steps: <String>['先找数量关系，再计算。'],
      aiTags: <String>['分数运算'],
      knowledgePoints: <String>['分数乘法'],
      mistakeReason: '运算形态容易看错。',
      studyAdvice: '先判断运算类型再计算。',
    ),
  );
}

String _responseWith(Map<String, dynamic> inner) {
  return jsonEncode(<String, dynamic>{
    'choices': [
      <String, dynamic>{
        'message': <String, dynamic>{'content': jsonEncode(inner)},
      },
    ],
  });
}

class _QueuedServer {
  _QueuedServer(this._server);

  final HttpServer _server;
  final List<String> requests = <String>[];
  int _next = 0;

  String get baseUrl => 'http://127.0.0.1:${_server.port}/v1';

  static Future<_QueuedServer> start(List<String> responses) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final holder = _QueuedServer(server);
    server.listen((request) async {
      if (request.method == 'HEAD') {
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
        return;
      }
      final body = await utf8.decoder.bind(request).join();
      holder.requests.add(body);
      final index = holder._next.clamp(0, responses.length - 1);
      if (holder._next < responses.length) holder._next++;
      request.response.headers.contentType = ContentType.json;
      request.response.write(responses[index]);
      await request.response.close();
    });
    return holder;
  }

  Future<void> close() => _server.close(force: true);
}

Future<AiAnalysisService> _serviceFor(
  _QueuedServer server, {
  bool deepSeek = false,
}) async {
  final settings = InMemorySettingsRepository();
  await settings.saveAiProviderConfig(
    AiProviderConfig(
      id: deepSeek ? 'deepseek' : 'local',
      displayName: 'Local',
      baseUrl: server.baseUrl,
      model: 'gpt-5.5',
      apiKey: 'test-key',
    ),
  );
  return AiAnalysisService(settingsRepository: settings);
}

Map<String, dynamic> _bodyAsJson(String requestBody) =>
    jsonDecode(requestBody) as Map<String, dynamic>;

void main() {
  test('J10 分数乘法不再强制选择题并携带分支规则与 plan', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': <String, dynamic>{
          'anchor': '分数运算',
          'items': <dynamic>[
            <String, dynamic>{'difficulty': '简单', 'typeForm': '分数乘法'},
          ],
        },
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '简单',
            'question': '3/4×8/9',
            'answer': '2/3',
            'explanation': '分子分母分别约分后相乘。',
          },
        ],
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('32/45×15/28'),
      );
      expect(exercises, hasLength(1));
      expect(exercises.single.options, isNull);
      expect(exercises.single.answer, '2/3');
      expect(exercises.single.plan, isNotNull);
      expect(
        exercises.single.generationLevel,
        ExerciseGenerationLevel.strict,
      );
      expect(server.requests, hasLength(1));
      final request = _bodyAsJson(server.requests.single);
      final messages = (request['messages'] as List)
          .map((dynamic message) => jsonEncode(message))
          .join('\n');
      expect(messages, contains('纯计算'));
      expect(messages, contains('运算形态必须与原题一致'));
      expect(messages, contains('分数'));
      expect(messages, contains('1-3 道'));
      expect(messages, contains('禁止返回空数组'));
      expect(request['temperature'], 0.15);
    } finally {
      await server.close();
    }
  });

  test('J10 低档题型漂移被拦截，升档重试带失败原因', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '简单',
            'question': '28÷7',
            'answer': '4',
            'explanation': '普通整数除法。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '简单',
            'question': '35÷15/7',
            'answer': '49/3',
            'explanation': '除以分数等于乘其倒数。',
          },
        ],
      }),
    ]);
    final service = await _serviceFor(server, deepSeek: true);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('28÷7/10'),
      );
      expect(exercises, hasLength(1));
      expect(exercises.single.question, '35÷15/7');
      expect(server.requests, hasLength(2));
      final second = _bodyAsJson(server.requests[1]);
      final messages = (second['messages'] as List)
          .map((dynamic message) => jsonEncode(message))
          .join('\n');
      expect(messages, contains('上一轮失败原因与修正要求'));
      expect(messages, contains('运算形态漂移'));
      expect(second['reasoning_effort'], 'high');
    } finally {
      await server.close();
    }
  });

  test('J10 空数组不交白卷：high 重试带纠正要求', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
      _responseWith(<String, dynamic>{
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '简单',
            'question': '7/8×4/5',
            'answer': '7/10',
            'explanation': '分数乘法。',
          },
        ],
      }),
    ]);
    final service = await _serviceFor(server, deepSeek: true);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('52/35×77/78'),
      );
      expect(exercises, hasLength(1));
      expect(server.requests, hasLength(2));
      final second = _bodyAsJson(server.requests[1]);
      final messages = (second['messages'] as List)
          .map((dynamic message) => jsonEncode(message))
          .join('\n');
      expect(messages, contains('上一轮失败原因与修正要求'));
      expect(messages, contains('禁止空数组'));
    } finally {
      await server.close();
    }
  });

  test('J11 应用/几何/阅读一轮语义验证，失败题单题修复后只复查原失败项',
      () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小华买了4支铅笔，每支5元，一共多少元？',
            'answer': '20元',
            'explanation': '4×5=20元。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'results': <dynamic>[
          <String, dynamic>{
            'index': 0,
            'pass': false,
            'failedCriteria': <String>['问法歧义'],
            'evidence': '缺少单位',
            'repairHint': '补充单位',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小华买了4支铅笔，每支5元，一共要付多少元？',
            'answer': '20元',
            'explanation': '4×5=20元。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'pass': true,
        'failedCriteria': <dynamic>[],
        'evidence': '问法明确且带单位',
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('小明买了3支水笔，每支水笔6元，一共多少元？'),
      );
      expect(exercises, hasLength(1));
      expect(
        exercises.single.verification?['status'],
        'repaired_verified',
      );
      expect(server.requests, hasLength(4));
      final repairRequest = _bodyAsJson(server.requests[2]);
      expect(jsonEncode(repairRequest), contains('问法歧义'));
      final recheckRequest = _bodyAsJson(server.requests[3]);
      final recheckMessages = (recheckRequest['messages'] as List)
          .map((dynamic message) => jsonEncode(message))
          .join('\n');
      expect(recheckMessages, contains('只复查这些原失败项'));
      expect(recheckMessages, contains('问法歧义'));
    } finally {
      await server.close();
    }
  });

  test('J11 生成/降级全失败时原题重练，不计新掌握', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('32/45×15/28'),
      );
      expect(exercises, hasLength(1));
      expect(
        exercises.single.generationLevel,
        ExerciseGenerationLevel.originalRetry,
      );
      expect(exercises.single.question, '32/45×15/28');
      expect(exercises.single.generationLevel!.countsAsNewMastery, isFalse);
    } finally {
      await server.close();
    }
  });

  test('J11 开放/作文题在校验前拒绝，不调用模型', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
    ]);
    final service = await _serviceFor(server);
    try {
      await expectLater(
        service.generateExercisesForQuestion(
          _question('请设计一个实验，并写一篇不少于 500 字的作文。'),
        ),
        throwsA(
          isA<AiAnalysisException>().having(
            (error) => error.message,
            'message',
            contains('开放'),
          ),
        ),
      );
      expect(server.requests, isEmpty);
    } finally {
      await server.close();
    }
  });
}
