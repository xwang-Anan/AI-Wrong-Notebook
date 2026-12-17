import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';

import '../../support/mock_ai_server.dart';

Future<void> _insertPoint(
  AppDatabase db, {
  required String id,
  required String name,
  required int grade,
  String subjectId = 'math',
  String semester = '上学期',
  String domain = '数与代数',
  String aliasesJson = '[]',
}) async {
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: id,
          subjectId: subjectId,
          name: name,
          aliasesJson: Value(aliasesJson),
          grade: grade,
          semester: semester,
          domain: Value(domain),
          type: Value('conceptual'),
          description: const Value(''),
          masteryCriteriaJson: const Value('[]'),
          standardsJson: const Value('[]'),
          lesson: const Value(''),
          framesJson: const Value('[]'),
          source: const Value('seed'),
          taxonomyVersion: const Value('2026.12.14'),
        ),
      );
}

void main() {
  late AppDatabase db;
  late InMemorySettingsRepository settings;

  setUp(() async {
    db = AppDatabase.memory();
    settings = InMemorySettingsRepository();
    await _insertPoint(db, id: 'cnm_g3_mul', name: '两位数乘两位数', grade: 3);
    await _insertPoint(db, id: 'cnm_g3_add', name: '三位数加法', grade: 3);
    await _insertPoint(db, id: 'cnm_g4_frac', name: '分数的意义', grade: 4);
  });

  tearDown(() async {
    await db.close();
  });

  QuestionClassificationService buildService(MockAiServer server) {
    return QuestionClassificationService(
      db: db,
      taxonomy: TaxonomyRepository(db),
      settingsRepository: settings,
      client: AiJsonClient(
        settingsRepository: settings,
        dio: dioWith(server),
        retryDelay: Duration.zero,
      ),
    );
  }

  test('AI 在候选集内选择 → 写入 question_knowledge_points', () async {
    final server = MockAiServer((_) => MockAiServer.completion(jsonEncode({
          'subjectId': 'math',
          'primaryKnowledgePointId': 'cnm_g3_mul',
          'secondaryKnowledgePointIds': ['cnm_g3_add'],
          'questionType': '解答',
          'difficulty': 'standard',
          'errorType': '计算错误',
          'confidence': 0.92,
          'classificationEvidence': '题干为两位数乘法',
          'isOutOfScope': false,
          'parts': [],
          'newKnowledgePointSuggestions': [],
        })));
    final service = buildService(server);
    final outcome = await service.classify(
      questionId: 'q1',
      subjectId: 'math',
      questionText: '计算 23×12 的结果。',
      subjectName: '数学',
      grade: 3,
      semester: '上学期',
    );
    expect(outcome.applied, isTrue);
    expect(outcome.validation.acceptedPrimaryId, 'cnm_g3_mul');
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links.map((e) => e.knowledgePointId),
        containsAll(<String>['cnm_g3_mul', 'cnm_g3_add']));
    expect(links.first.source, 'ai');
    // 提示词包含候选 ID 列表与“禁止编造”约束。
    final body = server.requests.first.data as Map<String, dynamic>;
    final messages = body['messages'] as List;
    final prompt = (messages.last as Map)['content'] as String;
    expect(prompt, contains('cnm_g3_mul'));
    expect(prompt, contains('只能从给定候选知识点中选择'));
  });

  test('F1：AI 返回候选集外 ID → 不信任该 ID，自动兜底归属', () async {
    final server = MockAiServer((_) => MockAiServer.completion(jsonEncode({
          'subjectId': 'math',
          'primaryKnowledgePointId': 'cnm_not_exist',
          'secondaryKnowledgePointIds': [],
          'confidence': 0.95,
          'isOutOfScope': false,
        })));
    final service = buildService(server);
    final outcome = await service.classify(
      questionId: 'q2',
      subjectId: 'math',
      questionText: '计算 23×12 的结果。',
      subjectName: '数学',
      grade: 3,
      semester: '上学期',
    );
    expect(outcome.applied, isTrue);
    expect(outcome.validation.rejectedIds, contains('cnm_not_exist'));
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links, hasLength(1));
    expect(links.single.source, 'fallback');
    expect(links.single.knowledgePointId, isNot('cnm_not_exist'));
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q2')))
        .getSingleOrNull();
    expect(pending?.value ?? '', isEmpty);
  });

  test('用户锁定（locked=true）的分类不会被 AI 覆盖', () async {
    final now = DateTime.now();
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q3',
            knowledgePointId: 'cnm_g3_add',
            role: const Value('primary'),
            source: const Value('user'),
            locked: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final server = MockAiServer((_) => MockAiServer.completion(jsonEncode({
          'subjectId': 'math',
          'primaryKnowledgePointId': 'cnm_g3_mul',
          'secondaryKnowledgePointIds': [],
          'confidence': 0.9,
          'isOutOfScope': false,
        })));
    final service = buildService(server);
    await service.classify(
      questionId: 'q3',
      subjectId: 'math',
      questionText: '计算 23×12 的结果。',
      subjectName: '数学',
      grade: 3,
      semester: '上学期',
    );
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links.where((e) => e.locked).map((e) => e.knowledgePointId),
        contains('cnm_g3_add'));
  });

  test('AI 返回非 JSON → 进入待整理并记录原因', () async {
    final server = MockAiServer((_) => MockAiServer.completion('这不是 JSON'));
    final service = buildService(server);
    final outcome = await service.classify(
      questionId: 'q4',
      subjectId: 'math',
      questionText: '计算 23×12 的结果。',
      subjectName: '数学',
      grade: 3,
      semester: '上学期',
    );
    expect(outcome.applied, isFalse);
    expect(outcome.error, isNotNull);
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q4')))
        .getSingle();
    expect(pending.value, isNotEmpty);
  });
}
