import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_review_service.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/ai_usage_recorder.dart';

class _RecordingUsageRecorder implements AiUsageRecorder {
  final List<AiUsageRecord> records = <AiUsageRecord>[];

  @override
  Future<void> record(AiUsageRecord record) async {
    records.add(record);
  }
}

class _RepairFakeAiService extends AiAnalysisService {
  _RepairFakeAiService(this.result)
      : super(settingsRepository: InMemorySettingsRepository());

  final AnalysisResult result;
  int calls = 0;

  @override
  Future<AnalysisResult> verifySavedAnalysisForReview(
    QuestionRecord question,
  ) async {
    calls++;
    return result;
  }
}

AnalysisResult _baseAnalysis({
  required String finalAnswer,
  required String finalAnswerDerivation,
  required List<String> steps,
}) {
  return AnalysisResult(
    finalAnswer: finalAnswer,
    finalAnswerDerivation: finalAnswerDerivation,
    steps: steps,
    aiTags: const <String>['应用题'],
    knowledgePoints: const <String>['页码问题'],
    mistakeReason: '答案栏与步骤结论不一致',
    studyAdvice: '先核对最后一步，再填写答案栏。',
  );
}

void main() {
  test('V7 解析提示词先输出步骤再输出答案，JSON 字段示例同步排序', () {
    final prompt = AiAnalysisService.defaultAnalysisSystemPromptForTest;
    expect(prompt, contains('先输出 steps'));
    expect(prompt, contains('不得填写中间量'));

    final exampleStart = prompt.indexOf('"subject": "自动判断的科目名称"');
    expect(exampleStart, greaterThanOrEqualTo(0));
    final example = prompt.substring(exampleStart);
    expect(example, contains('"steps"'));
    expect(example, contains('"finalAnswer"'));
    expect(
      example.indexOf('"steps"'),
      lessThan(example.indexOf('"finalAnswer"')),
    );
    expect(
      example.indexOf('"finalAnswer"'),
      lessThan(example.indexOf('"finalAnswerDerivation"')),
    );

    final service = AiAnalysisService.fake();
    final userPrompt = service.buildAnalysisPromptForTest(
      '一本书 30 页，撕掉一张后剩 446? 页，求撕掉的页码。',
      '数学',
    );
    expect(
      userPrompt.indexOf('steps'),
      lessThan(userPrompt.indexOf('finalAnswer')),
    );
    expect(userPrompt, contains('先写 steps 完整解题步骤，最后写 finalAnswer'));
  });

  test('V7 解析结果 JSON 字段顺序为 steps 在 finalAnswer 之前', () {
    final analysis = _baseAnalysis(
      finalAnswer: '9/10',
      finalAnswerDerivation: '最后一步得到 9 和 10。',
      steps: const <String>['撕掉一张的页码为 9 和 10。'],
    );

    final json = analysis.toJson();
    final keys = json.keys.toList();
    expect(keys.indexOf('steps'), greaterThanOrEqualTo(0));
    expect(keys.indexOf('finalAnswer'), greaterThan(keys.indexOf('steps')));
    expect(
      keys.indexOf('finalAnswerDerivation'),
      greaterThan(keys.indexOf('finalAnswer')),
    );
  });

  test('V7 页码题：答案栏 19/20 与步骤 9/10 不一致时修复为 9/10', () {
    final service = AiAnalysisService.fake();
    final analysis = _baseAnalysis(
      finalAnswer: '19/20页',
      finalAnswerDerivation: '撕掉一张后页数减少 2 页，所以写了 19/20 页。',
      steps: const <String>[
        '书原有 448 页，撕掉一张（两面）后剩 446 页。',
        '少了 2 页，说明这一张的页码是第 9 页和第 10 页。因此最终答案是 9/10。',
      ],
    );
    expect(service.detectConsistencyIssueForTest(analysis), isTrue);

    const verification = '''
{
  "isConsistent": false,
  "correctFinalAnswer": "9/10",
  "correctedFinalAnswerDerivation": "这一张正反两面为 9/10 页。",
  "correctedSteps": [
    "书原有 448 页，撕掉一张（两面）后剩 446 页。",
    "少了 2 页，说明这一张的页码是第 9 页和第 10 页。因此最终答案是 9/10。"
  ],
  "confidence": "high",
  "needsManualReview": false,
  "reason": "步骤最后结论是 9/10，答案栏错抄成 19/20 页。"
}
''';
    final repaired = service.applyConsistencyVerificationForTest(
      analysis,
      verification,
    );

    expect(repaired.finalAnswer, '9/10');
    expect(repaired.finalAnswer, isNot(contains('19/20')));
    expect(repaired.steps.last, contains('最终答案是 9/10'));
    expect(repaired.consistencyStatus, AnalysisConsistencyStatus.repaired);
    expect(repaired.wasVerifierUsed, isTrue);
  });

  test('V7 中间结果与最终答案同形时以最终要求修复答案栏', () {
    final service = AiAnalysisService.fake();
    final analysis = _baseAnalysis(
      finalAnswer: '40个',
      finalAnswerDerivation: '8×5=40，所以答案写 40。',
      steps: const <String>[
        '每组 8 个，5 组共 8×5=40 个。',
        '题目只取 3 组，所以 8×3=24 个，最终答案是 24 个。',
      ],
    );

    const verification = '''
{
  "isConsistent": false,
  "correctFinalAnswer": "24个",
  "correctedFinalAnswerDerivation": "最终要求 3 组，每组 8 个，8×3=24。",
  "correctedSteps": [
    "每组 8 个，5 组共 8×5=40 个。",
    "题目只取 3 组，所以 8×3=24 个，最终答案是 24 个。"
  ],
  "confidence": "high",
  "needsManualReview": false,
  "reason": "答案栏取了中间结果 40，但最后一步结论是 24。"
}
''';
    final repaired = service.applyConsistencyVerificationForTest(
      analysis,
      verification,
    );

    expect(repaired.finalAnswer, '24个');
    expect(repaired.finalAnswer, isNot('40个'));
    expect(repaired.consistencyStatus, AnalysisConsistencyStatus.repaired);
  });

  test('V7 检查后仍不一致时不改为已修复，保持人工复核', () {
    final service = AiAnalysisService.fake();
    final analysis = _baseAnalysis(
      finalAnswer: '19/20页',
      finalAnswerDerivation: '答案栏写了 19/20 页。',
      steps: const <String>[
        '撕掉一张后剩 446 页。',
        '这一张的页码是 9 和 10，最终答案是 9/10。',
      ],
    );

    const verification = '''
{
  "isConsistent": false,
  "correctFinalAnswer": "19/20页",
  "correctedFinalAnswerDerivation": "答案栏写 19/20 页。",
  "correctedSteps": [
    "撕掉一张后剩 446 页。",
    "这一张的页码是 9 和 10，最终答案是 9/10。"
  ],
  "confidence": "high",
  "needsManualReview": false,
  "reason": "仍按答案栏写 19/20 页。"
}
''';
    final reviewed = service.applyConsistencyVerificationForTest(
      analysis,
      verification,
    );

    expect(reviewed.finalAnswer, '19/20页');
    expect(reviewed.consistencyStatus, AnalysisConsistencyStatus.needsReview);
    expect(reviewed.wasVerifierUsed, isTrue);
    expect(reviewed.consistencyNote, contains('无法确认最终答案'));
  });

  test('V7 一致性复核提示词要求判断哪一方正确并只改错误方', () {
    final prompt = AiAnalysisService.consistencyVerifierSystemPromptForTest;
    expect(prompt, contains('哪一方正确'));
    expect(prompt, contains('只改正错误的一方'));
    expect(prompt, contains('correctFinalAnswer'));
    expect(prompt, contains('correctedSteps'));
    expect(prompt, contains('步骤最后一步'));
  });

  test('V7 自动复核修复后写入 ai_review 版本并保留 repaired 状态', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final repo = DriftQuestionRepository(db);
    final versions = AnalysisVersionService(db);
    final analysis = _baseAnalysis(
      finalAnswer: '19/20页',
      finalAnswerDerivation: '答案栏写了 19/20 页。',
      steps: const <String>[
        '书原有 448 页，撕掉一张后剩 446 页。',
        '少了 2 页，所以这一张的页码是 9 和 10，最终答案是 9/10。',
      ],
    ).copyWith(consistencyStatus: AnalysisConsistencyStatus.needsReview);
    final record = QuestionRecord.draft(
      id: 'q-v7-auto-review',
      imagePath: '',
      subject: Subject.math,
      recognizedText: '一本书 448 页，撕掉一张后剩 446 页，求撕掉的页码。',
    ).copyWith(analysisResult: analysis);
    await repo.saveDraft(record);
    final ai = _RepairFakeAiService(
      _baseAnalysis(
        finalAnswer: '9/10',
        finalAnswerDerivation: '这一张正反两面为 9/10 页。',
        steps: const <String>[
          '书原有 448 页，撕掉一张后剩 446 页。',
          '少了 2 页，所以这一张的页码是 9/10。',
        ],
      ).copyWith(
        consistencyStatus: AnalysisConsistencyStatus.repaired,
        wasVerifierUsed: true,
      ),
    );
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    for (var i = 0; i < 200; i++) {
      final current = await repo.getById(record.id);
      if (current?.analysisResult?.consistencyStatus ==
          AnalysisConsistencyStatus.repaired) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }

    expect(ai.calls, 1);
    final current = await repo.getById(record.id);
    expect(current!.analysisResult!.finalAnswer, '9/10');
    expect(current.analysisResult!.consistencyStatus,
        AnalysisConsistencyStatus.repaired);
    final rows = await versions.versionsOf(record.id);
    expect(rows, isNotEmpty);
    expect(rows.first.source, AnalysisReviewService.sourceAutoReview);
    final saved = jsonDecode(rows.first.resultJson) as Map<String, dynamic>;
    expect(saved['finalAnswer'], '9/10');
    expect(saved['consistencyStatus'], 'repaired');
  });

  test('V7 复核修复走实际请求时按 DeepSeek 最终答案预算并记录 usage', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final bodies = <String>[];
    server.listen((request) async {
      if (request.method == 'HEAD') {
        request.response.statusCode = HttpStatus.ok;
        await request.response.close();
        return;
      }
      final body = await utf8.decoder.bind(request).join();
      bodies.add(body);
      const verification = '''
{
  "isConsistent": false,
  "correctFinalAnswer": "9/10",
  "correctedFinalAnswerDerivation": "撕掉的一张为 9/10 页。",
  "correctedSteps": [
    "书原有 448 页，撕掉一张后剩 446 页。",
    "少了 2 页，所以这一张的页码是 9 和 10，最终答案是 9/10。"
  ],
  "confidence": "high",
  "needsManualReview": false,
  "reason": "答案栏与步骤最后结论不一致。"
}
''';
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(<String, dynamic>{
          'choices': <Map<String, dynamic>>[
            <String, dynamic>{
              'message': <String, dynamic>{
                'role': 'assistant',
                'content': verification,
              },
            },
          ],
          'usage': <String, dynamic>{
            'prompt_tokens': 100,
            'completion_tokens': 50,
            'total_tokens': 150,
          },
        }));
      await request.response.close();
    });

    final settings = InMemorySettingsRepository();
    await settings.saveAiProviderConfig(
      AiProviderConfig(
        id: 'deepseek',
        displayName: 'DeepSeek',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
      ),
    );
    final usage = _RecordingUsageRecorder();
    final service = AiAnalysisService(
      settingsRepository: settings,
      usageRecorder: usage,
    );
    final question = QuestionRecord.draft(
      id: 'q-v7-verify',
      imagePath: '',
      subject: Subject.math,
      recognizedText: '一本书 448 页，撕掉一张后剩 446 页，求撕掉的页码。',
    ).copyWith(
      analysisResult: _baseAnalysis(
        finalAnswer: '19/20页',
        finalAnswerDerivation: '答案栏写了 19/20 页。',
        steps: const <String>[
          '书原有 448 页，撕掉一张后剩 446 页。',
          '少了 2 页，所以这一张的页码是 9 和 10，最终答案是 9/10。',
        ],
      ),
    );

    final repaired = await service.verifySavedAnalysisForReview(question);

    expect(repaired.finalAnswer, '9/10');
    expect(repaired.consistencyStatus, AnalysisConsistencyStatus.repaired);
    expect(bodies, hasLength(1));
    final payload = jsonDecode(bodies.single) as Map<String, dynamic>;
    expect(payload['max_tokens'], 8192); // W6 复核预算下限
    expect(payload['thinking'], <String, dynamic>{'type': 'disabled'});
    expect(usage.records, hasLength(1));
    expect(usage.records.single.task, AiUsageTask.analysis);
    expect(usage.records.single.totalTokens, 150);
    expect(usage.records.single.model, 'deepseek-chat');
  });
}
