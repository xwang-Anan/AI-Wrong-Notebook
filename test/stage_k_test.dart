import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_local_checker.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';

AnalysisResult _analysis({
  List<String> steps = const <String>['24×15=360', '因此答案是360'],
  String finalAnswer = '360',
}) {
  return AnalysisResult(
    finalAnswer: finalAnswer,
    steps: steps,
    aiTags: const <String>[],
    knowledgePoints: const <String>[],
    mistakeReason: '',
    studyAdvice: '',
  );
}

void main() {
  group('K1 提取', () {
    test('提示词分三部分且不再忽略手写', () {
      final service = AiAnalysisService(
        settingsRepository: InMemorySettingsRepository(),
      );
      final prompt = service.buildExtractionPromptForTest(
        subjectName: '数学',
        textHint: '',
      );
      expect(prompt, contains('印刷题干'));
      expect(prompt, contains('学生手写'));
      expect(prompt, contains('教师红笔批改'));
      expect(prompt, isNot(contains('忽略手写')));
    });

    test('三部分字段解析并兼容缺失字段', () {
      final result = AiQuestionExtractionResult.fromJson(
        <String, dynamic>{
          'extractedQuestionText': '计算 1+4=?',
          'normalizedQuestionText': '计算 1+4=?',
          'printedQuestionText': '计算 1+4=?',
          'studentHandwriting': '5 [不清]',
          'teacherMarks': '红笔圈出 5',
        },
      );
      expect(result.printedQuestionText, '计算 1+4=?');
      expect(result.studentHandwriting, '5 [不清]');
      expect(result.teacherMarks, '红笔圈出 5');
      final empty = AiQuestionExtractionResult.fromJson(
        <String, dynamic>{
          'extractedQuestionText': '仅印刷题',
          'normalizedQuestionText': '仅印刷题',
        },
      );
      expect(empty.studentHandwriting, isEmpty);
      expect(empty.teacherMarks, isEmpty);
    });
  });

  group('K2/K4 错因模型与门槛', () {
    test('旧字符串兼容为 inferred/low', () {
      final reason = MistakeReason.tryParse('把 24×15 的进位算错了');
      expect(reason!.detail, '把 24×15 的进位算错了');
      expect(reason.evidence, MistakeReasonEvidence.inferred);
      expect(reason.confidence, MistakeReasonConfidence.low);
    });

    test('新对象解析与序列化', () {
      final reason = MistakeReason.tryParse(<String, dynamic>{
        'category': '计算失误',
        'detail': '把 24×15 的进位写成 12',
        'evidence': 'student_work',
        'divergencePoint': '第 1 步',
        'confidence': 'high',
      });
      expect(reason!.category, '计算失误');
      expect(reason.evidence, MistakeReasonEvidence.studentWork);
      expect(reason.divergencePoint, '第 1 步');
      expect(reason.toJson()['evidence'], 'student_work');
    });

    test('新增五词合法且默认联动正确', () {
      for (final category in <String>['字形', '拼音', '拼写', '作图', '单位']) {
        final result = MistakeReasonValidator.validate(
          MistakeReason(
            category: category,
            detail: '把题目中的 24×15 这一步处理错',
            evidence: MistakeReasonEvidence.answerOnly,
            confidence: MistakeReasonConfidence.medium,
          ),
          questionText: '计算 24×15 的结果',
        );
        expect(result.isValid, isTrue, reason: category);
      }
      expect(MistakeReason.defaultMistakeRelated('单位'), isFalse);
      expect(MistakeReason.defaultMistakeRelated('计算失误'), isFalse);
      expect(MistakeReason.defaultMistakeRelated('审题漏看'), isFalse);
      expect(MistakeReason.defaultMistakeRelated('字形'), isTrue);
      expect(MistakeReason.defaultMistakeRelated('作图'), isTrue);
    });

    test('非法类别、空话与证据绑定自动降级', () {
      final badCategory = MistakeReasonValidator.validate(
        const MistakeReason(
          category: '粗心',
          detail: '把题目中的 24×15 算错了',
          evidence: MistakeReasonEvidence.inferred,
          confidence: MistakeReasonConfidence.high,
        ),
        questionText: '计算 24×15',
      );
      expect(badCategory.violations, isNotEmpty);
      expect(badCategory.reason.evidence, MistakeReasonEvidence.inferred);
      expect(badCategory.reason.confidence, MistakeReasonConfidence.low);

      final emptyWord = MistakeReasonValidator.validate(
        const MistakeReason(
          category: '计算失误',
          detail: '粗心',
          evidence: MistakeReasonEvidence.answerOnly,
          confidence: MistakeReasonConfidence.medium,
        ),
        questionText: '计算 24×15',
      );
      expect(emptyWord.violations, contains('错因 detail 只是空话'));

      final answerOnlyHigh = MistakeReasonValidator.validate(
        const MistakeReason(
          category: '计算失误',
          detail: '把 24×15 的进位写到下一行',
          evidence: MistakeReasonEvidence.answerOnly,
          confidence: MistakeReasonConfidence.high,
        ),
        questionText: '计算 24×15',
      );
      expect(answerOnlyHigh.reason.confidence, MistakeReasonConfidence.medium);

      final workWithoutQuote = MistakeReasonValidator.validate(
        const MistakeReason(
          category: '计算失误',
          detail: '把 24×15 的进位写到下一行',
          evidence: MistakeReasonEvidence.studentWork,
          confidence: MistakeReasonConfidence.high,
        ),
        questionText: '计算 24×15',
        studentHandwriting: '24×15=300',
      );
      expect(workWithoutQuote.reason.evidence, MistakeReasonEvidence.answerOnly);
    });

    test('K5 模型推翻默认值需要理由', () {
      final noReason = MistakeReasonValidator.resolveMistakeRelated(
        true,
        reason: const MistakeReason(
          category: '计算失误',
          detail: '把 24×15 的进位写错',
        ),
      );
      expect(noReason, isFalse);
      final withReason = MistakeReasonValidator.resolveMistakeRelated(
        true,
        reason: const MistakeReason(
          category: '单位',
          detail: '不理解单位换算的概念，把 5kg 写成 5g',
        ),
      );
      expect(withReason, isTrue);
    });
  });

  group('K7 本地步骤检查', () {
    test('正常样本不误报', () {
      final result = AnalysisLocalChecker.check(
        _analysis(),
        questionText: '计算 24×15 的结果',
      );
      expect(result.issues, isEmpty);
      expect(result.warnings, isEmpty);
    });

    test('空步骤、长题单步与末步结论可疑', () {
      expect(
        AnalysisLocalChecker.check(
          _analysis(steps: const <String>[]),
          questionText: '计算 24×15',
        ).issues,
        contains('steps 为空'),
      );
      expect(
        AnalysisLocalChecker.check(
          _analysis(steps: const <String>['因此答案是360']),
          questionText:
              '这是一道很长的题目描述，用来检查长题只有一步解析时是否会被标记为可疑，'
              '题目内容需要足够长才能触发长题单步检查规则。',
        ).issues,
        contains('长题只有一步，解析可能不完整'),
      );
      expect(
        AnalysisLocalChecker.check(
          _analysis(steps: const <String>['24×15=360', '结果是 999']),
          questionText: '计算 24×15',
        ).issues,
        contains('末步未能提取到与 finalAnswer 一致的结论'),
      );
    });

    test('重复步骤去重、步数过多与等式验算', () {
      final duplicate = AnalysisLocalChecker.check(
        _analysis(steps: const <String>[
          '24×15=360',
          '24 × 15 = 360',
          '因此答案是360',
        ]),
        questionText: '计算 24×15',
      );
      expect(duplicate.analysis.steps.length, 2);
      expect(duplicate.warnings, contains('重复步骤已自动去重'));

      final tooMany = AnalysisLocalChecker.check(
        _analysis(steps: <String>[
          for (var i = 1; i <= 11; i++) '$i+1=${i + 1}',
          '因此答案是360',
        ]),
        questionText: '计算 24×15',
      );
      expect(tooMany.warnings, contains('步骤数量超过10步或单步超过200字，请核对'));

      final wrongEquation = AnalysisLocalChecker.check(
        _analysis(steps: const <String>['24×15=361', '因此答案是361']),
        questionText: '计算 24×15',
      );
      expect(wrongEquation.issues, contains('步骤等式验算不一致：24×15=361'));
    });

    test('量纲题答案缺少单位提示', () {
      final result = AnalysisLocalChecker.check(
        _analysis(steps: const <String>['因此答案是5'], finalAnswer: '5'),
        questionText: '小明重 5kg，再增加 2kg 后重多少？',
      );
      expect(result.warnings, contains('量纲题答案疑似缺少单位'));
    });
  });
}
