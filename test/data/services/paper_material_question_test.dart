import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_attempt_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_generation_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late PaperCandidateService candidates;
  late PaperRepository repository;
  late PaperGenerationService generator;

  setUp(() async {
    db = AppDatabase.memory();
    now = DateTime(2026, 2, 20, 10);
    candidates = PaperCandidateService(db);
    repository = PaperRepository(db, clock: () => now);
    generator = PaperGenerationService(
      db,
      candidateService: candidates,
      repository: repository,
      clock: () => now,
    );
    await _seedMaterialQuestions(db, now);
  });

  tearDown(() async {
    await db.close();
  });

  test('材料题候选携带共享原文与页引用，原文只存一份', () async {
    const blueprint = PaperBlueprint(
      title: '材料题卷',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 2,
      totalScore: 20,
    );
    final list = await candidates.loadCandidates(blueprint);
    final originals = list.where((c) => c.source == 'original').toList();
    expect(originals, hasLength(2));
    for (final c in originals) {
      expect(c.materialId, 'mat1');
      expect(PaperSnapshot.hasMaterial(c.snapshot), isTrue);
      expect(PaperSnapshot.materialId(c.snapshot), 'mat1');
      expect(PaperSnapshot.materialTitle(c.snapshot), '春天材料');
      expect(PaperSnapshot.materialText(c.snapshot), contains('材料正文'));
      expect(PaperSnapshot.materialPages(c.snapshot), hasLength(1));
      expect(c.prompt, contains('根据材料'));
    }
  });

  test('组卷把同一材料的多个小问作为原子题组，不会只选走一题', () async {
    final tooSmall = await generator.generate(
      blueprint: const PaperBlueprint(
        title: '只够一题的卷',
        subjectId: 'math',
        grade: 9,
        semester: '上学期',
        knowledgePointIds: ['kp1'],
        totalQuestions: 1,
        totalScore: 10,
      ),
      random: Random(1),
    );
    expect(tooSmall.items, isEmpty);
    expect(tooSmall.selection.isComplete, isFalse);

    final result = await generator.generate(
      blueprint: const PaperBlueprint(
        title: '完整材料题卷',
        subjectId: 'math',
        grade: 9,
        semester: '上学期',
        knowledgePointIds: ['kp1'],
        totalQuestions: 2,
        totalScore: 20,
        difficultyRatios: {'basic': 1.0},
      ),
      random: Random(1),
    );
    expect(result.selection.isComplete, isTrue);
    expect(result.items, hasLength(2));
    expect(result.items.map((i) => i.candidate.questionId).toSet(),
        {'q1', 'q2'});

    final persisted = await repository.itemsOf(result.paper.id);
    expect(persisted, hasLength(2));
    for (final item in persisted) {
      final snapshot =
          jsonDecode(item.questionSnapshotJson) as Map<String, dynamic>;
      expect(snapshot['materialId'], 'mat1');
      expect((snapshot['material'] as Map)['text'], contains('材料正文'));
      expect((snapshot['material'] as Map)['pages'], hasLength(1));
    }
  });

  test('同原文换问法的变式题携带材料，新材料新题不挂原题材料', () async {
    await db.into(db.generatedExercises).insert(
          GeneratedExercisesCompanion.insert(
            id: 'ex-same',
            questionId: 'q1',
            generationMode: const Value('materialRequestion'),
            difficulty: 'standard',
            question: '同材料新问法：文中“春天”指的是什么？\nA. 季节\nB. 节日',
            answer: 'A',
            explanation: const Value('同义替换'),
            optionsJson: const Value('["季节","节日"]'),
            knowledgePointId: const Value('kp1'),
            createdAt: now,
          ),
        );
    await db.into(db.generatedExercises).insert(
          GeneratedExercisesCompanion.insert(
            id: 'ex-new',
            questionId: 'q1',
            generationMode: const Value('materialNewPassage'),
            difficulty: 'standard',
            question: '新材料：秋天到了，落叶飘落。\n问：落叶的季节是？\nA. 春\nB. 秋',
            answer: 'B',
            explanation: const Value('新材料新题'),
            optionsJson: const Value('["春","秋"]'),
            knowledgePointId: const Value('kp1'),
            createdAt: now,
          ),
        );

    const blueprint = PaperBlueprint(
      title: '变式',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 4,
      totalScore: 40,
    );
    final list = await candidates.loadCandidates(blueprint);
    final variants = list.where((c) => c.source == 'variant').toList();
    expect(variants, hasLength(2));
    final same = variants.firstWhere((c) => c.exerciseId == 'ex-same');
    expect(same.materialId, 'mat1');
    expect(PaperSnapshot.materialText(same.snapshot), contains('材料正文'));
    expect(same.snapshot['generationMode'], 'materialRequestion');

    final fresh = variants.firstWhere((c) => c.exerciseId == 'ex-new');
    expect(fresh.materialId, isNull);
    expect(PaperSnapshot.hasMaterial(fresh.snapshot), isFalse);
    expect(fresh.prompt, contains('新材料'));
    expect(fresh.snapshot['generationMode'], 'materialNewPassage');
  });

  test('材料题做卷提交后 attempts 逐小问记录并关联材料 id', () async {
    final result = await generator.generate(
      blueprint: const PaperBlueprint(
        title: '材料题作答卷',
        subjectId: 'math',
        grade: 9,
        semester: '上学期',
        knowledgePointIds: ['kp1'],
        totalQuestions: 2,
        totalScore: 20,
        difficultyRatios: {'basic': 1.0},
      ),
      random: Random(2),
    );
    final items = await repository.itemsOf(result.paper.id);
    final attemptService =
        PaperAttemptService(db, papers: repository, clock: () => now);
    final attempt = await attemptService.startAttempt(result.paper.id);
    final answers = <String, String>{
      for (final item in items) item.id: 'A',
    };
    await attemptService.submitAttempt(
      attemptId: attempt.id,
      answers: answers,
      durationSeconds: 60,
    );

    final rows = await db.select(db.attempts).get();
    expect(rows, hasLength(2));
    expect(rows.every((r) => r.materialId == 'mat1'), isTrue);
    expect(rows.map((r) => r.questionId).toSet(), {'q1', 'q2'});
    expect(rows.every((r) => r.paperItemId != null), isTrue);
  });
}

