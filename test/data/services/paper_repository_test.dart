import 'dart:convert';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_attempt_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

PaperSelectedItem item(String id, {String source = 'original', double points = 5}) {
  return PaperSelectedItem(
    candidate: PaperCandidate(
      source: source,
      questionId: source == 'original' ? id : null,
      seedQuestionId: source == 'seed' ? id : null,
      knowledgePointId: 'kp1',
      difficulty: 'standard',
      prompt: '题干 $id',
      answer: '答案 $id',
      snapshot: {'prompt': '题干 $id', 'options': ['A', 'B']},
    ),
    priorityScore: 1,
    reason: 'priority',
    points: points,
  );
}

void main() {
  late AppDatabase db;
  late PaperRepository repo;
  late DateTime now;

  setUp(() {
    db = AppDatabase.memory();
    now = DateTime(2026, 2, 20, 10);
    repo = PaperRepository(db, clock: () => now);
  });

  tearDown(() async {
    await db.close();
  });

  PaperBlueprint blueprint() => const PaperBlueprint(
        title: '第五单元复习卷',
        subjectId: 'math',
        grade: 5,
        semester: '上学期',
        knowledgePointIds: ['kp1'],
        totalQuestions: 2,
        totalScore: 100,
        durationMin: 30,
        difficultyRatios: {'basic': 0.5, 'standard': 0.5},
      );

  test('创建试卷时保存蓝图、总分与每题快照', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1'), item('s1', source: 'seed')],
    );
    expect(paper.title, '第五单元复习卷');
    expect(paper.subjectId, 'math');
    expect(paper.totalScore, 100);
    expect(paper.durationMin, 30);
    final savedBlueprint =
        PaperBlueprint.fromJson(jsonDecode(paper.blueprintJson) as Map<String, dynamic>);
    expect(savedBlueprint.subjectId, 'math');
    expect(savedBlueprint.grade, 5);
    expect(savedBlueprint.knowledgePointIds, ['kp1']);

    final items = await repo.itemsOf(paper.id);
    expect(items.length, 2);
    expect(items[0].sortOrder, 1);
    expect(items[0].questionId, 'q1');
    expect(items[0].source, 'original');
    expect(items[0].answerSnapshot, '答案 q1');
    expect(items[0].points, 5);
    final snapshot =
        jsonDecode(items[0].questionSnapshotJson) as Map<String, dynamic>;
    expect(snapshot['prompt'], '题干 q1');
    expect(snapshot['options'], ['A', 'B']);
    expect(snapshot['source'], 'original');
    expect(snapshot['knowledgePointName'], 'kp1');
    expect(snapshot['selectionReason'], 'priority');
    expect(items[1].seedQuestionId, 's1');
    expect(items[1].source, 'seed');

    expect(await repo.listPapers(subjectId: 'math'), hasLength(1));
    expect(await repo.listPapers(subjectId: 'chinese'), isEmpty);
    expect(await repo.listPapers(), hasLength(1));
  });

  test('删题后重排并重新计算总分', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1', points: 40), item('q2', points: 60)],
    );
    var items = await repo.itemsOf(paper.id);
    await repo.removeItem(items[0].id);
    items = await repo.itemsOf(paper.id);
    expect(items.length, 1);
    expect(items.single.questionId, 'q2');
    expect(items.single.sortOrder, 1);
    expect((await repo.byId(paper.id))!.totalScore, 60);
  });

  test('换题、改分与排序会更新卷面且不影响其他题目', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1', points: 30), item('q2', points: 70)],
    );
    final items = await repo.itemsOf(paper.id);

    await repo.replaceItem(
      itemId: items[0].id,
      candidate: PaperCandidate(
        source: 'variant',
        knowledgePointId: 'kp2',
        difficulty: 'challenge',
        prompt: '变式题干',
        answer: '变式答案',
        snapshot: {'prompt': '变式题干'},
      ),
    );
    var after = await repo.itemsOf(paper.id);
    expect(after[0].source, 'variant');
    expect(after[0].questionId, isNull);
    expect(after[0].knowledgePointId, 'kp2');
    expect(after[0].answerSnapshot, '变式答案');
    expect(after[1].answerSnapshot, '答案 q2');

    await repo.updateItemPoints(itemId: after[0].id, points: 50);
    expect((await repo.byId(paper.id))!.totalScore, 120);

    await repo.reorderItems(paperId: paper.id, orderedItemIds: [after[1].id, after[0].id]);
    after = await repo.itemsOf(paper.id);
    expect(after[0].questionId, 'q2');
    expect(after[0].sortOrder, 1);
    expect(after[1].questionId, isNull);
    expect(after[1].sortOrder, 2);
  });

  test('删除试卷同时清理题目行', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1'), item('q2')],
    );
    await repo.deletePaper(paper.id);
    expect(await repo.byId(paper.id), isNull);
    expect(await repo.itemsOf(paper.id), isEmpty);
  });

  test('删卷统一连同作答记录删除且不回滚已写入掌握度', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1')],
    );
    final items = await repo.itemsOf(paper.id);
    await db.into(db.attempts).insert(
          AttemptsCompanion.insert(
            id: 'attempt-row-1',
            paperItemId: Value(items.single.id),
            userAnswer: const Value('B'),
            isCorrect: const Value(false),
            createdAt: now,
          ),
        );
    await db.into(db.attemptKnowledgePoints).insert(
          AttemptKnowledgePointsCompanion.insert(
            attemptId: 'attempt-row-1',
            knowledgePointId: 'kp1',
          ),
        );
    final attempt = await PaperAttemptService(db).startAttempt(paper.id);
    await db.into(db.knowledgeMastery).insert(
          KnowledgeMasteryCompanion.insert(
            knowledgePointId: 'kp1',
            score: const Value(0.75),
            evaluatedAt: now,
          ),
        );

    await repo.deletePaperWithAttempts(paper.id);

    expect(await repo.byId(paper.id), isNull);
    expect(await repo.itemsOf(paper.id), isEmpty);
    expect(await db.select(db.attempts).get(), isEmpty);
    expect(await db.select(db.attemptKnowledgePoints).get(), isEmpty);
    expect(await db.select(db.paperAttempts).get(), isEmpty);
    expect(await db.select(db.paperAttemptItems).get(), isEmpty);
    final mastery = await db.select(db.knowledgeMastery).getSingle();
    expect(mastery.score, 0.75);
    expect(attempt.id, isNotEmpty);
  });

  test('新字段可独立读取（答题记录快照字段确实落库）', () async {
    final paper = await repo.createPaper(
      blueprint: blueprint(),
      items: [item('q1')],
    );
    final items = await repo.itemsOf(paper.id);
    final row = items.single;
    expect(row.unitId, isNull);
    expect(row.knowledgePointId, 'kp1');
    expect(row.answerSnapshot, '答案 q1');
    expect(paper.blueprintJson, isNotEmpty);
  });
}
