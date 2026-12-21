import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';

/// N1：今日复习队列里的一道题。
class ReviewQueueItem {
  const ReviewQueueItem({
    required this.question,
    required this.due,
    required this.weakness,
    required this.dueAt,
  });

  final QuestionRecord question;
  final bool due;

  /// 0..1，越大越薄弱（未掌握且无证据按 1.0 计）。
  final double weakness;

  /// 关联知识点最早到期时间；无计划时为 null。
  final DateTime? dueAt;
}

class ReviewQueue {
  const ReviewQueue({required this.items});

  final List<ReviewQueueItem> items;

  bool get isEmpty => items.isEmpty;
  List<QuestionRecord> get questions =>
      <QuestionRecord>[for (final item in items) item.question];
  int get dueCount => items.where((item) => item.due).length;
  int get weakCount => items.where((item) => item.weakness >= 0.5).length;
}

/// N1：按“到期 + 薄弱”自动排序今日复习队列。
///
/// - 到期判定复用 [MasteryService.dueQuestionIds]，与知识点复习计划共用数据；
/// - 到期题优先，按最早到期时间升序；
/// - 非到期但薄弱（未掌握/低掌握度、有错因复发迹象）的题排在后面；
/// - 已掌握且未到期的题不进入今日队列。
class ReviewQueueService {
  ReviewQueueService(
    this.db, {
    MasteryService? mastery,
    DateTime Function()? clock,
  })  : _mastery = mastery ?? MasteryService(db),
        _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final MasteryService _mastery;
  final DateTime Function() _clock;

  Future<ReviewQueue> build({
    required List<QuestionRecord> activeQuestions,
    DateTime? now,
  }) async {
    final at = now ?? _clock();
    final ready = activeQuestions
        .where((q) =>
            q.contentStatus == ContentStatus.ready && q.deletedAt == null)
        .toList();
    if (ready.isEmpty) return const ReviewQueue(items: <ReviewQueueItem>[]);

    final ids = <String>[for (final q in ready) q.id];
    final nonMastered = <String>{
      for (final q in ready)
        if (q.masteryLevel != MasteryLevel.mastered) q.id,
    };
    final dueIds = await _mastery.dueQuestionIds(
      questionIds: ids,
      now: at,
      nonMasteredFallback: nonMastered,
    );

    // 关联知识点（主/次/相关）与掌握度、复习计划。
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.isIn(ids)))
        .get();
    final pointIds = <String>{for (final l in links) l.knowledgePointId};
    final masteryScore = <String, double>{};
    final nextReviewAt = <String, DateTime>{};
    if (pointIds.isNotEmpty) {
      final masteryRows = await (db.select(db.knowledgeMastery)
            ..where((t) => t.knowledgePointId.isIn(pointIds)))
          .get();
      for (final row in masteryRows) {
        masteryScore[row.knowledgePointId] = row.score.clamp(0.0, 1.0);
      }
      final scheduleRows = await (db.select(db.knowledgePointSchedules)
            ..where((t) => t.knowledgePointId.isIn(pointIds)))
          .get();
      for (final row in scheduleRows) {
        final next = row.nextReviewAt;
        if (next == null) continue;
        final existing = nextReviewAt[row.knowledgePointId];
        if (existing == null || next.isBefore(existing)) {
          nextReviewAt[row.knowledgePointId] = next;
        }
      }
    }
    final linksByQuestion = <String, List<String>>{};
    for (final link in links) {
      linksByQuestion.putIfAbsent(link.questionId, () => <String>[]).add(
            link.knowledgePointId,
          );
    }

    final items = <ReviewQueueItem>[];
    for (final question in ready) {
      final linked = linksByQuestion[question.id] ?? const <String>[];
      final scores = <double>[
        for (final pointId in linked)
          if (masteryScore[pointId] != null) masteryScore[pointId]!,
      ];
      double weakness;
      if (scores.isEmpty) {
        weakness = question.masteryLevel == MasteryLevel.mastered ? 0.0 : 1.0;
      } else {
        final lowest = scores.reduce((a, b) => a < b ? a : b);
        weakness = (1.0 - lowest).clamp(0.0, 1.0);
        // 未掌握题即使知识点分数高也应进入薄弱队列。
        if (question.masteryLevel != MasteryLevel.mastered) {
          weakness = weakness < 0.3 ? 0.3 : weakness;
        }
      }
      final due = dueIds.contains(question.id);
      final scheduled = <DateTime>[
        for (final pointId in linked)
          if (nextReviewAt[pointId] != null) nextReviewAt[pointId]!,
      ];
      final DateTime? dueAt = scheduled.isEmpty
          ? null
          : scheduled.reduce((a, b) => a.isBefore(b) ? a : b);
      final include = due ||
          question.masteryLevel != MasteryLevel.mastered ||
          weakness >= 0.4;
      if (!include) continue;
      items.add(ReviewQueueItem(
        question: question,
        due: due,
        weakness: weakness,
        dueAt: dueAt,
      ));
    }

    items.sort((a, b) {
      if (a.due != b.due) return a.due ? -1 : 1;
      if (a.due) {
        final aAt = a.dueAt;
        final bAt = b.dueAt;
        if (aAt == null && bAt != null) return 1;
        if (aAt != null && bAt == null) return -1;
        if (aAt != null && bAt != null) {
          final cmp = aAt.compareTo(bAt);
          if (cmp != 0) return cmp;
        }
      }
      final weak = b.weakness.compareTo(a.weakness);
      if (weak != 0) return weak;
      final created = a.question.createdAt.compareTo(b.question.createdAt);
      if (created != 0) return created;
      return a.question.id.compareTo(b.question.id);
    });
    return ReviewQueue(items: items);
  }
}
