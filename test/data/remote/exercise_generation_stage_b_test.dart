import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

QuestionRecord _question({
  String text = '计算 23×12 的结果。',
  List<String> steps = const <String>['先算 23×2', '再算 23×10', '相加得到 276'],
}) {
  final now = DateTime(2026, 12, 16);
  return QuestionRecord(
    id: 'q-stage-b',
    imagePath: '/tmp/q-stage-b.jpg',
    subject: Subject.math,
    grade: 3,
    extractedQuestionText: text,
    normalizedQuestionText: text,
    contentFormat: QuestionContentFormat.plain,
    tags: const <String>[],
    createdAt: now,
    updatedAt: now,
    lastReviewedAt: null,
    reviewCount: 0,
    isFavorite: false,
    contentStatus: ContentStatus.ready,
    masteryLevel: MasteryLevel.newQuestion,
    analysisResult: AnalysisResult(
      subject: Subject.math,
      finalAnswer: '276',
      steps: steps,
      aiTags: const <String>['乘法'],
      knowledgePoints: const <String>['两位数乘两位数'],
      mistakeReason: '计算错误',
      studyAdvice: '先分步计算',
    ),
  );
}

String _validContent() {
  return jsonEncode(<String, dynamic>{
    'generatedExercises': <Map<String, dynamic>>[
      <String, dynamic>{
        'difficulty': '简单',
        'question': '计算 12×14 的结果。',
        'options': <String>['A. 168', 'B. 148', 'C. 158', 'D. 178'],
        'answer': 'A',
        'explanation': '12×14=168。',
      },
      <String, dynamic>{
        'difficulty': '同级',
        'question': '判断：15×16 是否等于 240。',
        'options': <String>['A. 等于', 'B. 大于', 'C. 小于', 'D. 无法判断'],
        'answer': 'A',
        'explanation': '15×16=240。',
      },
      <String, dynamic>{
        'difficulty': '提高',
        'question': '已知 18×13=234，那么 18×130 等于多少？',
        'options': <String>['A. 2340', 'B. 234', 'C. 2234', 'D. 2430'],
        'answer': 'A',
        'explanation': '因数 13 扩大到 10 倍，积也扩大到 10 倍。',
      },
    ],
  });
}

String _invalidContent() {
  return jsonEncode(<String, dynamic>{
    'generatedExercises': <Map<String, dynamic>>[
      <String, dynamic>{
        'difficulty': '简单',
        'question': '计算 12×14 的结果。',
        'options': <String>['A. 168', 'B. 148', 'C. 158', 'D. 178'],
        'answer': 'A',
        'explanation': '',
      },
    ],
  });
}

String _responseBody(String content) {
  return jsonEncode(<String, dynamic>{
    'choices': <Map<String, dynamic>>[
      <String, dynamic>{
        'message': <String, dynamic>{'content': content},
      },
    ],
  });
}

String _withPlan(String content) {
  final decoded = jsonDecode(content);
  if (decoded is! Map) return content;
  final map = Map<String, dynamic>.from(decoded);
  if (map.containsKey('plan')) return content;
  final exercises = map['generatedExercises'];
  final count = exercises is List && exercises.isNotEmpty ? exercises.length : 1;
  map['plan'] = <String, dynamic>{
    'anchor': '两位数乘法运算',
    'items': List<Map<String, dynamic>>.generate(
      count,
      (_) => <String, dynamic>{
        'difficulty': '同级',
        'variation': '只换数值',
        'difficultyBasis': '保持同级',
        'answerForm': '唯一答案',
        'distractorMisconceptions': <String>['计算进错位', '乘法口诀错', '抄错数字'],
      },
    ),
  };
  return jsonEncode(map);
}

