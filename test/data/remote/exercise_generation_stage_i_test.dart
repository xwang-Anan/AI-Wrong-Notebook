import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

QuestionRecord _question({int? grade = 8, String? semester = '上学期'}) {
  return QuestionRecord(
    id: 'q-stage-i',
    imagePath: '/tmp/unused.jpg',
    subject: Subject.math,
    grade: grade,
    semester: semester,
    extractedQuestionText: r'已知 \(x^2+1=5\)，求 \(x\) 的值。',
    normalizedQuestionText: r'已知 \(x^2+1=5\)，求 \(x\) 的值。',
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
      finalAnswer: r'\(x=\pm2\)',
      finalAnswerDerivation: '两边同时减去 1，再开平方。',
      steps: <String>[r'两边同时减去 1，得到 \(x^2=4\)。'],
      aiTags: <String>['平方方程'],
      knowledgePoints: <String>['开平方'],
      mistakeReason: '容易漏掉负根。',
      studyAdvice: '开平方时注意正负两个结果。',
    ),
  );
}

Map<String, dynamic> _exercise({
  required String id,
  required String side,
  required String difficulty,
}) {
  return <String, dynamic>{
    'id': id,
    'difficulty': difficulty,
    'question':
        '如图，在边长为 \\($side\\) 的正方形 \\(ABCD\\) 中，点 \\(E\\) 是 \\(BC\\) 的中点，点 \\(F\\) 在 \\(DC\\) 上，且 \\(F\\) 在线段 \\(AE\\) 的垂直平分线上。求 \\(DF\\) 的长。',
    'options': [
      r'A. \(\frac{1}{2}\)',
      r'B. \(1\)',
      r'C. \(\frac{3}{2}\)',
      r'D. \(2\)',
    ],
    'answer': 'A',
    'explanation': '利用垂直平分线上的点到线段两端距离相等列方程求解。',
    'diagramData': <String, dynamic>{
      'elements': [
        <String, dynamic>{
          'type': 'polygon',
          'points': [
            [0.2, 0.2],
            [0.2, 0.8],
            [0.8, 0.8],
            [0.8, 0.2],
          ],
        },
      ],
    },
  };
}

Map<String, dynamic> _algebraExercise({
  required String id,
  required int value,
}) {
  final root = value == 9 ? '3' : '4';
  return <String, dynamic>{
    'id': id,
    'difficulty': '简单',
    'question': '已知 \\(x^2=$value\\)，求 \\(x\\) 的值。',
    'options': [
      'A. \\(x=$root\\)',
      'B. \\(x=-$root\\)',
      'C. \\(x=\\pm $root\\)',
      'D. \\(x=$value\\)',
    ],
    'answer': 'C',
    'explanation': '平方等于 $value 的数有 $root 和 -$root，所以 \\(x=\\pm$root\\)。',
  };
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

Future<HttpServer> _startServer(List<String> requests, String responseBody) {
  return HttpServer.bind(InternetAddress.loopbackIPv4, 0).then((server) {
    server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (request.method != 'HEAD') requests.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write(responseBody);
      await request.response.close();
    });
    return server;
  });
}

