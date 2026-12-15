import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';

void main() {
  late AppDatabase db;
  late AnalysisVersionService service;
  final baseTime = DateTime(2026, 2, 20, 9);

  setUp(() async {
    db = AppDatabase.memory();
    var tick = 0;
    service = AnalysisVersionService(db, clock: () => baseTime.add(Duration(minutes: tick++)));
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '1+1=',
            correctedText: '1+1=',
            masteryLevel: 'notMastered',
            contentStatus: 'active',
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> addLink(String kp, {String role = 'primary', bool locked = false, int version = 1}) {
    return db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: kp,
            role: Value(role),
            locked: Value(locked),
            analysisVersion: Value(version),
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );
  }

  Future<void> addExercise(String id, {String? kp, String? analysisVersion}) {
    return db.into(db.generatedExercises).insert(
          GeneratedExercisesCompanion.insert(
            id: id,
            questionId: 'q1',
            difficulty: 'standard',
            question: '同类型题 $id',
            answer: 'A',
            knowledgePointId: Value(kp),
            analysisVersion: Value(analysisVersion),
            createdAt: baseTime,
          ),
        );
  }

  test('保存多版本解析并按版本号倒序读取', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
      model: 'deepseek-flash',
      promptVersion: 'p1',
    );
    await addExercise('e1', kp: 'kp1', analysisVersion: '1');

    final second = await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v2', 'primaryKnowledgePointId': 'kp2'},
      source: AnalysisVersionService.sourceFollowupRevision,
      model: 'deepseek-flash',
      promptVersion: 'p2',
    );
    expect(second.version, 2);

    final versions = await service.versionsOf('q1');
    expect(versions.map((v) => v.version).toList(), [2, 1]);
    expect(versions[0].source, 'followup_revision');
    expect(versions[0].promptVersion, 'p2');
    expect((await service.latest('q1'))!.version, 2);

    final question = await (db.select(db.questionRecords)..where((t) => t.id.equals('q1')))
        .getSingle();
    expect(jsonDecode(question.aiAnalysisJson!), {'analysis': 'v2', 'primaryKnowledgePointId': 'kp2'});
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => '${l.knowledgePointId}/${l.role}/${l.analysisVersion}').toList(), ['kp2/primary/2']);
    // 旧版练习因知识点变化被标记为过期。
    final e1 = await (db.select(db.generatedExercises)..where((t) => t.id.equals('e1'))).getSingle();
    expect(e1.qualityStatus, AnalysisVersionService.staleQualityStatus);
  });

  test('回滚到旧版本会恢复解析与知识点，锁定分类保持不变', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
    );
    await addLink('kpLocked', role: 'secondary', locked: true);
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {
        'analysis': 'v2',
        'primaryKnowledgePointId': 'kp2',
        'secondaryKnowledgePointIds': ['kp3'],
      },
    );
    var links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => l.knowledgePointId).toSet(), {'kp2', 'kp3', 'kpLocked'});

    final rolled = await service.rollback('q1', 1);
    expect(rolled, isNotNull);
    expect(rolled!.version, 3);
    expect(rolled.source, AnalysisVersionService.sourceRollback);
    final question = await (db.select(db.questionRecords)..where((t) => t.id.equals('q1')))
        .getSingle();
    expect(jsonDecode(question.aiAnalysisJson!), {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'});
    links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => l.knowledgePointId).toSet(), {'kp1', 'kpLocked'});
    expect(await service.rollback('q1', 99), isNull);
  });

  test('isExerciseFresh：版本或知识点与当前解析不一致时视为过期', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
    );
    expect(
      await service.isExerciseFresh(
        questionId: 'q1',
        exerciseAnalysisVersion: '1',
        exerciseKnowledgePointId: 'kp1',
      ),
      isTrue,
    );
    expect(
      await service.isExerciseFresh(
        questionId: 'q1',
        exerciseAnalysisVersion: '1',
        exerciseKnowledgePointId: 'kp2',
      ),
      isFalse,
    );

    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v2', 'primaryKnowledgePointId': 'kp1'},
    );
    expect(
      await service.isExerciseFresh(
        questionId: 'q1',
        exerciseAnalysisVersion: '1',
        exerciseKnowledgePointId: 'kp1',
      ),
      isFalse,
    );
  });

  test('回滚追加新版本而不是改写历史，可再次回滚', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
    );
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v2', 'primaryKnowledgePointId': 'kp2'},
    );

    final rolled = await service.rollback('q1', 1);
    expect(rolled!.version, 3);
    expect(rolled.source, AnalysisVersionService.sourceRollback);
    expect((await service.versionsOf('q1')).map((v) => v.version).toList(),
        [3, 2, 1]);
    final afterFirst = await service.latest('q1');
    expect(jsonDecode(afterFirst!.resultJson)['analysis'], 'v1');

    final again = await service.rollback('q1', 2);
    expect(again!.version, 4);
    final latest = await service.latest('q1');
    expect(jsonDecode(latest!.resultJson)['analysis'], 'v2');
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => l.knowledgePointId).toList(), ['kp2']);
  });

  test('无分类字段的新版本不会清空既有知识点关联', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
    );
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v2'},
    );
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => l.knowledgePointId).toList(), ['kp1']);
  });

  test('锁定 primary 与新解析冲突时保留锁定分类并写入待整理', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
    );
    await addLink('kpLocked', locked: true);
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {
        'analysis': 'v2',
        'primaryKnowledgePointId': 'kp2',
        'secondaryKnowledgePointIds': ['kp3'],
      },
    );
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    final primaryLinks =
        links.where((l) => l.role == 'primary').map((l) => l.knowledgePointId).toList();
    expect(primaryLinks, ['kpLocked']);
    expect(links.any((l) => l.locked && l.knowledgePointId == 'kpLocked'), isTrue);
    expect(links.map((l) => l.knowledgePointId).toSet(), {'kpLocked', 'kp3'});
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q1')))
        .getSingleOrNull();
    expect(pending, isNotNull);
    final decoded = jsonDecode(pending!.value) as Map<String, dynamic>;
    expect((decoded['ai'] as Map<String, dynamic>)['primaryKnowledgePointId'], 'kp2');
    expect(decoded['conflictLockedPrimaryId'], 'kpLocked');
  });

  test('saveVersion 事务失败时版本行与题目解析均不落库', () async {
    await db.customStatement(
      'CREATE TRIGGER fail_q_update BEFORE UPDATE ON question_records '
      "BEGIN SELECT RAISE(ABORT, 'boom'); END;",
    );
    await expectLater(
      service.saveVersion(
        questionId: 'q1',
        resultJson: {'analysis': 'v1', 'primaryKnowledgePointId': 'kp1'},
      ),
      throwsA(anything),
    );
    expect(await service.versionsOf('q1'), isEmpty);
    final question = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q1')))
        .getSingle();
    expect(question.aiAnalysisJson, isNull);
  });

  test('回滚损坏的版本数据时抛出明确错误', () async {
    await service.saveVersion(
      questionId: 'q1',
      resultJson: {'analysis': 'v1'},
    );
    await db.customStatement(
      "UPDATE analyses SET result_json = 'not-json' WHERE question_id = 'q1'",
    );
    await expectLater(
      service.rollback('q1', 1),
      throwsA(isA<AnalysisVersionException>()),
    );
  });
}
