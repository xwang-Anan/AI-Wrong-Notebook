import 'dart:math' as math;

/// 掌握状态分级（与题目级 [MasteryLevel] 不同，这是知识点维度的掌握程度）。
enum MasteryBand {
  weak('薄弱'),
  developing('待巩固'),
  proficient('较熟练'),
  mastered('已掌握');

  const MasteryBand(this.label);

  final String label;
}

/// 一次作答提供的证据。
class MasteryAttemptEvidence {
  const MasteryAttemptEvidence({
    required this.isCorrect,
    required this.createdAt,
    this.score,
    this.hintUsed = false,
    this.weight = 1,
    this.errorType,
    this.automated = true,
    this.lowConfidence = false,
  });

  final bool isCorrect;
  final DateTime createdAt;
  final double? score;
  final bool hintUsed;
  final double weight;
  final String? errorType;

  /// H3：自评只作为辅助纠正证据（降权），不参与“再错回未掌握”的判定。
  final bool automated;

  /// P8：降级生成题的作答证据。降级题答对不单独把知识点判为“已掌握”。
  final bool lowConfidence;
}

/// 知识点掌握度计算结果（可追溯到产生它的作答证据）。
class MasterySnapshot {
  const MasterySnapshot({
    required this.score,
    required this.evidenceCount,
    required this.cause,
    required this.band,
    this.consecutiveCorrect = 0,
    this.lastAttemptAt,
    this.lastAttemptWrong = false,
    this.demotedFromMastered = false,
    this.masteredAt,
    this.reopenedAt,
  });

  final double score;
  final int evidenceCount;
  final String cause;
  final MasteryBand band;

  /// H3：最近连续答对次数（按作答时间倒序计数）。
  final int consecutiveCorrect;
  final DateTime? lastAttemptAt;

  /// H3：最近一次自动作答（举一反三/复习/做卷）是否答错。
  final bool lastAttemptWrong;

  /// H3：原本已达“已掌握”，因最近一次自动作答答错而回落。
  final bool demotedFromMastered;

  /// R4：掌握达成时间（仅已掌握时存在）。
  final DateTime? masteredAt;

  /// R1：已掌握点被同主题新错题重开、且尚未有更新作答证据。
  final DateTime? reopenedAt;

  bool get reopened => reopenedAt != null;

  bool get hasEvidence => evidenceCount > 0;
}

/// 6.3：可解释的掌握度模型。
///
/// - 最近作答衰减：半衰期 21 天（越久远的证据权重越低）；
/// - 用过提示的作答权重 ×0.7（不算完整独立掌握）；
/// - 有明确得分（部分给分题）时以得分率为准，否则按对错取 0/1；
/// - 掌握度 = 加权平均，范围 [0, 1]；
/// - 原因文本包含最近正确情况与高频错因，便于在 UI 上展示。
class KnowledgeMasteryModel {
  const KnowledgeMasteryModel._();

  static const double halfLifeDays = 21;
  static const double hintWeightFactor = 0.7;

  static double decayFactor(DateTime at, DateTime now) {
    final ageDays = now.difference(at).inMinutes / (60 * 24);
    if (ageDays <= 0) return 1;
    return math.pow(0.5, ageDays / halfLifeDays).toDouble();
  }