void main() {
  test('stage I exercise prompt uses rewritten system and user contract',
      () async {
    final requests = <String>[];
    final response = _responseWith(<String, dynamic>{
      'plan': <String, dynamic>{
        'anchor': '平方根',
        'items': <Map<String, dynamic>>[
          <String, dynamic>{
            'difficulty': '简单',
            'variation': '只换数值',
            'difficultyBasis': '保持同级',
            'answerForm': '唯一答案',
            'distractorMisconceptions': <String>['漏负根', '算错平方', '符号写反'],
          },
        ],
      },
      'generatedExercises': [
        _algebraExercise(id: 'n1', value: 9),
      ],
    });
    final server = await _startServer(requests, response);
    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'gpt-5.5',
        apiKey: 'test-key',
      ),
    );
    final service = AiAnalysisService(settingsRepository: settings);
    try {
      final exercises =
          await service.generateExercisesForQuestion(_question());
      expect(exercises, hasLength(1));
      expect(exercises.single.questionId, 'q-stage-i');
      expect(requests, hasLength(1));
      final prompt = requests.single;
      expect(prompt, contains('科目：数学'));
      expect(prompt, contains('年级：8年级 上学期'));
      expect(prompt, contains('【学生档案】年级：8年级 上学期'));
      expect(prompt, contains('变式方式必须互不相同'));
      expect(prompt, contains('题干质量要求'));
      expect(prompt, contains('输出前静默自检'));
      expect(prompt, contains('至少一道题针对原题错因设计'));
      expect(prompt, contains('题干自包含'));
      expect(prompt, contains('四选项 A-D 选择题'));
      expect(prompt, contains('plan'));
      expect(prompt, contains('干扰项对应的具体误解'));
      expect(prompt, isNot(contains('优先覆盖简单、同级、提高')));
      expect(prompt, isNot(contains('尽量提供 A-D 四个选项')));
      expect(prompt, isNot(contains('没有选择题条件时也要尽量改写成选择题')));
      expect(prompt, isNot(contains('generatedExercises 必须恰好 3 道')));
    } finally {
      await server.close(force: true);
    }
  });

  test('stage I profile suffix is empty when grade and semester are missing',
      () async {
    final service =
        AiAnalysisService(settingsRepository: InMemorySettingsRepository());
    expect(
      await service.buildStudentProfilePromptSuffix(
        question: _question(grade: null, semester: null),
      ),
      isEmpty,
    );
  });

  test('stage I drops a structurally duplicate exercise with different numbers',
      () {
    final service = AiAnalysisService.fake();
    final raw = jsonEncode(<String, dynamic>{
      'generatedExercises': [
        _exercise(id: 'n1', side: '4', difficulty: '简单'),
        _exercise(id: 'n2', side: '6', difficulty: '同级'),
      ],
    });
    final exercises = service.extractGeneratedExercisesFromContent(
      raw,
      questionId: 'q-stage-i',
      sourceQuestionText:
          r'如图，在边长为 \(2\) 的正方形 \(ABCD\) 中，点 \(E\) 是 \(BC\) 的中点，点 \(F\) 在 \(DC\) 上，直线 \(FH\) 是线段 \(AE\) 的垂直平分线，求 \(DF\) 的长。',
    );
    expect(exercises.map((exercise) => exercise.id), <String>['n1']);
  });

  test('stage I uses the valid slots and does not backfill invalid ones',
      () {
    final service = AiAnalysisService.fake();
    final invalid = _exercise(id: 'bad', side: '4', difficulty: '简单')
      ..remove('options');
    final raw = jsonEncode(<String, dynamic>{
      'generatedExercises': [
        _exercise(id: 'n1', side: '4', difficulty: '简单'),
        invalid,
      ],
    });
    final exercises = service.extractGeneratedExercisesFromContent(
      raw,
      questionId: 'q-stage-i',
      sourceQuestionText:
          r'如图，在边长为 \(2\) 的正方形 \(ABCD\) 中，点 \(E\) 是 \(BC\) 的中点，点 \(F\) 在 \(DC\) 上，直线 \(FH\) 是线段 \(AE\) 的垂直平分线，求 \(DF\) 的长。',
    );
    expect(exercises.map((exercise) => exercise.id), <String>['n1']);
  });

  test('stage I degrades to original retry instead of returning default exercises',
      () async {
    final requests = <String>[];
    final server = await _startServer(
      requests,
      _responseWith(<String, dynamic>{'generatedExercises': <dynamic>[]}),
    );
    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'gpt-5.5',
        apiKey: 'test-key',
      ),
    );
    final service = AiAnalysisService(settingsRepository: settings);
    try {
      final exercises = await service.generateExercisesForQuestion(_question());
      expect(requests, isNotEmpty);
      expect(exercises, hasLength(1));
      expect(
        exercises.single.generationLevel,
        ExerciseGenerationLevel.originalRetry,
      );
    } finally {
      await server.close(force: true);
    }
  });
}
