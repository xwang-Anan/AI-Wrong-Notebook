import 'package:drift/drift.dart' show OrderingTerm, Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide GeneratedExercise, QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/question_batch_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/repositories/review_log_repository.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_controller.dart';

void main() {
  late AppDatabase db;
  late DriftQuestionRepository repo;
  final now = DateTime.utc(2026, 12, 15);

  QuestionRecord buildRecord(String id, {String text = '题目'}) {
    return QuestionRecord(
      id: id,
      imagePath: '/tmp/$id.jpg',
      subject: Subject.math,
      extractedQuestionText: '$text$id',
      normalizedQuestionText: '$text$id',
      contentFormat: QuestionContentFormat.plain,
      tags: const <String>[],
      createdAt: now,
      updatedAt: now,
      lastReviewedAt: now,
      reviewCount: 0,
      isFavorite: false,
      contentStatus: ContentStatus.ready,
      masteryLevel: MasteryLevel.newQuestion,
      analysisResult: const AnalysisResult(
        finalAnswer: '答案',
        steps: <String>[],
        aiTags: <String>[],
        knowledgePoints: <String>[],
        mistakeReason: '',
        studyAdvice: '',
      ),
    );
  }

  Future<void> seedQuestion(String id) async {
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: id,
            subject: 'math',
            originalText: '题目$id',
            correctedText: '题目$id',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            subjectId: const Value('math'),
          ),
        );
  }

  Future<void> seedExercises(String questionId) async {
    await db.into(db.generatedExercises).insert(
          GeneratedExercisesCompanion.insert(
            id: '$questionId-round-1-exercise-1',
            questionId: questionId,
            generationMode: const Value('practice'),
            orderIndex: const Value(0),
            difficulty: '基础',
            question: '种子题题干',
            answer: 'A',
            explanation: const Value('种子题解析'),
            optionsJson: const Value('["A. 1","B. 2"]'),
            roundIndex: const Value(1),
            roundTotal: const Value(1),
            knowledgePointId: const Value('kp1'),
            source: const Value('seed'),
            seedQuestionId: const Value('seed-1'),
            analysisVersion: const Value('v2'),
            qualityStatus: const Value('fresh'),
            createdAt: now,
          ),
        );
    await db.into(db.generatedExercises).insert(
          GeneratedExercisesCompanion.insert(
            id: '$questionId-round-1-exercise-2',
            questionId: questionId,
            generationMode: const Value('practice'),
            orderIndex: const Value(1),
            difficulty: '标准',
            question: '变式题题干',
            answer: 'B',
            explanation: const Value('变式题解析'),
            optionsJson: const Value('["A. 1","B. 2"]'),
            roundIndex: const Value(1),
            roundTotal: const Value(2),
            knowledgePointId: const Value('kp2'),
            source: const Value('variant'),
            seedQuestionId: const Value('seed-2'),
            analysisVersion: const Value('v3'),
            qualityStatus: const Value('stale_analysis'),
            createdAt: now,
          ),
        );
  }

  Future<List<dynamic>> exerciseRows(String questionId) {
    return (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(questionId))
          ..orderBy([(t) => OrderingTerm.asc(t.id)]))
        .get();
  }

  void expectMetadataPreserved(List<dynamic> rows) {
    expect(rows, hasLength(2));
    expect(rows[0].id, 'q1-round-1-exercise-1');
    expect(rows[0].knowledgePointId, 'kp1');
    expect(rows[0].source, 'seed');
    expect(rows[0].seedQuestionId, 'seed-1');
    expect(rows[0].analysisVersion, 'v2');
    expect(rows[0].qualityStatus, 'fresh');
    expect(rows[1].id, 'q1-round-1-exercise-2');
    expect(rows[1].knowledgePointId, 'kp2');
    expect(rows[1].source, 'variant');
    expect(rows[1].seedQuestionId, 'seed-2');
    expect(rows[1].analysisVersion, 'v3');
    expect(rows[1].qualityStatus, 'stale_analysis');
  }

  setUp(() async {
    db = AppDatabase.memory();
    repo = DriftQuestionRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  test('saveDraft 不删除已有练习，内存对象缺练习列表也保留全部元数据', () async {
    await seedQuestion('q1');
    await seedExercises('q1');

    final loaded = (await repo.getById('q1'))!;
    await repo.saveDraft(
      loaded.copyWith(customTags: const <String>['新标签'], savedExercises: const []),
    );

    final reloaded = await repo.getById('q1');
    expect(reloaded!.customTags, contains('新标签'));
    expectMetadataPreserved(await exerciseRows('q1'));
  });

  test('update 修改题目文本不删除练习题及元数据', () async {
    await seedQuestion('q1');
    await seedExercises('q1');

    final loaded = (await repo.getById('q1'))!;
    await repo.update(loaded.copyWith(normalizedQuestionText: '修改后的题干'));

    final reloaded = await repo.getById('q1');
    expect(reloaded!.normalizedQuestionText, '修改后的题干');
    expectMetadataPreserved(await exerciseRows('q1'));
  });

  test('批量加标签与复习状态变更走局部 update，练习题元数据不变', () async {
    await seedQuestion('q1');
    await seedExercises('q1');

    final batch = QuestionBatchService(db, repo);
    await batch.addTags(['q1'], ['课堂', '重点']);
    final controller = ReviewController(
      repository: repo,
      logRepository: InMemoryReviewLogRepository(),
    );
    await controller.markMastered('q1');

    final reloaded = await repo.getById('q1');
    expect(reloaded!.customTags, containsAll(['课堂', '重点']));
    expect(reloaded.masteryLevel, MasteryLevel.mastered);
    expect(reloaded.reviewCount, 1);
    expectMetadataPreserved(await exerciseRows('q1'));
  });

  test('批量加标签和复习标记不调用整题保存（局部 update 路径）', () async {
    final fake = _RecordingQuestionRepository(buildRecord('q1'));
    final batch = QuestionBatchService(db, fake);
    await batch.addTags(['q1'], ['标签A']);

    final review = ReviewController(
      repository: fake,
      logRepository: InMemoryReviewLogRepository(),
    );
    await review.markReviewing('q1');

    expect(fake.updateCustomTagsCalls, 1);
    expect(fake.updateReviewStateCalls, 1);
    expect(fake.saveDraftCalls, 0);
    expect(fake.saveDraftsCalls, 0);
    expect(fake.updateCalls, 0);
  });

  test('saveDraft upsert 练习题时完整写入元数据字段', () async {
    await seedQuestion('q1');
    final loaded = (await repo.getById('q1'))!;
    await repo.saveDraft(
      loaded.copyWith(
        savedExercises: <GeneratedExercise>[
          GeneratedExercise(
            id: 'in-memory-id',
            questionId: 'q1',
            generationMode: ExerciseGenerationMode.practice,
            difficulty: '基础',
            question: '模型题题干',
            answer: 'A',
            explanation: '解析',
            createdAt: now,
            order: 0,
            roundIndex: 1,
            knowledgePointId: 'kp9',
            source: 'seed',
            seedQuestionId: 'seed-9',
            analysisVersion: 'v9',
            qualityStatus: 'stale_analysis',
          ),
        ],
      ),
    );

    final rows = await exerciseRows('q1');
    expect(rows, hasLength(1));
    expect(rows.single.id, 'in-memory-id');
    expect(rows.single.knowledgePointId, 'kp9');
    expect(rows.single.source, 'seed');
    expect(rows.single.seedQuestionId, 'seed-9');
    expect(rows.single.analysisVersion, 'v9');
    expect(rows.single.qualityStatus, 'stale_analysis');
  });

  test('upsert 时内存模型缺少元数据不清空数据库已有元数据', () async {
    await seedQuestion('q1');
    await seedExercises('q1');
    final loaded = (await repo.getById('q1'))!;
    // 模拟旧调用方：内存练习对象没带知识点/来源等字段。
    final legacy = loaded.savedExercises
        .map(
          (e) => GeneratedExercise(
            id: e.id,
            questionId: e.questionId,
            generationMode: e.generationMode,
            difficulty: e.difficulty,
            question: '更新后的题干',
            answer: e.answer,
            explanation: e.explanation,
            createdAt: e.createdAt,
            order: e.order,
            roundIndex: e.roundIndex,
            roundTotal: e.roundTotal,
            options: e.options,
          ),
        )
        .toList();
    await repo.saveDraft(loaded.copyWith(savedExercises: legacy));

    final rows = await exerciseRows('q1');
    expectMetadataPreserved(rows);
    expect(rows[0].question, '更新后的题干');
  });

  test('批量保存事务化：任一失败整批回滚并返回明确错误', () async {
    await db.customStatement(
      "CREATE TRIGGER fail_q2 BEFORE INSERT ON question_records "
      "WHEN NEW.id = 'q2' BEGIN SELECT RAISE(ABORT, 'forced_q2_failure'); END",
    );
    final q1 = buildRecord('q1');
    final q2 = buildRecord('q2');

    await expectLater(
      repo.saveDrafts([q1, q2]),
      throwsA(
        isA<QuestionSaveException>().having(
          (e) => e.message,
          'message',
          allOf(contains('第 2 题'), contains('整批已回滚')),
        ),
      ),
    );
    expect(await repo.listAll(), isEmpty);

    await db.customStatement('DROP TRIGGER fail_q2');
    await repo.saveDrafts([q1, q2]);
    expect(
      (await repo.listAll()).map((e) => e.id).toSet(),
      <String>{'q1', 'q2'},
    );
  });
}

class _RecordingQuestionRepository implements QuestionRepository {
  _RecordingQuestionRepository(this.record);

  QuestionRecord record;
  int saveDraftCalls = 0;
  int saveDraftsCalls = 0;
  int updateCalls = 0;
  int saveExercisesCalls = 0;
  int updateCustomTagsCalls = 0;
  int updateReviewStateCalls = 0;

  @override
  Future<void> saveDraft(QuestionRecord record) async {
    saveDraftCalls++;
    this.record = record;
  }

  @override
  Future<void> saveDrafts(List<QuestionRecord> records) async {
    saveDraftsCalls++;
  }

  @override
  Future<List<QuestionRecord>> listAll() async => <QuestionRecord>[record];

  @override
  Future<QuestionRecord?> getById(String id) async => record.id == id ? record : null;

  @override
  Future<void> delete(String id) async {}

  @override
  Future<void> update(QuestionRecord record) async {
    updateCalls++;
    this.record = record;
  }

  @override
  Future<void> saveExercises(
    String questionId,
    List<GeneratedExercise> exercises,
  ) async {
    saveExercisesCalls++;
    if (record.id != questionId) {
      throw QuestionSaveException('练习题保存失败：题目不存在（$questionId）');
    }
    record = record.copyWith(savedExercises: exercises);
  }

  @override
  Future<int> updateCustomTags(String id, List<String> customTags) async {
    updateCustomTagsCalls++;
    if (record.id != id) return 0;
    record = record.copyWith(customTags: customTags);
    return 1;
  }

  @override
  Future<int> updateReviewState(
    String id, {
    required MasteryLevel masteryLevel,
    required int reviewCount,
  }) async {
    updateReviewStateCalls++;
    if (record.id != id) return 0;
    record = record.copyWith(masteryLevel: masteryLevel, reviewCount: reviewCount);
    return 1;
  }
}