  static MasterySnapshot compute(
    Iterable<MasteryAttemptEvidence> evidences, {
    DateTime? now,
  }) {
    final list = evidences.toList()
      ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final reference = now ?? DateTime.now();
    if (list.isEmpty) {
      return const MasterySnapshot(
        score: 0,
        evidenceCount: 0,
        cause: '暂无作答证据',
        band: MasteryBand.weak,
      );
    }

    var weightedSum = 0.0;
    var totalWeight = 0.0;
    final errorCounts = <String, int>{};
    for (final evidence in list) {
      final value = evidence.score != null
          ? evidence.score!.clamp(0.0, 1.0).toDouble()
          : (evidence.isCorrect ? 1.0 : 0.0);
      final decay = decayFactor(evidence.createdAt, reference);
      final hint = evidence.hintUsed ? hintWeightFactor : 1.0;
      final weight = math.max(0.0, evidence.weight) * decay * hint;
      weightedSum += value * weight;
      totalWeight += weight;
      final errorType = evidence.errorType?.trim();
      if (!evidence.isCorrect && errorType != null && errorType.isNotEmpty) {
        errorCounts[errorType] = (errorCounts[errorType] ?? 0) + 1;
      }
    }

    final rawScore = totalWeight <= 0
        ? 0.0
        : (weightedSum / totalWeight).clamp(0.0, 1.0).toDouble();

    var consecutiveCorrect = 0;
    for (final evidence in list.reversed) {
      if (!evidence.isCorrect) break;
      consecutiveCorrect += 1;
    }

    MasteryAttemptEvidence? lastAutomated;
    for (final evidence in list.reversed) {
      if (evidence.automated) {
        lastAutomated = evidence;
        break;
      }
    }
    final lastAttemptWrong = lastAutomated != null && !lastAutomated.isCorrect;
    var wasMastered = false;
    if (lastAttemptWrong) {
      // H3：判定“原本已掌握”要排除最近这次自动答错本身，比较它之前的证据。
      var priorSum = 0.0;
      var priorWeight = 0.0;
      var priorCount = 0;
      for (final evidence in list) {
        if (identical(evidence, lastAutomated)) continue;
        if (evidence.createdAt.isAfter(lastAutomated.createdAt)) continue;
        final value = evidence.score != null
            ? evidence.score!.clamp(0.0, 1.0).toDouble()
            : (evidence.isCorrect ? 1.0 : 0.0);
        final decay = decayFactor(evidence.createdAt, reference);
        final hint = evidence.hintUsed ? hintWeightFactor : 1.0;
        final weight = math.max(0.0, evidence.weight) * decay * hint;
        priorSum += value * weight;
        priorWeight += weight;
        priorCount += 1;
      }
      final priorScore = priorWeight <= 0 ? 0.0 : priorSum / priorWeight;
      wasMastered = bandForScore(priorScore, evidenceCount: priorCount) ==
          MasteryBand.mastered;
    }
    // H3：已达到“已掌握”的知识点，最近一次真实作答（举一反三/复习/做卷）
    // 答错后强制回到未掌握区间（< 0.6），避免一次运气得分掩盖回退。
    final demoted = lastAttemptWrong && wasMastered;
    var score = demoted ? math.min(rawScore, 0.59) : rawScore;
    final hasLowConfidenceCorrect =
        list.any((e) => e.isCorrect && e.lowConfidence);
    final hasHighConfidenceCorrect =
        list.any((e) => e.isCorrect && !e.lowConfidence);
    final lowConfidenceCapped =
        hasLowConfidenceCorrect && !hasHighConfidenceCorrect && !demoted;
    if (lowConfidenceCapped) {
      score = math.min(score, 0.84);
    }

    final recent = list.length <= 5 ? list : list.sublist(list.length - 5);
    final recentCorrect = recent.where((e) => e.isCorrect).length;
    final parts = <String>[
      '近 ${recent.length} 次正确 $recentCorrect 次',
    ];
    if (errorCounts.isNotEmpty) {
      final topError =
          errorCounts.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
      parts.add('主要错因：$topError');
    }
    if (list.any((e) => e.hintUsed)) {
      parts.add('有提示辅助作答');
    }
    if (lowConfidenceCapped) {
      parts.add('仅有降级生成题答对证据，不单独判为已掌握');
    }
    if (consecutiveCorrect >= 2) {
      parts.add('连续答对 $consecutiveCorrect 次');
    }
    if (lastAttemptWrong) {
      parts.add(
        demoted ? '最近一次练习答错 1 道，已回到未掌握' : '最近一次练习答错 1 道',
      );
    }

    return MasterySnapshot(
      score: score,
      evidenceCount: list.length,
      cause: parts.join('；'),
      band: bandForScore(score, evidenceCount: list.length),
      consecutiveCorrect: consecutiveCorrect,
      lastAttemptAt: lastAutomated?.createdAt,
      lastAttemptWrong: lastAttemptWrong,
      demotedFromMastered: demoted,
    );
  }

  static MasteryBand bandForScore(double score, {int? evidenceCount}) {
    if (evidenceCount != null && evidenceCount <= 0) return MasteryBand.weak;
    if (score >= 0.85) return MasteryBand.mastered;
    if (score >= 0.65) return MasteryBand.proficient;
    if (score >= 0.4) return MasteryBand.developing;
    return MasteryBand.weak;
  }
}
