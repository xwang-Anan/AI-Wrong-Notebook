import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';

void main() {
  test('T4 非分数运算符漂移与 generic 形态粗检被拦截', () {
    expect(
      ExerciseHardValidator.calculationFormViolation(
        sourceQuestion: '计算 23×4+5',
        generatedQuestion: '计算 23×4-5',
        type: ExerciseQuestionType.calculation,
      ),
      contains('运算形态漂移'),
    );
    expect(
      ExerciseHardValidator.calculationFormViolation(
        sourceQuestion: '计算 12÷3',
        generatedQuestion: '求 12 个苹果平均分给 3 人每人几个',
        type: ExerciseQuestionType.unknown,
      ),
      contains('运算形态漂移'),
    );
    expect(
      ExerciseHardValidator.calculationFormViolation(
        sourceQuestion: '计算 12÷3×2',
        generatedQuestion: '小明分苹果，每人分几个？',
        type: ExerciseQuestionType.unknown,
      ),
      allOf(contains('运算形态漂移'), contains('计算形态')),
    );
  });

  test('T4 分数÷分数不误锚整数÷分数', () {
    expect(
      ExerciseHardValidator.isFractionDividedByFraction('3/4÷2/3'),
      isTrue,
    );
    expect(
      ExerciseHardValidator.isIntegerDividedByFraction('3/4÷2/3'),
      isFalse,
    );
    expect(
      ExerciseHardValidator.isIntegerDividedByFraction('35÷15/7'),
      isTrue,
    );
  });

  test('T5 应用题强信号优先于几何词与作图豁免收窄', () {
    final decision = ExerciseQuestionTypeClassifier.classify(
      questionText: '王叔叔画出长方形菜地，长8米宽5米，求面积。',
      subject: Subject.math,
    );
    expect(decision.type, ExerciseQuestionType.application);
    expect(
      ExerciseHardValidator.isChoiceExempt(
        ExerciseQuestionType.geometryProof,
        '证明：在图中画出辅助线并说明理由。',
      ),
      isFalse,
    );
    expect(
      ExerciseHardValidator.isChoiceExempt(
        ExerciseQuestionType.geometryProof,
        '请画出三角形ABC的高。',
      ),
      isTrue,
    );
    final proof = ExerciseQuestionTypeClassifier.classify(
      questionText: '求证：三角形ABC与三角形DEF全等。',
      subject: Subject.math,
    );
    expect(proof.type, ExerciseQuestionType.geometryProof);
    expect(
      ExerciseHardValidator.isChoiceExempt(
        proof.type,
        '求证：三角形ABC与三角形DEF全等。',
      ),
      isFalse,
    );
  });

  test('T9 阅读圈选证据上限与弱引用降级', () {
    final reading = MistakeReasonValidator.validate(
      const MistakeReason(
        category: '审题漏看',
        detail: '阅读时只“圈出第二段”，漏看第三段的关键提示，所以选错',
        evidence: MistakeReasonEvidence.studentWork,
        divergencePoint: '第二段',
        confidence: MistakeReasonConfidence.high,
      ),
      questionText: '阅读短文，回答问题。',
      studentHandwriting: '圈出第二段，漏看第三段',
    );
    expect(reading.reason.evidence, MistakeReasonEvidence.answerOnly);
    expect(reading.reason.confidence, MistakeReasonConfidence.medium);
    expect(reading.violations.join(), contains('阅读圈选证据上限'));

    final weak = MistakeReasonValidator.validate(
      const MistakeReason(
        category: '计算失误',
        detail: '我把 3 写成了 9，最后答案错误',
        evidence: MistakeReasonEvidence.studentWork,
        divergencePoint: '最后一步',
        confidence: MistakeReasonConfidence.high,
      ),
      studentHandwriting: '3+5=8',
    );
    expect(weak.reason.evidence, isNot(MistakeReasonEvidence.studentWork));
  });
}
