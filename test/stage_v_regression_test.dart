import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/core/app_page_titles.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';

void main() {
  test('V6/U11 generic/unknown 仍经过形态门', () {
    expect(
      ExerciseHardValidator.calculationFormViolation(
        sourceQuestion: '计算 5+3×2',
        generatedQuestion: '小明买苹果，每人分几个？',
        type: ExerciseQuestionType.unknown,
      ),
      allOf(contains('运算形态漂移'), contains('计算形态')),
    );
  });

  test('V6/U11 解析页与详情页标题来自同一常量', () {
    expect(AppPageTitles.questionDetail, '错题详情');
    expect(AppPageTitles.analysisResult, 'AI 解析结果');
    final detail = File(
      'lib/src/features/notebook/presentation/question_detail_screen.dart',
    ).readAsStringSync();
    final analysis = File(
      'lib/src/features/analysis/presentation/analysis_result_screen.dart',
    ).readAsStringSync();
    expect(detail.contains('AppPageTitles.questionDetail'), isTrue);
    expect(detail.contains("Text('错题详情')"), isFalse);
    expect(analysis.contains('AppPageTitles.analysisResult'), isTrue);
    expect(analysis.contains("Text('AI 解析结果')"), isFalse);
  });
}
