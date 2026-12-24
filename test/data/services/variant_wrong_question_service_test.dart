import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/variant_wrong_question_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late VariantWrongQuestionService service;

  setUp(() async {
    db = AppDatabase.memory();
    now = DateTime(2026, 3, 1, 10);
    service = VariantWrongQuestionService(db, clock: () => now);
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
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: 'math',
            originalText: '若 x+2=5 则 x=？',
            correctedText: '若 x+2=5 则 x=？',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            subjectId: const Value('math'),
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  Future<List<QuestionRecord>> variants() {
    return (db.select(db.questionRecords)
          ..where((t) =>
              t.source.equals(VariantWrongQuestionService.sourcePaperVariant)))
        .get();
  }

  Future<void> wrong(
      {String exerciseId = 'ex1', String prompt = '若 x+2=5 则 x='}) {
    return service.applyExerciseOutcome(
      exerciseId: exerciseId,
      prompt: prompt,
      options: const <String>['A. 3', 'B. 4', 'C. 5', 'D. 7'],
      answer: 'A',
      explanation: '两边同时减 2 得 x=3',
      originalQuestionId: 'q1',
      isCorrect: false,
      knowledgePointId: 'kp1',
    );
  }

  test('T16 变式答错自动建错题、关联知识点、错因 inferred 且无手写', () async {
    await wrong();
    final rows = await variants();
    expect(rows, hasLength(1));
    final row = rows.single;
    expect(row.source, VariantWrongQuestionService.sourcePaperVariant);
    expect(row.subjectId, 'math');
    expect(row.errorType, '试卷变式答错');
    expect(row.studentHandwriting ?? '', isEmpty);
    expect(row.parentQuestionId, 'q1');
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links, hasLength(1));
    expect(links.single.knowledgePointId, 'kp1');
    final analysis = AnalysisResult.fromJson(
      jsonDecode(row.aiAnalysisJson!) as Map<String, dynamic>,
    );
    expect(
        analysis.mistakeReasonDetail?.evidence, MistakeReasonEvidence.inferred);
    expect(
        analysis.mistakeReasonDetail?.confidence, MistakeReasonConfidence.low);
  });

  test('T16 同一变式多次答错不重复建题并累加错次', () async {
    await wrong();
    await wrong();
    final rows = await variants();
    expect(rows, hasLength(1));
    expect(rows.single.reviewCount, 2);
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links, hasLength(1));
  });

  test('U10 普通答对保留变式错题，改判按单次错次撤销/恢复（同步旧 T16）', () async {
    await wrong();
    final first = (await variants()).single;
    await wrong(exerciseId: 'ex1');
    expect((await variants()).single.reviewCount, 2);

    await service.applyExerciseOutcome(
      exerciseId: 'ex1',
      prompt: '若 x+2=5 则 x=',
      options: const <String>['A. 3', 'B. 4', 'C. 5', 'D. 7'],
      answer: 'A',
      explanation: '两边同时减 2 得 x=3',
      originalQuestionId: 'q1',
      isCorrect: true,
      knowledgePointId: 'kp1',
    );
    // 普通答对不再撤销自动建题。
    expect((await variants()).single.reviewCount, 2);
    expect((await variants()).single.deletedAt, isNull);

    // 明确改判为对只撤销本次错次（2 -> 1），记录与关联仍在。
    await service.applyExerciseOutcome(
      exerciseId: 'ex1',
      prompt: '若 x+2=5 则 x=',
      options: const <String>['A. 3', 'B. 4', 'C. 5', 'D. 7'],
      answer: 'A',
      explanation: '两边同时减 2 得 x=3',
      originalQuestionId: 'q1',
      isCorrect: true,
      knowledgePointId: 'kp1',
      regrade: true,
    );
    expect((await variants()).single.reviewCount, 1);
    expect((await variants()).single.deletedAt, isNull);
    expect(await db.select(db.questionKnowledgePoints).get(), hasLength(1));

    // 再改判一次归零：软删除保留记录，不整删错题。
    await service.applyExerciseOutcome(
      exerciseId: 'ex1',
      prompt: '若 x+2=5 则 x=',
      options: const <String>['A. 3', 'B. 4', 'C. 5', 'D. 7'],
      answer: 'A',
      explanation: '两边同时减 2 得 x=3',
      originalQuestionId: 'q1',
      isCorrect: true,
      knowledgePointId: 'kp1',
      regrade: true,
    );
    final softDeleted = (await variants()).single;
    expect(softDeleted.reviewCount, 0);
    expect(softDeleted.deletedAt, isNotNull);
    expect(await db.select(db.questionKnowledgePoints).get(), isEmpty);
    expect(first.source, VariantWrongQuestionService.sourcePaperVariant);

    await wrong(exerciseId: 'ex1');
    final restored = await variants();
    expect(restored, hasLength(1));
    expect(restored.single.reviewCount, 1);
    expect(restored.single.deletedAt, isNull);
  });

  test('U10 变式选项落库保存为可重做练习', () async {
    await wrong();
    final row = (await variants()).single;
    final exercise = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(row.id)))
        .getSingle();
    expect(exercise.source, VariantWrongQuestionService.sourcePaperVariant);
    expect(exercise.sourceExerciseId, 'ex1');
    expect(exercise.question, '若 x+2=5 则 x=');
    expect(exercise.answer, 'A');
    expect(exercise.optionsJson, isNotNull);
    expect(exercise.optionsJson, contains('A. 3'));
    expect(exercise.optionsJson, contains('D. 7'));
    expect(exercise.userAnswer, isNull);
    expect(exercise.isCorrect, isNull);
  });

  test('U10 变式再错刷新重做练习选项且重置作答记录', () async {
    await wrong();
    final row = (await variants()).single;
    final redo = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(row.id)))
        .getSingle();
    await (db.update(db.generatedExercises)..where((t) => t.id.equals(redo.id)))
        .write(const GeneratedExercisesCompanion(
      userAnswer: Value('B'),
      isCorrect: Value(false),
    ));
    await wrong(prompt: '若 x+2=5 改为 x+3=6 则 x=');
    final updated = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(row.id)))
        .getSingle();
    expect(updated.question, '若 x+2=5 改为 x+3=6 则 x=');
    expect(updated.userAnswer, isNull);
    expect(updated.isCorrect, isNull);
  });

  test('V4 试卷对象选项统一存为字符串数组并可仓储往返加载', () async {
    await service.applyExerciseOutcome(
      exerciseId: 'vex1',
      prompt: '变式：若 x+2=5 则 x=?',
      options: const <Object?>[
        <String, String>{'key': 'A', 'text': '3'},
        <String, String>{'key': 'B', 'text': '4'},
      ],
      answer: 'A',
      explanation: 'x=3',
      originalQuestionId: 'q1',
      isCorrect: false,
      knowledgePointId: 'kp1',
    );
    final row = (await variants()).single;
    final exercise = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(row.id)))
        .getSingle();
    expect(exercise.optionsJson, '["A. 3","B. 4"]');
    final loaded = await DriftQuestionRepository(db).getById(row.id);
    expect(loaded!.savedExercises.single.options, ['A. 3', 'B. 4']);
    expect(loaded.savedExercises.single.question, '变式：若 x+2=5 则 x=?');
  });
}
