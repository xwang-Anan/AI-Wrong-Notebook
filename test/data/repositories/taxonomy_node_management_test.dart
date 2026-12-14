import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';

void main() {
  late AppDatabase db;
  late TaxonomyRepository repo;
  final now = DateTime.utc(2026, 9, 1);

  setUp(() async {
    db = AppDatabase.memory();
    repo = TaxonomyRepository(db);
    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(
            id: 'math',
            name: '数学',
            sortOrder: const Value(0),
          ),
        );
    await db.batch((b) {
      b.insertAll(db.knowledgePoints, [
        KnowledgePointsCompanion.insert(
          id: 'p1',
          subjectId: 'math',
          name: '等式性质',
          grade: 7,
          semester: '上学期',
          domain: const Value('代数'),
          source: const Value('seed'),
          isSeed: const Value(true),
        ),
        KnowledgePointsCompanion.insert(
          id: 'p2',
          subjectId: 'math',
          name: '一元一次方程',
          grade: 7,
          semester: '下学期',
          domain: const Value('代数'),
          source: const Value('seed'),
          isSeed: const Value(true),
        ),
      ]);
      b.insert(db.questionRecords, QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '题目',
            correctedText: '',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            subjectId: const Value('math'),
          ));
      b.insert(db.generatedExercises, GeneratedExercisesCompanion.insert(
            id: 'ex1',
            questionId: 'q1',
            difficulty: 'standard',
            question: '变式题',
            answer: 'A',
            createdAt: now,
            knowledgePointId: const Value('p1'),
          ));
      b.insert(db.seedQuestions, SeedQuestionsCompanion.insert(
            id: 's1',
            topicId: 'p1',
            prompt: '种子题',
            answer: const Value('1'),
          ));
      b.insert(db.knowledgeMastery, KnowledgeMasteryCompanion.insert(
            knowledgePointId: 'p1',
            score: const Value(0.4),
            evidenceCount: const Value(2),
            evaluatedAt: now,
          ));
      b.insert(db.knowledgePointSchedules,
          KnowledgePointSchedulesCompanion.insert(
            knowledgePointId: 'p1',
            updatedAt: now,
            nextReviewAt: Value(now.add(const Duration(days: 1))),
          ));
      b.insert(db.questionKnowledgePoints,
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: 'p1',
            role: const Value('primary'),
            confidence: const Value(1.0),
            source: const Value('manual'),
            locked: const Value(true),
            createdAt: now,
            updatedAt: now,
          ));
      b.insert(db.attempts, AttemptsCompanion.insert(
            id: 'a1',
            createdAt: now,
          ));
      b.insert(db.attemptKnowledgePoints,
          AttemptKnowledgePointsCompanion.insert(
            attemptId: 'a1',
            knowledgePointId: 'p1',
          ));
      b.insert(db.papers, PapersCompanion.insert(
            id: 'paper1',
            title: '卷',
            createdAt: now,
            updatedAt: now,
          ));
      b.insert(db.paperItems, PaperItemsCompanion.insert(
            id: 'pi1',
            paperId: 'paper1',
            knowledgePointId: const Value('p1'),
          ));
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('自建知识点可新增、重命名并显示', () async {
    final point = await repo.addCustomPoint(
      id: 'c1',
      subjectId: 'math',
      name: '自定义节点',
      grade: 7,
      semester: '上学期',
      domain: '代数',
    );
    expect(point.isSeed, isFalse);
    var list = await repo.listVisiblePoints(subjectId: 'math');
    expect(list.any((p) => p.id == 'c1' && p.name == '自定义节点'), isTrue);

    await repo.renamePoint('c1', '新名字');
    list = await repo.listVisiblePoints(subjectId: 'math');
    expect(list.firstWhere((p) => p.id == 'c1').name, '新名字');
  });

  test('重命名与隐藏种子节点写入覆盖层', () async {
    await repo.renamePoint('p1', '等式的性质');
    var list = await repo.listVisiblePoints(subjectId: 'math');
    expect(list.firstWhere((p) => p.id == 'p1').name, '等式的性质');
    final override = await (db.select(db.knowledgePointOverrides)
          ..where((t) => t.knowledgePointId.equals('p1')))
        .getSingle();
    expect(override.customName, '等式的性质');

    await repo.setPointHidden('p1', true);
    list = await repo.listVisiblePoints(subjectId: 'math');
    expect(list.any((p) => p.id == 'p1'), isFalse);
  });

  test('合并知识点迁移题目、作答、变式、掌握度、计划、种子题与试卷项', () async {
    await repo.mergePoints(sourceId: 'p1', targetId: 'p2');

    expect(
      await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.knowledgePointId.equals('p2'))
            ..where((t) => t.questionId.equals('q1')))
          .get(),
      hasLength(1),
    );
    expect(
      await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.knowledgePointId.equals('p1')))
          .get(),
      isEmpty,
    );
    expect(
      (await (db.select(db.generatedExercises)
                ..where((t) => t.id.equals('ex1')))
              .getSingle())
          .knowledgePointId,
      'p2',
    );
    expect(
      (await (db.select(db.seedQuestions)
                ..where((t) => t.id.equals('s1')))
              .getSingle())
          .topicId,
      'p2',
    );
    expect(
      (await (db.select(db.knowledgeMastery)
                ..where((t) => t.knowledgePointId.equals('p2')))
              .getSingle())
          .score,
      0.4,
    );
    expect(
      (await (db.select(db.knowledgePointSchedules)
                ..where((t) => t.knowledgePointId.equals('p2')))
              .getSingle())
          .knowledgePointId,
      'p2',
    );
    expect(
      (await (db.select(db.paperItems)
                ..where((t) => t.id.equals('pi1')))
              .getSingle())
          .knowledgePointId,
      'p2',
    );
    expect(
      await (db.select(db.attemptKnowledgePoints)
            ..where((t) => t.knowledgePointId.equals('p2')))
          .get(),
      hasLength(1),
    );
    final alias = await (db.select(db.taxonomyAliases)
          ..where((t) => t.oldId.equals('p1')))
        .getSingle();
    expect(alias.newId, 'p2');
    expect(alias.aliasType, 'merge');
    // 种子源节点被隐藏（写覆盖层）而非删除。
    final source = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals('p1')))
        .getSingle();
    expect(source.isActive, isTrue);
    final hidden = await (db.select(db.knowledgePointOverrides)
          ..where((t) => t.knowledgePointId.equals('p1')))
        .getSingle();
    expect(hidden.hidden, isTrue);
  });

  test('移动题目关联到目标节点并保留锁定', () async {
    final moved = await repo.moveQuestionLinks(
      questionId: 'q1',
      fromPointId: 'p1',
      toPointId: 'p2',
    );
    expect(moved, isTrue);
    expect(
      await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.knowledgePointId.equals('p1')))
          .get(),
      isEmpty,
    );
    final link = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.knowledgePointId.equals('p2'))
          ..where((t) => t.questionId.equals('q1')))
        .getSingle();
    expect(link.locked, isTrue);
    expect(link.source, 'manual');

    // 再次移动一个不存在的关联返回 false。
    expect(
      await repo.moveQuestionLinks(
        questionId: 'q1',
        fromPointId: 'p1',
        toPointId: 'p2',
      ),
      isFalse,
    );
  });
}
