import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';

void main() {
  final now = DateTime(2026, 1, 20, 12);

  test('没有证据时掌握度为 0 且标记薄弱', () {
    final snapshot = KnowledgeMasteryModel.compute(const [], now: now);
    expect(snapshot.score, 0);
    expect(snapshot.evidenceCount, 0);
    expect(snapshot.band, MasteryBand.weak);
    expect(snapshot.cause, '暂无作答证据');
  });

  test('全对且时间接近时掌握度高', () {
    final snapshot = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
      ],
      now: now,
    );
    expect(snapshot.score, closeTo(1.0, 1e-9));
    expect(snapshot.band, MasteryBand.mastered);
    expect(snapshot.cause, contains('近 2 次正确 2 次'));
  });

  test('久远的错误证据会随时间衰减', () {
    final recentOnly = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
      ],
      now: now,
    );
    final withOldError = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
        MasteryAttemptEvidence(
          isCorrect: false,
          createdAt: now.subtract(const Duration(days: 120)),
          errorType: '计算错误',
        ),
      ],
      now: now,
    );
    expect(withOldError.score, lessThan(recentOnly.score));
    expect(withOldError.score, greaterThan(0.5));
  });

  test('提示辅助作答权重降低', () {
    final independent = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
        MasteryAttemptEvidence(isCorrect: false, createdAt: now),
      ],
      now: now,
    );
    final hinted = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: true, createdAt: now, hintUsed: true),
        MasteryAttemptEvidence(isCorrect: false, createdAt: now),
      ],
      now: now,
    );
    expect(hinted.score, lessThan(independent.score));
    expect(hinted.cause, contains('有提示辅助作答'));
  });

  test('支持部分给分题按得分率计算并记录主要错因', () {
    final snapshot = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(isCorrect: false, createdAt: now, score: 0.5),
        MasteryAttemptEvidence(
          isCorrect: false,
          createdAt: now,
          score: 0.5,
          errorType: '审题错误',
        ),
      ],
      now: now,
    );
    expect(snapshot.score, closeTo(0.5, 1e-9));
    expect(snapshot.cause, contains('主要错因：审题错误'));
    expect(snapshot.band, MasteryBand.developing);
  });

  test('P8 仅降级生成题答对不单独判为已掌握', () {
    final snapshot = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(
          isCorrect: true,
          createdAt: now,
          weight: 1.0,
          lowConfidence: true,
        ),
      ],
      now: now,
    );
    expect(snapshot.score, lessThan(0.85));
    expect(snapshot.band, isNot(MasteryBand.mastered));
    expect(snapshot.cause, contains('降级生成题答对证据'));

    final withHigh = KnowledgeMasteryModel.compute(
      [
        MasteryAttemptEvidence(
          isCorrect: true,
          createdAt: now,
          lowConfidence: true,
        ),
        MasteryAttemptEvidence(isCorrect: true, createdAt: now),
      ],
      now: now,
    );
    expect(withHigh.score, closeTo(1.0, 1e-9));
    expect(withHigh.band, MasteryBand.mastered);
  });

  test('掌握状态分档阈值', () {
    expect(KnowledgeMasteryModel.bandForScore(0.39), MasteryBand.weak);
    expect(KnowledgeMasteryModel.bandForScore(0.4), MasteryBand.developing);
    expect(KnowledgeMasteryModel.bandForScore(0.65), MasteryBand.proficient);
    expect(KnowledgeMasteryModel.bandForScore(0.85), MasteryBand.mastered);
    expect(
      KnowledgeMasteryModel.bandForScore(0.9, evidenceCount: 0),
      MasteryBand.weak,
    );
  });
}
