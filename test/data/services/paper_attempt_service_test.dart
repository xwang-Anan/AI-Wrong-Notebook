import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_attempt_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/variant_wrong_question_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late PaperRepository repository;
  late PaperAttemptService service;
  late PaperRow paper;
  late List<PaperItemRow> items;

  setUp(() async {
    db = AppDatabase.memory();
    now = DateTime(2026, 2, 20, 10);
    repository = PaperRepository(db, clock: () => now);
    service = PaperAttemptService(db, papers: repository, clock: () => now);
    await _seedData(db, now);
    paper = await _createPaper(repository, now);
    items = await repository.itemsOf(paper.id);
  });

  tearDown(() async {
    await db.close();
  });

  PaperItemRow itemOf(String? seedId, String? questionId) {
    return items.firstWhere((i) =>
        (seedId != null && i.seedQuestionId == seedId) ||
        (questionId != null && i.questionId == questionId));
  }

  test('startAttempt 始终复用未提交作答，不因超时自动放弃', () async {
    final first = await service.startAttempt(paper.id);
    expect(first.status, 'in_progress');
    expect(first.totalCount, 3);

    final second = await service.startAttempt(paper.id);
    expect(second.id, first.id);

    now = now.add(const Duration(minutes: 2));
    final third = await service.startAttempt(paper.id);
    expect(third.id, first.id);
    final old = await service.byId(first.id);
    expect(old!.status, 'in_progress');
    expect(old.lastActivityAt, now);

    // 已提交后再次开始会创建新的作答。
    await service.submitAttempt(attemptId: first.id, answers: const {});
    now = now.add(const Duration(minutes: 1));
    final next = await service.startAttempt(paper.id);
    expect(next.id, isNot(first.id));
  });

  test('T8 提交整卷：选择题本地判分，填空无判题能力保持待确认，解答题待自评，并回写 attempts 与掌握度', () async {
    final attempt = await service.startAttempt(paper.id);
    final choice = itemOf('s1', null);
    final numeric = itemOf('s2', null);
    final solution = itemOf(null, 'q1');

    final submitted = await service.submitAttempt(
      attemptId: attempt.id,
      answers: <String, String>{
        choice.id: 'A',
        numeric.id: '3',
        solution.id: '我的证明过程',
      },
      durationSeconds: 100,
    );
    expect(submitted.status, 'submitted');
    expect(submitted.submittedAt, isNotNull);
    expect(submitted.totalCount, 3);
    expect(submitted.correctCount, 1);
    expect(submitted.totalScore, closeTo(10, 1e-9));
    expect(submitted.durationSeconds, 100);

    final attemptItems = await service.itemsOf(attempt.id);
    final byItem = {for (final r in attemptItems) r.paperItemId: r};
    expect(byItem[choice.id]!.isCorrect, isTrue);
    expect(byItem[choice.id]!.score, closeTo(10, 1e-9));
    expect(byItem[numeric.id]!.isCorrect, isNull);
    expect(byItem[numeric.id]!.score, isNull);
    expect(byItem[solution.id]!.isCorrect, isNull);
    expect(byItem[solution.id]!.score, isNull);
    expect(byItem[solution.id]!.userAnswer, '我的证明过程');
    expect(byItem[choice.id]!.attemptId, isNotNull);

    final attempts = await db.select(db.attempts).get();
    expect(attempts.where((a) => a.context == 'paper'), hasLength(3));
    expect(attempts.where((a) => a.result == 'graded'), hasLength(1));
    expect(attempts.where((a) => a.result == 'pending'), hasLength(2));
    final pending = attempts.where((a) => a.result == 'pending').toList();
    expect(pending.map((a) => a.questionId), contains('q1'));
    final pendingSolution = pending.firstWhere((a) => a.questionId == 'q1');
    expect(pendingSolution.userAnswer, '我的证明过程');

    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links.where((l) => l.knowledgePointId == 'kp1'), hasLength(3));

    final mastery = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.equals('kp1')))
        .getSingle();
    expect(mastery.evidenceCount, 1);
    // 6.5：做卷不推进知识点复习计划。
    final schedules = await db.select(db.knowledgePointSchedules).get();
    expect(schedules, isEmpty);

    // 重复提交不改变结果。
    final again = await service.submitAttempt(
      attemptId: attempt.id,
      answers: <String, String>{choice.id: 'B'},
    );
    expect(again.totalScore, closeTo(10, 1e-9));
  });

  test('T8 自评补判：解答题改为正确后更新成绩、升级 pending attempt 并重算掌握度（填空仍待确认不计证据）', () async {
    final attempt = await service.startAttempt(paper.id);
    final choice = itemOf('s1', null);
    final numeric = itemOf('s2', null);
    final solution = itemOf(null, 'q1');
    await service.submitAttempt(
      attemptId: attempt.id,
      answers: <String, String>{
        choice.id: 'A',
        numeric.id: '3',
        solution.id: '我的证明过程',
      },
    );

    final assessed = await service.selfAssessItem(
      attemptId: attempt.id,
      paperItemId: solution.id,
      correct: true,
    );
    expect(assessed.totalScore, closeTo(20, 1e-9));
    expect(assessed.correctCount, 2);

    final attemptItems = await service.itemsOf(attempt.id);
    final solutionRow =
        attemptItems.firstWhere((r) => r.paperItemId == solution.id);
    expect(solutionRow.isCorrect, isTrue);
    expect(solutionRow.score, closeTo(10, 1e-9));

    final attemptRow = await (db.select(db.attempts)
          ..where((t) => t.id.equals(solutionRow.attemptId!)))
        .getSingle();
    expect(attemptRow.result, 'graded');
    expect(attemptRow.isCorrect, isTrue);
    expect(attemptRow.context, 'self_assess');
    expect(await db.select(db.knowledgePointSchedules).get(), isEmpty);

    final mastery = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.equals('kp1')))
        .getSingle();
    expect(mastery.evidenceCount, 2);

    // 已判定的题再次自评不会覆盖或重复计分。
    final again = await service.selfAssessItem(
      attemptId: attempt.id,
      paperItemId: solution.id,
      correct: false,
    );
    expect(again.totalScore, closeTo(20, 1e-9));
    expect(again.correctCount, 2);
  });

  test('提供解答题判分回调时，提交阶段直接判分', () async {
    final judging = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required String prompt,
        required String userAnswer,
        required String correctAnswer,
        required List<String> options,
      }) async =>
          true,
    );
    final attempt = await judging.startAttempt(paper.id);
    final choice = itemOf('s1', null);
    final numeric = itemOf('s2', null);
    final solution = itemOf(null, 'q1');
    final submitted = await judging.submitAttempt(
      attemptId: attempt.id,
      answers: <String, String>{
        choice.id: 'A',
        numeric.id: '2',
        solution.id: '我的证明过程',
      },
    );
    expect(submitted.correctCount, 3);
    expect(submitted.totalScore, closeTo(30, 1e-9));
    final attemptItems = await judging.itemsOf(attempt.id);
    final solutionRow =
        attemptItems.firstWhere((r) => r.paperItemId == solution.id);
    expect(solutionRow.isCorrect, isTrue);
    final attempts = await db.select(db.attempts).get();
    expect(attempts.where((a) => a.result == 'pending'), isEmpty);
  });

  test('D3：AI 判分在事务外执行，判分回调仍可并发访问数据库', () async {
    var queriedDuringJudge = false;
    final judging = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required String prompt,
        required String userAnswer,
        required String correctAnswer,
        required List<String> options,
      }) async {
        final subjects = await db.select(db.subjects).get();
        queriedDuringJudge = subjects.isNotEmpty;
        return true;
      },
    );
    final attempt = await judging.startAttempt(paper.id);
    final solution = itemOf(null, 'q1');
    final submitted = await judging.submitAttempt(
      attemptId: attempt.id,
      answers: <String, String>{solution.id: '我的证明过程'},
    );
    expect(queriedDuringJudge, isTrue);
    expect(submitted.status, 'submitted');
  });

  test('D3：并发提交保持幂等，只落库一套作答明细与 attempts', () async {
    final judging = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required String prompt,
        required String userAnswer,
        required String correctAnswer,
        required List<String> options,
      }) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return true;
      },
    );
    final attempt = await judging.startAttempt(paper.id);
    final choice = itemOf('s1', null);
    final numeric = itemOf('s2', null);
    final solution = itemOf(null, 'q1');
    final answers = <String, String>{
      choice.id: 'A',
      numeric.id: '3',
      solution.id: '我的证明过程',
    };
    final results = await Future.wait([
      judging.submitAttempt(attemptId: attempt.id, answers: answers),
      judging.submitAttempt(attemptId: attempt.id, answers: answers),
    ]);
    expect(results.every((r) => r.status == 'submitted'), isTrue);
    final rows = await judging.itemsOf(attempt.id);
    expect(rows, hasLength(3));
    final attempts = await db.select(db.attempts).get();
    expect(attempts.where((a) => a.context == 'paper'), hasLength(3));
  });

  test('J11：试卷作答按生成等级缩放掌握度权重，原题重练不写知识点关联', () async {
    PaperSelectedItem itemFor(String level) {
      final parsed = ExerciseGenerationLevel.values
          .firstWhere((item) => item.name == level);
      final snapshot = <String, dynamic>{
        'prompt': '题目 $level',
        'options': <Map<String, String>>[
          {'key': 'A', 'text': '1'},
          {'key': 'B', 'text': '2'},
        ],
        'answer': 'A',
        'explanation': '',
        'questionType': 'choice',
        'difficulty': 'standard',
        'knowledgePointId': 'kp1',
        'source': 'variant',
        'exerciseId': 'ex-$level',
        'generationLevel': level,
      };
      return PaperSelectedItem(
        candidate: PaperCandidate(
          source: 'variant',
          exerciseId: 'ex-$level',
          generationLevel: parsed,
          knowledgePointId: 'kp1',
          difficulty: 'standard',
          questionType: 'choice',
          prompt: '题目 $level',
          answer: 'A',
          snapshot: snapshot,
        ),
        priorityScore: 1,
        reason: 'J11',
        points: 10,
      );
    }

    final levelPaper = await repository.createPaper(
      blueprint: const PaperBlueprint(
        title: 'J11 等级权重',
        subjectId: 'math',
        knowledgePointIds: ['kp1'],
        totalQuestions: 3,
        totalScore: 30,
      ),
      items: [
        itemFor('strict'),
        itemFor('degraded'),
        itemFor('originalRetry'),
      ],
      source: 'test',
      status: 'ready',
      note: 'J11',
    );
    final attempt = await service.startAttempt(levelPaper.id);
    final levelItems = await repository.itemsOf(levelPaper.id);
    final answers = <String, String>{
      for (final item in levelItems) item.id: 'A',
    };
    final submitted = await service.submitAttempt(
      attemptId: attempt.id,
      answers: answers,
    );
    expect(submitted.status, 'submitted');
    final paperAttempts = await db
        .select(db.attempts)
        .get()
        .then((rows) => rows.where((a) => a.context == 'paper').toList());
    expect(paperAttempts, hasLength(3));
    expect(
      paperAttempts.any((a) => a.exerciseId == 'ex-originalRetry'),
      isTrue,
    );
    final links = await db.select(db.attemptKnowledgePoints).get();
    expect(links, hasLength(2));
    expect(links.map((l) => l.weight).toSet(), {1.0, 0.5});
  });

  test('T8 选择/填空语义判题：内容答案与字母互认，填空判错与异常分别落错/待确认', () async {
    final choicePaper = await _createSingleItemPaper(
      repository,
      questionType: 'choice',
      prompt: '1+2=?',
      answer: '3',
      options: const <Map<String, String>>[
        {'key': 'A', 'text': '2'},
        {'key': 'B', 'text': '3'},
      ],
    );
    final choiceAttempt = await service.startAttempt(choicePaper.id);
    final choiceItem = (await repository.itemsOf(choicePaper.id)).single;
    await service.submitAttempt(
      attemptId: choiceAttempt.id,
      answers: <String, String>{choiceItem.id: 'B'},
    );
    final choiceRows = await service.itemsOf(choiceAttempt.id);
    expect(choiceRows.single.isCorrect, isTrue, reason: '内容答案“3”与用户字母“B”应互认');

    final fillPaper = await _createSingleItemPaper(
      repository,
      questionType: 'fill',
      prompt: '计算 5/3 的值',
      answer: '5/3',
    );
    final fillItem = (await repository.itemsOf(fillPaper.id)).single;

    final wrongJudging = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required String prompt,
        required String userAnswer,
        required String correctAnswer,
        required List<String> options,
      }) async =>
          false,
    );
    final wrongAttempt = await wrongJudging.startAttempt(fillPaper.id);
    await wrongJudging.submitAttempt(
      attemptId: wrongAttempt.id,
      answers: <String, String>{fillItem.id: '1.6'},
    );
    expect(
        (await wrongJudging.itemsOf(wrongAttempt.id)).single.isCorrect, isFalse,
        reason: '语义判题明确 false 时才落错');

    final throwing = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required String prompt,
        required String userAnswer,
        required String correctAnswer,
        required List<String> options,
      }) async =>
          throw StateError('judge unavailable'),
    );
    final pendingAttempt = await throwing.startAttempt(fillPaper.id);
    await throwing.submitAttempt(
      attemptId: pendingAttempt.id,
      answers: <String, String>{fillItem.id: '1.6'},
    );
    final pendingRow = (await throwing.itemsOf(pendingAttempt.id)).single;
    expect(pendingRow.isCorrect, isNull);
    expect(pendingRow.score, isNull);
  });

  test('U10 变式题普通答对保留错题，改判按单次错次撤销/恢复且不整删', () async {
    final snapshot = <String, dynamic>{
      'prompt': '变式：若 x+2=5 则 x=?',
      'options': <Map<String, String>>[
        {'key': 'A', 'text': '3'},
        {'key': 'B', 'text': '4'},
      ],
      'answer': 'A',
      'explanation': 'x=3',
      'questionType': 'choice',
      'difficulty': 'standard',
      'knowledgePointId': 'kp1',
      'source': 'variant',
      'exerciseId': 'vex1',
    };
    final variantPaper = await repository.createPaper(
      blueprint: const PaperBlueprint(
        title: 'U10 变式改判',
        subjectId: 'math',
        knowledgePointIds: ['kp1'],
        totalQuestions: 1,
        totalScore: 10,
      ),
      items: <PaperSelectedItem>[
        PaperSelectedItem(
          candidate: PaperCandidate(
            source: 'variant',
            exerciseId: 'vex1',
            knowledgePointId: 'kp1',
            difficulty: 'standard',
            questionType: 'choice',
            prompt: '变式：若 x+2=5 则 x=?',
            answer: 'A',
            snapshot: snapshot,
          ),
          priorityScore: 1,
          reason: 'U10',
          points: 10,
        ),
      ],
    );
    final item = (await repository.itemsOf(variantPaper.id)).single;
    Future<QuestionRecord> variantRecord() async {
      final rows = await (db.select(db.questionRecords)
            ..where((t) => t.source
                .equals(VariantWrongQuestionService.sourcePaperVariant)))
          .get();
      expect(rows, hasLength(1));
      return rows.single;
    }

    // 第一次答错：自动建变式错题，并落库可重做选项。
    final first = await service.startAttempt(variantPaper.id);
    await service.submitAttempt(
      attemptId: first.id,
      answers: <String, String>{item.id: 'B'},
    );
    var record = await variantRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);
    final redoExercises = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(record.id)))
        .get();
    expect(redoExercises, hasLength(1));
    expect(redoExercises.single.optionsJson, '["A. 3","B. 4"]');
    final loaded = await DriftQuestionRepository(db).getById(record.id);
    expect(loaded!.savedExercises.single.options, ['A. 3', 'B. 4']);

    // 第二次普通答对：不删已有变式错题。
    final second = await service.startAttempt(variantPaper.id);
    await service.submitAttempt(
      attemptId: second.id,
      answers: <String, String>{item.id: 'A'},
    );
    record = await variantRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);

    // 改判第二次为错：错次 +1。
    await service.regradeItem(
      attemptId: second.id,
      paperItemId: item.id,
      correct: false,
    );
    record = await variantRecord();
    expect(record.reviewCount, 2);
    var secondAttempt = (await service.byId(second.id))!;
    expect(secondAttempt.correctCount, 0);
    expect(secondAttempt.totalScore, 0);

    // 改判第二次为对：只撤销本次错次（2 -> 1）。
    await service.regradeItem(
      attemptId: second.id,
      paperItemId: item.id,
      correct: true,
    );
    record = await variantRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);
    secondAttempt = (await service.byId(second.id))!;
    expect(secondAttempt.correctCount, 1);
    expect(secondAttempt.totalScore, 10);

    // 改判第一次为对：归零软删除保留记录，再改判为错可恢复。
    await service.regradeItem(
      attemptId: first.id,
      paperItemId: item.id,
      correct: true,
    );
    record = await variantRecord();
    expect(record.reviewCount, 0);
    expect(record.deletedAt, isNotNull);
    await service.regradeItem(
      attemptId: first.id,
      paperItemId: item.id,
      correct: false,
    );
    record = await variantRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);
  });

  test('U10 原题普通答对不删已有错题，改判只增减本次错次', () async {
    final judged = PaperAttemptService(
      db,
      papers: repository,
      clock: () => now,
      solutionJudge: ({
        required prompt,
        required userAnswer,
        required correctAnswer,
        required options,
      }) async =>
          userAnswer == correctAnswer,
    );
    final original = items.firstWhere((i) => i.source == 'original');
    Future<QuestionRecord> originalRecord() async {
      return (db.select(db.questionRecords)..where((t) => t.id.equals('q1')))
          .getSingle();
    }

    final first = await judged.startAttempt(paper.id);
    await judged.submitAttempt(
      attemptId: first.id,
      answers: <String, String>{original.id: '错误过程'},
    );
    var record = await originalRecord();
    expect(record.reviewCount, 1);

    // 普通答对不改写原错题（也不删除）。
    final second = await judged.startAttempt(paper.id);
    await judged.submitAttempt(
      attemptId: second.id,
      answers: <String, String>{original.id: '证明略'},
    );
    record = await originalRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);

    // 改判第一次为对：撤销本次错次但不删除原错题。
    await judged.regradeItem(
      attemptId: first.id,
      paperItemId: original.id,
      correct: true,
    );
    record = await originalRecord();
    expect(record.reviewCount, 0);
    expect(record.deletedAt, isNull);

    // 改判第二次为错：补回本次错次。
    await judged.regradeItem(
      attemptId: second.id,
      paperItemId: original.id,
      correct: false,
    );
    record = await originalRecord();
    expect(record.reviewCount, 1);
    expect(record.deletedAt, isNull);
  });
}

