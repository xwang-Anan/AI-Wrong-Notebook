import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';

MistakeReason _reason({
  String category = '计算失误',
  String detail = '把 24×15 的进位写错',
  MistakeReasonEvidence evidence = MistakeReasonEvidence.studentWork,
  MistakeReasonConfidence confidence = MistakeReasonConfidence.high,
  String divergencePoint = '24×15=300',
}) {
  return MistakeReason(
    category: category,
    detail: detail,
    evidence: evidence,
    confidence: confidence,
    divergencePoint: divergencePoint,
  );
}

void main() {
  test('Q1 无手写时 student_work 即使复述题干也算伪证据并降级', () {
    final result = MistakeReasonValidator.validate(
      _reason(),
      questionText: '计算 24×15 的进位。',
    );
    expect(result.reason.evidence, isNot(MistakeReasonEvidence.studentWork));
    expect(result.reason.evidence, MistakeReasonEvidence.inferred);
    expect(result.reason.confidence, MistakeReasonConfidence.low);
    expect(result.violations.any((v) => v.contains('手写')), isTrue);
  });

  test('Q1 有手写原文引用时 student_work 保持', () {
    final result = MistakeReasonValidator.validate(
      _reason(
        detail: '把 24×15 的 300 写成了 30',
        divergencePoint: '24×15=300',
      ),
      questionText: '计算 24×15 的进位。',
      studentHandwriting: '24×15=300',
    );
    expect(result.reason.evidence, MistakeReasonEvidence.studentWork);
    expect(result.reason.confidence, MistakeReasonConfidence.high);
    expect(result.violations, isEmpty);
  });

  test('Q1 无手写时 answer_only 保留但置信度最高为 medium', () {
    final result = MistakeReasonValidator.validate(
      _reason(
        evidence: MistakeReasonEvidence.answerOnly,
        confidence: MistakeReasonConfidence.medium,
      ),
      questionText: '计算 24×15 的进位。',
    );
    expect(result.reason.evidence, MistakeReasonEvidence.answerOnly);
    expect(result.reason.confidence, MistakeReasonConfidence.medium);
    expect(result.violations, isEmpty);
  });

  test('K5 错字记录要求对应错词在同一 detail 中体现', () {
    final ok = MistakeReasonValidator.validate(
      _reason(
        category: '字形',
        detail: '把“己”写成了“已”',
        evidence: MistakeReasonEvidence.answerOnly,
        confidence: MistakeReasonConfidence.medium,
        divergencePoint: '己→已',
      ),
      wrongWordTexts: const <String>['已'],
    );
    expect(ok.violations, isEmpty);

    final bad = MistakeReasonValidator.validate(
      _reason(
        category: '字形',
        detail: '把“己”写成了“巳”',
        evidence: MistakeReasonEvidence.answerOnly,
        confidence: MistakeReasonConfidence.medium,
        divergencePoint: '己→巳',
      ),
      wrongWordTexts: const <String>['已'],
    );
    expect(bad.violations.any((v) => v.contains('错字记录')), isTrue);
    expect(bad.reason.evidence, MistakeReasonEvidence.inferred);
  });

  test('Q2 修改错因会清掉旧结构，显式清空也可清除', () {
    final original = AnalysisResult(
      finalAnswer: 'x=2',
      steps: const <String>['移项'],
      aiTags: const <String>[],
      knowledgePoints: const <String>[],
      mistakeReason: '旧错因',
      mistakeReasonDetail: _reason(),
      studyAdvice: '注意符号',
    );
    final changed = original.copyWith(mistakeReason: '新错因');
    expect(changed.mistakeReasonDetail, isNull);
    expect(changed.mistakeReason, '新错因');
    expect(original.copyWith(studyAdvice: 'x').mistakeReasonDetail, isNotNull);
    expect(
        original.copyWith(clearMistakeReasonDetail: true).mistakeReasonDetail,
        isNull);
    final json = changed.toJson();
    expect(json['mistakeReason'], '新错因');
    expect(json.containsKey('mistakeReasonDetail'), isFalse);
  });

  test('Q4 统计分布：非法类别和非法类别警告不计入未分类', () {
    expect(
      MistakeReason.categoryForDistribution(_reason()),
      '计算失误',
    );
    final legacy = MistakeReason.tryParse('把进位写错了')!;
    expect(
      MistakeReason.categoryForDistribution(legacy),
      MistakeReason.uncategorized,
    );
    final illegal = _reason(
      category: '粗心',
      evidence: MistakeReasonEvidence.inferred,
      confidence: MistakeReasonConfidence.low,
    );
    expect(MistakeReason.categoryForDistribution(illegal), isNull);
    final cleared = _reason(
      category: '',
      evidence: MistakeReasonEvidence.inferred,
      confidence: MistakeReasonConfidence.low,
    );
    expect(
      MistakeReason.categoryForDistribution(
        cleared,
        localCheckWarnings: const <String>['错因类别：非法类别'],
      ),
      isNull,
    );
    expect(
      MistakeReason.categoryForDistribution(cleared),
      MistakeReason.uncategorized,
    );
  });

  test('Q4 K5 类别名称对不上按默认表，不一律判为错因关联', () {
    expect(
      MistakeReasonValidator.resolveMistakeRelated(true, reason: null),
      isFalse,
    );
    expect(
      MistakeReasonValidator.resolveMistakeRelated(
        true,
        reason: const MistakeReason(
          category: '单位',
          detail: '把 5kg 写成 5g',
          divergencePoint: '5kg=5g',
        ),
      ),
      isFalse,
    );
    expect(
      MistakeReasonValidator.resolveMistakeRelated(
        true,
        reason: const MistakeReason(
          category: '计算失误',
          detail: '不认真看错进位，把十位 2 当成 3',
          divergencePoint: '十位 2 写成 3',
        ),
      ),
      isFalse,
    );
    expect(
      MistakeReasonValidator.resolveMistakeRelated(
        true,
        reason: const MistakeReason(
          category: '计算失误',
          detail: '没有掌握进位规则，十位 2 当成 3，是概念不懂',
          divergencePoint: '十位 2 写成 3',
        ),
      ),
      isTrue,
    );
  });

  test('Q6 规范化题目文本不混入学生手写和教师批改', () {
    final service = AiAnalysisService(
      settingsRepository: InMemorySettingsRepository(),
    );
    final raw = jsonEncode(<String, Object?>{
      'subject': '语文',
      'extractedQuestionText': '看拼音写词语：把己写成已',
      'normalizedQuestionText': '看拼音写词语：把己写成已',
      'printedQuestionText': '',
      'studentHandwriting': '把己写成已',
      'teacherMarks': '红笔批改',
    });
    final result = service.parseExtractionResultForTest(raw);
    expect(result.normalizedQuestionText, '看拼音写词语：');
    expect(result.normalizedQuestionText, isNot(contains('把己写成已')));
    expect(result.normalizedQuestionText, isNot(contains('红笔批改')));
    expect(result.studentHandwriting, '把己写成已');
    expect(result.teacherMarks, '红笔批改');
  });

  test('Q6 有印刷题干时规范化文本优先印刷题干', () {
    final service = AiAnalysisService(
      settingsRepository: InMemorySettingsRepository(),
    );
    final raw = jsonEncode(<String, Object?>{
      'subject': '语文',
      'extractedQuestionText': '看拼音写词语：把己写成已',
      'normalizedQuestionText': '看拼音写词语：把己写成已',
      'printedQuestionText': '看拼音写词语：____',
      'studentHandwriting': '把己写成已',
      'teacherMarks': '',
    });
    final result = service.parseExtractionResultForTest(raw);
    expect(result.normalizedQuestionText, '看拼音写词语：____');
  });

  test('Q6 提取提示词禁止将手写/批改混入规范化题干', () {
    final service = AiAnalysisService(
      settingsRepository: InMemorySettingsRepository(),
    );
    final prompt = service.buildExtractionPromptForTest(
      subjectName: '语文',
      textHint: '',
    );
    expect(prompt, contains('三部分分开，不要把学生手写混入印刷题干'));
  });
}
