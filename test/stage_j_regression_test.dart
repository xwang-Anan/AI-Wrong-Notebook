import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_field_codec.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_prompt_guard.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';

import 'support/mock_ai_server.dart';

QuestionRecord _questionRecord(
  String id, {
  required Subject subject,
  int? grade,
  String text = '解方程 2x+3=13。',
  List<String> aiKnowledgePoints = const <String>[],
  List<String> aiTags = const <String>[],
  AnalysisResult? analysisResult,
}) {
  final now = DateTime(2026, 12, 17);
  return QuestionRecord(
    id: id,
    imagePath: '/tmp/$id.jpg',
    subject: subject,
    subjectId: 'math',
    grade: grade,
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
    analysisResult: analysisResult ??
        const AnalysisResult(
          finalAnswer: '',
          steps: <String>[],
          aiTags: <String>[],
          knowledgePoints: <String>[],
          mistakeReason: '',
          studyAdvice: '',
        ),
    aiKnowledgePoints: aiKnowledgePoints,
    aiTags: aiTags,
  );
}

Future<void> _insertPoint(
  AppDatabase db, {
  required String id,
  required String name,
}) async {
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: id,
          subjectId: 'math',
          name: name,
          grade: 7,
          semester: '上学期',
          type: const Value('conceptual'),
        ),
      );
}

