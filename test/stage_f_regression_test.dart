import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_point_governance_service.dart';
import 'package:smart_wrong_notebook/src/data/services/wrong_words_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_point_normalizer.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';

import 'support/mock_ai_server.dart';

QuestionRecordsCompanion _question(
  String id, {
  String subjectId = 'math',
  String subject = '数学',
  int grade = 3,
  String text = '计算 3.5×2.4',
}) {
  return QuestionRecordsCompanion.insert(
    id: id,
    subject: subject,
    originalText: text,
    correctedText: '',
    masteryLevel: 'new',
    contentStatus: 'ready',
    createdAt: DateTime.utc(2026, 12, 1),
    updatedAt: DateTime.utc(2026, 12, 1),
    subjectId: Value(subjectId),
    grade: Value(grade),
  );
}

Future<void> _insertPoint(
  AppDatabase db, {
  required String id,
  required String name,
  required String subjectId,
  required int grade,
  String domain = '数与代数',
  String source = 'seed',
}) async {
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: id,
          subjectId: subjectId,
          name: name,
          grade: grade,
          semester: '上学期',
          domain: Value(domain),
          source: Value(source),
          isSeed: Value(source == 'seed'),
        ),
      );
}

Future<void> _insertSubject(AppDatabase db, String id, String name,
    {bool seed = true}) async {
  await db.into(db.subjects).insert(
        SubjectsCompanion.insert(
          id: id,
          name: name,
          isSeed: Value(seed),
        ),
      );
}

Future<void> _putPendingCheck(AppDatabase db, String questionId) async {
  final rows = await (db.select(db.settingsEntries)
        ..where((t) => t.key.equals('pending_classification_$questionId')))
      .get();
  expect(
    rows.isEmpty || rows.first.value.isEmpty,
    isTrue,
    reason: '自动建点/兜底后不应进入待整理：${rows.isEmpty ? '' : rows.first.value}',
  );
}

