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
  });

  final bool isCorrect;
  final DateTime createdAt;
  final double? score;
  final bool hintUsed;
  final double weight;
  final String? errorType;
}

/// 知识点掌握度计算结果（可追溯到产生它的作答证据）。
class MasterySnapshot {
  const MasterySnapshot({
    required this.score,
    required this.evidenceCount,
    required this.cause,
    required this.band,
  });

  final double score;
  final int evidenceCount;
  final String cause;
  final MasteryBand band;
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

    final score = totalWeight <= 0
        ? 0.0
        : (weightedSum / totalWeight).clamp(0.0, 1.0).toDouble();

    final recent = list.length <= 5 ? list : list.sublist(list.length - 5);
    final recentCorrect = recent.where((e) => e.isCorrect).length;
    final parts = <String>[
      '近 ${recent.length} 次正确 $recentCorrect 次',
    ];
    if (errorCounts.isNotEmpty) {
      final topError = errorCounts.entries
          .reduce((a, b) => a.value >= b.value ? a : b)
          .key;
      parts.add('主要错因：$topError');
    }
    if (list.any((e) => e.hintUsed)) {
      parts.add('有提示辅助作答');
    }

    return MasterySnapshot(
      score: score,
      evidenceCount: list.length,
      cause: parts.join('；'),
      band: bandForScore(score, evidenceCount: list.length),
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