void main() {
  test('J6 结构化知识点解析：对象与旧字符串兼容、去重截断、主点置首', () {
    final points = AnalysisKnowledgePoint.parseList(<Object?>[
      <String, dynamic>{
        'name': '分数乘法（五年级）',
        'note': '漏看分母',
        'role': 'secondary',
        'mistakeRelated': false,
      },
      <String, dynamic>{
        'name': '整数乘法应用题（七年级）',
        'note': '数量关系没理清',
        'role': 'primary',
      },
      <String, dynamic>{'name': '分数乘法', 'note': '重复项'},
      <String, dynamic>{'name': '', 'note': '名称为空应丢弃'},
      '路程：速度×时间',
      '步骤漏写',
      '多余第四项',
    ]);

    expect(points, hasLength(3));
    expect(points.first.name, '整数乘法应用题');
    expect(points.first.role, AnalysisKnowledgePointRole.primary);
    expect(points.first.note, '数量关系没理清');
    expect(points[1].name, '分数乘法');
    expect(points[1].mistakeRelated, false);
    expect(points[2].name, '路程');
    expect(points[2].note, '速度×时间');

    final structuredOnly =
        AnalysisKnowledgePoint.fromJson(<String, dynamic>{
      'name': '一元一次方程（七年级）',
      'note': '移项变号',
    });
    expect(structuredOnly.name, '一元一次方程');
    expect(structuredOnly.displayText, '一元一次方程：移项变号');
  });

  test('J6 aiTags 归一化：题型短词、同义词、去科目/年级/知识点重复', () {
    final tags = AnalysisKnowledgePoint.normalizeAiTags(
      <Object?>[
        '应用题',
        '应用',
        '计算',
        '几何',
        '数学',
        '五年级',
        '分数乘法',
        '几何题',
        '这是一条超过六个字的标签',
      ],
      knowledgePointNames: const <String>['分数乘法'],
      subject: Subject.math,
    );
    expect(tags, <String>['应用题', '计算题', '几何题']);
  });

  test('J6 AnalysisResult 读写保留结构化知识点并归一化 aiTags', () {
    final result = AnalysisResult.fromJson(<String, dynamic>{
      'subject': '数学',
      'finalAnswer': 'x=5',
      'steps': <String>['移项', '求解'],
      'aiTags': <String>['数学', '应用题', '计算'],
      'knowledgePoints': <Object?>[
        <String, dynamic>{
          'name': '一元一次方程',
          'note': '移项未变号',
          'role': 'primary',
          'mistakeRelated': true,
        },
        <String, dynamic>{
          'name': '等式性质',
          'note': '两边同减一个数',
          'role': 'secondary',
          'mistakeRelated': false,
        },
      ],
      'mistakeReason': '移项未变号',
      'studyAdvice': '先检查移项符号',
    });

    expect(result.aiTags, <String>['应用题', '计算题']);
    expect(result.knowledgePoints, hasLength(2));
    expect(result.knowledgePointNames, <String>['一元一次方程', '等式性质']);
    expect(result.knowledgePointDetails[1].mistakeRelated, false);

    final restored =
        AnalysisResult.fromJson(jsonDecode(jsonEncode(result.toJson())) as Map<String, dynamic>);
    expect(restored.knowledgePointDetails.map((e) => e.name), <String>['一元一次方程', '等式性质']);
    expect(restored.knowledgePointDetails[1].mistakeRelated, false);
    expect(restored.aiTags, <String>['应用题', '计算题']);
  });

  test('J7 字段编解码：新 JSON 数组保留条目内逗号，旧逗号拼接可读', () {
    final encoded = encodeStoredStringList(<String>['分数乘法', '含,逗号的说明']);
    expect(encoded, startsWith('['));
    expect(decodeStoredStringList(encoded), <String>['分数乘法', '含,逗号的说明']);
    expect(
      decodeStoredStringList('分数乘法,含,逗号的旧说明'),
      <String>['分数乘法', '含', '逗号的旧说明'],
    );
    expect(decodeStoredStringList(''), isEmpty);
    // 损坏的 JSON 不崩溃，按旧逗号格式兜底。
    expect(decodeStoredStringList('[损坏,第二项'), <String>['[损坏', '第二项']);
  });

  test('J7 Drift 读写：新格式写 JSON 数组，旧库逗号数据仍可读取', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(
      _questionRecord(
        'q-j7',
        subject: Subject.math,
        aiTags: const <String>['应用题', '含,逗号'],
        aiKnowledgePoints: const <String>['分数乘法', '含,逗号'],
      ),
    );

    final stored = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q-j7')))
        .getSingle();
    expect(stored.aiTags, startsWith('['));
    expect(stored.aiKnowledgePoints, startsWith('['));

    final loaded = await repo.getById('q-j7');
    expect(loaded!.aiTags, <String>['应用题', '含,逗号']);
    expect(loaded.aiKnowledgePoints, <String>['分数乘法', '含,逗号']);

    await db.customStatement(
      'UPDATE question_records SET ai_tags = ?, ai_knowledge_points = ? WHERE id = ?',
      <Object?>['旧标签,第二项', '分数乘法,含,逗号', 'q-j7'],
    );
    final legacy = await repo.getById('q-j7');
    expect(legacy!.aiTags, <String>['旧标签', '第二项']);
    expect(legacy.aiKnowledgePoints, <String>['分数乘法', '含', '逗号']);
  });

  test('J8 掌握度记录过滤 mistakeRelated=false 的关联', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await _insertPoint(db, id: 'kp-a', name: '知识点A');
    await _insertPoint(db, id: 'kp-b', name: '知识点B');
    final now = DateTime(2026, 12, 17, 9);
    for (final entry in <String, bool>{'kp-a': true, 'kp-b': false}.entries) {
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q-j8',
              knowledgePointId: entry.key,
              role: const Value('primary'),
              mistakeRelated: Value(entry.value),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    final service = MasteryService(db, clock: () => now);
    final recorded = await service.recordAttemptForQuestion(
      questionId: 'q-j8',
      isCorrect: false,
      context: 'practice',
    );
    expect(recorded.knowledgePointIds, <String>['kp-a']);
    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links.map((e) => e.knowledgePointId), <String>['kp-a']);
  });

  test('J8 分类自动建点用解析主点 name，而不是展示文本', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      const AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://127.0.0.1:1/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
      ),
    );
    final server = MockAiServer(
      (_) => MockAiServer.completion(
        jsonEncode(<String, dynamic>{
          'subjectId': 'math',
          'primaryKnowledgePointId': null,
          'secondaryKnowledgePointIds': <String>[],
          'questionType': '解答',
          'difficulty': 'standard',
          'errorType': '计算错误',
          'confidence': 0.92,
          'classificationEvidence': '题干为一元一次方程',
          'isOutOfScope': false,
          'parts': <dynamic>[],
          'newKnowledgePointSuggestions': <dynamic>[
            <String, dynamic>{
              'name': '不应使用的模型建议名',
              'subjectId': 'math',
              'grade': 7,
              'semester': '上学期',
              'domain': '数与代数',
              'confidence': 0.9,
            },
          ],
        }),
      ),
    );
    final service = QuestionClassificationService(
      db: db,
      taxonomy: TaxonomyRepository(db),
      settingsRepository: settings,
      client: AiJsonClient(
        settingsRepository: settings,
        dio: dioWith(server),
        retryDelay: Duration.zero,
      ),
    );
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(
      _questionRecord(
        'q-j8-classify',
        subject: Subject.math,
        grade: 7,
        aiKnowledgePoints: const <String>['一元一次方程：移项未变号'],
        analysisResult: const AnalysisResult(
          subject: Subject.math,
          finalAnswer: 'x=5',
          steps: <String>['移项', '求解'],
          aiTags: <String>['计算题'],
          knowledgePoints: <String>['一元一次方程：移项未变号'],
          knowledgePointDetails: <AnalysisKnowledgePoint>[
            AnalysisKnowledgePoint(
              name: '一元一次方程',
              note: '移项未变号',
              role: AnalysisKnowledgePointRole.primary,
              mistakeRelated: true,
            ),
          ],
          mistakeReason: '移项未变号',
          studyAdvice: '检查符号',
        ),
      ),
    );

    final outcome = await service.classifySavedQuestion('q-j8-classify');
    expect(outcome.applied, isTrue);
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q-j8-classify')))
        .get();
    expect(links, hasLength(1));
    expect(links.single.mistakeRelated, isTrue);
    final point = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(links.single.knowledgePointId)))
        .getSingle();
    expect(point.name, '一元一次方程');
    final allPoints = await db.select(db.knowledgePoints).get();
    expect(allPoints.any((p) => p.name == '不应使用的模型建议名'), isFalse);
  });

  test('J2–J5/J9 解析请求含必要字段要求、温度 0.3、学生档案与字段保护', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <String>[];
    final handler = server.listen((request) async {
      final body = await utf8.decoder.bind(request).join();
      if (request.method != 'HEAD') requests.add(body);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode(<String, dynamic>{
          'choices': <dynamic>[
            <String, dynamic>{
              'message': <String, dynamic>{
                'content': jsonEncode(<String, dynamic>{
                  'subject': '数学',
                  'finalAnswer': 'x=5',
                  'finalAnswerDerivation': '移项后求解',
                  'reconstructedQuestionText': '解方程 2x+3=13。',
                  'steps': <String>['移项', '两边同除 2'],
                  'aiTags': <String>['计算题'],
                  'knowledgePoints': <Object?>[
                    <String, dynamic>{
                      'name': '一元一次方程',
                      'note': '移项变号',
                      'role': 'primary',
                      'mistakeRelated': true,
                    },
                  ],
                  'mistakeReason': '移项未变号',
                  'studyAdvice': '先检查符号',
                }),
              },
            },
          ],
        }),
      );
      await request.response.close();
    });

    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://${server.address.address}:${server.port}/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
      ),
    );
    await settings.setString(
      StudentProfile.settingsKey,
      const StudentProfile(
        enrollmentYear: 2018,
        textbookVersions: <String, String>{'math': '人教版'},
      ).encode(),
    );
    // 自定义提示词故意缺失必填字段，服务加载时应自动补齐。
    await settings.setString(
      'system_prompt',
      '自定义解析提示词：只输出 finalAnswer 和 studyAdvice。',
    );
    final service = AiAnalysisService(settingsRepository: settings);

    try {
      await service.analyzeExtractedQuestion(
        correctedText: '解方程 2x+3=13。',
        subjectName: 'math',
      );
      expect(requests, hasLength(1));
      final body = jsonDecode(requests.single) as Map<String, dynamic>;
      expect(body['temperature'], 0.3);
      final messages = body['messages'] as List<dynamic>;
      final system = messages
          .whereType<Map>()
          .firstWhere((m) => m['role'] == 'system')['content'] as String;
      final user = messages
          .whereType<Map>()
          .firstWhere((m) => m['role'] == 'user')['content'] as String;
      expect(system, contains('aiTags：必须是 2–3 个'));
      expect(system, contains('knowledgePoints：必须是 1–3 个对象数组'));
      expect(system, contains('steps：必须是按顺序排列的解题步骤数组'));
      expect(system, contains('mistakeReason：必须给出具体错因'));
      expect(user, contains('【学生档案】'));
      expect(user, contains('教材版本：math:人教版'));
      expect(user, contains('科目：math'));
    } finally {
      await handler.cancel();
      await server.close(force: true);
    }
  });

  test('J9 字段保护不误判字段名子串，已完整提示词保持不变', () {
    expect(
      AnalysisPromptGuard.missingFields(
        '输出 myAiTags 与 knowledgePointsV2，另有 steps、mistakeReason',
      ),
      <String>['aiTags', 'knowledgePoints'],
    );
    const complete =
        '输出 aiTags、knowledgePoints、steps 和 mistakeReason 四个字段。';
    expect(AnalysisPromptGuard.missingFields(complete), isEmpty);
    expect(AnalysisPromptGuard.ensureRequiredFieldRequirements(complete), complete);
    final guarded =
        AnalysisPromptGuard.ensureRequiredFieldRequirements('只输出 finalAnswer。');
    expect(AnalysisPromptGuard.missingFields(guarded), isEmpty);
    expect(guarded, contains('【必须输出的字段要求】'));
  });
}