Future<void> _seedMaterialQuestions(AppDatabase db, DateTime now) async {
  await db.into(db.subjects).insert(
        SubjectsCompanion.insert(
          id: 'math',
          name: '数学',
          isSeed: const Value(true),
        ),
      );
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: 'kp1',
          subjectId: 'math',
          name: '阅读理解',
          grade: 9,
          semester: '上学期',
        ),
      );
  await db.into(db.stimulusMaterials).insert(
        StimulusMaterialsCompanion.insert(
          id: 'mat1',
          subjectId: 'math',
          materialType: const Value('text'),
          title: const Value('春天材料'),
          ocrText: const Value('材料正文：春天来了，万物复苏。'),
          fingerprint: 'fp-mat1',
          createdAt: now,
          updatedAt: now,
        ),
      );
  await db.into(db.materialPages).insert(
        MaterialPagesCompanion.insert(
          id: 'page1',
          materialId: 'mat1',
          pageOrder: 1,
          imagePath: const Value('img/mat1-page1.jpg'),
          imageHash: const Value('hash-page1'),
          recognitionStatus: const Value('done'),
        ),
      );
  await _insertQuestion(db, now, 'q1', 'mat1', '1. 根据材料，春天来了会怎样？\nA. 万物复苏\nB. 万物凋零');
  await _insertQuestion(db, now, 'q2', 'mat1', '2. 根据材料，文章描写的是哪个季节？\nA. 春天\nB. 冬天');
}

Future<void> _insertQuestion(
  AppDatabase db,
  DateTime now,
  String id,
  String materialId,
  String prompt,
) async {
  final analysis = <String, dynamic>{
    'finalAnswer': 'A',
    'steps': ['步骤一'],
    'reconstructedQuestionText': prompt,
    'reconstructedOptions': <String, dynamic>{
      'A': prompt.contains('春天') ? '春天' : '万物复苏',
      'B': prompt.contains('春天') ? '冬天' : '万物凋零',
    },
    'mistakeReason': '粗心',
    'studyAdvice': '多读材料',
  };
  await db.into(db.questionRecords).insert(
        QuestionRecordsCompanion.insert(
          id: id,
          subject: 'math',
          originalImagePath: Value('img/$id.jpg'),
          originalText: '材料题$id',
          correctedText: '材料题$id',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
          aiAnalysisJson: Value(jsonEncode(analysis)),
          questionType: const Value('choice'),
          difficulty: const Value('basic'),
          subjectId: const Value('math'),
          materialId: Value(materialId),
        ),
      );
  await db.into(db.questionKnowledgePoints).insert(
        QuestionKnowledgePointsCompanion.insert(
          questionId: id,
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
