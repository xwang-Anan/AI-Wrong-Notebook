import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_review_service.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

class _FakeAiService extends AiAnalysisService {
  _FakeAiService({this.result, this.error})
      : super(settingsRepository: InMemorySettingsRepository());

  AnalysisResult? result;
  Object? error;
  int calls = 0;

  @override
  Future<AnalysisResult> verifySavedAnalysisForReview(
    QuestionRecord question,
  ) async {
    calls++;
    if (error != null) throw error!;
    return result!;
  }
}

AnalysisResult _analysis({
  AnalysisConsistencyStatus status = AnalysisConsistencyStatus.needsReview,
  String finalAnswer = '5',
  bool autoReviewAttempted = false,
}) {
  return AnalysisResult(
    finalAnswer: finalAnswer,
    steps: const <String>['计算步骤'],
    aiTags: const <String>[],
    knowledgePoints: const <String>[],
    mistakeReason: '计算错误',
    studyAdvice: '检查计算。',
    consistencyStatus: status,
    consistencyNote: '答案与步骤可能不一致',
    autoReviewAttempted: autoReviewAttempted,
  );
}

QuestionRecord _question(AnalysisResult analysis) {
  final draft = QuestionRecord.draft(
    id: 'q-review',
    imagePath: '',
    subject: Subject.math,
    recognizedText: '1+4=?',
  );
  return draft.copyWith(analysisResult: analysis);
}

void main() {
  late AppDatabase db;
  late DriftQuestionRepository repo;
  late AnalysisVersionService versions;

  setUp(() async {
    db = AppDatabase.memory();
    repo = DriftQuestionRepository(db);
    versions = AnalysisVersionService(db);
  });

  tearDown(() async {
    await db.close();
  });

  Future<void> waitFor(
    Future<bool> Function() condition,
  ) async {
    for (var i = 0; i < 200; i++) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
  }

  test('自动复核最多一次，修复版本自动应用', () async {
    final record = _question(_analysis());
    await repo.saveDraft(record);
    final ai = _FakeAiService(
      result: _analysis(
        status: AnalysisConsistencyStatus.repaired,
        finalAnswer: '5',
      ).copyWith(consistencyStatus: AnalysisConsistencyStatus.repaired),
    );
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    await waitFor(() async {
      final current = await repo.getById(record.id);
      return current?.analysisResult?.consistencyStatus ==
          AnalysisConsistencyStatus.repaired;
    });
    expect(ai.calls, 1);
    final rows = await versions.versionsOf(record.id);
    expect(rows.first.source, AnalysisReviewService.sourceAutoReview);

    // 旧的记录对象再次入队也不得重复自动复核。
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ai.calls, 1);
  });

  test('复核失败保留原解析并标记人工复核', () async {
    final record = _question(_analysis(finalAnswer: '5'));
    await repo.saveDraft(record);
    final ai = _FakeAiService(error: Exception('timeout'));
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    await waitFor(() async {
      final current = await repo.getById(record.id);
      final analysis = current?.analysisResult;
      return analysis != null &&
          analysis.autoReviewAttempted &&
          analysis.consistencyNote.contains('复核失败');
    });
    final current = await repo.getById(record.id);
    expect(current!.analysisResult!.finalAnswer, '5');
    expect(current.analysisResult!.consistencyNote, contains('复核失败'));
    expect((await versions.versionsOf(record.id)), isEmpty);
  });

  test('手动复核不占用自动复核次数并写入手动版本', () async {
    final record = _question(
      _analysis(
        status: AnalysisConsistencyStatus.reviewing,
        autoReviewAttempted: true,
      ),
    );
    await repo.saveDraft(record);
    final ai = _FakeAiService(
      result: _analysis(
        status: AnalysisConsistencyStatus.repaired,
        autoReviewAttempted: true,
      ),
    );
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    final updated = await service.reviewNow(record.id);
    expect(updated!.analysisResult!.consistencyStatus,
        AnalysisConsistencyStatus.repaired);
    final rows = await versions.versionsOf(record.id);
    expect(rows.first.source, AnalysisReviewService.sourceManualReview);
  });

  test('Q5 错因证据校验失败会触发自动复核（即使答案状态一致）', () async {
    final analysis =
        _analysis(status: AnalysisConsistencyStatus.consistent).copyWith(
      mistakeReasonDetail: const MistakeReason(
        category: '计算失误',
        detail: '把 1+4 的结果写成了 6',
        evidence: MistakeReasonEvidence.studentWork,
        confidence: MistakeReasonConfidence.high,
        divergencePoint: '1+4=6',
      ),
    );
    final record = _question(analysis);
    await repo.saveDraft(record);
    final ai = _FakeAiService(
      result: _analysis(
        status: AnalysisConsistencyStatus.repaired,
        autoReviewAttempted: true,
      ),
    );
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    await waitFor(() async {
      final current = await repo.getById(record.id);
      return current?.analysisResult?.autoReviewAttempted == true;
    });
    expect(ai.calls, 1);
  });

  test('Q5 错因证据合法且答案一致时不重复自动复核', () async {
    final analysis =
        _analysis(status: AnalysisConsistencyStatus.consistent).copyWith(
      mistakeReasonDetail: const MistakeReason(
        category: '计算失误',
        detail: '把 1+4 的结果写成了 6',
        evidence: MistakeReasonEvidence.answerOnly,
        confidence: MistakeReasonConfidence.medium,
        divergencePoint: '1+4=6',
      ),
    );
    final record = _question(analysis);
    await repo.saveDraft(record);
    final ai = _FakeAiService(result: analysis);
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    service.enqueueAutomaticAll(<QuestionRecord>[record]);
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(ai.calls, 0);
  });

  test('Q5 resumePending 恢复停在 reviewing 的复核', () async {
    final record = _question(
      _analysis(
        status: AnalysisConsistencyStatus.reviewing,
        autoReviewAttempted: true,
      ),
    );
    await repo.saveDraft(record);
    final ai = _FakeAiService(
      result: _analysis(
        status: AnalysisConsistencyStatus.repaired,
        autoReviewAttempted: true,
      ),
    );
    final service = AnalysisReviewService(
      questions: repo,
      ai: ai,
      versions: versions,
    );
    await service.resumePending();
    await waitFor(() async {
      final current = await repo.getById(record.id);
      return current?.analysisResult?.consistencyStatus ==
          AnalysisConsistencyStatus.repaired;
    });
    expect(ai.calls, 1);
  });
}
