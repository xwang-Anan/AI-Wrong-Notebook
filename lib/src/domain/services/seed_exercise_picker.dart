import 'dart:math';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';

/// 7.2：种子题优先。AI 练习生成前，先从该知识点的种子题里挑选；
/// 7.4：难度按掌握程度与上一题结果自适应。
///
/// 种子题不存在或已全部做对/答完时返回空列表，由调用方回退到 AI 出题。
class SeedExercisePicker {
  const SeedExercisePicker._();

  static const Map<String, int> difficultyOrder = <String, int>{
    'basic': 0,
    'standard': 1,
    'challenge': 2,
  };

  /// 按掌握程度给出首选题型难度顺序（先易后难或先难后易）。
  static List<String> preferredDifficulties(MasteryBand band) {
    switch (band) {
      case MasteryBand.weak:
        return const <String>['basic', 'standard', 'challenge'];
      case MasteryBand.developing:
        return const <String>['standard', 'basic', 'challenge'];
      case MasteryBand.proficient:
        return const <String>['standard', 'challenge', 'basic'];
      case MasteryBand.mastered:
        return const <String>['challenge', 'standard', 'basic'];
    }
  }

  /// 根据上一题结果调整掌握程度预期（答对升一档，答错降一档）。
  static MasteryBand nextBand(MasteryBand current, bool lastCorrect) {
    const order = <MasteryBand>[
      MasteryBand.weak,
      MasteryBand.developing,
      MasteryBand.proficient,
      MasteryBand.mastered,
    ];
    final index = order.indexOf(current);
    if (index < 0) return MasteryBand.developing;
    final next = lastCorrect ? index + 1 : index - 1;
    return order[next.clamp(0, order.length - 1)];
  }

  /// 从 [candidates] 中挑 [count] 道题。
  ///
  /// - 只返回 isActive 的题；
  /// - 先排除 [recentIds]（最近做过的题），不够时再放开；
  /// - 同一难度内用 [random] 洗牌（可传固定种子便于测试/可复现）；
  /// - 若候选难度为空，仍会按顺序兜底。
  static List<SeedQuestionRow> pick(
    List<SeedQuestionRow> candidates, {
    required MasteryBand band,
    int count = 3,
    Set<String> recentIds = const <String>{},
    Random? random,
  }) {
    if (count <= 0) return const <SeedQuestionRow>[];
    final active = candidates.where((c) => c.isActive).toList();
    if (active.isEmpty) return const <SeedQuestionRow>[];
    final order = preferredDifficulties(band);
    final rng = random ?? Random();

    List<SeedQuestionRow> fromPool(Iterable<SeedQuestionRow> pool) {
      final buckets = <String, List<SeedQuestionRow>>{};
      for (final q in pool) {
        final key = difficultyOrder.containsKey(q.difficulty)
            ? q.difficulty
            : 'standard';
        buckets.putIfAbsent(key, () => <SeedQuestionRow>[]).add(q);
      }
      final result = <SeedQuestionRow>[];
      for (final difficulty in order) {
        final bucket = buckets[difficulty];
        if (bucket == null || bucket.isEmpty) continue;
        bucket.shuffle(rng);
        result.addAll(bucket);
      }
      return result;
    }

    final fresh = fromPool(active.where((q) => !recentIds.contains(q.id)));
    if (fresh.length >= count) return fresh.take(count).toList();
    final used = fromPool(active.where((q) => recentIds.contains(q.id)));
    final merged = <String, SeedQuestionRow>{
      for (final q in fresh) q.id: q,
      for (final q in used) q.id: q,
    };
    return merged.values.take(count).toList();
  }
}
