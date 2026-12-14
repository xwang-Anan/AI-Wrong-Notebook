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
    await addLink('kpLocked', locked: true);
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
    expect(rolled!.version, 1);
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
}