void main() {
  late HttpServer server;
  late List<Map<String, dynamic>> requests;
  late List<String> responseContents;

  setUp(() async {
    requests = <Map<String, dynamic>>[];
    responseContents = <String>[];
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      if (request.method == 'HEAD') {
        await request.response.close();
        return;
      }
      final raw = await utf8.decoder.bind(request).join();
      requests.add(Map<String, dynamic>.from(jsonDecode(raw) as Map));
      final content = responseContents.isNotEmpty
          ? responseContents.removeAt(0)
          : _validContent();
      request.response.headers.contentType = ContentType.json;
      request.response.write(_responseBody(_withPlan(content)));
      await request.response.close();
    });
  });

  tearDown(() => server.close(force: true));

  Future<AiAnalysisService> buildService({
    TaxonomyRepository? taxonomy,
    AiProviderConfig? config,
  }) async {
    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      config ??
          AiProviderConfig(
            id: 'deepseek',
            displayName: 'DeepSeek',
            baseUrl: 'http://${server.address.address}:${server.port}/v1',
            model: 'deepseek-chat',
            apiKey: 'test-key',
          ),
    );
    return AiAnalysisService(
      settingsRepository: settings,
      taxonomy: taxonomy,
    );
  }

  test('B4 普通题默认 low：8192 输出、thinking 开启、无 temperature',
      () async {
    final service = await buildService();
    final exercises = await service.generateExercisesForQuestion(_question());
    expect(requests, hasLength(1));
    expect(requests.single['reasoning_effort'], 'low');
    expect(requests.single['max_tokens'], 8192);
    expect(requests.single['thinking'], <String, dynamic>{'type': 'enabled'});
    expect(requests.single.containsKey('temperature'), isFalse);
    expect(exercises, hasLength(3));
  });

  test('B4 low 档失败升 high 重试仅一次', () async {
    responseContents = <String>['{}', _validContent()];
    final service = await buildService();
    final exercises = await service.generateExercisesForQuestion(_question());
    expect(requests, hasLength(2));
    expect(requests[0]['reasoning_effort'], 'low');
    expect(requests[0]['max_tokens'], 8192);
    expect(requests[1]['reasoning_effort'], 'high');
    expect(requests[1]['max_tokens'], 12000);
    expect(requests[1]['thinking'], <String, dynamic>{'type': 'enabled'});
    expect(exercises, hasLength(3));
  });

  test('B4 两档都失败时降级原题重练且不回落默认模板', () async {
    responseContents = <String>[
      _invalidContent(),
      _invalidContent(),
      _invalidContent(),
      _invalidContent(),
    ];
    final service = await buildService();
    final exercises = await service.generateExercisesForQuestion(_question());
    expect(requests, hasLength(3));
    expect(exercises, hasLength(1));
    expect(exercises.single.difficulty, '原题重练');
    expect(
      exercises.single.generationLevel,
      ExerciseGenerationLevel.originalRetry,
    );
  });

  test('B4 复杂题直接 high 12000 并走降级链', () async {
    final service = await buildService();
    final exercises = await service.generateExercisesForQuestion(
      _question(
        text: '已知三角形 ABC，求证：∠A+∠B+∠C=180°。',
        steps: const <String>[
          '过点 A 作平行线',
          '利用平行线性质转化角',
          '等量代换得到 180°',
        ],
      ),
    );
    // P8：代码门拦截 3 道题后逐题单题修复（3 次），再走降级档，
    // 共 high 严格 1 + 单题修复 3 + 降级 1 = 5 次，仍全部保持 high。
    expect(requests, hasLength(5));
    expect(requests.first['reasoning_effort'], 'high');
    expect(requests.first['max_tokens'], 12000);
    expect(requests.every((r) => r['reasoning_effort'] == 'high'), isTrue);
    expect(exercises, hasLength(1));
    expect(
      exercises.single.generationLevel,
      ExerciseGenerationLevel.originalRetry,
    );
  });

  test('B4 taxonomy 仅注入参考知识点名称/章节/年级，不注入种子题题干',
      () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await db.into(db.curriculumUnits).insert(
          CurriculumUnitsCompanion.insert(
            id: 'unit_mul',
            subjectId: 'math',
            grade: 3,
            semester: '上学期',
            name: '数与代数',
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp_ref',
            subjectId: 'math',
            name: '两位数乘两位数',
            grade: 3,
            semester: '上学期',
            unitId: const Value('unit_mul'),
          ),
        );
    final service = await buildService(taxonomy: TaxonomyRepository(db));
    await service.generateExercisesForQuestion(_question());
    expect(requests, hasLength(1));
    final prompt = requests.single['messages'].toString();
    expect(prompt, contains('参考知识点'));
    expect(prompt, contains('两位数乘两位数'));
    expect(prompt, contains('数与代数'));
    expect(prompt, contains('年级：3'));
    expect(prompt, isNot(contains('种子题题干')));
    expect(
      RegExp('两位数乘两位数').allMatches(prompt).length,
      1,
      reason: 'P6：已有参考知识点段时不得再追加一轮 analysis 知识点',
    );
  });

  test('B4 阅读材料题按题型预算且原文只传一次', () async {
    const material = '阅读材料：小明家有12箱苹果，每箱15个。';
    responseContents = <String>[
      jsonEncode(<String, dynamic>{
        'generatedExercises': <Map<String, dynamic>>[
          <String, dynamic>{
            'difficulty': '同级',
            'question': '小明家一共有多少个苹果？',
            'options': <String>['A. 180', 'B. 170', 'C. 160', 'D. 150'],
            'answer': 'A',
            'explanation': '12×15=180。',
          },
        ],
      }),
    ];
    final service = await buildService();
    final exercises = await service.generateMaterialExercisesForQuestion(
      _question(text: '根据材料，小明家一共有多少个苹果？'),
      mode: ExerciseGenerationMode.materialRequestion,
      materialContext: material,
    );
    expect(exercises, hasLength(1));
    expect(requests, isNotEmpty);
    expect(requests.first['reasoning_effort'], 'high');
    expect(requests.first['max_tokens'], 12000);
    final messages = requests.first['messages'].toString();
    expect(messages.split(material).length - 1, 1);
  });

  test('B4 小学新材料短文超过 800 字被拒绝并回落原题重练', () async {
    final tooLong = jsonEncode(<String, dynamic>{
      'generatedExercises': <Map<String, dynamic>>[
        <String, dynamic>{
          'difficulty': '同级',
          'material': '材' * 801,
          'question': '这段材料主要说明了什么？',
          'options': <String>['A. 甲', 'B. 乙', 'C. 丙', 'D. 丁'],
          'answer': 'A',
          'explanation': '根据材料判断。',
        },
      ],
    });
    responseContents = <String>[tooLong, tooLong, tooLong, tooLong];
    final service = await buildService();
    final exercises = await service.generateMaterialExercisesForQuestion(
      _question(text: '根据短文回答问题。'),
      mode: ExerciseGenerationMode.materialNewPassage,
    );
    expect(requests, hasLength(2));
    expect(requests[0]['max_tokens'], 12000);
    expect(requests[1]['max_tokens'], 12000);
    expect(requests[0]['reasoning_effort'], 'high');
    expect(requests[1]['reasoning_effort'], 'high');
    expect(exercises, hasLength(1));
    expect(
      exercises.single.generationLevel,
      ExerciseGenerationLevel.originalRetry,
    );
  });
}
