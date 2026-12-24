import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_generation_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

void main() {
  late AppDatabase db;
  late DateTime now;
  late PaperCandidateService candidates;
  late PaperGenerationService generator;
  late PaperRepository repository;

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
    await _seedData(db, now);
  });

  tearDown(() async {
    await db.close();
  });

  test('候选集只包含原题与变式题，不再包含种子题/诊断题', () async {
    const blueprint = PaperBlueprint(
      title: '测试卷',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 4,
      totalScore: 100,
      difficultyRatios: {'basic': 0.5, 'standard': 0.5},
    );
    final list = await candidates.loadCandidates(blueprint);
    final bySource = <String, List<PaperCandidate>>{};
    for (final c in list) {
      bySource.putIfAbsent(c.source, () => []).add(c);
    }
    expect(bySource['original'], hasLength(1));
    expect(bySource['variant'], hasLength(1));
    expect(bySource.containsKey('seed'), isFalse);
    expect(bySource.containsKey('diagnostic'), isFalse);

    final original = bySource['original']!.single;
    expect(original.questionId, 'q1');
    expect(original.questionType, 'choice');
    expect(original.difficulty, 'basic');
    expect(original.prompt, contains('原题'));
    expect(original.answer, 'A');
    expect(original.masteryScore, closeTo(0.3, 1e-9));
    expect(original.snapshot['options'], isA<List<dynamic>>());
    expect(
        (original.snapshot['options'] as List).length, greaterThanOrEqualTo(2));

    final variant = bySource['variant']!.single;
    expect(variant.exerciseId, 'ex1');
    expect(variant.questionType, 'choice');
  });

  test('按蓝图生成试卷并持久化每题快照', () async {
    const blueprint = PaperBlueprint(
      title: '第二单元复习卷',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1', 'kp2'],
      totalQuestions: 2,
      totalScore: 100,
      durationMin: 40,
      difficultyRatios: {'basic': 0.5, 'standard': 0.5},
    );
    final result =
        await generator.generate(blueprint: blueprint, random: Random(7));
    expect(result.selection.isComplete, isTrue);
    expect(result.items, hasLength(2));
    expect(result.paper.title, '第二单元复习卷');
    expect(result.paper.totalScore, closeTo(100, 1e-9));
    expect(result.paper.durationMin, 40);
    expect(result.paper.status, 'ready');

    final items = await repository.itemsOf(result.paper.id);
    expect(items, hasLength(2));
    final pointsSum = items.fold<double>(0, (s, i) => s + (i.points ?? 0));
    expect(pointsSum, closeTo(100, 1e-9));
    for (final item in items) {
      final snapshot =
          jsonDecode(item.questionSnapshotJson) as Map<String, dynamic>;
      expect((snapshot['prompt'] as String).isNotEmpty, isTrue);
      expect(item.answerSnapshot.isNotEmpty, isTrue);
      expect(['kp1', 'kp2'], contains(item.knowledgePointId));
    }
    final savedBlueprint = PaperBlueprint.fromJson(
        jsonDecode(result.paper.blueprintJson) as Map<String, dynamic>);
    expect(savedBlueprint.knowledgePointIds, ['kp1', 'kp2']);
  });

  test('A/B 平行卷题目身份不重复', () async {
    const blueprint = PaperBlueprint(
      title: '单元测验',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 1,
      totalScore: 20,
      difficultyRatios: {},
    );
    final pair = await generator.generateParallelPair(
      blueprint: blueprint,
      random: Random(11),
    );
    expect(pair, hasLength(2));
    final a = pair[0];
    final b = pair[1];
    expect(a.paper.title, '单元测验（A 卷）');
    expect(b.paper.title, '单元测验（B 卷）');
    expect(a.selection.isComplete, isTrue);
    expect(b.selection.isComplete, isTrue);

    final itemsA = await repository.itemsOf(a.paper.id);
    final itemsB = await repository.itemsOf(b.paper.id);
    expect(itemsA, hasLength(1));
    expect(itemsB, hasLength(1));
    String identityOf(PaperItemRow row) {
      if (row.questionId != null) return 'q:${row.questionId}';
      if (row.seedQuestionId != null) return 's:${row.seedQuestionId}';
      final snap = jsonDecode(row.questionSnapshotJson) as Map<String, dynamic>;
      if (snap['exerciseId'] != null) return 'e:${snap['exerciseId']}';
      return 'p:${snap['prompt']}';
    }

    final idsA = itemsA.map(identityOf).toSet();
    final idsB = itemsB.map(identityOf).toSet();
    expect(idsA.intersection(idsB), isEmpty);
  });

  test('再组时排除上一份试卷已选题目', () async {
    const blueprint = PaperBlueprint(
      title: '再组排除测试',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 1,
      totalScore: 20,
      difficultyRatios: {},
    );
    final first = await generator.generate(
      blueprint: blueprint,
      random: Random(5),
    );
    final firstIdentity = first.items.single.candidate.identity;
    final second = await generator.generate(
      blueprint: blueprint,
      random: Random(5),
      excludedIdentities: <String>{firstIdentity},
    );
    expect(second.items, hasLength(1));
    expect(second.items.single.candidate.identity, isNot(firstIdentity));
    expect(second.selection.isComplete, isTrue);
  });

  test('再组排除试卷中的变式题时使用快照 exerciseId 身份', () async {
    const blueprint = PaperBlueprint(
      title: '再组排除变式',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 1,
      totalScore: 20,
      difficultyRatios: {},
    );
    final pool = await candidates.loadCandidates(blueprint);
    final variant = pool.firstWhere((candidate) => candidate.exerciseId != null);
    final itemIdentity = QuestionIdentity.forPaperItem(
      questionId: null,
      seedQuestionId: null,
      exerciseId: variant.exerciseId,
      knowledgePointId: variant.knowledgePointId,
      prompt: variant.prompt,
    );
    expect(itemIdentity, variant.identity);

    final generated = await generator.generate(
      blueprint: blueprint,
      random: Random(7),
      excludedIdentities: <String>{itemIdentity},
    );
    expect(
      generated.items.map((item) => item.candidate.identity),
      isNot(contains(variant.identity)),
    );
  });

  test('变式题不足时由 AI 填充器补充变式题', () async {
    // 只保留 kp1 的种子题和诊断题，先删除已有变式题。
    await (db.delete(db.generatedExercises)).go();
    const blueprint = PaperBlueprint(
      title: '变式专练',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 1,
      totalScore: 10,
      difficultyRatios: {'basic': 0.34, 'standard': 0.33, 'challenge': 0.33},
      sourceRatios: {'variant': 1.0},
    );
    final list = await candidates.loadCandidates(blueprint);
    expect(list.where((c) => c.source == 'variant'), isEmpty);

    final filler = _FakeVariantFiller(db);
    final result = await generator.generate(
      blueprint: blueprint,
      variantFiller: filler,
      random: Random(3),
    );
    expect(filler.calls, 1);
    expect(result.items, hasLength(1));
    expect(result.items.single.candidate.source, 'variant');
  });

  test('G4 默认不纳入未关联知识点错题，显式 includePending 才纳入', () async {
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'qPending',
            subject: 'math',
            originalText: '未分类题',
            correctedText: '未分类题：1+1=?',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            difficulty: const Value('basic'),
            subjectId: const Value('math'),
          ),
        );
    const base = PaperBlueprint(
      title: '默认范围',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 2,
      totalScore: 100,
      difficultyRatios: {},
      scopeMode: 'manual',
    );
    final withoutPending = await candidates.loadCandidates(base);
    expect(withoutPending.any((c) => c.questionId == 'qPending'), isFalse);

    const withPending = PaperBlueprint(
      title: '显式纳入',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 2,
      totalScore: 100,
      difficultyRatios: {},
      scopeMode: 'manual',
      includePending: true,
    );
    final pending = await candidates.loadCandidates(withPending);
    final item = pending.firstWhere((c) => c.questionId == 'qPending');
    expect(item.knowledgePointId, PaperPendingScope.id);
    expect(item.isPending, isTrue);
    expect(item.snapshot['knowledgePointName'], PaperPendingScope.name);
    expect(item.masteryScore, -1);
  });

  test('G5 候选不足时自动补变式到数量，A/B 卷题干不重叠', () async {
    const blueprint = PaperBlueprint(
      title: '自动补题',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 2,
      totalScore: 100,
      difficultyRatios: {},
      originalMinRatio: 0,
    );
    final filler = _FakeVariantFiller(db);
    final pair = await generator.generateParallelPair(
      blueprint: blueprint,
      variantFiller: filler,
      random: Random(5),
    );
    expect(pair[0].selection.isComplete, isTrue);
    expect(pair[1].selection.isComplete, isTrue);
    expect(pair[0].items, hasLength(2));
    expect(pair[1].items, hasLength(2));
    final promptsA = pair[0].items.map((i) => i.candidate.prompt).toSet();
    final promptsB = pair[1].items.map((i) => i.candidate.prompt).toSet();
    expect(promptsA.intersection(promptsB), isEmpty);
    // 原题保底为 0 且已有候选不足时，仍必须由 AI 补足到总题数。
    expect(pair[0].items.where((i) => i.candidate.source == 'variant'),
        isNotEmpty);
  });

  test('G5 补题失败写入 errors 可见而不是静默丢弃', () async {
    await (db.delete(db.generatedExercises)).go();
    const blueprint = PaperBlueprint(
      title: '补题失败',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1'],
      totalQuestions: 2,
      totalScore: 100,
      difficultyRatios: {},
      sourceRatios: {'variant': 1.0},
    );
    final filler = PaperVariantFiller(
      db: db,
      loadQuestion: (_) async => null,
    );
    final result = await generator.generate(
      blueprint: blueprint,
      variantFiller: filler,
      random: Random(1),
    );
    expect(result.errors, isNotEmpty);
    expect(result.errors.join(), contains('AI 未配置'));
  });

  test('G6 固定随机种子与相同候选池可复现同一份试卷', () async {
    const blueprint = PaperBlueprint(
      title: '可复现',
      subjectId: 'math',
      grade: 9,
      semester: '上学期',
      knowledgePointIds: ['kp1', 'kp2'],
      totalQuestions: 2,
      totalScore: 100,
      difficultyRatios: {},
      randomSeed: 42,
    );
    final a = await generator.generate(
      blueprint: blueprint,
      random: Random(blueprint.randomSeed),
    );
    final b = await generator.generate(
      blueprint: blueprint,
      random: Random(blueprint.randomSeed),
    );
    expect(
      a.items.map((i) => i.candidate.identity).toList(),
      b.items.map((i) => i.candidate.identity).toList(),
    );
  });
}

