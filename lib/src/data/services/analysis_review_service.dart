import 'dart:async';
import 'dart:collection';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';

/// K8：解析复核统计（按当前题目状态统计，不改写题目内容）。
class AnalysisReviewStats {
  const AnalysisReviewStats({
    required this.total,
    required this.autoTriggered,
    required this.repaired,
    required this.needsReview,
    required this.manualApplied,
  });

  final int total;
  final int autoTriggered;
  final int repaired;
  final int needsReview;
  final int manualApplied;
}

/// K8：后台解析复核服务。
///
/// - 同一时间只复核一道题，按入队顺序执行，不阻塞保存/首页/错题本；
/// - 自动复核每题最多一次（autoReviewAttempted 随解析持久化）；
/// - 只有明确修复且本地复检通过的版本才替换当前解析；
/// - 复核失败/无法确认时保留原解析内容并标记人工复核；
/// - 复核产生的版本可像其他版本一样回滚。
class AnalysisReviewService {
  AnalysisReviewService({
    required this.questions,
    required this.ai,
    required this.versions,
    this.onChanged,
  });

  final QuestionRepository questions;
  final AiAnalysisService ai;
  final AnalysisVersionService versions;
  final void Function()? onChanged;

  static const String sourceAutoReview = 'ai_review';
  static const String sourceManualReview = 'manual_review';

  final Queue<String> _pending = Queue<String>();
  final Set<String> _queued = <String>{};
  bool _draining = false;

  AnalysisResult? _parse(QuestionRecord record) {
    return record.analysisResult;
  }

  bool _needsAutoReview(AnalysisResult result) {
    if (result.autoReviewAttempted) return false;
    return result.consistencyStatus == AnalysisConsistencyStatus.reviewing ||
        result.consistencyStatus == AnalysisConsistencyStatus.needsReview ||
        result.visualAssumptionStatus == VisualAssumptionStatus.needsReview;
  }

  /// 保存后调用：只对带错误证据且从未自动复核过的题入队。
  void enqueueAutomatic(QuestionRecord record) {
    final result = _parse(record);
    if (result == null || !_needsAutoReview(result)) return;
    if (_queued.contains(record.id)) return;
    _queued.add(record.id);
    _pending.add(record.id);
    unawaited(_drain());
  }

  void enqueueAutomaticAll(Iterable<QuestionRecord> records) {
    for (final record in records) {
      enqueueAutomatic(record);
    }
  }

  /// 把题目标记为“已尝试自动复核/复核中”，保证每题自动复核最多一次。
  Future<QuestionRecord?> _markAttempted(String questionId) async {
    final record = await questions.getById(questionId);
    if (record == null) return null;
    final result = _parse(record);
    if (result == null) return null;
    if (!_needsAutoReview(result)) return null;
    final updated = result.copyWith(
      consistencyStatus: AnalysisConsistencyStatus.reviewing,
      consistencyNote: result.consistencyNote.isNotEmpty
          ? result.consistencyNote
          : '解析复核中，当前解析仍可使用。',
      autoReviewAttempted: true,
    );
    await questions.update(
      record.copyWith(analysisResult: updated),
    );
    return record.copyWith(analysisResult: updated);
  }

  Future<void> _drain() async {
    if (_draining) return;
    _draining = true;
    try {
      while (_pending.isNotEmpty) {
        final id = _pending.removeFirst();
        _queued.remove(id);
        try {
          final marked = await _markAttempted(id);
          if (marked != null) {
            await _reviewInternal(marked, manual: false);
          }
        } catch (_) {
          // 后台任务失败不影响队列继续；失败状态在 _reviewInternal 内落库。
        }
      }
    } finally {
      _draining = false;
    }
  }

  Future<QuestionRecord?> _reviewInternal(
    QuestionRecord record, {
    required bool manual,
  }) async {
    AnalysisResult verified;
    try {
      verified = await ai.verifySavedAnalysisForReview(record);
    } catch (error) {
      final current = _parse(record);
      if (current != null) {
        final failed = current.copyWith(
          consistencyStatus: AnalysisConsistencyStatus.needsReview,
          consistencyNote: '复核失败，已保留原解析，请人工核对：$error',
          autoReviewAttempted: manual ? current.autoReviewAttempted : true,
        );
        await questions.update(
          record.copyWith(analysisResult: failed),
        );
        onChanged?.call();
      }
      if (manual) rethrow;
      return null;
    }

    final repaired =
        verified.consistencyStatus == AnalysisConsistencyStatus.repaired;
    if (repaired) {
      await versions.saveVersion(
        questionId: record.id,
        resultJson: verified.toJson(),
        model: 'consistency-verifier',
        promptVersion: 'k8',
        source: manual ? sourceManualReview : sourceAutoReview,
        applyToQuestion: true,
      );
    } else {
      // 一致/无法确认/仍需人工：不改写解析内容，只更新复核状态与说明。
      final updated = verified.copyWith(
        autoReviewAttempted: manual
            ? verified.autoReviewAttempted
            : true,
      );
      await questions.update(
        record.copyWith(analysisResult: updated),
      );
    }
    onChanged?.call();
    return questions.getById(record.id);
  }

  /// 手动重新复核（只允许从详情页触发，不消耗自动复核次数）。
  Future<QuestionRecord?> reviewNow(String questionId) async {
    final record = await questions.getById(questionId);
    if (record == null) return null;
    return _reviewInternal(record, manual: true);
  }

  Future<AnalysisReviewStats> stats() async {
    final records = await questions.listAll();
    var autoTriggered = 0;
    var repaired = 0;
    var needsReview = 0;
    var manualApplied = 0;
    for (final record in records) {
      final result = _parse(record);
      if (result != null) {
        if (result.autoReviewAttempted) autoTriggered++;
        if (result.consistencyStatus == AnalysisConsistencyStatus.repaired) {
          repaired++;
        }
        if (result.consistencyStatus ==
            AnalysisConsistencyStatus.needsReview) {
          needsReview++;
        }
      }
      try {
        final rows = await versions.versionsOf(record.id);
        if (rows.any((row) => row.source == sourceManualReview)) {
          manualApplied++;
        }
      } catch (_) {
        // 统计读取失败不影响主流程。
      }
    }
    return AnalysisReviewStats(
      total: records.length,
      autoTriggered: autoTriggered,
      repaired: repaired,
      needsReview: needsReview,
      manualApplied: manualApplied,
    );
  }
}