QuestionClassificationService _service(
  AppDatabase db,
  InMemorySettingsRepository settings,
  MockAiServer server,
) {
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

Map<String, dynamic> _classificationJson({
  String primary = '',
  List<Map<String, dynamic>> suggestions = const [],
  double confidence = 0.9,
}) =>
    {
      'subjectId': 'math',
      'primaryKnowledgePointId': primary,
      'secondaryKnowledgePointIds': <String>[],
      'questionType': '解答',
      'difficulty': 'standard',
      'errorType': '计算错误',
      'confidence': confidence,
      'classificationEvidence': '测试',
      'isOutOfScope': false,
      'parts': <Map<String, dynamic>>[],
      'newKnowledgePointSuggestions': suggestions,
    };

void main() {
  group('F1/F2/F3/F5 自动建点与候选召回', () {
    test('种子缺失时自动建点关联，二次同主题复用且进入候选，不进待整理', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final settings = InMemorySettingsRepository();
      await _insertSubject(db, 'math', '数学');
      await _insertPoint(db,
          id: 'seed_mul',
          name: '两位数乘两位数',
          subjectId: 'math',
          grade: 3);
      await db
          .into(db.questionRecords)
          .insert(_question('q1', text: '计算 3.5×2.4', grade: 3));
      await db
          .into(db.questionRecords)
          .insert(_question('q2', text: '计算 0.8×2.5', grade: 3));

      final server = MockAiServer((_) => MockAiServer.completion(jsonEncode(
            _classificationJson(suggestions: [
              {
                'name': '小数乘法',
                'subjectId': 'math',
                'grade': 3,
                'semester': '上学期',
                'domain': '数与代数',
                'confidence': 0.9,
                'reason': '题目考查小数乘法',
              }
            ]),
          )));
      final service = _service(db, settings, server);

      final first = await service.classify(
        questionId: 'q1',
        subjectId: 'math',
        questionText: '计算 3.5×2.4',
        subjectName: '数学',
        grade: 3,
        semester: '上学期',
      );
      expect(first.applied, isTrue);
      final created = await (db.select(db.knowledgePoints)
            ..where((t) => t.source.equals('ai_created')))
          .get();
      expect(created, hasLength(1));
      expect(created.single.name, '小数乘法');
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links, hasLength(1));
      expect(links.single.knowledgePointId, created.single.id);
      expect(links.single.source, 'ai_created');
      await _putPendingCheck(db, 'q1');
      // F3：相近名称（同一主题不同后缀）建点前查重复用旧点。
      final reused = await service.governance.findOrCreate(
        subjectId: 'math',
        name: '小数乘法（一）',
        grade: 3,
        domain: '数与代数',
        source: 'ai_created',
      );
      expect(reused.created, isFalse);
      expect(reused.point.id, created.single.id);

      // F2：提示词要求通用可复用、禁止题号/题目细节命名，优先挂大点。
      final firstBody = server.requests.first.data as Map<String, dynamic>;
      final firstPrompt =
          ((firstBody['messages'] as List).last as Map)['content'] as String;
      expect(firstPrompt, contains('可复用'));
      expect(firstPrompt, contains('禁止题号'));
      expect(firstPrompt, contains('优先'));

      // F3/F5：同主题不同问法再次拍题，复用旧点且不重复建点；自建点进入候选。
      final second = await service.classify(
        questionId: 'q2',
        subjectId: 'math',
        questionText: '计算 0.8×2.5',
        subjectName: '数学',
        grade: 3,
        semester: '上学期',
      );
      expect(second.applied, isTrue);
      final allCreated = await (db.select(db.knowledgePoints)
            ..where((t) => t.source.equals('ai_created')))
          .get();
      expect(allCreated, hasLength(1));
      final secondLinks = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals('q2')))
          .get();
      expect(secondLinks.single.knowledgePointId, created.single.id);
      final secondBody = server.requests.last.data as Map<String, dynamic>;
      final secondPrompt =
          ((secondBody['messages'] as List).last as Map)['content'] as String;
      expect(secondPrompt, contains(created.single.id));
      await _putPendingCheck(db, 'q2');
    });

    test('名称规范化与通用性校验', () {
      expect(KnowledgePointNormalizer.displayName('语文园地·古诗文积累'),
          '古诗文积累');
      expect(KnowledgePointNormalizer.displayName('《早发白帝城》'), '早发白帝城');
      expect(KnowledgePointNormalizer.isReusableSuggestion('小数乘法'), isTrue);
      expect(KnowledgePointNormalizer.isReusableSuggestion('比喻修辞'), isTrue);
      expect(KnowledgePointNormalizer.isReusableSuggestion('3.5×2.4 小数乘法题'),
          isFalse);
      expect(KnowledgePointNormalizer.isReusableSuggestion('第5题的比喻句'),
          isFalse);
      expect(KnowledgePointNormalizer.isReusableSuggestion('答案是12'), isFalse);
    });
  });

  group('F4 兜底点与后续迁移', () {
    test('建议点不可信时挂通用兜底点，后续有合适候选人时自动迁移', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final settings = InMemorySettingsRepository();
      await _insertSubject(db, 'math', '数学');
      await _insertPoint(db,
          id: 'seed_mul',
          name: '两位数乘两位数',
          subjectId: 'math',
          grade: 3);
      await db.into(db.questionRecords).insert(_question('q1'));

      final lowConfidence = MockAiServer((_) =>
          MockAiServer.completion(jsonEncode(_classificationJson(
            suggestions: [
              {
                'name': '太细的点',
                'subjectId': 'math',
                'grade': 3,
                'domain': '数与代数',
                'confidence': 0.5,
              }
            ],
          ))));
      final service = _service(db, settings, lowConfidence);
      final outcome = await service.classify(
        questionId: 'q1',
        subjectId: 'math',
        questionText: '计算 3.5×2.4',
        subjectName: '数学',
        grade: 3,
        semester: '上学期',
      );
      expect(outcome.applied, isTrue);
      final fallback = await (db.select(db.knowledgePoints)
            ..where((t) => t.type.equals('fallback')))
          .get();
      expect(fallback, hasLength(1));
      expect(fallback.single.source, 'fallback');
      expect(fallback.single.name, contains('数学'));
      expect(fallback.single.name, contains('3年级'));
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links.single.knowledgePointId, fallback.single.id);
      expect(links.single.source, 'fallback');
      await _putPendingCheck(db, 'q1');

      // 后续重新分类，AI 在候选内命中真实知识点 → 替换兜底关联。
      final good = MockAiServer((_) => MockAiServer.completion(
          jsonEncode(_classificationJson(primary: 'seed_mul'))));
      final second = _service(db, settings, good);
      final secondOutcome = await second.classify(
        questionId: 'q1',
        subjectId: 'math',
        questionText: '计算 3.5×2.4',
        subjectName: '数学',
        grade: 3,
        semester: '上学期',
      );
      expect(secondOutcome.applied, isTrue);
      final migrated = await db.select(db.questionKnowledgePoints).get();
      expect(migrated.single.knowledgePointId, 'seed_mul');
      expect(migrated.any((e) => e.knowledgePointId == fallback.single.id),
          isFalse);
    });
  });

  group('F6 自建点整理、合并与删除', () {
    test('名称高度相似自建点合并并迁移关联，合并记录可查', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await _insertSubject(db, 'math', '数学');
      final taxonomy = TaxonomyRepository(db);
      final governance =
          KnowledgePointGovernanceService(db: db, taxonomy: taxonomy);
      await _insertPoint(db,
          id: 'custom_a',
          name: '小数乘法',
          subjectId: 'math',
          grade: 3,
          domain: '数与代数',
          source: 'user');
      await _insertPoint(db,
          id: 'custom_b',
          name: '小数乘法（一）',
          subjectId: 'math',
          grade: 3,
          domain: '数与代数',
          source: 'user');
      await db.into(db.questionRecords).insert(_question('q1'));
      await db.into(db.questionRecords).insert(_question('q2'));
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: 'custom_a',
              source: const Value('user'),
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q2',
              knowledgePointId: 'custom_b',
              source: const Value('user'),
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );

      final merged = await governance.consolidateSimilarCustomPoints(
          subjectId: 'math');
      expect(merged, 1);
      final remaining = await (db.select(db.knowledgePoints)
            ..where((t) => t.subjectId.equals('math')))
          .get();
      expect(remaining, hasLength(1));
      final targetId = remaining.single.id;
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links, hasLength(2));
      expect(links.every((l) => l.knowledgePointId == targetId), isTrue);
      final logs = await governance.listMergeLogs(subjectId: 'math');
      expect(logs.where((l) => l.reason == 'similar_auto'), isNotEmpty);
    });

    test('删除自建点后关联回落兜底点，种子点不可删除', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await _insertSubject(db, 'math', '数学');
      final taxonomy = TaxonomyRepository(db);
      final governance =
          KnowledgePointGovernanceService(db: db, taxonomy: taxonomy);
      final custom = await governance.findOrCreate(
        subjectId: 'math',
        name: '小数乘法',
        grade: 3,
        domain: '数与代数',
        source: 'user',
      );
      await db.into(db.questionRecords).insert(_question('q1'));
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: custom.point.id,
              source: const Value('user'),
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      final migrated = await governance.deleteCustomPoint(
          pointId: custom.point.id);
      expect(migrated, 1);
      final fallbackRows = await (db.select(db.knowledgePoints)
            ..where((t) => t.type.equals('fallback')))
          .get();
      expect(fallbackRows, hasLength(1));
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links.single.knowledgePointId, fallbackRows.single.id);
      final logs = await governance.listMergeLogs(subjectId: 'math');
      expect(logs.where((l) => l.reason == 'delete_custom'), isNotEmpty);

      await _insertPoint(db,
          id: 'seed_mul',
          name: '两位数乘两位数',
          subjectId: 'math',
          grade: 3);
      await expectLater(
        governance.deleteCustomPoint(pointId: 'seed_mul'),
        throwsA(isA<StateError>()),
      );
    });
  });

  group('F7 错字记录与聚合', () {
    test('按字聚合、删题后聚合更新，错因类型映射固定枚举', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await _insertSubject(db, 'chinese', '语文');
      await db
          .into(db.questionRecords)
          .insert(_question('q1', subjectId: 'chinese', subject: '语文'));
      await db
          .into(db.questionRecords)
          .insert(_question('q2', subjectId: 'chinese', subject: '语文'));
      final service = WrongWordsService(db);
      await service.replaceForQuestion(
          'q1',
          const [
            WrongWordRecord(word: '帝', errorType: '形近'),
            WrongWordRecord(word: '辞', errorType: '同音'),
          ],
          subjectId: 'chinese',
          grade: 3);
      await service.replaceForQuestion(
          'q2',
          const [
            WrongWordRecord(word: '帝', errorType: '漏写'),
          ],
          subjectId: 'chinese',
          grade: 3);
      var stats = await service.aggregate(subjectId: 'chinese');
      expect(stats.firstWhere((s) => s.word == '帝').count, 2);
      expect(stats.firstWhere((s) => s.word == '辞').count, 1);

      await (db.delete(db.questionRecords)..where((t) => t.id.equals('q1')))
          .go();
      stats = await service.aggregate(subjectId: 'chinese');
      expect(stats.firstWhere((s) => s.word == '帝').count, 1);
      expect(stats.any((s) => s.word == '辞'), isFalse);

      expect(WrongWordRecord.fromJson({'word': '帝', 'errorType': '错别字'}),
          const WrongWordRecord(word: '帝', errorType: '形近'));
    });
  });

  group('F9 种子知识点规范化', () {
    test('同年级重名点不误合并，位置前缀可按主题名召回，种子升级后映射与关联保留',
        () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await _insertSubject(db, 'math', '数学');
      await _insertSubject(db, 'chinese', '语文');
      await _insertPoint(db,
          id: 'p_g3',
          name: '平均数',
          subjectId: 'math',
          grade: 3,
          domain: '统计');
      await _insertPoint(db,
          id: 'p_g4',
          name: '平均数',
          subjectId: 'math',
          grade: 4,
          domain: '统计');
      await _insertPoint(db,
          id: 'p_poem',
          name: '语文园地·古诗文积累',
          subjectId: 'chinese',
          grade: 3,
          domain: '古诗文');
      final taxonomy = TaxonomyRepository(db);
      final governance =
          KnowledgePointGovernanceService(db: db, taxonomy: taxonomy);
      final custom = await governance.findOrCreate(
        subjectId: 'chinese',
        name: '早发白帝城',
        grade: 3,
        domain: '古诗文',
        source: 'ai_created',
      );
      await KnowledgePointNormalizer.syncAll(db);

      final norms = await db.select(db.knowledgePointNormalizations).get();
      expect(norms.map((n) => n.knowledgePointId),
          containsAll(<String>['p_g3', 'p_g4', 'p_poem', custom.point.id]));
      expect(
          norms.firstWhere((n) => n.knowledgePointId == 'p_poem').normalizedName,
          '古诗文积累');

      // 查重连同年级判断：不同年级的同名种子点不得误合并/误复用。
      expect(
          (await governance.findExisting(
                  subjectId: 'math', name: '平均数', grade: 3))
              ?.id,
          'p_g3');
      expect(
          (await governance.findExisting(
                  subjectId: 'math', name: '平均数', grade: 4))
              ?.id,
          'p_g4');
      expect(await governance.findExisting(
              subjectId: 'math', name: '平均数', grade: 5),
          isNull);
      // 位置名前缀点可用主题名召回。
      expect(
          (await governance.findExisting(
                  subjectId: 'chinese', name: '古诗文积累', grade: 3))
              ?.id,
          'p_poem');

      await db.into(db.questionRecords).insert(
          _question('q1', subjectId: 'chinese', subject: '语文'));
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: 'p_poem',
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );

      // 模拟种子升级改名：重新规范化映射，原关联与用户层点保留。
      await (db.update(db.knowledgePoints)
            ..where((t) => t.id.equals('p_poem')))
          .write(
        const KnowledgePointsCompanion(
          name: Value('语文园地·古诗文积累(修订)'),
        ),
      );
      await KnowledgePointNormalizer.syncAll(db);
      final updatedNorm = await (db.select(db.knowledgePointNormalizations)
            ..where((t) => t.knowledgePointId.equals('p_poem')))
          .getSingle();
      expect(updatedNorm.normalizedName, '古诗文积累（修订）');
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links.single.knowledgePointId, 'p_poem');
      final customAfter = await taxonomy.getPoint(custom.point.id);
      expect(customAfter, isNotNull);
      expect(customAfter!.source, 'ai_created');
    });
  });

  group('F8 备份与恢复', () {
    test('备份恢复包含用户层知识点、兜底关联、规范化映射与错字记录', () async {
      final source = AppDatabase.memory();
      final target = AppDatabase.memory();
      addTearDown(source.close);
      addTearDown(target.close);
      await _insertSubject(source, 'chinese', '语文');
      await _insertSubject(target, 'chinese', '语文');
      final taxonomy = TaxonomyRepository(source);
      final governance =
          KnowledgePointGovernanceService(db: source, taxonomy: taxonomy);
      final custom = await governance.findOrCreate(
        subjectId: 'chinese',
        name: '早发白帝城',
        grade: 3,
        domain: '古诗文',
        source: 'ai_created',
      );
      final fallback = await governance.ensureFallbackPoint(
        subjectId: 'chinese',
        subjectName: '语文',
        grade: 3,
        domain: '古诗文',
      );
      await source.into(source.questionRecords).insert(_question('q1',
          subjectId: 'chinese', subject: '语文'));
      await source.into(source.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: fallback.point.id,
              role: const Value('primary'),
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      await source.into(source.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: custom.point.id,
              role: const Value('secondary'),
              source: const Value('ai_created'),
              createdAt: DateTime.utc(2026, 12, 1),
              updatedAt: DateTime.utc(2026, 12, 1),
            ),
          );
      await WrongWordsService(source).replaceForQuestion(
          'q1', const [WrongWordRecord(word: '帝', errorType: '形近')],
          subjectId: 'chinese', grade: 3);
      await KnowledgePointNormalizer.syncAll(source);

      final exported = await BackupService(source).exportBackup();
      final summary = await BackupService(target, imageDirectoryProvider: () async {
        return Directory.systemTemp.createTempSync('stage_f_backup_');
      }).restoreBackup(exported.bytes);
      expect(summary.questionCount, 1);

      final targetPoints = await target.select(target.knowledgePoints).get();
      expect(targetPoints.map((p) => p.id),
          containsAll(<String>[custom.point.id, fallback.point.id]));
      final targetLinks = await target.select(target.questionKnowledgePoints).get();
      expect(targetLinks.map((l) => l.knowledgePointId),
          containsAll(<String>[custom.point.id, fallback.point.id]));
      final targetWords = await target.select(target.wrongWords).get();
      expect(targetWords.single.word, '帝');
      final targetStats =
          await WrongWordsService(target).aggregate(subjectId: 'chinese');
      expect(targetStats.single.count, 1);
      final targetNorms =
          await target.select(target.knowledgePointNormalizations).get();
      expect(targetNorms.map((n) => n.knowledgePointId),
          contains(custom.point.id));
    });
  });
}
