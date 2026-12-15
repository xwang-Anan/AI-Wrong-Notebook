import 'package:uuid/uuid.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/review_log.dart';
import 'package:smart_wrong_notebook/src/domain/repositories/review_log_repository.dart';

class ReviewController {
  ReviewController({
    required QuestionRepository repository,
    ReviewLogRepository? logRepository,
    MasteryService? masteryService,
  })  : _repository = repository,
        _logRepository = logRepository,
        _masteryService = masteryService;

  factory ReviewController.fake() => ReviewController(
        repository: InMemoryQuestionRepository(),
        logRepository: InMemoryReviewLogRepository(),
      );

  final QuestionRepository _repository;
  final ReviewLogRepository? _logRepository;
  final MasteryService? _masteryService;

  Future<QuestionRecord> markMastered(String id) async {
    final question = await _repository.getById(id);
    if (question == null) {
      throw ArgumentError('Question not found: $id');
    }
    final updated = question.copyWith(
      masteryLevel: MasteryLevel.mastered,
      reviewCount: question.reviewCount + 1,
    );
    await _repository.updateReviewState(
      id,
      masteryLevel: MasteryLevel.mastered,
      reviewCount: updated.reviewCount,
    );
    await _writeLog(id, 'mastered', MasteryLevel.mastered);
    await _recordAttempt(id, isCorrect: true);
    return updated;
  }

  Future<QuestionRecord> markReviewing(String id) async {
    final question = await _repository.getById(id);
    if (question == null) {
      throw ArgumentError('Question not found: $id');
    }
    final updated = question.copyWith(
      masteryLevel: MasteryLevel.reviewing,
      reviewCount: question.reviewCount + 1,
    );
    await _repository.updateReviewState(
      id,
      masteryLevel: MasteryLevel.reviewing,
      reviewCount: updated.reviewCount,
    );
    await _writeLog(id, 'reviewing', MasteryLevel.reviewing);
    await _recordAttempt(id, isCorrect: false);
    return updated;
  }

  /// 阶段 6.1：把复习判定同步写入统一 attempts 事件表（知识点掌握度随之重算）。
  Future<void> _recordAttempt(String questionId,
      {required bool isCorrect}) async {
    final service = _masteryService;
    if (service == null) return;
    try {
      await service.recordAttemptForQuestion(
        questionId: questionId,
        isCorrect: isCorrect,
        context: 'review',
      );
    } catch (_) {
      // 事件记录失败不应阻断复习标记本身。
    }
  }

  Future<QuestionRecord> resetToNew(String id) async {
    final question = await _repository.getById(id);
    if (question == null) {
      throw ArgumentError('Question not found: $id');
    }
    final updated = question.copyWith(
      masteryLevel: MasteryLevel.newQuestion,
    );
    await _repository.updateReviewState(
      id,
      masteryLevel: MasteryLevel.newQuestion,
      reviewCount: question.reviewCount,
    );
    await _writeLog(id, 'reset', MasteryLevel.newQuestion);
    return updated;
  }

  /// 6.4：到期复习按知识点 nextReviewAt/复习计划判断（未关联知识点或未建计划的题
  /// 回退为未掌握判断），不再简单排除 mastered。
  Future<List<QuestionRecord>> getDueQuestions({DateTime? now}) async {
    final all = await _repository.listAll();
    final service = _masteryService;
    if (service == null) {
      return all.where((q) => q.masteryLevel != MasteryLevel.mastered).toList();
    }
    final nonMastered = <String>{
      for (final q in all)
        if (q.masteryLevel != MasteryLevel.mastered) q.id,
    };
    final due = await service.dueQuestionIds(
      questionIds: all.map((q) => q.id),
      now: now,
      nonMasteredFallback: nonMastered,
    );
    return all.where((q) => due.contains(q.id)).toList();
  }

  Future<void> _writeLog(String questionId, String result, MasteryLevel masteryAfter) async {
    final repo = _logRepository;
    if (repo == null) return;
    final log = ReviewLog(
      id: const Uuid().v4(),
      questionRecordId: questionId,
      reviewedAt: DateTime.now(),
      result: result,
      masteryAfter: masteryAfter,
    );
    await repo.insert(log);
  }
}
