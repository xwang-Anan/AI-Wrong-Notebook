import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

PaperCandidate candidate(
  String id, {
  String source = 'original',
  String kp = 'kp1',
  String difficulty = 'standard',
  double mastery = 0.5,
  DateTime? lastAttemptAt,
  bool? lastCorrect,
  int paperUseCount = 0,
  int attemptCount = 0,
  DateTime? nextReviewAt,
  ExerciseGenerationLevel? generationLevel,
}) {
  return PaperCandidate(
    source: source,
    questionId: source == 'original' ? id : null,
    seedQuestionId: source == 'seed' ? id : null,
    knowledgePointId: kp,
    difficulty: difficulty,
    masteryScore: mastery,
    lastAttemptAt: lastAttemptAt,
    lastCorrect: lastCorrect,
    paperUseCount: paperUseCount,
    attemptCount: attemptCount,
    nextReviewAt: nextReviewAt,
    generationLevel: generationLevel,
    prompt: '题干 $id',
    answer: '答案 $id',
    snapshot: {'prompt': '题干 $id'},
  );
}

List<PaperCandidate> buildPool() {
  final list = <PaperCandidate>[];
  final kps = ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6'];
  final sources = ['original', 'variant'];
  final difficulties = ['basic', 'standard', 'challenge'];
  var n = 0;
  for (final kp in kps) {
    for (final source in sources) {
      for (final difficulty in difficulties) {
        for (var i = 0; i < 2; i++) {
          n++;
          list.add(candidate('q$n', source: source, kp: kp, difficulty: difficulty, mastery: 0.2 + (n % 5) * 0.15));
        }
      }
    }
  }
  return list;
}

