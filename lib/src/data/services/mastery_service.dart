import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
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
  /// - 6.4：[points] 为题目分值、[scoreRate] 为 0..1 得分率，分开保存；
  ///   仅传 [score] 时兼容旧语义：有 [points] 按得分/分值归一，否则按 0..1；
  /// - [knowledgePoints] 为空时不关联知识点（仍写入 attempts）；
  /// - 同一知识点按 (知识点, 角色) 去重，避免主键冲突。
  /// - 6.5：attempt、关联、掌握度、复习计划写入同一事务；传入 [attemptId]
  ///   时若该 attempt 已存在则直接返回，保证重复提交幂等。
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
    double? points,
    double? scoreRate,
    bool? isCorrect,
    int? responseTimeMs,
    bool hintUsed = false,
    String? errorType,
    int? analysisVersion,
    List<AttemptKnowledgeLink> knowledgePoints = const <AttemptKnowledgeLink>[],
    DateTime? createdAt,
    bool recomputeMastery = true,
    String? attemptId,
  }) async {
    final now = createdAt ?? _clock();
    final uniqueLinks = <String, AttemptKnowledgeLink>{};
    for (final link in knowledgePoints) {
      uniqueLinks['${link.knowledgePointId}|${link.role}'] = link;
    }
    final resolvedRate = scoreRate ??
        (score == null
            ? null
            : (points != null && points > 0
                ? (score / points).clamp(0.0, 1.0).toDouble()
                : score.clamp(0.0, 1.0).toDouble()));
    final id = attemptId ?? _uuid.v4();
    final pointIds = <String>{
      for (final l in uniqueLinks.values) l.knowledgePointId
    };

    return db.transaction(() async {
      final existing = await (db.select(db.attempts)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (existing != null) {
        // 幂等：同一 attempt 重复提交不重复写入关联、掌握度与复习计划。
        return RecordedAttempt(
          attemptId: existing.id,
          knowledgePointIds: pointIds.toList(),
          masteryByPoint: const <String, MasterySnapshot>{},
        );
      }
      await db.into(db.attempts).insert(
            AttemptsCompanion.insert(
              id: id,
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
              points: Value(points),
              scoreRate: Value(resolvedRate),
              isCorrect: Value(isCorrect),
              responseTimeMs: Value(responseTimeMs),
              hintUsed: Value(hintUsed),
              errorType: Value(errorType),
              analysisVersion: Value(analysisVersion),
              createdAt: now,
            ),
          );

      for (final link in uniqueLinks.values) {
        await db.into(db.attemptKnowledgePoints).insertOnConflictUpdate(
              AttemptKnowledgePointsCompanion.insert(
                attemptId: id,
                knowledgePointId: link.knowledgePointId,
                role: Value(link.role),
                weight: Value(link.weight),
              ),
            );
      }

      final mastery = <String, MasterySnapshot>{};
      if (recomputeMastery) {
        for (final pointId in pointIds) {
          mastery[pointId] = await recomputePoint(pointId, now: now);
        }
      }
      // 6.5：只有到期复习（review）推进复习计划；练习/做卷/自评均不推进，
      // 且同日重复答对不连续翻倍。
      if (result == 'graded' && context == 'review') {
        final correct =
            isCorrect ?? (resolvedRate != null && resolvedRate >= 0.6);
        for (final link in uniqueLinks.values) {
          await _updateSchedule(
            link.knowledgePointId,
            now,
            correct: correct,
            role: link.role,
          );
        }
      }
      return RecordedAttempt(
        attemptId: id,
        knowledgePointIds: pointIds.toList(),
        masteryByPoint: mastery,
      );
    });
  }

  /// 根据题目的 question_knowledge_points 关联记录一次作答；
  /// 主考点权重 1.0，次考点 0.6，相关 0.3。
  Future<RecordedAttempt> recordAttemptForQuestion({
    required String questionId,
    String? exerciseId,
    required bool isCorrect,
    double? score,
    double? points,
    double? scoreRate,
    String context = 'review',
    String? userAnswer,
    int? responseTimeMs,
    bool hintUsed = false,
    String? errorType,
    int? analysisVersion,
    ExerciseGenerationLevel? generationLevel,
    DateTime? createdAt,
  }) async {
    final rows = await (db.select(db.questionKnowledgePoints)
          ..where((t) =>
              t.questionId.equals(questionId) & t.mistakeRelated.equals(true)))
        .get();
    final levelWeight =
        (generationLevel ?? ExerciseGenerationLevel.strict).masteryWeight;
    final links = levelWeight <= 0
        ? const <AttemptKnowledgeLink>[]
        : <AttemptKnowledgeLink>[
            for (final row in rows)
              AttemptKnowledgeLink(
                knowledgePointId: row.knowledgePointId,
                role: row.role,
                weight: (row.role == 'primary'
                        ? 1
                        : (row.role == 'secondary' ? 0.6 : 0.3)) *
                    levelWeight,
              ),
          ];
    return recordAttempt(
      questionId: questionId,
      exerciseId: exerciseId,
      isCorrect: isCorrect,
      score: score,
      points: points,
      scoreRate: scoreRate,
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

  /// P3：家长改判覆盖最近一条练习题作答，不新增证据条数。
  Future<RecordedAttempt?> overrideLatestExerciseAttempt({
    required String questionId,
    required String exerciseId,
    required bool isCorrect,
    String context = 'exercise',
  }) async {
    final query = db.select(db.attempts)
      ..where((t) =>
          t.questionId.equals(questionId) &
          t.exerciseId.equals(exerciseId) &
          t.context.equals(context))
      ..orderBy(<OrderClauseGenerator<$AttemptsTable>>[
        (t) => OrderingTerm.desc(t.createdAt),
      ])
      ..limit(1);
    final row = await query.getSingleOrNull();
    if (row == null) return null;
    await (db.update(db.attempts)..where((t) => t.id.equals(row.id))).write(
      AttemptsCompanion(
        isCorrect: Value(isCorrect),
        scoreRate: Value(isCorrect ? 1.0 : 0.0),
      ),
    );
    final links = await (db.select(db.attemptKnowledgePoints)
          ..where((t) => t.attemptId.equals(row.id)))
        .get();
    final pointIds = <String>{
      for (final link in links) link.knowledgePointId,
    }.toList();
    final mastery = <String, MasterySnapshot>{};
    for (final pointId in pointIds) {
      mastery[pointId] = await recomputePoint(pointId, now: _clock());
    }
    return RecordedAttempt(
      attemptId: row.id,
      knowledgePointIds: pointIds,
      masteryByPoint: mastery,
    );
  }

  Future<void> _updateSchedule(
    String pointId,
    DateTime now, {
    required bool correct,
    String role = 'primary',
  }) async {
    final existing = await (db.select(db.knowledgePointSchedules)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
    if (existing != null) {
      // 6.5：不到期不推进；同日已复习过不连续翻倍。
      final next = existing.nextReviewAt;
      if (next != null && now.isBefore(next)) return;
      final last = existing.lastReviewedAt;
      if (correct &&
          last != null &&
          last.year == now.year &&
          last.month == now.month &&
          last.day == now.day) {
        return;
      }
    }
    final previousInterval = existing?.intervalDays ?? 1;
    final double factor;
    switch (role) {
      case 'primary':
        factor = 2;
        break;
      case 'secondary':
        factor = 1.5;
        break;
      default:
        factor = 1;
    }
    final interval = correct
        ? ((existing == null
                ? previousInterval.toDouble()
                : previousInterval * factor)
            .round()
            .clamp(1, 60))
        : 1;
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
    String role = 'primary',
  }) {
    return _updateSchedule(pointId, now, correct: correct, role: role);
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
      ..where((t) =>
          t.nextReviewAt.isNotNull() & t.nextReviewAt.isSmallerOrEqualValue(at))
      ..orderBy([(t) => OrderingTerm.asc(t.nextReviewAt)]);
    if (limit != null && limit > 0) query.limit(limit);
    return query.get();
  }

  /// 6.4：按知识点复习计划判断哪些题到期复习。
  /// - 关联知识点中存在已到期（nextReviewAt <= now）计划的题 → 到期；
  /// - 关联知识点均未建立计划（从未作答）且题目未掌握 → 到期；
  /// - 已建立计划但未到期的题不再出现（即使未掌握）；
  /// - 已软删除的题由调用方的题目列表过滤。
  Future<Set<String>> dueQuestionIds({
    required Iterable<String> questionIds,
    DateTime? now,
    Set<String> nonMasteredFallback = const <String>{},
  }) async {
    final at = now ?? _clock();
    final ids = questionIds.toList();
    if (ids.isEmpty) return <String>{};
    final duePoints = <String>{
      for (final row in await dueForReview(now: at)) row.knowledgePointId,
    };
    final links = await (db.select(db.questionKnowledgePoints)
          ..where(
              (t) => t.questionId.isIn(ids) & t.mistakeRelated.equals(true)))
        .get();
    if (links.isEmpty) {
      return ids.where(nonMasteredFallback.contains).toSet();
    }
    final linkedPoints = <String>{for (final l in links) l.knowledgePointId};
    final scheduledPoints = <String>{
      for (final row in await (db.select(db.knowledgePointSchedules)
            ..where((t) =>
                t.knowledgePointId.isIn(linkedPoints) &
                t.nextReviewAt.isNotNull()))
          .get())
        row.knowledgePointId,
    };
    final linksByQuestion = <String, List<String>>{};
    for (final link in links) {
      linksByQuestion.putIfAbsent(link.questionId, () => <String>[]).add(
            link.knowledgePointId,
          );
    }
    final result = <String>{};
    for (final id in ids) {
      final linked = linksByQuestion[id] ?? const <String>[];
      if (linked.any(duePoints.contains)) {
        result.add(id);
        continue;
      }
      final hasScheduled = linked.any(scheduledPoints.contains);
      if (!hasScheduled && nonMasteredFallback.contains(id)) result.add(id);
    }
    return result;
  }

  /// 重算单个知识点的掌握度并写回 knowledge_mastery（6.3 可追溯落库）。
  Future<MasterySnapshot> recomputePoint(String pointId,
      {DateTime? now}) async {
    final existingRow = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
    final query = db.select(db.attemptKnowledgePoints).join([
      innerJoin(
        db.attempts,
        db.attempts.id.equalsExp(db.attemptKnowledgePoints.attemptId),
      ),
    ])
      ..where(db.attemptKnowledgePoints.knowledgePointId.equals(pointId));
    final rows = await query.get();
    final exerciseIds = rows
        .map((row) => row.readTable(db.attempts).exerciseId)
        .whereType<String>()
        .toSet()
        .toList(growable: false);
    final generationLevels = <String, String>{};
    if (exerciseIds.isNotEmpty) {
      final exerciseRows = await (db.select(db.generatedExercises)
            ..where((t) => t.id.isIn(exerciseIds)))
          .get();
      for (final exercise in exerciseRows) {
        final level = exercise.generationLevel;
        if (level != null && level.isNotEmpty) {
          generationLevels[exercise.id] = level;
        }
      }
    }
    final evidences = <MasteryAttemptEvidence>[];
    for (final row in rows) {
      final attempt = row.readTable(db.attempts);
      final link = row.readTable(db.attemptKnowledgePoints);
      if (attempt.result == 'pending') continue;
      if (attempt.result == 'skipped') continue;
      evidences.add(
        MasteryAttemptEvidence(
          isCorrect: attempt.isCorrect ??
              (attempt.scoreRate != null && attempt.scoreRate! >= 0.6),
          score: attempt.scoreRate ??
              (attempt.points != null &&
                      attempt.points! > 0 &&
                      attempt.score != null
                  ? (attempt.score! / attempt.points!)
                      .clamp(0.0, 1.0)
                      .toDouble()
                  : attempt.score),
          createdAt: attempt.createdAt,
          hintUsed: attempt.hintUsed,
          weight: link.weight * (attempt.context == 'self_assess' ? 0.3 : 1.0),
          errorType: attempt.errorType,
          automated: attempt.context != 'self_assess',
          lowConfidence: attempt.exerciseId != null &&
              (generationLevels[attempt.exerciseId] ==
                      ExerciseGenerationLevel.degraded.name ||
                  // U7：试卷降级题对应的练习行可能已被删除/回查不到；
                  // 主考点权重 0.5 是降级题标记，仍必须按低置信证据封顶。
                  (attempt.context == 'paper' &&
                      generationLevels[attempt.exerciseId] == null &&
                      (link.weight - 0.5).abs() < 0.001)),
        ),
      );
    }
    final reference = now ?? _clock();
    var snapshot = KnowledgeMasteryModel.compute(evidences, now: reference);
    var reopenedAt = existingRow?.reopenedAt;
    var masteredAt = existingRow?.masteredAt;
    if (reopenedAt != null &&
        evidences.any((e) => !e.createdAt.isBefore(reopenedAt!))) {
      reopenedAt = null;
    }
    var score = snapshot.score;
    var cause = snapshot.cause;
    var band = snapshot.band;
    if (reopenedAt != null) {
      score = score < 0.59 ? score : 0.59;
      if (!cause.contains('同主题新错题待重练')) {
        cause = '$cause；同主题新错题待重练';
      }
      band = KnowledgeMasteryModel.bandForScore(
        score,
        evidenceCount: snapshot.evidenceCount,
      );
      masteredAt = null;
    } else if (band == MasteryBand.mastered) {
      masteredAt ??= reference;
    } else {
      masteredAt = null;
    }
    snapshot = MasterySnapshot(
      score: score,
      evidenceCount: snapshot.evidenceCount,
      cause: cause,
      band: band,
      consecutiveCorrect: snapshot.consecutiveCorrect,
      lastAttemptAt: snapshot.lastAttemptAt,
      lastAttemptWrong: snapshot.lastAttemptWrong,
      demotedFromMastered: snapshot.demotedFromMastered,
      masteredAt: band == MasteryBand.mastered ? masteredAt : null,
      reopenedAt: reopenedAt,
    );
    await db.into(db.knowledgeMastery).insertOnConflictUpdate(
          KnowledgeMasteryCompanion(
            knowledgePointId: Value(pointId),
            score: Value(snapshot.score),
            evidenceCount: Value(snapshot.evidenceCount),
            cause: Value(snapshot.cause),
            source: const Value('auto'),
            evaluatedAt: Value(reference),
            masteredAt: Value(snapshot.masteredAt),
            reopenedAt: Value(snapshot.reopenedAt),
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
      masteredAt: row.masteredAt,
      reopenedAt: row.reopenedAt,
    );
  }

  /// R1：已掌握点被“新拍同主题错题”关联时重开，回到未掌握区间。
  Future<MasterySnapshot?> reopenIfMastered(
    String pointId, {
    DateTime? now,
  }) async {
    final at = now ?? _clock();
    final row = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .getSingleOrNull();
    if (row == null) return null;
    final wasMastered =
        row.score >= 0.85 && row.evidenceCount > 0 && row.reopenedAt == null;
    var score = row.score;
    var cause = row.cause;
    var reopenedAt = row.reopenedAt;
    var masteredAt = row.masteredAt;
    if (wasMastered) {
      score = score < 0.59 ? score : 0.59;
      if (!cause.contains('同主题新错题待重练')) {
        cause = '$cause；同主题新错题待重练';
      }
      reopenedAt = at;
      masteredAt = null;
      await (db.update(db.knowledgeMastery)
            ..where((t) => t.knowledgePointId.equals(pointId)))
          .write(
        KnowledgeMasteryCompanion(
          score: Value(score),
          cause: Value(cause),
          evaluatedAt: Value(at),
          masteredAt: const Value<DateTime?>(null),
          reopenedAt: Value(reopenedAt),
        ),
      );
    }
    return MasterySnapshot(
      score: score,
      evidenceCount: row.evidenceCount,
      cause: cause,
      band: KnowledgeMasteryModel.bandForScore(
        score,
        evidenceCount: row.evidenceCount,
      ),
      masteredAt: masteredAt,
      reopenedAt: reopenedAt,
    );
  }

  /// R1：仅当题目从未作答过时，对新增链接中的已掌握知识点执行重开。
  Future<int> reopenForNewLinks({
    required String questionId,
    required Set<String> newlyLinkedPointIds,
    DateTime? now,
  }) async {
    if (newlyLinkedPointIds.isEmpty) return 0;
    final attempts = await (db.select(db.attempts)
          ..where((t) => t.questionId.equals(questionId))
          ..limit(1))
        .get();
    if (attempts.isNotEmpty) return 0;
    var count = 0;
    final at = now ?? _clock();
    for (final pointId in newlyLinkedPointIds) {
      final row = await (db.select(db.knowledgeMastery)
            ..where((t) => t.knowledgePointId.equals(pointId)))
          .getSingleOrNull();
      if (row == null) continue;
      if (row.score >= 0.85 &&
          row.evidenceCount > 0 &&
          row.reopenedAt == null) {
        await reopenIfMastered(pointId, now: at);
        count += 1;
      }
    }
    return count;
  }

  /// 6.4：科目内薄弱知识点排序输入（聚合 attempts 统计）。
  Future<List<WeakPointInput>> weakPointInputsForSubject(
    String subjectId, {
    DateTime? now,
    int recentDays = 30,
    Set<String>? allowedQuestionIds,
    DateTime? attemptsFrom,
    DateTime? attemptsTo,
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

    final deletedQuestionIds = <String>{
      for (final row in await (db.select(db.questionRecords)
            ..where((t) => t.deletedAt.isNotNull()))
          .get())
        row.id,
    };

    final stats = <String, _AttemptStats>{};
    for (final row in attemptRows) {
      final attempt = row.readTable(db.attempts);
      final link = row.readTable(db.attemptKnowledgePoints);
      if (attempt.result == 'pending' || attempt.result == 'skipped') continue;
      // 6.4：自评证据不等权计入真实作答统计。
      if (attempt.context == 'self_assess') continue;
      final qid = attempt.questionId;
      if (qid != null) {
        if (deletedQuestionIds.contains(qid)) continue;
        if (allowedQuestionIds != null && !allowedQuestionIds.contains(qid)) {
          continue;
        }
      } else {
        // 6.4：按题目快照（年级/学期/学年）过滤作答证据时，无法归属题目的
        // 作答无法证明属于当前范围，直接排除，避免串学年。
        if (allowedQuestionIds != null) continue;
        if (attemptsFrom != null && attempt.createdAt.isBefore(attemptsFrom)) {
          continue;
        }
        if (attemptsTo != null && attempt.createdAt.isAfter(attemptsTo)) {
          continue;
        }
      }
      final entry = stats.putIfAbsent(
        link.knowledgePointId,
        () => _AttemptStats(),
      );
      final correct = attempt.isCorrect ??
          (attempt.scoreRate != null && attempt.scoreRate! >= 0.6);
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
