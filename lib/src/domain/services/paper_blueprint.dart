import 'dart:math';

import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';

// 7.8 / 7.9：组卷蓝图与选题算法（纯规则，不调用 AI）。
//
// - 蓝图描述范围、题量、总分、时长、难度/来源比例与薄弱点配额；
// - 选题按复习到期、掌握度薄弱、最近出错、未进过试卷等打分；
// - 先满足薄弱点配额，再满足难度与来源分布，最后按优先级补齐；
// - 同知识点题量受 maxPerKnowledgePoint 限制；
// - 同一随机种子可复现。

class PaperBlueprint {
  const PaperBlueprint({
    required this.title,
    required this.subjectId,
    this.grade,
    this.semester,
    this.knowledgePointIds = const <String>[],
    required this.totalQuestions,
    required this.totalScore,
    this.durationMin,
    this.difficultyRatios = const <String, double>{
      'basic': 0.4,
      'standard': 0.4,
      'challenge': 0.2,
    },
    this.sourceRatios = const <String, double>{},
    this.maxPerKnowledgePoint = 5,
    this.scopeMode = 'unmastered',
    this.includePending = false,
    this.randomSeed,
    this.originalMinRatio = 0.5,
    this.questionTypeRatios = const <String, double>{},
  });

  final String title;
  final String subjectId;
  final int? grade;
  final String? semester;

  /// 空表示不限知识点（由候选集决定）。
  final List<String> knowledgePointIds;
  final int totalQuestions;
  final double totalScore;
  final int? durationMin;
  final Map<String, double> difficultyRatios;
  final Map<String, double> sourceRatios;

  final int maxPerKnowledgePoint;

  /// G4：unmastered（默认）/ allWrong / manual。
  final String scopeMode;

  /// 显式包含未关联知识点 / 兜底点的错题（展示为“待整理/通用兜底”）。
  final bool includePending;

  /// G6：固定随机种子，写入蓝图后可复现同一份试卷。
  final int? randomSeed;

  /// G5：原题保底比例（0..1），候选不足时由 AI 自动补变式题。
  final double originalMinRatio;

  /// G6：题型比例（choice/fill/solution，可调；题型标签不可靠时降级说明）。
  final Map<String, double> questionTypeRatios;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'title': title,
        'subjectId': subjectId,
        'grade': grade,
        'semester': semester,
        'knowledgePointIds': knowledgePointIds,
        'totalQuestions': totalQuestions,
        'totalScore': totalScore,
        'durationMin': durationMin,
        'difficultyRatios': difficultyRatios,
        'sourceRatios': sourceRatios,
        'maxPerKnowledgePoint': maxPerKnowledgePoint,
        'scopeMode': scopeMode,
        'includePending': includePending,
        'randomSeed': randomSeed,
        'originalMinRatio': originalMinRatio,
        'questionTypeRatios': questionTypeRatios,
      };

  factory PaperBlueprint.fromJson(Map<String, dynamic> json) {
    return PaperBlueprint(
      title: json['title'] as String? ?? '复习卷',
      subjectId: json['subjectId'] as String? ?? '',
      grade: json['grade'] as int?,
      semester: json['semester'] as String?,
      knowledgePointIds:
          (json['knowledgePointIds'] as List<dynamic>? ?? const []).cast<String>(),
      totalQuestions: json['totalQuestions'] as int? ?? 20,
      totalScore: (json['totalScore'] as num?)?.toDouble() ?? 100,
      durationMin: json['durationMin'] as int?,
      difficultyRatios: (json['difficultyRatios'] as Map<String, dynamic>? ??
              const <String, dynamic>{})
          .map((k, v) => MapEntry(k, (v as num).toDouble())),
      sourceRatios: (json['sourceRatios'] as Map<String, dynamic>? ??
              const <String, dynamic>{})
          .map((k, v) => MapEntry(k, (v as num).toDouble())),
      maxPerKnowledgePoint: json['maxPerKnowledgePoint'] as int? ?? 5,
      scopeMode: json['scopeMode'] as String? ?? 'unmastered',
      includePending: json['includePending'] as bool? ?? false,
      randomSeed: json['randomSeed'] as int?,
      originalMinRatio: (json['originalMinRatio'] as num?)?.toDouble() ?? 0.5,
      questionTypeRatios: (json['questionTypeRatios'] as Map<String, dynamic>? ??
              const <String, dynamic>{})
          .map((k, v) => MapEntry(k, (v as num).toDouble())),
    );
  }
}

