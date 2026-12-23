import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/services/answer_equivalence.dart';

void main() {
  group('P3 本地等价形式', () {
    test('整数/小数/分数/带分数/百分数精确等价', () {
      expect(
        AnswerEquivalence.judge(expected: '45', user: '45.0'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '0.45', user: '45%'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '77/3', user: '25又2/3'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '77/3', user: '25 2/3'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '3/4', user: '0.75'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '45', user: '54'),
        AnswerVerdict.wrong,
      );
    });

    test('多空支持全半角分隔符、顺序与无序', () {
      expect(
        AnswerEquivalence.judge(expected: '2,3', user: '2；3'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '45;77/3', user: '45；77/3'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '45;77/3', user: '45；77/4'),
        AnswerVerdict.wrong,
      );
      expect(
        AnswerEquivalence.judge(expected: '2,3', user: '3,2'),
        AnswerVerdict.wrong,
      );
      expect(
        AnswerEquivalence.judge(expected: '2,3', user: '3,2', unordered: true),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '2，3', user: '2、3'),
        AnswerVerdict.correct,
      );
    });

    test('括号备选与裸“或”备选', () {
      expect(
        AnswerEquivalence.judge(expected: '（3或4）', user: '4'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '(3,4)', user: '3'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '3或4', user: '4'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: '3或4', user: '5'),
        AnswerVerdict.wrong,
      );
    });

    test('选择题字母与语义文本判定边界', () {
      expect(
        AnswerEquivalence.judge(expected: 'A', user: 'a'),
        AnswerVerdict.correct,
      );
      expect(
        AnswerEquivalence.judge(expected: 'A', user: 'B'),
        AnswerVerdict.wrong,
      );
      expect(
        AnswerEquivalence.judge(
          expected: '因为路程一定，时间越少速度越快',
          user: '速度与时间成反比',
        ),
        AnswerVerdict.uncertain,
      );
      expect(
        AnswerEquivalence.judge(
          expected: '因为路程一定，时间越少速度越快',
          user: '完全相反的文本',
        ),
        AnswerVerdict.uncertain,
      );
    });
  });

  group('P1/P2 硬约束', () {
    test('默认四选项选择题，输出型例外豁免', () {
      expect(
        ExerciseHardValidator.isChoiceExempt(
          ExerciseQuestionType.calculation,
          '32/45×15/28',
        ),
        isFalse,
      );
      expect(
        ExerciseHardValidator.isChoiceExempt(
          ExerciseQuestionType.chineseDictation,
          '默写《静夜思》',
        ),
        isTrue,
      );
      expect(
        ExerciseHardValidator.isChoiceExempt(
          ExerciseQuestionType.geometryProof,
          '在方格纸上画出三角形',
        ),
        isTrue,
      );
      expect(
        ExerciseHardValidator.choiceAnswerViolation(
          options: const <String>['A. 2', 'B. 4'],
          answer: 'A',
        ),
        contains('选项不是四项'),
      );
    });

    test('多选题选项等价视为答案不唯一', () {
      expect(
        ExerciseHardValidator.choiceAnswerViolation(
          options: const <String>['A. 1/2', 'B. 2/4', 'C. 3/4', 'D. 1'],
          answer: 'A',
        ),
        contains('选项等价'),
      );
    });

    test('多空题必须拆单空或提供成对选项', () {
      expect(
        ExerciseHardValidator.multiBlankChoiceViolation(
          question: '（ ）＋（ ）＝10',
          options: null,
        ),
        contains('多空'),
      );
      expect(
        ExerciseHardValidator.multiBlankChoiceViolation(
          question: '（ ）＋（ ）＝10',
          options: const <String>['A. 2,8', 'B. 3,7', 'C. 4,6', 'D. 5,5'],
        ),
        isNull,
      );
    });
  });

  group('P5/P6 形态锚点与分类', () {
    test('分数锚点具体到运算形态，整数除以分数禁止漂移', () {
      final decision = ExerciseQuestionTypeClassifier.classify(
        questionText: '计算 35÷15/7。',
        subject: '数学',
      );
      expect(decision.type, ExerciseQuestionType.calculation);
      expect(decision.formAnchor.text, contains('整数除以分数'));
      expect(
        ExerciseHardValidator.calculationFormViolation(
          sourceQuestion: '计算 35÷15/7。',
          generatedQuestion: '计算 35÷15。',
          type: ExerciseQuestionType.calculation,
        ),
        contains('整数除以分数'),
      );
      expect(
        ExerciseHardValidator.calculationFormViolation(
          sourceQuestion: '计算 3/4 × 8/9。',
          generatedQuestion: '计算 2/3 + 1/6。',
          type: ExerciseQuestionType.calculation,
        ),
        contains('分数'),
      );
    });

    test('分类器：几何不能吞应用题，几何/证明不误判', () {
      final application = ExerciseQuestionTypeClassifier.classify(
        questionText: '小明用一根长24厘米的铁丝围成一个长方形，长是7厘米，宽是多少厘米？',
        subject: '数学',
      );
      expect(application.type, ExerciseQuestionType.application);
      final geometry = ExerciseQuestionTypeClassifier.classify(
        questionText: '在三角形ABC中，AB=AC，求证：∠B=∠C。',
        subject: '数学',
      );
      expect(geometry.type, ExerciseQuestionType.geometryProof);
      final calculation = ExerciseQuestionTypeClassifier.classify(
        questionText: '计算 3/4 × 8/9。',
        subject: '数学',
      );
      expect(calculation.type, ExerciseQuestionType.calculation);
      expect(calculation.formAnchor.text, contains('分数乘法'));
    });

    test('分类器：字词/拼写与低年级看图写话', () {
      final dictation = ExerciseQuestionTypeClassifier.classify(
        questionText: '看拼音写词语：春天',
        subject: '语文',
      );
      expect(dictation.type, ExerciseQuestionType.chineseDictation);
      final spelling = ExerciseQuestionTypeClassifier.classify(
        questionText: '用单词的正确形式填空：He ___ (go) to school.',
        subject: '英语',
      );
      expect(spelling.type, ExerciseQuestionType.englishSpelling);
      final picture = ExerciseQuestionTypeClassifier.classify(
        questionText: '看图写话。',
        subject: '语文',
        metaText: '3年级',
      );
      expect(picture.type, ExerciseQuestionType.openEnded);
    });

    test('P3 家长改判按题干重提取形态锚点', () {
      final corrected = ExerciseQuestionTypeClassifier.classify(
        questionText: '计算 3/4 × 8/9。',
        subject: '数学',
      ).withParentCorrection(
        ExerciseQuestionType.calculation,
        questionText: '计算 3/4 × 8/9。',
      );
      expect(corrected.locked, isTrue);
      expect(corrected.formAnchor.text, contains('分数乘法'));
      expect(
          corrected.formAnchor.source, ExerciseAnchorSource.parentCorrection);
    });
  });

  group('P8 数值验算门', () {
    test('答案正确通过，答案错误/结果不唯一被拦截', () {
      expect(
        ExerciseHardValidator.numericAnswerViolation(
          question: '35÷15/7=（ ）',
          options: const <String>[
            'A. 49/3',
            'B. 49/30',
            'C. 49/31',
            'D. 49/32'
          ],
          answer: 'A',
        ),
        isNull,
      );
      expect(
        ExerciseHardValidator.numericAnswerViolation(
          question: '35÷15/7=（ ）',
          options: const <String>['A. 1/3', 'B. 49/30', 'C. 49/31', 'D. 49/32'],
          answer: 'A',
        ),
        contains('程序验算答案错误'),
      );
      expect(
        ExerciseHardValidator.numericAnswerViolation(
          question: '35÷15/7=（ ）',
          options: const <String>['A. 49/3', 'B. 49/3', 'C. 49/31', 'D. 49/32'],
          answer: 'A',
        ),
        contains('程序验算答案不唯一'),
      );
    });
  });

  group('P2 plan 校验', () {
    Map<String, dynamic> validPlan() => <String, dynamic>{
          'anchor': '分数运算',
          'items': <dynamic>[
            <String, dynamic>{
              'difficulty': '简单',
              'variation': '只换数字',
              'difficultyBasis': '保持同级',
              'answerForm': '最简分数',
              'distractorMisconceptions': <String>['直接相加', '漏约分', '倒数写反'],
            },
          ],
        };

    test('缺少 plan 或干扰项误解来源判失败', () {
      expect(
        ExerciseHardValidator.planViolation(plan: null, requiredItems: 1),
        contains('缺少生成计划'),
      );
      final plan = validPlan();
      (plan['items'] as dynamic)[0]
          ['distractorMisconceptions'] = const <String>[];
      expect(
        ExerciseHardValidator.planViolation(
            plan: plan, requiredItems: 1, minDistractorSources: 3),
        contains('缺少干扰项误解来源'),
      );
    });

    test('合法 plan 通过', () {
      expect(
        ExerciseHardValidator.planViolation(
          plan: validPlan(),
          requiredItems: 1,
          minDistractorSources: 3,
        ),
        isNull,
      );
    });

    test('P2 要求每个干扰项都有误解来源（至少 3 条）', () {
      final plan = validPlan();
      (plan['items'] as dynamic)[0]
          ['distractorMisconceptions'] = const <String>['直接相加', '漏约分'];
      expect(
        ExerciseHardValidator.planViolation(
          plan: plan,
          requiredItems: 1,
          minDistractorSources: 3,
        ),
        contains('干扰项误解来源不足'),
      );
    });

    test('P8 分析提示词保留 steps 2-6 步与输出型豁免', () {
      final prompt = AiAnalysisService.defaultAnalysisSystemPromptForTest;
      expect(prompt, contains('steps 一般 2-6 步'));
      expect(prompt, contains('口算/默写/拼写/填空可豁免步数要求'));
    });
  });
}