Future<PaperRow> _createSingleItemPaper(
  PaperRepository repository, {
  required String questionType,
  required String prompt,
  required String answer,
  List<Map<String, String>> options = const <Map<String, String>>[],
}) {
  final snapshot = <String, dynamic>{
    'prompt': prompt,
    'options': options,
    'answer': answer,
    'explanation': '',
    'questionType': questionType,
    'difficulty': 'standard',
    'knowledgePointId': 'kp1',
    'source': 'seed',
  };
  return repository.createPaper(
    blueprint: const PaperBlueprint(
      title: 'T8 单题',
      subjectId: 'math',
      knowledgePointIds: ['kp1'],
      totalQuestions: 1,
      totalScore: 10,
    ),
    items: [
      PaperSelectedItem(
        candidate: PaperCandidate(
          source: 'seed',
          seedQuestionId: 'tx1',
          knowledgePointId: 'kp1',
          difficulty: 'standard',
          questionType: questionType,
          prompt: prompt,
          answer: answer,
          snapshot: snapshot,
        ),
        priorityScore: 1,
        reason: 'test',
        points: 10,
      ),
    ],
  );
}

Future<PaperRow> _createPaper(PaperRepository repository, DateTime now) async {
  PaperSelectedItem item(String source, {String? seedId, String? questionId}) {
    final snapshot = source == 'seed'
        ? <String, dynamic>{
            'prompt': seedId == 's1' ? '种子选择题 1+1=?' : '计算 2+3',
            'options': seedId == 's1'
                ? <Map<String, String>>[
                    {'key': 'A', 'text': '2'},
                    {'key': 'B', 'text': '3'},
                  ]
                : const <Map<String, String>>[],
            'answer': seedId == 's1' ? 'A' : '2',
            'explanation': '',
            'questionType': seedId == 's1' ? 'choice' : 'fill',
            'difficulty': 'standard',
            'knowledgePointId': 'kp1',
            'source': 'seed',
          }
        : <String, dynamic>{
            'prompt': '证明题：证明 x²-1=0 的根为 ±1',
            'options': const <Map<String, String>>[],
            'answer': '证明略',
            'explanation': '因式分解 (x-1)(x+1)=0',
            'questionType': 'solution',
            'difficulty': 'challenge',
            'knowledgePointId': 'kp1',
            'source': 'original',
            'questionId': 'q1',
          };
    return PaperSelectedItem(
      candidate: PaperCandidate(
        source: source,
        seedQuestionId: seedId,
        questionId: questionId,
        knowledgePointId: 'kp1',
        difficulty: source == 'original' ? 'challenge' : 'standard',
        questionType: source == 'original'
            ? 'solution'
            : (seedId == 's1' ? 'choice' : 'fill'),
        prompt: snapshot['prompt'] as String,
        answer: snapshot['answer'] as String,
        snapshot: snapshot,
      ),
      priorityScore: 1,
      reason: 'test',
      points: 10,
    );
  }

  const blueprint = PaperBlueprint(
    title: '做卷测试',
    subjectId: 'math',
    knowledgePointIds: ['kp1'],
    totalQuestions: 3,
    totalScore: 30,
  );
  return repository.createPaper(
    blueprint: blueprint,
    items: [
      item('seed', seedId: 's1'),
      item('seed', seedId: 's2'),
      item('original', questionId: 'q1'),
    ],
  );
}

