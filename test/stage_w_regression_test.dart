import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_token_budget.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';

void main() {
  group('W1 Kimi reasoning_effort 档位表', () {
    test('识图/分类 none，分析/判题/追问/其他 low，出题 high', () {
      expect(kimiReasoningEffortFor(AiBudgetTask.vision), 'none');
      expect(kimiReasoningEffortFor(AiBudgetTask.classification), 'none');
      expect(kimiReasoningEffortFor(AiBudgetTask.analysis), 'low');
      expect(kimiReasoningEffortFor(AiBudgetTask.generation), 'high');
      expect(kimiReasoningEffortFor(AiBudgetTask.other), 'low');
      expect(
          kimiReasoningEffortFor(AiBudgetTask.other,
              usageTask: AiUsageTask.judge),
          'low');
      expect(
          kimiReasoningEffortFor(AiBudgetTask.other,
              usageTask: AiUsageTask.followUp),
          'low');
      expect(
          kimiReasoningEffortFor(AiBudgetTask.other,
              usageTask: AiUsageTask.generation),
          'high');
    });
  });

  group('W10 一致性检查只比最后一步', () {
    AnalysisResult page(String answer) => AnalysisResult(
          finalAnswer: answer,
          finalAnswerDerivation: '465-446=19',
          steps: const <String>[
            '总和 (1+30)×30÷2=465',
            '465-446=19',
            '所以被撕掉的是第9页和第10页',
          ],
          aiTags: const <String>['应用题'],
          knowledgePoints: const <String>['页码'],
          mistakeReason: '推测',
          studyAdvice: '核对',
        );
    test('9/10 一致通过，中间量 465/19 不误报', () {
      final s = AiAnalysisService.fake();
      expect(s.detectConsistencyIssueForTest(page('第9页和第10页')), isFalse);
    });
    test('19/20 错误仍抓到', () {
      final s = AiAnalysisService.fake();
      expect(s.detectConsistencyIssueForTest(page('第19页和第20页')), isTrue);
    });
  });
}
