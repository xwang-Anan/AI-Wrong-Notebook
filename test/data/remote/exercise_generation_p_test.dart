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

QuestionRecord _question(String text, {String finalAnswer = '见解析'}) {
  return QuestionRecord(
    id: 'q-p',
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
    analysisResult: AnalysisResult(
      subject: Subject.math,
      finalAnswer: finalAnswer,
      finalAnswerDerivation: '按数量关系逐步计算。',
      steps: const <String>['先找数量关系，再计算。'],
      aiTags: const <String>['应用题'],
      knowledgePoints: const <String>['分数乘法'],
      mistakeReason: '运算形态容易看错。',
      studyAdvice: '先判断运算类型再计算。',
    ),
  );
}

Map<String, dynamic> _plan() => <String, dynamic>{
      'anchor': '分数运算',
      'items': <dynamic>[
        <String, dynamic>{
          'difficulty': '简单',
          'variation': '只换数字',
          'difficultyBasis': '保持同级',
          'answerForm': '最简分数',
          'distractorMisconceptions': <String>['直接相加', '漏约分', '倒数写反'],
        },
      ],
    };

Map<String, dynamic> _validExercise({String q = '35÷15/7=（ ）'}) =>
    <String, dynamic>{
      'difficulty': '简单',
      'question': q,
      'options': <String>[
        'A. 49/3',
        'B. 49/30',
        'C. 49/31',
        'D. 49/32',
      ],
      'answer': 'A',
      'explanation': '除以分数等于乘其倒数。',
    };

String _responseWith(Object inner) => jsonEncode(<String, dynamic>{
      'choices': <dynamic>[
        <String, dynamic>{
          'message': <String, dynamic>{'content': jsonEncode(inner)},
        },
      ],
    });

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

String _messagesOf(Map<String, dynamic> body) => (body['messages'] as List)
    .map((dynamic message) => jsonEncode(message))
    .join('\n');

