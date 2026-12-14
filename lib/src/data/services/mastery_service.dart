import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';
import 'package:smart_wrong_notebook/src/domain/services/weak_point_ranking.dart';

/// 作答关联的一个知识点（角色与权重）。
class AttemptKnowledgeLink {
  const AttemptKnowledgeLink({
    required this.knowledgePointId,
    this.role = 'primary',
    this.weight = 1,
  });

  final String knowledgePointId;
  final String role;
  final double weight;
}

/// 记录一次作答后的结果：attemptId 与受影响知识点的掌握度快照。
class RecordedAttempt {
  const RecordedAttempt({
    required this.attemptId,
    required this.knowledgePointIds,
    required this.masteryByPoint,
  });

  final String attemptId;
  final List<String> knowledgePointIds;
  final Map<String, MasterySnapshot> masteryByPoint;
}

/// 6.1–6.4：作答写入 `attempts` / `attempt_knowledge_points`，
/// 并据此重算 `knowledge_mastery`，提供科目内薄弱知识点排序数据。
class MasteryService {
  MasteryService(this.db, {DateTime Function()? clock, Uuid? uuid})
      : _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  final AppDatabase db;
  final DateTime Function() _clock;
  final Uuid _uuid;

  /// 记录一次作答并重算受影响知识点的掌握度。
  ///
  /// - [score] 非空时按得分率计入；否则按 [isCorrect] 取 0/1；
  /// - [knowledgePoints] 为空时不关联知识点（仍写入 attempts）；
  /// - 同一知识点按 (知识点, 角色) 去重，避免主键冲突。
  Future<RecordedAttempt> recordAttempt({
    String? questionId,
    String? questionPartId,
    String? materialId,
    String? exerciseId,
    String? seedQuestionId,
    String? paperItemId,
    String context = 'review',
    String? userAnswer,
    String result = 'graded',
    double? score,
    bool? isCorrect,
    int? responseTimeMs,
    bool hintUsed = false,
    String? errorType,
    int? analysisVersion,
    List<AttemptKnowledgeLink> knowledgePoints = const <AttemptKnowledgeLink>[],
    DateTime? createdAt,
    bool recomputeMastery = true,
  }) async {
    final now = createdAt ?? _clock();
    final attemptId = _uuid.v4();
    await db.into(db.attempts).insert(
          AttemptsCompanion.insert(
            id: attemptId,
            questionId: Value(questionId),
            questionPartId: Value(questionPartId),
            materialId: Value(materialId),
            exerciseId: Value(exerciseId),
            seedQuestionId: Value(seedQuestionId),
            paperItemId: Value(paperItemId),
            context: Value(context),
            userAnswer: Value(userAnswer),
            result: Value(result),
            score: Value(score),
            isCorrect: Value(isCorrect),
            responseTimeMs: Value(responseTimeMs),
            hintUsed: Value(hintUsed),
            errorType: Value(errorType),
            analysisVersion: Value(analysisVersion),
            createdAt: now,
          ),
        );

    final uniqueLinks = <String, AttemptKnowledgeLink>{};
    for (final link in knowledgePoints) {
      uniqueLinks['${link.knowledgePointId}|${link.role}'] = link;
    }
    for (final link in uniqueLinks.values) {
      await db.into(db.attemptKnowledgePoints).insertOnConflictUpdate(
            AttemptKnowledgePointsCompanion.insert(
              attemptId: attemptId,
              knowledgePointId: link.knowledgePointId,
              role: Value(link.role),
              weight: Value(link.weight),
            ),
          );
    }

    final mastery = <String, MasterySnapshot>{};
    final pointIds = <String>{for (final l in uniqueLinks.values) l.knowledgePointId};
    if (recomputeMastery) {
      for (final pointId in pointIds) {
        mastery[pointId] = await recomputePoint(pointId, now: now);
      }
    }
    // 6.6：知识点级复习计划，答对间隔翻倍（上限 60 天），答错回到 1 天。
    if (result == 'graded') {
      final correct = isCorrect ?? (score != null && score >= 0.6);
      for (final pointId in pointIds) {
        await _updateSchedule(pointId, now, correct: correct);
      }
    }
    return RecordedAttempt(
      attemptId: attemptId,
      knowledgePointIds: pointIds.toList(),
      masteryByPoint: mastery,
    );
  }

