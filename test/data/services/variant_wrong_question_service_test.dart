import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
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

  test('T16 变式答对撤销自动建题，改判为错可重新恢复', () async {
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
    expect(await variants(), isEmpty);
    expect(await db.select(db.questionKnowledgePoints).get(), isEmpty);
    expect(first.source, VariantWrongQuestionService.sourcePaperVariant);

    await wrong(exerciseId: 'ex1');
    final restored = await variants();
    expect(restored, hasLength(1));
    expect(restored.single.reviewCount, 1);
  });
}