class PaperCandidate {
  const PaperCandidate({
    required this.source,
    required this.knowledgePointId,
    required this.difficulty,
    this.questionId,
    this.seedQuestionId,
    this.exerciseId,
    this.generationLevel,
    this.questionType = 'choice',
    this.defaultScore = 5,
    this.lastAttemptAt,
    this.lastCorrect,
    this.attemptCount = 0,
    this.paperUseCount = 0,
    this.nextReviewAt,
    this.masteryScore = -1,
    this.wrongCount = 0,
    this.isPending = false,
    this.unitId,
    this.materialId,
    this.prompt = '',
    this.answer = '',
    this.snapshot = const <String, dynamic>{},
  });

  /// original / variant。
  final String source;
  final String? questionId;
  final String? seedQuestionId;
  final String? exerciseId;
  /// J11：变式题生成等级；null 表示旧数据/原题，按 strict 处理。
  final ExerciseGenerationLevel? generationLevel;
  final String knowledgePointId;
  final String difficulty;
  final String questionType;
  final double defaultScore;
  final DateTime? lastAttemptAt;
  final bool? lastCorrect;
  final int attemptCount;

  /// 该题（或该知识点题）进入过试卷的次数。
  final int paperUseCount;
  final DateTime? nextReviewAt;
  final double masteryScore;
  /// 真实错题次数（失败作答次数）。
  final int wrongCount;
  /// 未关联知识点/兜底点错题，仅当蓝图显式 includePending 时进入候选。
  final bool isPending;
  final String? unitId;

  /// 7.15：阅读材料题所属材料 ID；同一材料的多个小问作为原子题组一起进入/离开试卷。
  final String? materialId;
  final String prompt;
  final String answer;

  /// 卷面快照（题干、选项、图片、解析等），原题后续更新不影响。
  final Map<String, dynamic> snapshot;

  String get identity => QuestionIdentity.forCandidate(this);

  PaperCandidate copyWith({double? defaultScore}) => PaperCandidate(
        source: source,
        questionId: questionId,
        seedQuestionId: seedQuestionId,
        exerciseId: exerciseId,
        generationLevel: generationLevel,
        knowledgePointId: knowledgePointId,
        difficulty: difficulty,
        questionType: questionType,
        defaultScore: defaultScore ?? this.defaultScore,
        lastAttemptAt: lastAttemptAt,
        lastCorrect: lastCorrect,
        attemptCount: attemptCount,
        paperUseCount: paperUseCount,
        nextReviewAt: nextReviewAt,
        masteryScore: masteryScore,
        wrongCount: wrongCount,
        isPending: isPending,
        unitId: unitId,
        materialId: materialId,
        prompt: prompt,
        answer: answer,
        snapshot: snapshot,
      );
}

class QuestionIdentity {
  static String forCandidate(PaperCandidate c) =>
      c.questionId ?? c.seedQuestionId ?? c.exerciseId ?? '${c.knowledgePointId}|${c.prompt}';

  /// 试卷题目行的统一身份：与原题/种子/变式候选取同一键。
  /// 变式题的 exerciseId 存在快照里，不能退化为题干，否则再组/换题会重复选到它。
  static String forPaperItem({
    String? questionId,
    String? seedQuestionId,
    String? exerciseId,
    String? knowledgePointId,
    required String prompt,
  }) =>
      questionId ??
      seedQuestionId ??
      (exerciseId != null && exerciseId.isNotEmpty ? exerciseId : null) ??
      '${knowledgePointId ?? ''}|$prompt';
}

