import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';

/// 用于薄弱知识点排序的输入统计（通常来自 attempts / attempt_knowledge_points 聚合）。
class WeakPointInput {
  const WeakPointInput({
    required this.knowledgePointId,
    required this.name,
    required this.masteryScore,
    required this.totalAttempts,
    required this.correctAttempts,
    this.lastAttemptAt,
    this.recent30dTotal,
    this.recent30dCorrect,
    this.prerequisiteIds = const <String>[],
  });

  final String knowledgePointId;
  final String name;
  final double masteryScore;
  final int totalAttempts;
  final int correctAttempts;
  final DateTime? lastAttemptAt;
  final int? recent30dTotal;
  final int? recent30dCorrect;
  final List<String> prerequisiteIds;
}

/// 排序后的薄弱知识点条目（6.4 科目内排序依据）。
class WeakPointEntry {
  const WeakPointEntry({
    required this.input,
    required this.rank,
    required this.band,
    required this.rankScore,
    required this.accuracy,
    required this.recentAccuracy,
    required this.unmasteredCount,
    required this.daysSinceLastAttempt,
    required this.isStale,
  });

  final WeakPointInput input;
  final int rank;
  final MasteryBand band;
  final double rankScore;
  final double accuracy;
  final double? recentAccuracy;
  final int unmasteredCount;
  final int? daysSinceLastAttempt;
  final bool isStale;

  String get knowledgePointId => input.knowledgePointId;
  String get name => input.name;
  double get masteryScore => input.masteryScore;
  int get totalAttempts => input.totalAttempts;
  int get correctAttempts => input.correctAttempts;
  DateTime? get lastAttemptAt => input.lastAttemptAt;
  List<String> get prerequisiteIds => input.prerequisiteIds;

  /// 展示用排序依据：未掌握数、近30天正确率、掌握度、近期是否练习。
  String get reason {
    final parts = <String>[
      '掌握度 ${(masteryScore * 100).round()}%',
      '未掌握 ${unmasteredCount} 题',
      if (recentAccuracy != null) '近30天正确率 ${(recentAccuracy! * 100).round()}%',
      if (isStale) '超过 21 天未练习',
    ];
    return parts.join('；');
  }
}

/// 6.4：薄弱知识点排序。
///
/// 排序分 = 掌握度缺口 × 0.6 + 近30天正确率缺口 × 0.3 + 近期未练习加成 × 0.1，
/// 其中近期未练习（无作答或超过 [staleDays] 天）加成取 1，否则取 0。
class WeakPointRanking {
  const WeakPointRanking._();

  static const int defaultStaleDays = 21;

  static List<WeakPointEntry> rank(
    Iterable<WeakPointInput> points, {
    DateTime? now,
    int staleDays = defaultStaleDays,
    int? limit,
  }) {
    final reference = now ?? DateTime.now();
    final entries = points.map((input) {
      final total = input.totalAttempts;
      final accuracy = total <= 0 ? 0.0 : input.correctAttempts / total;
      final recentTotal = input.recent30dTotal ?? 0;
      final recentAccuracy = recentTotal <= 0
          ? null
          : (input.recent30dCorrect ?? 0) / recentTotal;
      final unmastered = (total - input.correctAttempts).clamp(0, total);
      final days = input.lastAttemptAt == null
          ? null
          : reference.difference(input.lastAttemptAt!).inDays;
      final stale = days == null || days >= staleDays;
      final masteryGap = 1 - input.masteryScore.clamp(0.0, 1.0);
      final accuracyGap = 1 - (recentAccuracy ?? accuracy).clamp(0.0, 1.0);
      final rankScore =
          masteryGap * 0.6 + accuracyGap * 0.3 + (stale ? 0.1 : 0.0);
      return WeakPointEntry(
        input: input,
        rank: 0,
        band: KnowledgeMasteryModel.bandForScore(input.masteryScore,
            evidenceCount: input.totalAttempts),
        rankScore: rankScore,
        accuracy: accuracy,
        recentAccuracy: recentAccuracy,
        unmasteredCount: unmastered,
        daysSinceLastAttempt: days,
        isStale: stale,
      );
    }).toList();

    entries.sort((a, b) {
      final byScore = b.rankScore.compareTo(a.rankScore);
      if (byScore != 0) return byScore;
      final byUnmastered = b.unmasteredCount.compareTo(a.unmasteredCount);
      if (byUnmastered != 0) return byUnmastered;
      return a.knowledgePointId.compareTo(b.knowledgePointId);
    });

    final capped = limit == null ? entries : entries.take(limit).toList();
    return <WeakPointEntry>[
      for (var i = 0; i < capped.length; i++)
        WeakPointEntry(
          input: capped[i].input,
          rank: i + 1,
          band: capped[i].band,
          rankScore: capped[i].rankScore,
          accuracy: capped[i].accuracy,
          recentAccuracy: capped[i].recentAccuracy,
          unmasteredCount: capped[i].unmasteredCount,
          daysSinceLastAttempt: capped[i].daysSinceLastAttempt,
          isStale: capped[i].isStale,
        ),
    ];
  }
}
