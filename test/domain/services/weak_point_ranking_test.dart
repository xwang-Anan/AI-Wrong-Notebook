import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/services/weak_point_ranking.dart';

void main() {
  final now = DateTime(2026, 3, 1);

  WeakPointInput point(
    String id, {
    required double mastery,
    int total = 4,
    int correct = 1,
    DateTime? last,
    int? recentTotal,
    int? recentCorrect,
  }) {
    return WeakPointInput(
      knowledgePointId: id,
      name: id,
      masteryScore: mastery,
      totalAttempts: total,
      correctAttempts: correct,
      lastAttemptAt: last,
      recent30dTotal: recentTotal,
      recent30dCorrect: recentCorrect,
    );
  }

  test('掌握度越低越靠前，并附带排序依据', () {
    final ranked = WeakPointRanking.rank(
      [
        point('kp-mastered', mastery: 0.95, total: 5, correct: 5,
            last: now.subtract(const Duration(days: 1))),
        point('kp-weak', mastery: 0.2, total: 4, correct: 1,
            last: now.subtract(const Duration(days: 1))),
        point('kp-mid', mastery: 0.55, total: 4, correct: 2,
            last: now.subtract(const Duration(days: 1))),
      ],
      now: now,
    );
    expect(ranked.map((e) => e.knowledgePointId).toList(),
        ['kp-weak', 'kp-mid', 'kp-mastered']);
    expect(ranked.first.rank, 1);
    expect(ranked.last.rank, 3);
    expect(ranked.first.unmasteredCount, 3);
    expect(ranked.first.reason, contains('未掌握 3 题'));
    expect(ranked.first.reason, contains('掌握度 20%'));
  });

  test('近期未练习（或从未练习）有额外加成', () {
    final stale = point('kp-stale', mastery: 0.6, total: 3, correct: 2,
        last: now.subtract(const Duration(days: 40)));
    final fresh = point('kp-fresh', mastery: 0.6, total: 3, correct: 2,
        last: now.subtract(const Duration(days: 2)));
    final ranked = WeakPointRanking.rank([fresh, stale], now: now);
    expect(ranked.first.knowledgePointId, 'kp-stale');
    expect(ranked.first.isStale, isTrue);
    expect(ranked.first.reason, contains('超过 21 天未练习'));
    expect(ranked.last.isStale, isFalse);
  });

  test('同等掌握度下近30天正确率低的排前面', () {
    final ranked = WeakPointRanking.rank(
      [
        point('kp-recent-good', mastery: 0.5, total: 4, correct: 2,
            last: now, recentTotal: 4, recentCorrect: 3),
        point('kp-recent-bad', mastery: 0.5, total: 4, correct: 2,
            last: now, recentTotal: 4, recentCorrect: 1),
      ],
      now: now,
    );
    expect(ranked.first.knowledgePointId, 'kp-recent-bad');
    expect(ranked.first.recentAccuracy, closeTo(0.25, 1e-9));
    expect(ranked.first.reason, contains('近30天正确率 25%'));
  });

  test('limit 截断且 rank 连续编号', () {
    final ranked = WeakPointRanking.rank(
      [
        for (var i = 0; i < 5; i++)
          point('kp-$i', mastery: i * 0.15, total: 4, correct: 1, last: now),
      ],
      now: now,
      limit: 2,
    );
    expect(ranked.length, 2);
    expect(ranked.map((e) => e.rank).toList(), [1, 2]);
    expect(ranked.first.band.name, 'weak');
  });
}
