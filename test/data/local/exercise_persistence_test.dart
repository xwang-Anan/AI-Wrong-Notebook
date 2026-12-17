import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide GeneratedExercise, QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

void main() {
  late AppDatabase db;
  late DriftQuestionRepository repo;
  final now = DateTime.utc(2026, 12, 16);

  QuestionRecord record(
    String id, {
    String text = '题目',
    AnalysisResult? analysisResult,
    String? materialId,
    String? displayImagePath,
  }) {
    return QuestionRecord(
      id: id,
      imagePath: '/tmp/$id.jpg',
      displayImagePath: displayImagePath,
      subject: Subject.math,
      extractedQuestionText: text,
      normalizedQuestionText: text,
      contentFormat: QuestionContentFormat.plain,
      tags: const <String>[],
      createdAt: now,
      updatedAt: now,
      lastReviewedAt: now,
      reviewCount: 0,
      isFavorite: false,
      contentStatus: ContentStatus.ready,
      masteryLevel: MasteryLevel.newQuestion,
      analysisResult: analysisResult,
      materialId: materialId,
    );
  }

  GeneratedExercise exercise(
    String id, {
    int round = 1,
    int order = 0,
    String? userAnswer,
    bool? isCorrect,
  }) {
    return GeneratedExercise(
      id: id,
      questionId: 'q1',
      generationMode: ExerciseGenerationMode.practice,
      difficulty: '基础',
      question: '练习题 $id',
      answer: 'A',
      explanation: '解析',
      createdAt: now,
      order: order,
      userAnswer: userAnswer,
      isCorrect: isCorrect,
      roundIndex: round,
      roundTotal: 2,
      roundGroupId: 'q1-round-$round',
    );
  }

  const answer = AnalysisResult(
    finalAnswer: '答案A',
    steps: <String>[],
    aiTags: <String>[],
    knowledgePoints: <String>[],
    mistakeReason: '',
    studyAdvice: '',
  );

  setUp(() {
    db = AppDatabase.memory();
    repo = DriftQuestionRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('saveExercises 持久化后普通 update 不删除练习', () async {
    await repo.saveDraft(record('q1'));
    await repo.saveExercises('q1', <GeneratedExercise>[
      exercise('e-1', order: 0),
      exercise('e-2', order: 1),
    ]);

    final loaded = (await repo.getById('q1'))!;
    expect(loaded.savedExercises, hasLength(2));
    await repo.update(loaded.copyWith(normalizedQuestionText: '修改后'));
    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.normalizedQuestionText, '修改后');
    expect(reloaded.savedExercises, hasLength(2));
  });

  test('saveExercises 同轮次同序号不同 id 的练习不互相覆盖', () async {
    await repo.saveDraft(record('q1'));
    await repo.saveExercises('q1', <GeneratedExercise>[
      exercise('model-id-a', order: 0),
      exercise('model-id-b', order: 0),
    ]);

    final reloaded = (await repo.getById('q1'))!;
    expect(
      reloaded.savedExercises.map((e) => e.id).toSet(),
      <String>{'model-id-a', 'model-id-b'},
    );
  });

  test('saveExercises 持久化答题状态，退出重进仍在', () async {
    await repo.saveDraft(record('q1'));
    await repo.saveExercises('q1', <GeneratedExercise>[
      exercise('e-1', userAnswer: 'B', isCorrect: false),
    ]);

    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.savedExercises.single.userAnswer, 'B');
    expect(reloaded.savedExercises.single.isCorrect, isFalse);
  });

  test('update 普通保存不把已有 analysisResult/materialId/displayImagePath 覆盖为 null',
      () async {
    await repo.saveDraft(record(
      'q1',
      analysisResult: answer,
      materialId: 'material-1',
      displayImagePath: '/tmp/display.jpg',
    ));
    final stale = record('q1', text: '新题干');
    expect(stale.analysisResult, isNull);
    expect(stale.materialId, isNull);
    expect(stale.displayImagePath, isNull);

    await repo.update(stale);
    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.normalizedQuestionText, '新题干');
    expect(reloaded.analysisResult?.finalAnswer, '答案A');
    expect(reloaded.materialId, 'material-1');
    expect(reloaded.displayImagePath, '/tmp/display.jpg');
  });

  test('saveDraft 普通保存同样不把已有元数据覆盖为 null', () async {
    await repo.saveDraft(record(
      'q1',
      analysisResult: answer,
      materialId: 'material-1',
      displayImagePath: '/tmp/display.jpg',
    ));
    await repo.saveDraft(record('q1', text: '新题干2'));

    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.normalizedQuestionText, '新题干2');
    expect(reloaded.analysisResult?.finalAnswer, '答案A');
    expect(reloaded.materialId, 'material-1');
    expect(reloaded.displayImagePath, '/tmp/display.jpg');
  });

  test('saveDraft 普通保存不删除已有练习', () async {
    await repo.saveDraft(record('q1'));
    await repo.saveExercises('q1', <GeneratedExercise>[
      exercise('e-1', order: 0),
      exercise('e-2', order: 1),
    ]);
    await repo.saveDraft(record('q1', text: '普通保存新题干'));

    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.normalizedQuestionText, '普通保存新题干');
    expect(reloaded.savedExercises, hasLength(2));
  });

  test('saveDraft 保留已有练习题答题状态', () async {
    await repo.saveDraft(record('q1'));
    await repo.saveExercises('q1', <GeneratedExercise>[
      exercise('e-1', userAnswer: 'B', isCorrect: true),
    ]);
    await repo.saveDraft(
      record('q1', text: '再次保存').copyWith(
        savedExercises: <GeneratedExercise>[
          exercise('e-1', userAnswer: 'A', isCorrect: false),
        ],
      ),
    );

    final reloaded = (await repo.getById('q1'))!;
    expect(reloaded.savedExercises.single.userAnswer, 'A');
    expect(reloaded.savedExercises.single.isCorrect, isFalse);
  });

  test('saveDraft 单题事务：练习写入失败时新题不落库', () async {
    await db.customStatement(
      "CREATE TRIGGER fail_exercise BEFORE INSERT ON generated_exercises "
      "WHEN NEW.question_id = 'q_tx' BEGIN "
      "SELECT RAISE(ABORT, 'forced_exercise_failure'); END",
    );
    final q = record('q_tx');
    final withExercise = q.copyWith(savedExercises: <GeneratedExercise>[
      exercise('e-1'),
    ]);

    await expectLater(
      repo.saveDraft(withExercise),
      throwsA(isA<QuestionSaveException>()),
    );
    expect(await repo.getById('q_tx'), isNull);
  });

  test('saveDraft 单题事务：练习写入失败时已有题目保持原样', () async {
    await repo.saveDraft(record('q_keep', text: '旧题干'));
    await db.customStatement(
      "CREATE TRIGGER fail_exercise BEFORE INSERT ON generated_exercises "
      "WHEN NEW.question_id = 'q_keep' BEGIN "
      "SELECT RAISE(ABORT, 'forced_exercise_failure'); END",
    );
    final changed = record('q_keep', text: '新题干').copyWith(
      savedExercises: <GeneratedExercise>[
        exercise('e-1'),
      ],
    );

    await expectLater(
      repo.saveDraft(changed),
      throwsA(isA<QuestionSaveException>()),
    );
    final reloaded = (await repo.getById('q_keep'))!;
    expect(reloaded.normalizedQuestionText, '旧题干');
  });
}
