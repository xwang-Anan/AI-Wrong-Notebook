import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/review_queue_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';

/// N2：薄弱知识点条目（可携带旧学段的未掌握节点）。
class WeakPointStat {
  const WeakPointStat({required this.point, required this.carried});

  final NotebookPointSummary point;

  /// true 表示该节点来自旧学段（归档）题目，仍可被考前组卷/复习携带。
  final bool carried;
}

/// N2：可行动统计（不含总题数/总正确率类安慰数字）。
class ActionableStats {
  const ActionableStats({
    required this.weakTop,
    required this.recurred,
    required this.dueUnreviewedCount,
    required this.monthlyNewlyMasteredCount,
    required this.mistakeCategoryCounts,
    required this.inferredMistakeCategoryCounts,
    this.generationLevelStats = const ExerciseGenerationLevelStats(
      strict: 0,
      degraded: 0,
      originalRetry: 0,
      legacyUnclassified: 0,
    ),
    this.unverifiedExerciseCount = 0,
    this.weakPointCount,
    this.recurredCount,
  });

  const ActionableStats.empty()
      : weakTop = const <WeakPointStat>[],
        recurred = const <NotebookPointSummary>[],
        dueUnreviewedCount = 0,
        monthlyNewlyMasteredCount = 0,
        mistakeCategoryCounts = const <String, int>{},
        inferredMistakeCategoryCounts = const <String, int>{},
        generationLevelStats = const ExerciseGenerationLevelStats(
          strict: 0,
          degraded: 0,
          originalRetry: 0,
          legacyUnclassified: 0,
        ),
        unverifiedExerciseCount = 0,
        weakPointCount = null,
        recurredCount = null;

  final List<WeakPointStat> weakTop;
  final List<NotebookPointSummary> recurred;
  final int dueUnreviewedCount;
  final int monthlyNewlyMasteredCount;
  final Map<String, int> mistakeCategoryCounts;
  final Map<String, int> inferredMistakeCategoryCounts;
  final ExerciseGenerationLevelStats generationLevelStats;
  final int unverifiedExerciseCount;

  /// R4：真实总数；weakTop/recurred 只截取前 5 条用于展示。
  final int? weakPointCount;
  final int? recurredCount;
  int get weakPointTotal => weakPointCount ?? weakTop.length;
  int get recurredTotal => recurredCount ?? recurred.length;

  bool get isEmpty =>
      weakTop.isEmpty &&
      recurred.isEmpty &&
      dueUnreviewedCount == 0 &&
      monthlyNewlyMasteredCount == 0 &&
      mistakeCategoryCounts.isEmpty &&
      inferredMistakeCategoryCounts.isEmpty &&
      generationLevelStats.total == 0 &&
      unverifiedExerciseCount == 0 &&
      weakPointTotal == 0 &&
      recurredTotal == 0;
}

/// N2：口径集中在此，首页只展示可点击处理的数字。
class ActionableStatsService {
  ActionableStatsService(
    this.db, {
    MasteryService? mastery,
    DateTime Function()? clock,
  })  : _mastery = mastery ?? MasteryService(db),
        _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final MasteryService _mastery;
  final DateTime Function() _clock;