class _FakeVariantFiller extends PaperVariantFiller {
  _FakeVariantFiller(AppDatabase db)
      : super(db: db, loadQuestion: (_) async => null);

  int calls = 0;

  @override
  Future<List<PaperCandidate>> fill(
    PaperBlueprint blueprint,
    List<PaperCandidate> existing, {
    bool force = false,
    int? shortfall,
    List<String>? failures,
    void Function(int completed, int total)? onProgress,
  }) async {
    calls++;
    final kpId = blueprint.knowledgePointIds.first;
    final count = blueprint.totalQuestions;
    return <PaperCandidate>[
      for (var i = 0; i < count; i++)
        PaperCandidate(
          source: 'variant',
          knowledgePointId: kpId,
          difficulty: 'basic',
          questionType: 'fill',
          prompt: 'AI 生成的变式题 ${i + 1}',
          answer: '42',
          snapshot: <String, dynamic>{
            'prompt': 'AI 生成的变式题 ${i + 1}',
            'options': const <Map<String, String>>[],
            'answer': '42',
            'explanation': '',
            'questionType': 'fill',
            'difficulty': 'basic',
            'knowledgePointId': kpId,
            'source': 'variant',
          },
        ),
    ];
  }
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
          unitId: const Value('unit1'),
          diagnosticQuestionJson:
              const Value('{"question":"诊断题","answer":"x=1"}'),
        ),
      );
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: 'kp2',
          subjectId: 'math',
          name: '二次函数',
          grade: 9,
          semester: '上学期',
          unitId: const Value('unit2'),
        ),
      );

  // 种子题：kp1 选择题 + 数值题；kp2 选择题。
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's1',
          topicId: 'kp1',
          prompt: '种子选择题，1+1=?',
          answer: const Value('A'),
          choicesJson:
              const Value('[{"key":"A","text":"2"},{"key":"B","text":"3"}]'),
          difficulty: const Value('basic'),
          type: const Value('choice'),
        ),
      );
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's2',
          topicId: 'kp1',
          prompt: '计算 2+3',
          answer: const Value('5'),
          difficulty: const Value('standard'),
          type: const Value('numeric'),
        ),
      );
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's3',
          topicId: 'kp2',
          prompt: '二次函数图像是？',
          answer: const Value('A'),
          choicesJson:
              const Value('[{"key":"A","text":"抛物线"},{"key":"B","text":"直线"}]'),
          difficulty: const Value('basic'),
          type: const Value('choice'),
        ),
      );
  await db.into(db.seedQuestions).insert(
        SeedQuestionsCompanion.insert(
          id: 's4',
          topicId: 'kp1',
          prompt: '求方程的根',
          answer: const Value('1'),
          difficulty: const Value('challenge'),
          type: const Value('numeric'),
        ),
      );

  // 原题 q1（选择题），带 AI 分析结果。
  final analysis = <String, dynamic>{
    'finalAnswer': 'A',
    'steps': ['步骤一', '步骤二'],
    'aiTags': ['方程'],
    'knowledgePoints': ['一元二次方程'],
    'mistakeReason': '计算错误',
    'studyAdvice': '多练习',
    'reconstructedQuestionText': '原题：x²-1=0 的解是？\nA. 1\nB. 2',
  };
  await db.into(db.questionRecords).insert(
        QuestionRecordsCompanion.insert(
          id: 'q1',
          subject: 'math',
          originalImagePath: const Value('img/q1.jpg'),
          originalText: '原题',
          correctedText: '原题：x²-1=0 的解是？',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
          aiAnalysisJson: Value(jsonEncode(analysis)),
          questionType: const Value('choice'),
          difficulty: const Value('basic'),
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

  // 变式题 ex1（选择题，带选项）。
  await db.into(db.generatedExercises).insert(
        GeneratedExercisesCompanion.insert(
          id: 'ex1',
          questionId: 'q1',
          difficulty: 'standard',
          question: '变式题：x²-4=0 的解是？\nA. 2\nB. 4',
          answer: 'A',
          explanation: const Value('因式分解'),
          optionsJson: const Value('["2","4"]'),
          knowledgePointId: const Value('kp1'),
          createdAt: now,
        ),
      );

  // 掌握度与复习计划。
  await db.into(db.knowledgeMastery).insert(
        KnowledgeMasteryCompanion.insert(
          knowledgePointId: 'kp1',
          score: const Value(0.3),
          evidenceCount: const Value(2),
          evaluatedAt: now,
        ),
      );
  await db.into(db.knowledgePointSchedules).insert(
        KnowledgePointSchedulesCompanion.insert(
          knowledgePointId: 'kp1',
          nextReviewAt: Value(now.add(const Duration(days: 1))),
          updatedAt: now,
        ),
      );
}
