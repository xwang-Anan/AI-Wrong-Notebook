import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

void main() {
  group('J11 题型判定', () {
    test('材料优先于小问计算特征', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '【材料】小明家的水蜜桃丰收了。\n(1) 计算 6×304；\n(2) 1800 箱一次运得完吗？',
        subject: Subject.math,
      );
      expect(decision.type, ExerciseQuestionType.readingMaterial);
      expect(decision.hasSubQuestions, isTrue);
      expect(decision.subQuestionAnchors, isNotEmpty);
    });

    test('分数乘法与整数除以分数判为纯计算并生成分数锚点', () {
      for (final text in <String>['32/45×15/28', '28÷7/10', '35÷15/7']) {
        final decision = ExerciseQuestionTypeClassifier.classify(
          questionText: text,
          subject: Subject.math,
        );
        expect(decision.type, ExerciseQuestionType.calculation, reason: text);
        expect(decision.formAnchor.text, contains('分数'), reason: text);
        expect(decision.confidence, ExerciseAnchorConfidence.high);
      }
    });

    test('带情境的应用题不被纯计算指令吞掉', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '计算：周老师打算买 4 箱牛奶，每箱 78 元，一共要付多少元？',
        subject: Subject.math,
      );
      expect(decision.type, ExerciseQuestionType.application);
      expect(decision.formAnchor.text, contains('应用题'));
    });

    test('开放表达优先，不进选择题管线', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '请设计一个实验，并写一篇不少于 300 字的观察作文。',
        subject: Subject.chinese,
      );
      expect(decision.type, ExerciseQuestionType.openEnded);
      expect(ExerciseGenerationPolicy.canUseChoicePipeline(decision.type), isFalse);
    });

    test('家长纠正返回锁定决策', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '任意文本',
        subject: null,
        parentCorrectionType: ExerciseQuestionType.application,
      );
      expect(decision.type, ExerciseQuestionType.application);
      expect(decision.locked, isTrue);
      expect(decision.source, ExerciseAnchorSource.parentCorrection);
    });

    test('未知/低置信走保守分支', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '请阅读下面这段文字，说说你的理解。',
        subject: Subject.math,
      );
      expect(decision.isConservative, isTrue);
    });
  });

  group('J10/J11 硬约束', () {
    test('分数源题生成普通整数算式被拦截', () {
      final violation = ExerciseHardValidator.calculationFormViolation(
        sourceQuestion: '28÷7/10',
        generatedQuestion: '28÷7',
        type: ExerciseQuestionType.calculation,
      );
      expect(violation, contains('形态漂移'));
      expect(
        ExerciseHardValidator.calculationFormViolation(
          sourceQuestion: '28÷7/10',
          generatedQuestion: '35÷15/7',
          type: ExerciseQuestionType.calculation,
        ),
        isNull,
      );
    });

    test('P1 无选项被拒，有选项必须 A-D 唯一', () {
      expect(
        ExerciseHardValidator.choiceAnswerViolation(
          options: null,
          answer: '49',
        ),
        contains('A-D'),
      );
      expect(
        ExerciseHardValidator.choiceAnswerViolation(
          options: const <String>['A. 1', 'B. 2', 'C. 3', 'D. 4'],
          answer: 'D',
        ),
        isNull,
      );
    });

    test('策略与等级权重', () {
      expect(
        ExerciseGenerationPolicy.numericFormDedupEnabled(
          ExerciseQuestionType.calculation,
        ),
        isFalse,
      );
      expect(
        ExerciseGenerationPolicy.sameSourceStructureLimitEnabled(
          ExerciseQuestionType.application,
        ),
        isTrue,
      );
      expect(ExerciseGenerationLevel.strict.masteryWeight, 1.0);
      expect(ExerciseGenerationLevel.degraded.masteryWeight, 0.5);
      expect(ExerciseGenerationLevel.originalRetry.masteryWeight, 0.0);
      final stats = ExerciseGenerationLevelStats.fromLevels(
        const <ExerciseGenerationLevel?>[
          ExerciseGenerationLevel.strict,
          ExerciseGenerationLevel.degraded,
          ExerciseGenerationLevel.originalRetry,
          null,
          ExerciseGenerationLevel.strict,
        ],
      );
      expect(stats.strict, 2);
      expect(stats.degraded, 1);
      expect(stats.originalRetry, 1);
      expect(stats.legacyUnclassified, 1);
      expect(ExerciseGenerationLevel.originalRetry.countsAsNewMastery, isFalse);
    });
  });
}