  /// 根据题目的 question_knowledge_points 关联记录一次作答；
  /// 主考点权重 1.0，次考点 0.6，相关 0.3。
  Future<RecordedAttempt> recordAttemptForQuestion({
    required String questionId,
    required bool isCorrect,
    double? score,
    String context = 'review',
    String? userAnswer,
    int? responseTimeMs,
    bool hintUsed = false,
    String? errorType,
    int? analysisVersion,
    DateTime? createdAt,
  }) async {
    final rows = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(questionId)))
        .get();
    final links = <AttemptKnowledgeLink>[
      for (final row in rows)
        AttemptKnowledgeLink(
          knowledgePointId: row.knowledgePointId,
          role: row.role,
          weight: row.role == 'primary'
              ? 1
              : (row.role == 'secondary' ? 0.6 : 0.3),
        ),
    ];
    return recordAttempt(
      questionId: questionId,
      isCorrect: isCorrect,
      score: score,
      context: context,
      userAnswer: userAnswer,
      responseTimeMs: responseTimeMs,
      hintUsed: hintUsed,
      errorType: errorType,
      analysisVersion: analysisVersion,
      knowledgePoints: links,
      createdAt: createdAt,
    );
  }

  Future<void> _updateSchedule(
    String pointId,
    DateTime now, {
    required bool correct,
  }) async {
    final existing = await (db.select(db.knowledgePointSchedules)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
    final previousInterval = existing?.intervalDays ?? 1;
    final interval = correct ? (previousInterval * 2).clamp(1, 60) : 1;
    await db.into(db.knowledgePointSchedules).insertOnConflictUpdate(
          KnowledgePointSchedulesCompanion.insert(
            knowledgePointId: pointId,
            nextReviewAt: Value(now.add(Duration(days: interval))),
            lastReviewedAt: Value(now),
            intervalDays: Value(interval),
            reviewCount: Value((existing?.reviewCount ?? 0) + 1),
            updatedAt: now,
          ),
        );
  }

  /// 7.13：自评/迟判补写作答结果后的知识点复习计划（与 recordAttempt 内逻辑一致）。
  Future<void> applyGradedOutcome(
    String pointId,
    DateTime now, {
    required bool correct,
  }) {
    return _updateSchedule(pointId, now, correct: correct);
  }

  Future<KnowledgePointScheduleRow?> scheduleFor(String pointId) {
    return (db.select(db.knowledgePointSchedules)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
  }

  Future<List<KnowledgePointScheduleRow>> dueForReview({
    DateTime? now,
    int? limit,
  }) {
    final at = now ?? _clock();
    final query = db.select(db.knowledgePointSchedules)
      ..where((t) => t.nextReviewAt.isNotNull() & t.nextReviewAt.isSmallerOrEqualValue(at))
      ..orderBy([(t) => OrderingTerm.asc(t.nextReviewAt)]);
    if (limit != null && limit > 0) query.limit(limit);
    return query.get();
  }

  /// 重算单个知识点的掌握度并写回 knowledge_mastery（6.3 可追溯落库）。
  Future<MasterySnapshot> recomputePoint(String pointId, {DateTime? now}) async {
    final query = db.select(db.attemptKnowledgePoints).join([
      innerJoin(
        db.attempts,
        db.attempts.id.equalsExp(db.attemptKnowledgePoints.attemptId),
      ),
    ])
      ..where(db.attemptKnowledgePoints.knowledgePointId.equals(pointId));
    final rows = await query.get();
    final evidences = <MasteryAttemptEvidence>[];
    for (final row in rows) {
      final attempt = row.readTable(db.attempts);
      final link = row.readTable(db.attemptKnowledgePoints);
      if (attempt.result == 'pending') continue;
      if (attempt.result == 'skipped') continue;
      evidences.add(
        MasteryAttemptEvidence(
          isCorrect: attempt.isCorrect ??
              (attempt.score != null && attempt.score! >= 0.6),
          score: attempt.score,
          createdAt: attempt.createdAt,
          hintUsed: attempt.hintUsed,
          weight: link.weight,
          errorType: attempt.errorType,
        ),
      );
    }
    final reference = now ?? _clock();
    final snapshot = KnowledgeMasteryModel.compute(evidences, now: reference);
    await db.into(db.knowledgeMastery).insertOnConflictUpdate(
          KnowledgeMasteryCompanion(
            knowledgePointId: Value(pointId),
            score: Value(snapshot.score),
            evidenceCount: Value(snapshot.evidenceCount),
            cause: Value(snapshot.cause),
            source: const Value('auto'),
            evaluatedAt: Value(reference),
          ),
        );
    return snapshot;
  }

  Future<MasterySnapshot?> masteryFor(String pointId) async {
    final row = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
    if (row == null) return null;
    return MasterySnapshot(
      score: row.score,
      evidenceCount: row.evidenceCount,
      cause: row.cause,
      band: KnowledgeMasteryModel.bandForScore(
        row.score,
        evidenceCount: row.evidenceCount,
      ),
    );
  }

  /// 6.4：科目内薄弱知识点排序输入（聚合 attempts 统计）。
  Future<List<WeakPointInput>> weakPointInputsForSubject(
    String subjectId, {
    DateTime? now,
    int recentDays = 30,
  }) async {
    final reference = now ?? _clock();
    final points = await (db.select(db.knowledgePoints)
          ..where((t) => t.subjectId.equals(subjectId)))
        .get();
    if (points.isEmpty) return const <WeakPointInput>[];
    final pointIds = <String>[for (final p in points) p.id];
    final masteryRows = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final masteryById = <String, KnowledgeMasteryRow>{
      for (final row in masteryRows) row.knowledgePointId: row,
    };
    final prereqRows = await (db.select(db.knowledgePrerequisites)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final prereqById = <String, List<String>>{};
    for (final row in prereqRows) {
      prereqById.putIfAbsent(row.knowledgePointId, () => <String>[]).add(
            row.prerequisiteId,
          );
    }

    final attemptRows = await (db.select(db.attemptKnowledgePoints).join([
      innerJoin(
        db.attempts,
        db.attempts.id.equalsExp(db.attemptKnowledgePoints.attemptId),
      ),
    ])
      ..where(db.attemptKnowledgePoints.knowledgePointId.isIn(pointIds)))
        .get();

    final stats = <String, _AttemptStats>{};
    for (final row in attemptRows) {
      final attempt = row.readTable(db.attempts);
      final link = row.readTable(db.attemptKnowledgePoints);
      if (attempt.result == 'pending' || attempt.result == 'skipped') continue;
      final entry = stats.putIfAbsent(
        link.knowledgePointId,
        () => _AttemptStats(),
      );
      final correct = attempt.isCorrect ??
          (attempt.score != null && attempt.score! >= 0.6);
      entry.total += 1;
      if (correct) entry.correct += 1;
      if (entry.lastAttemptAt == null ||
          attempt.createdAt.isAfter(entry.lastAttemptAt!)) {
        entry.lastAttemptAt = attempt.createdAt;
      }
      if (reference.difference(attempt.createdAt).inDays <= recentDays) {
        entry.recentTotal += 1;
        if (correct) entry.recentCorrect += 1;
      }
    }

    final result = <WeakPointInput>[];
    for (final point in points) {
      final stat = stats[point.id];
      final mastery = masteryById[point.id];
      result.add(
        WeakPointInput(
          knowledgePointId: point.id,
          name: point.name,
          masteryScore: mastery?.score ?? 0,
          totalAttempts: stat?.total ?? 0,
          correctAttempts: stat?.correct ?? 0,
          lastAttemptAt: stat?.lastAttemptAt,
          recent30dTotal: stat?.recentTotal ?? 0,
          recent30dCorrect: stat?.recentCorrect ?? 0,
          prerequisiteIds: prereqById[point.id] ?? const <String>[],
        ),
      );
    }
    return result;
  }

  Future<List<WeakPointEntry>> rankedWeakPointsForSubject(
    String subjectId, {
    DateTime? now,
    int staleDays = WeakPointRanking.defaultStaleDays,
    int? limit,
  }) async {
    final inputs =
        await weakPointInputsForSubject(subjectId, now: now ?? _clock());
    return WeakPointRanking.rank(
      inputs,
      now: now ?? _clock(),
      staleDays: staleDays,
      limit: limit,
    );
  }
}

class _AttemptStats {
  int total = 0;
  int correct = 0;
  int recentTotal = 0;
  int recentCorrect = 0;
  DateTime? lastAttemptAt;
}