void main() {
  final now = DateTime(2026, 2, 20, 10);

  test('J11：降级变式题优先级低于严格题，原题重练不进入组卷', () {
    final strict = candidate('v1', source: 'variant',
        generationLevel: ExerciseGenerationLevel.strict);
    final degraded = candidate('v2', source: 'variant',
        generationLevel: ExerciseGenerationLevel.degraded);
    expect(
      PaperItemSelector.priority(strict, now: now) -
          PaperItemSelector.priority(degraded, now: now),
      12,
    );
    final selection = PaperItemSelector.select(
      const PaperBlueprint(
        title: 'J11',
        subjectId: 'math',
        knowledgePointIds: ['kp1'],
        totalQuestions: 1,
        totalScore: 5,
      ),
      <PaperCandidate>[
        candidate('retry', source: 'variant',
            generationLevel: ExerciseGenerationLevel.originalRetry),
      ],
      now: now,
      random: Random(1),
    );
    expect(selection.items, isEmpty);
  });

  test('targetCounts 按比例取整并补齐余数', () {
    final counts = PaperItemSelector.targetCounts(
      10,
      const {'basic': 0.5, 'standard': 0.3, 'challenge': 0.2},
      PaperItemSelector.difficultyOrder,
    );
    expect(counts['basic'], 5);
    expect(counts['standard'], 3);
    expect(counts['challenge'], 2);
    expect(counts.values.reduce((a, b) => a + b), 10);
    expect(PaperItemSelector.targetCounts(5, const {}, PaperItemSelector.difficultyOrder),
        {'basic': 0, 'standard': 0, 'challenge': 0});
  });

  test('按蓝图满足题量、难度分布、来源分布与单点上限', () {
    const blueprint = PaperBlueprint(
      title: '单元复习卷',
      subjectId: 'math',
      knowledgePointIds: ['kp1', 'kp2', 'kp3', 'kp4', 'kp5', 'kp6'],
      totalQuestions: 20,
      totalScore: 100,
      durationMin: 40,
      difficultyRatios: {'basic': 0.5, 'standard': 0.3, 'challenge': 0.2},
      sourceRatios: {'original': 0.6, 'variant': 0.4},
      maxPerKnowledgePoint: 6,
    );
    // 增加更多 kp1 候选，确保配额能满足
    final pool = <PaperCandidate>[
      ...buildPool(),
      for (var i = 0; i < 4; i++)
        candidate('weak$i', source: 'original', kp: 'kp1', difficulty: 'basic', mastery: 0.9),
    ];
    final selection = PaperItemSelector.select(blueprint, pool, now: now, random: Random(7));
    expect(selection.items.length, 20);
    expect(selection.missingReason, isNull);
    final byDifficulty = <String, int>{};
    final bySource = <String, int>{};
    final byKp = <String, int>{};
    for (final item in selection.items) {
      final c = item.candidate;
      byDifficulty[c.difficulty] = (byDifficulty[c.difficulty] ?? 0) + 1;
      bySource[c.source] = (bySource[c.source] ?? 0) + 1;
      byKp[c.knowledgePointId] = (byKp[c.knowledgePointId] ?? 0) + 1;
    }
    expect(byDifficulty, {'basic': 10, 'standard': 6, 'challenge': 4});
    expect(bySource, {'original': 12, 'variant': 8});
    expect(byKp.values.every((v) => v <= 6), isTrue);
    expect(selection.items.map((i) => i.candidate.identity).toSet().length, 20);
    final totalPoints = selection.items.fold<double>(0, (s, i) => s + i.points);
    expect(totalPoints, closeTo(100, 1e-6));
  });

  test('优先级：到期、薄弱、最近出错高于已掌握、刚做过、进过卷的题', () {
    final high = candidate('high',
        mastery: 0.2,
        lastCorrect: false,
        nextReviewAt: now.subtract(const Duration(days: 1)));
    final low = candidate('low',
        mastery: 0.95,
        lastCorrect: true,
        lastAttemptAt: now,
        paperUseCount: 3,
        attemptCount: 5);
    expect(PaperItemSelector.priority(high, now: now),
        greaterThan(PaperItemSelector.priority(low, now: now)));

    final selection = PaperItemSelector.select(
      const PaperBlueprint(
        title: 't',
        subjectId: 'math',
        totalQuestions: 1,
        totalScore: 10,
        difficultyRatios: {},
        sourceRatios: {},
        originalMinRatio: 0,
      ),
      [low, high],
      now: now,
      random: Random(1),
    );
    expect(selection.items.single.candidate.questionId, 'high');
    expect(selection.items.single.reason, 'priority');
  });

  test('候选不足时返回已选题并说明原因', () {
    const blueprint = PaperBlueprint(
      title: 't',
      subjectId: 'math',
      totalQuestions: 5,
      totalScore: 50,
      difficultyRatios: {},
      sourceRatios: {},
    );
    final selection = PaperItemSelector.select(
      blueprint,
      [candidate('a'), candidate('b')],
      now: now,
      random: Random(1),
    );
    expect(selection.items.length, 2);
    expect(selection.missingReason, contains('候选不足'));
    expect(selection.isComplete, isFalse);
  });

  test('单知识点题量上限与显式全变式来源生效', () {
    const blueprint = PaperBlueprint(
      title: 't',
      subjectId: 'math',
      totalQuestions: 5,
      totalScore: 50,
      difficultyRatios: {},
      sourceRatios: {},
      maxPerKnowledgePoint: 2,
    );
    final selection = PaperItemSelector.select(
      blueprint,
      [for (var i = 0; i < 10; i++) candidate('q$i', kp: 'same')],
      now: now,
      random: Random(1),
    );
    expect(selection.items.length, 2);
    expect(selection.items.every((i) => i.candidate.knowledgePointId == 'same'), isTrue);
    expect(selection.missingReason, contains('候选不足'));

    // 显式要求全变式时，默认原题保底不生效
    const variantOnlyBlueprint = PaperBlueprint(
      title: 't',
      subjectId: 'math',
      totalQuestions: 3,
      totalScore: 30,
      difficultyRatios: {'challenge': 1},
      sourceRatios: {'variant': 1},
      maxPerKnowledgePoint: 3,
    );
    final variantSelection = PaperItemSelector.select(
      variantOnlyBlueprint,
      [
        candidate('w1', kp: 'kp-weak', difficulty: 'basic', source: 'original', mastery: 0.95),
        candidate('w2', kp: 'kp-weak', difficulty: 'basic', source: 'original', mastery: 0.95),
        candidate('c1', kp: 'kp-other', difficulty: 'challenge', source: 'variant'),
        candidate('c2', kp: 'kp-other', difficulty: 'challenge', source: 'variant'),
        candidate('c3', kp: 'kp-other', difficulty: 'challenge', source: 'variant'),
      ],
      now: now,
      random: Random(1),
    );
    expect(variantSelection.items.length, 3);
    expect(
      variantSelection.items.every((i) => i.candidate.source == 'variant'),
      isTrue,
    );
    expect(variantSelection.missingReason, isNull);
  });

  test('范围外的知识点不进入选题，同一随机种子结果可复现', () {
    const blueprint = PaperBlueprint(
      title: 't',
      subjectId: 'math',
      knowledgePointIds: ['kp-in'],
      totalQuestions: 2,
      totalScore: 20,
      difficultyRatios: {},
      sourceRatios: {},
    );
    final pool = [
      candidate('out', kp: 'kp-out'),
      for (var i = 0; i < 5; i++) candidate('in$i', kp: 'kp-in'),
    ];
    final a = PaperItemSelector.select(blueprint, pool, now: now, random: Random(42));
    final b = PaperItemSelector.select(blueprint, pool, now: now, random: Random(42));
    expect(a.items.every((i) => i.candidate.knowledgePointId == 'kp-in'), isTrue);
    expect(a.items.map((i) => i.candidate.identity).toList(),
        b.items.map((i) => i.candidate.identity).toList());
  });

  test('蓝图 JSON 往返序列化', () {
    const blueprint = PaperBlueprint(
      title: '期中复习',
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      knowledgePointIds: ['kp1', 'kp2'],
      totalQuestions: 20,
      totalScore: 100,
      durationMin: 45,
      difficultyRatios: {'basic': 0.4, 'standard': 0.4, 'challenge': 0.2},
      sourceRatios: {'original': 0.5, 'seed': 0.5},
      maxPerKnowledgePoint: 4,
    );
    final restored = PaperBlueprint.fromJson(blueprint.toJson());
    expect(restored.title, blueprint.title);
    expect(restored.grade, 5);
    expect(restored.semester, '上学期');
    expect(restored.knowledgePointIds, ['kp1', 'kp2']);
    expect(restored.difficultyRatios, blueprint.difficultyRatios);
    expect(restored.sourceRatios, blueprint.sourceRatios);
    expect(restored.maxPerKnowledgePoint, 4);
    expect(restored.durationMin, 45);
  });
}
