import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';

void main() {
  late AppDatabase db;
  late MasteryService service;
  DateTime fixedNow = DateTime(2026, 2, 20, 10);

  setUp(() async {
    fixedNow = DateTime(2026, 2, 20, 10);
    db = AppDatabase.memory();
    service = MasteryService(db, clock: () => fixedNow);
    await db.batch((batch) {
      batch.insertAll(db.knowledgePoints, [
        KnowledgePointsCompanion.insert(
          id: 'kp-fraction',
          subjectId: 'math',
          name: '分数加法',
          grade: 5,
          semester: '上学期',
        ),
        KnowledgePointsCompanion.insert(
          id: 'kp-multiply',
          subjectId: 'math',
          name: '乘法分配律',
          grade: 5,
          semester: '上学期',
        ),
      ]);
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('记录作答会写入 attempts、attempt_knowledge_points 与 knowledge_mastery',
      () async {
    final result = await service.recordAttempt(
      questionId: 'q-1',
      isCorrect: true,
      context: 'review',
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction'),
        AttemptKnowledgeLink(
            knowledgePointId: 'kp-multiply', role: 'secondary', weight: 0.6),
      ],
    );
    expect(result.attemptId, isNotEmpty);
    expect(result.knowledgePointIds.toSet(), {'kp-fraction', 'kp-multiply'});
    expect(result.masteryByPoint['kp-fraction']!.score, closeTo(1.0, 1e-9));

    final attempts = await db.select(db.attempts).get();
    expect(attempts.length, 1);
    expect(attempts.single.questionId, 'q-1');
    expect(attempts.single.isCorrect, isTrue);

    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links.length, 2);

    final masteryRows = await db.select(db.knowledgeMastery).get();
    expect(masteryRows.map((r) => r.knowledgePointId).toSet(),
        {'kp-fraction', 'kp-multiply'});

    final snapshot = await service.masteryFor('kp-fraction');
    expect(snapshot, isNotNull);
    expect(snapshot!.evidenceCount, 1);
    expect(snapshot.cause, contains('近 1 次正确 1 次'));
  });

  test('同一知识点按角色去重，重复作答累积证据并重算掌握度', () async {
    await service.recordAttempt(
      questionId: 'q-1',
      isCorrect: false,
      errorType: '计算错误',
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
      createdAt: fixedNow.subtract(const Duration(days: 1)),
    );
    await service.recordAttempt(
      questionId: 'q-2',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction'),
        AttemptKnowledgeLink(
            knowledgePointId: 'kp-fraction', role: 'secondary'),
      ],
    );
    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links.length, 3); // 第一次 1 条 + 第二次 2 条（角色不同）

    final snapshot = await service.masteryFor('kp-fraction');
    expect(snapshot!.evidenceCount, 3);
    expect(snapshot.score, greaterThan(0.4));
    expect(snapshot.score, lessThan(1.0));
    expect(snapshot.cause, contains('主要错因：计算错误'));
  });

  test('recordAttemptForQuestion 依据 question_knowledge_points 关联知识点', () async {
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q-1',
            knowledgePointId: 'kp-fraction',
            role: const Value('primary'),
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
    final recorded = await service.recordAttemptForQuestion(
      questionId: 'q-1',
      isCorrect: false,
      context: 'practice',
      errorType: '概念不清',
    );
    expect(recorded.knowledgePointIds, ['kp-fraction']);
    final attempt = (await db.select(db.attempts).get()).single;
    expect(attempt.context, 'practice');
    expect(attempt.errorType, '概念不清');

    final link = (await db.select(db.attemptKnowledgePoints).get()).single;
    expect(link.weight, 1.0);
    expect(link.role, 'primary');
  });

  test('J11：降级题掌握度权重 0.5，原题重练不写入知识点关联', () async {
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q-1',
            knowledgePointId: 'kp-fraction',
            role: const Value('primary'),
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
    await service.recordAttemptForQuestion(
      questionId: 'q-1',
      isCorrect: true,
      context: 'practice',
      generationLevel: ExerciseGenerationLevel.degraded,
    );
    final degradedLinks = await db.select(db.attemptKnowledgePoints).get();
    expect(degradedLinks, hasLength(1));
    expect(degradedLinks.single.weight, closeTo(0.5, 1e-9));

    await service.recordAttemptForQuestion(
      questionId: 'q-1',
      exerciseId: 'ex-retry',
      isCorrect: true,
      context: 'practice',
      generationLevel: ExerciseGenerationLevel.originalRetry,
    );
    final attempts = await db.select(db.attempts).get();
    expect(attempts, hasLength(2));
    expect(attempts.any((a) => a.exerciseId == 'ex-retry'), isTrue);
    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links, hasLength(1));
  });

  test('U7 试卷降级题行被删除后仍按主考点 0.5 权重标识低置信', () async {
    await service.recordAttempt(
      questionId: 'q-1',
      exerciseId: 'ex-deleted',
      context: 'paper',
      isCorrect: true,
      knowledgePoints: const <AttemptKnowledgeLink>[
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction', weight: 0.5),
      ],
    );
    final snapshot = await service.masteryFor('kp-fraction');
    expect(snapshot, isNotNull);
    expect(snapshot!.score, lessThanOrEqualTo(0.84));
    expect(snapshot.cause, contains('仅有降级生成题答对证据'));
  });

  test('P3 家长改判覆盖最近练习题作答并重算掌握度', () async {
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q-1',
            knowledgePointId: 'kp-fraction',
            role: const Value('primary'),
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        );
    await service.recordAttemptForQuestion(
      questionId: 'q-1',
      exerciseId: 'ex-1',
      isCorrect: false,
      context: 'exercise',
    );
    expect((await service.masteryFor('kp-fraction'))!.score, 0);

    final overridden = await service.overrideLatestExerciseAttempt(
      questionId: 'q-1',
      exerciseId: 'ex-1',
      isCorrect: true,
    );
    expect(overridden, isNotNull);
    final attempts = await db.select(db.attempts).get();
    expect(attempts, hasLength(1));
    expect(attempts.single.isCorrect, isTrue);
    final snapshot = await service.masteryFor('kp-fraction');
    expect(snapshot!.evidenceCount, 1);
    expect(snapshot.score, closeTo(1.0, 1e-9));
  });

  test('pending 结果不计入掌握度统计', () async {
    await service.recordAttempt(
      questionId: 'q-1',
      isCorrect: null,
      result: 'pending',
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    final snapshot = await service.masteryFor('kp-fraction');
    expect(snapshot!.evidenceCount, 0);
    expect(snapshot.score, 0);
  });

  test('科目薄弱知识点排序：掌握度低/错误的排在前面并附带依据', () async {
    await service.recordAttempt(
      questionId: 'q-1',
      isCorrect: false,
      errorType: '计算错误',
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-multiply')
      ],
      createdAt: fixedNow.subtract(const Duration(days: 2)),
    );
    await service.recordAttempt(
      questionId: 'q-2',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
      createdAt: fixedNow.subtract(const Duration(days: 2)),
    );
    final ranked = await service.rankedWeakPointsForSubject('math');
    expect(ranked.length, 2);
    expect(ranked.first.knowledgePointId, 'kp-multiply');
    expect(ranked.first.reason, contains('未掌握 1 题'));
    expect(ranked.last.knowledgePointId, 'kp-fraction');
    expect(ranked.last.masteryScore, closeTo(1.0, 1e-9));
  });

  test('作答会更新知识点复习计划：到期答对翻倍、同日不翻倍、答错重置为 1 天', () async {
    await service.recordAttempt(
      questionId: 'q-1',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    var schedule = await service.scheduleFor('kp-fraction');
    expect(schedule!.intervalDays, 1);
    expect(schedule.reviewCount, 1);
    expect(schedule.nextReviewAt, fixedNow.add(const Duration(days: 1)));
    expect(schedule.lastReviewedAt, fixedNow);

    // 6.5：同日重复答对不连续翻倍。
    await service.recordAttempt(
      questionId: 'q-2',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    schedule = await service.scheduleFor('kp-fraction');
    expect(schedule!.intervalDays, 1);
    expect(schedule.reviewCount, 1);

    // 到期后再答对，间隔翻倍。
    fixedNow = fixedNow.add(const Duration(days: 1));
    await service.recordAttempt(
      questionId: 'q-3',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    schedule = await service.scheduleFor('kp-fraction');
    expect(schedule!.intervalDays, 2);
    expect(schedule.reviewCount, 2);

    // 到期后答错重置为 1 天。
    fixedNow = fixedNow.add(const Duration(days: 2));
    await service.recordAttempt(
      questionId: 'q-4',
      isCorrect: false,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    schedule = await service.scheduleFor('kp-fraction');
    expect(schedule!.intervalDays, 1);
    expect(schedule.reviewCount, 3);

    expect(
      (await service.dueForReview(now: fixedNow))
          .where((r) => r.knowledgePointId == 'kp-fraction'),
      isEmpty,
    );
    expect(
      (await service.dueForReview(now: fixedNow.add(const Duration(days: 1))))
          .map((r) => r.knowledgePointId),
      contains('kp-fraction'),
    );
  });

  test('D2：自评按 0.3 权重计入掌握度且不推进复习计划', () async {
    await service.recordAttempt(
      context: 'practice',
      isCorrect: false,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    await service.recordAttempt(
      context: 'self_assess',
      isCorrect: true,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-fraction')
      ],
    );
    final snapshot = await service.masteryFor('kp-fraction');
    // 0.3 / (1.0 + 0.3) = 0.2307...；若自评按满权重则会变成 0.5。
    expect(snapshot!.score, closeTo(0.3 / 1.3, 1e-9));
    expect(await service.scheduleFor('kp-fraction'), isNull);
    expect(await db.select(db.knowledgePointSchedules).get(), isEmpty);
  });
}