Future<void> _seedData(AppDatabase db, DateTime now) async {
  await db.into(db.subjects).insert(
        SubjectsCompanion.insert(
          id: 'math',
          name: '数学',
          colorHex: const Value('#1A4F8B'),
          icon: const Value('calculate'),
          sortOrder: const Value(1),
          isSeed: const Value(true),
        ),
      );
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: 'kp1',
          subjectId: 'math',
          name: '一元二次方程',
          grade: 9,
          semester: '上学期',
        ),
      );
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's1',
          topicId: 'kp1',
          prompt: '1+1=?',
          answer: const Value('A'),
          choicesJson:
              const Value('[{"key":"A","text":"2"},{"key":"B","text":"3"}]'),
          type: const Value('choice'),
          difficulty: const Value('standard'),
        ),
      );
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's2',
          topicId: 'kp1',
          prompt: '计算 2+3',
          answer: const Value('2'),
          type: const Value('numeric'),
          difficulty: const Value('standard'),
        ),
      );
  await db.into(db.questionRecords).insert(
        QuestionRecordsCompanion.insert(
          id: 'q1',
          subject: 'math',
          originalText: '证明题',
          correctedText: '证明题：证明 x²-1=0 的根为 ±1',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
          aiAnalysisJson: const Value(
              '{"finalAnswer":"证明略","steps":["步骤一"],"aiTags":[],"knowledgePoints":["一元二次方程"],"mistakeReason":"","studyAdvice":""}'),
          questionType: const Value('solution'),
          difficulty: const Value('challenge'),
          subjectId: const Value('math'),
        ),
      );
  await db.into(db.questionKnowledgePoints).insert(
        QuestionKnowledgePointsCompanion.insert(
          questionId: 'q1',
          knowledgePointId: 'kp1',
          role: const Value('primary'),
          confidence: const Value(1.0),
          source: const Value('manual'),
          locked: const Value(true),
          createdAt: now,
          updatedAt: now,
        ),
      );
}