class PaperSelectedItem {
  const PaperSelectedItem({
    required this.candidate,
    required this.priorityScore,
    required this.reason,
    required this.points,
  });

  final PaperCandidate candidate;
  final double priorityScore;
  final String reason;
  final double points;
}

class PaperSelection {
  const PaperSelection({
    required this.items,
    this.missingReason,
  });

  final List<PaperSelectedItem> items;

  /// 候选不足或无法满足蓝图的说明（null 表示完全满足）。
  final String? missingReason;

  bool get isComplete => missingReason == null;
}

class PaperItemSelector {
  const PaperItemSelector._();

  static const List<String> difficultyOrder = <String>[
    'basic',
    'standard',
    'challenge',
  ];
  static const List<String> sourceOrder = <String>['original', 'variant'];
  static const List<String> questionTypeOrder = <String>[
    'choice',
    'fill',
    'solution',
  ];

  /// 单题优先级打分：越大越优先。
  static double priority(PaperCandidate c, {DateTime? now, PaperBlueprint? blueprint}) {
    final at = now ?? DateTime(2026, 1, 1);
    var score = 0.0;
    // 复习到期
    if (c.nextReviewAt != null && !c.nextReviewAt!.isAfter(at)) score += 30;
    // 掌握度：只用真实掌握度信号；无作答记录不按 0.5 默认打平。
    if (c.masteryScore >= 0) {
      if (c.masteryScore < 0.4) {
        score += 25;
      } else if (c.masteryScore < 0.65) {
        score += 15;
      } else if (c.masteryScore < 0.85) {
        score += 8;
      } else {
        score -= 10;
      }
    }
    // 最近出错 / 最近刚做过
    if (c.lastCorrect == false) score += 20;
    if (c.lastAttemptAt != null) {
      final age = at.difference(c.lastAttemptAt!);
      if (age <= const Duration(days: 1)) {
        score -= 15;
      } else if (age <= const Duration(days: 7)) {
        score -= 5;
      }
    }
    // 没进过试卷 / 练习次数少优先
    score -= c.paperUseCount * 6;
    score -= c.attemptCount.clamp(0, 10).toDouble();
    // 错题频次（真实失败次数）。
    if (c.wrongCount > 0) {
      score += (c.wrongCount.clamp(0, 5) * 2).toDouble();
    }
    // 自动薄弱点：真实掌握度低于 0.6，而非手工勾选或硬配额。
    if (blueprint != null &&
        c.masteryScore >= 0 &&
        c.masteryScore < 0.6) {
      score += 12;
    }
    // J11：降级生成的变式题优先度低于严格通过题；原题重练不进入组卷候选。
    switch (c.generationLevel ?? ExerciseGenerationLevel.strict) {
      case ExerciseGenerationLevel.strict:
        break;
      case ExerciseGenerationLevel.degraded:
        score -= 12;
      case ExerciseGenerationLevel.originalRetry:
        return score - 1000;
    }
    return score;
  }

  static Map<String, int> targetCounts(int total, Map<String, double> ratios, List<String> order) {
    final result = <String, int>{for (final k in order) k: 0};
    var remaining = total;
    var sum = 0.0;
    for (final k in order) {
      sum += (ratios[k] ?? 0).clamp(0, 1);
    }
    if (sum <= 0) return result;
    for (final k in order) {
      final share = ((ratios[k] ?? 0) / sum * total).floor();
      result[k] = share;
      remaining -= share;
    }
    // 余数按比例从大到小补
    final sorted = List<String>.from(order)
      ..sort((a, b) => (ratios[b] ?? 0).compareTo(ratios[a] ?? 0));
    var i = 0;
    while (remaining > 0 && sorted.isNotEmpty) {
      result[sorted[i % sorted.length]] = result[sorted[i % sorted.length]]! + 1;
      remaining--;
      i++;
    }
    return result;
  }