void main() {
  test('P4/P6 单题对象、字符串数组与窄输入（不注入完整解析答案）', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': _validExercise(),
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('28÷7/10', finalAnswer: 'SECRET_FINAL_ANSWER'),
      );
      expect(exercises, hasLength(1));
      expect(exercises.single.options, hasLength(4));
      expect(exercises.single.answer, 'A');
      final body = _bodyAsJson(server.requests.single);
      final messages = _messagesOf(body);
      expect(messages, contains('四选项 A-D 选择题'));
      // T3：锁旧概括句已删除，逐字干扰项段原文必须出现在提示词中。
      expect(messages, contains(kDistractorPromptVerbatim));
      expect(messages, contains('三个干扰项必须分别对应一个具体的命名误解'));
      expect(messages, contains('解析须逐个点名每个干扰项错在哪一步'));
      expect(messages, contains('distractorMisconceptions'));
      expect(messages, isNot(contains('SECRET_FINAL_ANSWER')));
      expect(messages, contains('28÷7/10'));
    } finally {
      await server.close();
    }
  });

  test('P4 字符串化题目数组两次解码可恢复', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'exercises': jsonEncode(<dynamic>[_validExercise()]),
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('28÷7/10'),
      );
      expect(exercises, hasLength(1));
      expect(exercises.single.question, '35÷15/7=（ ）');
    } finally {
      await server.close();
    }
  });

  test('P4 缺失题目列表区分格式错误并允许升档重试', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{'foo': 1}),
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': <dynamic>[_validExercise()],
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('28÷7/10'),
      );
      expect(exercises, hasLength(1));
      expect(server.requests, hasLength(2));
      final second = _messagesOf(_bodyAsJson(server.requests[1]));
      expect(second, contains('上一轮失败原因与修正要求'));
      // T10 细化了失败原因文案：保留顶层键与长度作为诊断证据。
      expect(second, contains('缺少题目列表字段（顶层键：foo，响应长度：9）'));
    } finally {
      await server.close();
    }
  });

  test('T10 题目列表对象缺少题目内容时给出明确失败原因', () async {
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'generatedExercises': <String, dynamic>{'foo': 1}
      }),
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': <dynamic>[_validExercise()],
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('28÷7/10'),
      );
      expect(exercises, hasLength(1));
      expect(server.requests, hasLength(2));
      final second = _messagesOf(_bodyAsJson(server.requests[1]));
      expect(second, contains('题目列表字段是对象但缺少题目内容'));
    } finally {
      await server.close();
    }
  });

  test('P7 降级批次也走语义验证、单题修复并标记未验证不阻塞', () async {
    final appQuestion = _question('小明买了4支铅笔，每支5元，一共要付多少元？');
    Map<String, dynamic> appExercise() => <String, dynamic>{
          'difficulty': '同级',
          'question': '小华买了4支铅笔，每支5元，一共要付多少元？',
          'options': <String>['A. 16元', 'B. 20元', 'C. 24元', 'D. 9元'],
          'answer': 'B',
          'explanation': '4×5=20元。',
        };
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': <dynamic>[appExercise()],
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
        'plan': _plan(),
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小华买了4支铅笔，每支5元，一共要付多少元？',
            'options': <String>['A. 16元', 'B. 20元', 'C. 24元', 'D. 9元'],
            'answer': 'B',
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
      final exercises = await service.generateExercisesForQuestion(appQuestion);
      expect(exercises, hasLength(1));
      expect(
          exercises.single.generationLevel, ExerciseGenerationLevel.degraded);
      expect(exercises.single.verification?['status'], 'repaired_verified');
      expect(exercises.single.generationLevel!.masteryWeight, 0.5);
      expect(server.requests, hasLength(5));
      final degradedRequest = _messagesOf(_bodyAsJson(server.requests[1]));
      expect(degradedRequest, contains('降级宽容生成'));
      final repairRequest = _messagesOf(_bodyAsJson(server.requests[3]));
      expect(repairRequest, contains('问法歧义'));
    } finally {
      await server.close();
    }
  });

  test('P7 语义验证超时/失败不阻塞并记录 unverified', () async {
    final appQuestion = _question('小明买了4支铅笔，每支5元，一共要付多少元？');
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小华买了4支铅笔，每支5元，一共要付多少元？',
            'options': <String>['A. 16元', 'B. 20元', 'C. 24元', 'D. 9元'],
            'answer': 'B',
            'explanation': '4×5=20元。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{'unexpected': true}),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(appQuestion);
      expect(exercises, hasLength(1));
      expect(exercises.single.verification?['status'], 'unverified');
      expect(exercises.single.generationLevel, ExerciseGenerationLevel.strict);
      expect(server.requests, hasLength(2));
    } finally {
      await server.close();
    }
  });

  test('T6 语义验证先独立作答，payload 不含生成答案与解析', () async {
    final appQuestion = _question('小明买了4支铅笔，每支5元，一共要付多少元？');
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': _plan(),
        'generatedExercises': <dynamic>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小华买了4支铅笔，每支5元，一共要付多少元？',
            'options': <String>['A. 16元', 'B. 20元', 'C. 24元', 'D. 9元'],
            'answer': 'B',
            'explanation': '4×5=20元。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'results': <dynamic>[
          <String, dynamic>{
            'index': 0,
            'pass': true,
            'solvedAnswer': 'B',
            'failedCriteria': <dynamic>[],
            'evidence': '独立求解为 20 元',
            'repairHint': '',
          },
        ],
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(appQuestion);
      expect(exercises, hasLength(1));
      expect(exercises.single.verification?['status'], 'passed');
      expect(server.requests, hasLength(2));
      final verifyMessages = _messagesOf(_bodyAsJson(server.requests[1]));
      expect(verifyMessages, contains('solvedAnswer'));
      expect(verifyMessages, contains('payload 不含生成答案与解析'));
      expect(verifyMessages, isNot(contains('"answer":')));
      expect(verifyMessages, isNot(contains('"explanation":')));
    } finally {
      await server.close();
    }
  });

  Map<String, dynamic> appExercise(
    String question, {
    String answer = 'B',
    List<String>? options,
    String explanation = '4×5=20元。',
  }) =>
      <String, dynamic>{
        'difficulty': '同级',
        'question': question,
        'options': options ?? <String>['A. 16元', 'B. 20元', 'C. 24元', 'D. 9元'],
        'answer': answer,
        'explanation': explanation,
      };

  Map<String, dynamic> appPlan(int count) => <String, dynamic>{
        'anchor': '应用题数量关系',
        'items': <dynamic>[
          for (var i = 0; i < count; i++)
            <String, dynamic>{
              'difficulty': '同级',
              'variation': '更换情境与数字${i + 1}',
              'difficultyBasis': '保持同级',
              'answerForm': '金额',
              'distractorMisconceptions': <String>['漏乘数量', '算错单价', '看错总数'],
            },
        ],
      };

  test('U7 语义修复只重试失败的那道题，通过题不重发', () async {
    const passed = '小华买了4支铅笔，每支5元，一共要付多少元？';
    const failed = '小丽买了3支钢笔，每支6元，一共要付多少元？';
    const failedOptions = <String>['A. 12元', 'B. 18元', 'C. 24元', 'D. 9元'];
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': appPlan(2),
        'generatedExercises': <dynamic>[
          appExercise(passed),
          appExercise(
            failed,
            options: failedOptions,
            explanation: '3×6=18元。',
          ),
        ],
      }),
      _responseWith(<String, dynamic>{
        'results': <dynamic>[
          <String, dynamic>{
            'index': 0,
            'pass': true,
            'solvedAnswer': 'B',
            'failedCriteria': <dynamic>[],
            'evidence': '正确',
            'repairHint': '',
          },
          <String, dynamic>{
            'index': 1,
            'pass': false,
            'failedCriteria': <String>['问法歧义'],
            'evidence': '缺少单位',
            'repairHint': '补单位',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'plan': appPlan(1),
        'generatedExercises': <dynamic>[
          appExercise(
            failed,
            options: failedOptions,
            explanation: '3×6=18元。',
          ),
        ],
      }),
      _responseWith(<String, dynamic>{
        'pass': true,
        'failedCriteria': <dynamic>[],
        'evidence': '问法已明确',
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('小明买了3支水笔，每支水笔6元，一共多少元？'),
      );
      expect(exercises, hasLength(2));
      expect(server.requests, hasLength(4));
      final repairMessages = _messagesOf(_bodyAsJson(server.requests[2]));
      expect(repairMessages, contains(failed));
      expect(repairMessages, isNot(contains(passed)));
    } finally {
      await server.close();
    }
  });

  test('U7 代码门与语义双重失败时只修一次（跨档不重置）', () async {
    const passed = '小华买了4支铅笔，每支5元，一共要付多少元？';
    const invalid = '小丽买了4支钢笔，每支5元，一共要付多少元？';
    const repairedQuestion = '小刚买了4支铅笔，每支5元，一共要付多少元？';
    final server = await _QueuedServer.start(<String>[
      _responseWith(<String, dynamic>{
        'plan': appPlan(2),
        'generatedExercises': <dynamic>[
          appExercise(passed),
          <String, dynamic>{
            'difficulty': '同级',
            'question': invalid,
            'options': <String>['A. 16元', 'B. 20元'],
            'answer': 'B',
            'explanation': '3×6=18元。',
          },
        ],
      }),
      _responseWith(<String, dynamic>{
        'plan': appPlan(1),
        'generatedExercises': <dynamic>[appExercise(repairedQuestion)],
      }),
      _responseWith(<String, dynamic>{
        'results': <dynamic>[
          <String, dynamic>{
            'index': 0,
            'pass': true,
            'solvedAnswer': 'B',
            'failedCriteria': <dynamic>[],
            'evidence': '正确',
            'repairHint': '',
          },
          <String, dynamic>{
            'index': 1,
            'pass': false,
            'failedCriteria': <String>['难度'],
            'evidence': '仍不合格',
            'repairHint': '继续修改',
          },
        ],
      }),
    ]);
    final service = await _serviceFor(server);
    try {
      final exercises = await service.generateExercisesForQuestion(
        _question('小明买了3支水笔，每支水笔6元，一共多少元？'),
      );
      expect(exercises, hasLength(1));
      expect(exercises.single.question, passed);
      expect(exercises.single.verification?['repairFailures'], isNotEmpty);
      expect(server.requests, hasLength(3));
      final repairRequests = server.requests
          .map(_bodyAsJson)
          .map(_messagesOf)
          .where((messages) => messages.contains('只修复下面这一道不合格的举一反三题'))
          .toList();
      expect(repairRequests, hasLength(1));
    } finally {
      await server.close();
    }
  });
}