  Future<ActionableStats> build({
    required List<QuestionRecord> activeQuestions,
    List<QuestionRecord> archivedQuestions = const <QuestionRecord>[],
    DateTime? now,
  }) async {
    final at = now ?? _clock();
    final activeIndex =
        await NotebookKnowledgeService(db).load(questions: activeQuestions);
    NotebookKnowledgeIndex? archivedIndex;
    if (archivedQuestions.isNotEmpty) {
      archivedIndex =
          await NotebookKnowledgeService(db).load(questions: archivedQuestions);
    }

    final activeWeak = <WeakPointStat>[
      for (final point in activeIndex.pointsFor(NotebookPointFilter.all))
        if (!point.mastered && !point.isPending && point.questionCount > 0)
          WeakPointStat(point: point, carried: false),
    ];
    final activeIds = <String>{for (final item in activeWeak) item.point.id};
    final carriedWeak = <WeakPointStat>[
      if (archivedIndex != null)
        for (final point in archivedIndex.pointsFor(NotebookPointFilter.all))
          if (!point.mastered &&
              !point.isPending &&
              point.questionCount > 0 &&
              !activeIds.contains(point.id))
            WeakPointStat(point: point, carried: true),
    ];
    final weak = <WeakPointStat>[...activeWeak, ...carriedWeak];
    weak.sort((a, b) {
      if (a.carried != b.carried) return a.carried ? 1 : -1;
      final aw =
          a.point.masteryScore == null ? 0.5 : 1.0 - a.point.masteryScore!;
      final bw =
          b.point.masteryScore == null ? 0.5 : 1.0 - b.point.masteryScore!;
      final score = bw.compareTo(aw);
      if (score != 0) return score;
      if (a.point.due != b.point.due) return a.point.due ? -1 : 1;
      return a.point.name.compareTo(b.point.name);
    });

    final recurred = activeIndex
        .pointsFor(NotebookPointFilter.all)
        .where((p) => p.recurred && !p.mastered && !p.isPending)
        .toList()
      ..sort((a, b) {
        final atA = a.lastWrongAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final atB = b.lastWrongAt ?? DateTime.fromMillisecondsSinceEpoch(0);
        final cmp = atB.compareTo(atA);
        return cmp != 0 ? cmp : a.name.compareTo(b.name);
      });

    final queue = await ReviewQueueService(
      db,
      mastery: _mastery,
      clock: () => at,
    ).build(activeQuestions: activeQuestions, now: at);

    final monthStart = DateTime(at.year, at.month);
    // R4：本月新掌握按知识点掌握达成时间统计，编辑题目不会刷新 masteredAt。
    final monthlyNewlyMasteredRows = await (db.select(db.knowledgeMastery)
          ..where(
            (t) =>
                t.masteredAt.isNotNull() &
                t.masteredAt.isBiggerOrEqualValue(monthStart) &
                t.masteredAt.isSmallerOrEqualValue(at),
          ))
        .get();
    final monthlyNewlyMastered = monthlyNewlyMasteredRows.length;

    final mistakeCategoryCounts = <String, int>{};
    final inferredMistakeCategoryCounts = <String, int>{};
    for (final q in activeQuestions) {
      final analysis = q.analysisResult;
      final reason = analysis?.mistakeReasonDetail;
      final category = MistakeReason.categoryForDistribution(
        reason,
        localCheckWarnings: analysis?.localCheckWarnings ?? const <String>[],
      );
      if (category == null || category.isEmpty) continue;
      if (reason!.evidence == MistakeReasonEvidence.inferred) {
        inferredMistakeCategoryCounts[category] =
            (inferredMistakeCategoryCounts[category] ?? 0) + 1;
      } else {
        mistakeCategoryCounts[category] =
            (mistakeCategoryCounts[category] ?? 0) + 1;
      }
    }

    final allQuestions = <QuestionRecord>[
      ...activeQuestions,
      ...archivedQuestions,
    ];
    final levels = <ExerciseGenerationLevel?>[];
    var unverifiedExercises = 0;
    for (final q in allQuestions) {
      for (final exercise in q.savedExercises) {
        levels.add(exercise.generationLevel);
        final status =
            exercise.verification?['status']?.toString().toLowerCase() ?? '';
        if (status.contains('unverified')) unverifiedExercises++;
      }
    }

    return ActionableStats(
      weakTop: weak.take(5).toList(growable: false),
      recurred: recurred.take(5).toList(growable: false),
      dueUnreviewedCount: queue.dueCount,
      monthlyNewlyMasteredCount: monthlyNewlyMastered,
      mistakeCategoryCounts: mistakeCategoryCounts,
      inferredMistakeCategoryCounts: inferredMistakeCategoryCounts,
      generationLevelStats: ExerciseGenerationLevelStats.fromLevels(levels),
      unverifiedExerciseCount: unverifiedExercises,
      weakPointCount: weak.length,
      recurredCount: recurred.length,
    );
  }
}