  static PaperSelection select(PaperBlueprint blueprint, List<PaperCandidate> candidates, {DateTime? now, Random? random}) {
    final at = now ?? DateTime(2026, 1, 1);
    final rng = random ??
        (blueprint.randomSeed != null
            ? Random(blueprint.randomSeed)
            : Random());
    final scope = blueprint.knowledgePointIds.toSet();
    final seen = <String>{};
    final all = <PaperCandidate>[];
    for (final c in candidates) {
      if (c.isPending && !blueprint.includePending) continue;
      // J11：原题重练只是复习原题，不作为新变式题进入组卷。
      if (c.generationLevel == ExerciseGenerationLevel.originalRetry) continue;
      if (!seen.add(QuestionIdentity.forCandidate(c))) continue;
      all.add(c);
    }
    // 7.15：同一材料的多个小问作为一个原子题组参与选题，不允许只选走部分小问。
    final units = <List<PaperCandidate>>[];
    final materialUnits = <String, List<PaperCandidate>>{};
    for (final c in all) {
      // 只把同一材料的原题小问绑定为原子题组；变式题自带完整材料，单独成组。
      final mid = c.source == 'original' ? c.materialId : null;
      if (mid == null || mid.isEmpty) {
        units.add(<PaperCandidate>[c]);
      } else {
        final group = materialUnits.putIfAbsent(mid, () => <PaperCandidate>[]);
        if (group.isEmpty) units.add(group);
        group.add(c);
      }
    }
    final scopedUnits = units
        .where((u) =>
            scope.isEmpty ||
            u.any((c) =>
                scope.contains(c.knowledgePointId) ||
                (c.isPending && blueprint.includePending)))
        .toList();
    final pool = <PaperCandidate>[for (final u in scopedUnits) ...u];
    final difficultyTargets = targetCounts(blueprint.totalQuestions, blueprint.difficultyRatios, difficultyOrder);
    final sourceTargets = targetCounts(blueprint.totalQuestions, blueprint.sourceRatios, sourceOrder);
    final typeTargets = targetCounts(
        blueprint.totalQuestions, blueprint.questionTypeRatios, questionTypeOrder);
    final selected = <String>{};
    final perKnowledge = <String, int>{};
    final perDifficulty = <String, int>{for (final d in difficultyOrder) d: 0};
    final perSource = <String, int>{for (final s in sourceOrder) s: 0};
    final perType = <String, int>{for (final t in questionTypeOrder) t: 0};
    final items = <PaperSelectedItem>[];

    double scoreOf(PaperCandidate c) => priority(c, now: at, blueprint: blueprint);

    bool unitFits(List<PaperCandidate> unit) {
      if (blueprint.totalQuestions > 0 &&
          items.length + unit.length > blueprint.totalQuestions) {
        return false;
      }
      if (unit.any((c) => selected.contains(c.identity))) return false;
      if (unit.length == 1) {
        final c = unit.first;
        if ((perKnowledge[c.knowledgePointId] ?? 0) >= blueprint.maxPerKnowledgePoint) {
          return false;
        }
      }
      return true;
    }

    double unitScore(List<PaperCandidate> unit) {
      var best = -1e9;
      for (final c in unit) {
        if (selected.contains(c.identity)) continue;
        final s = scoreOf(c);
        if (s > best) best = s;
      }
      return best;
    }

    List<List<PaperCandidate>> sortedUnits(
        bool Function(List<PaperCandidate> unit) predicate) {
      final list = scopedUnits.where((u) => unitFits(u) && predicate(u)).toList();
      list.shuffle(rng);
      list.sort((a, b) => unitScore(b).compareTo(unitScore(a)));
      return list;
    }

    bool tryAdd(List<PaperCandidate> unit, String reason) {
      if (!unitFits(unit)) return false;
      for (final c in unit) {
        selected.add(c.identity);
        perKnowledge[c.knowledgePointId] = (perKnowledge[c.knowledgePointId] ?? 0) + 1;
        if (difficultyOrder.contains(c.difficulty)) {
          perDifficulty[c.difficulty] = (perDifficulty[c.difficulty] ?? 0) + 1;
        }
        if (sourceOrder.contains(c.source)) {
          perSource[c.source] = (perSource[c.source] ?? 0) + 1;
        }
        if (questionTypeOrder.contains(c.questionType)) {
          perType[c.questionType] = (perType[c.questionType] ?? 0) + 1;
        }
        // G6：题目分值按难度/题型加权，结束后统一归一到蓝图总分。
        final difficultyWeight = switch (c.difficulty) {
          'basic' => 1.0,
          'standard' => 1.2,
          'challenge' => 1.5,
          _ => 1.0,
        };
        final typeWeight = switch (c.questionType) {
          'choice' => 1.0,
          'fill' => 1.1,
          'solution' => 1.3,
          _ => 1.0,
        };
        final unitPoints = 5.0 * difficultyWeight * typeWeight;
        items.add(PaperSelectedItem(
          candidate: c,
          priorityScore: scoreOf(c),
          reason: reason,
          points: unitPoints,
        ));
      }
      return true;
    }

    // G5：原题保底比例（可调），不足时由后续 AI 补变式题补齐。
    final explicitOnlyVariant = blueprint.sourceRatios.isNotEmpty &&
        (blueprint.sourceRatios['original'] ?? 0) <= 0;
    final originalTarget = blueprint.totalQuestions <= 0 || explicitOnlyVariant
        ? 0
        : (blueprint.totalQuestions * blueprint.originalMinRatio.clamp(0, 1))
            .ceil();
    while ((perSource['original'] ?? 0) < originalTarget &&
        items.length < blueprint.totalQuestions) {
      final list =
          sortedUnits((u) => u.any((c) => c.source == 'original'));
      if (list.isEmpty) break;
      if (!tryAdd(list.first, 'originalMinRatio')) break;
    }
    // 2/3) 难度分布 + 来源分布：联合满足，避免前一阶段占满题量导致另一维度落空。
    int feasibleNeed(
      Map<String, int> targets,
      Map<String, int> current,
      String Function(PaperCandidate) keyOf,
    ) {
      var total = 0;
      for (final entry in targets.entries) {
        final need = entry.value - (current[entry.key] ?? 0);
        if (need <= 0) continue;
        final available = pool.where((c) {
          if (selected.contains(c.identity)) return false;
          if ((perKnowledge[c.knowledgePointId] ?? 0) >= blueprint.maxPerKnowledgePoint) return false;
          return keyOf(c) == entry.key;
        }).length;
        total += need < available ? need : available;
      }
      return total;
    }

    while (items.length < blueprint.totalQuestions) {
      // a) 同时满足尚缺的难度与来源
      final bothList = sortedUnits((u) => u.any((c) {
            if (selected.contains(c.identity)) return false;
            final dNeed = (difficultyTargets[c.difficulty] ?? 0) - (perDifficulty[c.difficulty] ?? 0);
            final sNeed = (sourceTargets[c.source] ?? 0) - (perSource[c.source] ?? 0);
            return dNeed > 0 && sNeed > 0;
          }));
      if (bothList.isNotEmpty && tryAdd(bothList.first, 'blueprint:difficulty+source')) {
        continue;
      }
      // b) 只满足难度，但为来源维度预留题位
      final reserveForSource = feasibleNeed(sourceTargets, perSource, (c) => c.source);
      final diffOnly = sortedUnits((u) => u.any((c) {
            if (selected.contains(c.identity)) return false;
            final dNeed = (difficultyTargets[c.difficulty] ?? 0) - (perDifficulty[c.difficulty] ?? 0);
            final sNeed = (sourceTargets[c.source] ?? 0) - (perSource[c.source] ?? 0);
            return dNeed > 0 && sNeed <= 0;
          }));
      if (diffOnly.isNotEmpty && items.length < blueprint.totalQuestions - reserveForSource) {
        if (tryAdd(diffOnly.first, 'difficulty:${diffOnly.first.first.difficulty}')) {
          continue;
        }
      }
      // c) 只满足来源，但为难度维度预留题位
      final reserveForDifficulty = feasibleNeed(difficultyTargets, perDifficulty, (c) => c.difficulty);
      final srcOnly = sortedUnits((u) => u.any((c) {
            if (selected.contains(c.identity)) return false;
            final dNeed = (difficultyTargets[c.difficulty] ?? 0) - (perDifficulty[c.difficulty] ?? 0);
            final sNeed = (sourceTargets[c.source] ?? 0) - (perSource[c.source] ?? 0);
            return sNeed > 0 && dNeed <= 0;
          }));
      if (srcOnly.isNotEmpty && items.length < blueprint.totalQuestions - reserveForDifficulty) {
        if (tryAdd(srcOnly.first, 'source:${srcOnly.first.first.source}')) {
          continue;
        }
      }
      // d) 题型比例（仅在蓝图设置了题型比例时生效）。
      if (blueprint.questionTypeRatios.isNotEmpty) {
        final typeList = sortedUnits((u) => u.any((c) {
              if (selected.contains(c.identity)) return false;
              return (typeTargets[c.questionType] ?? 0) > (perType[c.questionType] ?? 0);
            }));
        if (typeList.isNotEmpty &&
            tryAdd(typeList.first,
                'questionType:${typeList.first.first.questionType}')) {
          continue;
        }
      }
      // d) 约束已无法全部满足时按优先级补齐（missingReason 会说明缺口）
      final list = sortedUnits((u) => true);
      if (list.isEmpty) break;
      if (!tryAdd(list.first, 'priority')) break;
    }


    String? missingReason;
    if (items.length < blueprint.totalQuestions) {
      missingReason = '候选不足：需要 ${blueprint.totalQuestions} 题，仅选出 ${items.length} 题';
    } else {
      final mismatches = <String>[];
      for (final d in difficultyOrder) {
        final target = difficultyTargets[d] ?? 0;
        if (target > 0 && (perDifficulty[d] ?? 0) < target) {
          mismatches.add('难度 $d 需 $target 实得 ${perDifficulty[d] ?? 0}');
        }
      }
      for (final s in sourceOrder) {
        final target = sourceTargets[s] ?? 0;
        if (target > 0 && (perSource[s] ?? 0) < target) {
          mismatches.add('来源 $s 需 $target 实得 ${perSource[s] ?? 0}');
        }
      }
      // G6：题型标签不可靠或候选缺失时，明确说明降级后的实际构成。
      for (final t in questionTypeOrder) {
        final target = typeTargets[t] ?? 0;
        if (target > 0 && (perType[t] ?? 0) < target) {
          mismatches.add('题型 $t 需 $target 实得 ${perType[t] ?? 0}');
        }
      }
      if (mismatches.isNotEmpty) missingReason = '未完全满足蓝图：${mismatches.join('；')}';
    }
    // 分值按权重归一，使卷面总分等于蓝图标定总分（无题时保持原值）。
    if (items.isNotEmpty && blueprint.totalScore > 0) {
      final weightSum = items.fold<double>(0, (sum, item) => sum + item.points);
      if (weightSum > 0) {
        final factor = blueprint.totalScore / weightSum;
        final normalized = <PaperSelectedItem>[
          for (final item in items)
            PaperSelectedItem(
              candidate: item.candidate,
              priorityScore: item.priorityScore,
              reason: item.reason,
              points: double.parse((item.points * factor).toStringAsFixed(2)),
            ),
        ];
        return PaperSelection(items: normalized, missingReason: missingReason);
      }
    }
    return PaperSelection(items: items, missingReason: missingReason);
  }
}
