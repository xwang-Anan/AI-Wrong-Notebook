import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';
import 'package:smart_wrong_notebook/src/domain/services/seed_answer_judge.dart';

import 'mastery_service.dart';
import 'paper_repository.dart';
import 'variant_wrong_question_service.dart';

/// 7.13：解答题 AI 判分回调。
///
/// 返回 `true` 答对、`false` 答错；返回 `null` 或抛出异常表示暂时无法判定，
/// 该题会保持「待自评」，由学生在结果页点「我答对了 / 我答错了」补判。
typedef PaperSolutionJudge = Future<bool?> Function({
  required String prompt,
  required String userAnswer,
  required String correctAnswer,
  required List<String> options,
});

/// 7.13：组卷做卷 —— 开始作答、逐题判分、掌握度回写与自评补判。
///
/// - 选择/填空题在本地用 [SeedAnswerJudge] 即时判分（不消耗 AI 调用）；
/// - 解答题在提供了 [PaperSolutionJudge] 且配置了答案时调用 AI 判分，
///   否则保持 `isCorrect == null`，由结果页自评；
/// - 每道已判定题目写入一条 `attempts`（context='paper'），并回写
///   `attempt_knowledge_points` / `knowledge_mastery` / `knowledge_point_schedules`；
/// - 未判定题先写 `result='pending'` 的 attempt，自评后原地升级为 graded。
class PaperAttemptService {
  PaperAttemptService(
    this.db, {
    MasteryService? mastery,
    PaperRepository? papers,
    DateTime Function()? clock,
    Uuid? uuid,
    PaperSolutionJudge? solutionJudge,
    VariantWrongQuestionService? variantWrong,
  })  : _mastery = mastery ?? MasteryService(db, clock: clock, uuid: uuid),
        _papers = papers ?? PaperRepository(db, clock: clock, uuid: uuid),
        _variantWrong =
            variantWrong ?? VariantWrongQuestionService(db, clock: clock),
        _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid(),
        _solutionJudge = solutionJudge;

  final AppDatabase db;
  final MasteryService _mastery;
  final PaperRepository _papers;
  final DateTime Function() _clock;
  final Uuid _uuid;
  final PaperSolutionJudge? _solutionJudge;
  final VariantWrongQuestionService _variantWrong;

  /// 6.2：读取持久化的作答草稿（逐题答案）。
  static Map<String, String> draftAnswersOf(PaperAttemptRow row) {
    try {
      final decoded = jsonDecode(row.answersJson);
      if (decoded is Map) {
        return <String, String>{
          for (final entry in decoded.entries)
            if (entry.key is String && entry.value is String)
              entry.key as String: entry.value as String,
        };
      }
    } catch (_) {
      // 损坏草稿按空处理。
    }
    return <String, String>{};
  }

  Future<PaperAttemptRow?> byId(String attemptId) {
    return (db.select(db.paperAttempts)..where((t) => t.id.equals(attemptId)))
        .getSingleOrNull();
  }

  Future<PaperAttemptRow?> currentAttempt(String paperId) {
    return (db.select(db.paperAttempts)
          ..where(
              (t) => t.paperId.equals(paperId) & t.status.equals('in_progress'))
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<List<PaperAttemptRow>> attemptsOf(String paperId) {
    return (db.select(db.paperAttempts)
          ..where((t) => t.paperId.equals(paperId))
          ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
        .get();
  }

  Future<PaperAttemptRow?> latestSubmitted(String paperId) {
    return (db.select(db.paperAttempts)
          ..where(
              (t) => t.paperId.equals(paperId) & t.status.equals('submitted'))
          ..orderBy([(t) => OrderingTerm.desc(t.submittedAt)])
          ..limit(1))
        .getSingleOrNull();
  }

  Future<List<PaperAttemptItemRow>> itemsOf(String attemptId) {
    return (db.select(db.paperAttemptItems)
          ..where((t) => t.paperAttemptId.equals(attemptId)))
        .get();
  }

  Future<List<PaperAttemptItemRow>> attemptItemsWithAnswers(
      String attemptId) async {
    return itemsOf(attemptId);
  }

  /// 6.2：开始（或继续）一份试卷的作答。未提交的作答不会被自动 abandoned，
  /// 退出/崩溃/旋转/分屏后重新进入总是恢复该次作答。
  Future<PaperAttemptRow> startAttempt(String paperId) async {
    final now = _clock();
    return db.transaction(() async {
      final existing = await currentAttempt(paperId);
      if (existing != null) {
        await (db.update(db.paperAttempts)
              ..where((t) => t.id.equals(existing.id)))
            .write(PaperAttemptsCompanion(lastActivityAt: Value(now)));
        return (await byId(existing.id))!;
      }
      final items = await _papers.itemsOf(paperId);
      final id = _uuid.v4();
      await db.into(db.paperAttempts).insert(
            PaperAttemptsCompanion.insert(
              id: id,
              paperId: paperId,
              startedAt: now,
              totalCount: Value(items.length),
              lastActivityAt: Value(now),
            ),
          );
      return (await byId(id))!;
    });
  }

  /// 6.2：逐题保存作答草稿、当前题号与最后活动时间。
  Future<void> saveProgress({
    required String attemptId,
    required Map<String, String> answers,
    required int currentIndex,
  }) async {
    await (db.update(db.paperAttempts)
          ..where(
            (t) => t.id.equals(attemptId) & t.status.equals('in_progress'),
          ))
        .write(
      PaperAttemptsCompanion(
        answersJson: Value(jsonEncode(answers)),
        currentIndex: Value(currentIndex),
        lastActivityAt: Value(_clock()),
      ),
    );
  }

  /// 7.13：提交整卷。answers 为 paperItemId → 用户作答文本。
  ///
  /// D3：判分（可能调用 AI）全部在事务外完成，事务内只做幂等状态抢占与落库。
  Future<PaperAttemptRow> submitAttempt({
    required String attemptId,
    required Map<String, String> answers,
    int? durationSeconds,
  }) async {
    final now = _clock();
    final initial = await byId(attemptId);
    if (initial == null) throw StateError('试卷作答不存在');
    if (initial.status != 'in_progress') return initial;

    final items = await _papers.itemsOf(initial.paperId);
    final paper = await _papers.byId(initial.paperId);
    final existingRows = await itemsOf(attemptId);
    final existingItemIds = <String>{
      for (final row in existingRows) row.paperItemId
    };
    final grades = <String, _PaperItemGrade>{};
    for (final item in items) {
      if (existingItemIds.contains(item.id)) continue;
      final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
      final userAnswer = (answers[item.id] ?? '').trim();
      final points = item.points ?? 5.0;
      final type = PaperSnapshot.questionType(snapshot);
      final answer = item.answerSnapshot.trim().isNotEmpty
          ? item.answerSnapshot.trim()
          : PaperSnapshot.answer(snapshot);
      final options = PaperSnapshot.options(snapshot);

      bool? isCorrect;
      if (userAnswer.isEmpty) {
        isCorrect = false;
      } else if (type == 'choice') {
        isCorrect = SeedAnswerJudge.judge(
          answer: answer,
          userAnswer: userAnswer,
          type: type,
          choices: options
              .map((o) => SeedChoice(key: o['key']!, text: o['text']!))
              .toList(),
          accept: PaperSnapshot.accept(snapshot),
          unordered: PaperSnapshot.unordered(snapshot),
        );
      } else if (type == 'fill') {
        final localCorrect = SeedAnswerJudge.judge(
          answer: answer,
          userAnswer: userAnswer,
          type: type,
          choices: options
              .map((o) => SeedChoice(key: o['key']!, text: o['text']!))
              .toList(),
          accept: PaperSnapshot.accept(snapshot),
          unordered: PaperSnapshot.unordered(snapshot),
        );
        if (localCorrect) {
          isCorrect = true;
        } else {
          // T8：填空语义等价本地无法确认时交给语义判题；判题异常/uncertain
          // 保持 null（待确认），不能塌缩成判错。
          final judge = _solutionJudge;
          if (judge != null && answer.isNotEmpty) {
            try {
              isCorrect = await judge(
                prompt: PaperSnapshot.prompt(snapshot),
                userAnswer: userAnswer,
                correctAnswer: answer,
                options: options.map((o) => o['text'] ?? '').toList(),
              );
            } catch (_) {
              isCorrect = null;
            }
          } else {
            // T8：无判题能力时，填空本地判错也不能直接塌缩为错误，
            // 保持待确认，由结果页自评补判。
            isCorrect = null;
          }
        }
      } else {
        final judge = _solutionJudge;
        if (judge != null && answer.isNotEmpty) {
          try {
            isCorrect = await judge(
              prompt: PaperSnapshot.prompt(snapshot),
              userAnswer: userAnswer,
              correctAnswer: answer,
              options: options.map((o) => o['text'] ?? '').toList(),
            );
          } catch (_) {
            // 判分失败保持 pending，由结果页自评补判。
            isCorrect = null;
          }
        }
      }

      final score = isCorrect == null ? null : (isCorrect ? points : 0.0);
      final rate = isCorrect == null ? null : (isCorrect ? 1.0 : 0.0);
      final materialId = PaperSnapshot.materialId(snapshot);
      grades[item.id] = _PaperItemGrade(
        userAnswer: userAnswer,
        isCorrect: isCorrect,
        score: score,
        rate: rate,
        points: points,
        questionPartId:
            (snapshot['questionPartId'] ?? snapshot['partId'])?.toString(),
        materialId: materialId.isEmpty ? null : materialId,
        exerciseId: snapshot['exerciseId']?.toString(),
        generationLevel: snapshot['generationLevel'] == null
            ? ExerciseGenerationLevel.strict
            : ExerciseGenerationLevelSpec.parse(snapshot['generationLevel']),
      );
    }

    await db.transaction(() async {
      final attempt = await byId(attemptId);
      if (attempt == null) throw StateError('试卷作答不存在');
      if (attempt.status != 'in_progress') return;
      // 状态条件更新：同一 attempt 只能成功提交一次（并发提交时后到者直接返回）。
      final claimed = await (db.update(db.paperAttempts)
            ..where(
              (t) => t.id.equals(attemptId) & t.status.equals('in_progress'),
            ))
          .write(
        PaperAttemptsCompanion(
          status: const Value('submitted'),
          submittedAt: Value(now),
          durationSeconds: Value(durationSeconds),
          lastActivityAt: Value(now),
        ),
      );
      if (claimed == 0) return;
      for (final item in items) {
        // 幂等：同一题已写入作答明细则跳过，避免重复写 attempts/掌握度。
        final existingItem = await (db.select(db.paperAttemptItems)
              ..where(
                (t) =>
                    t.paperAttemptId.equals(attemptId) &
                    t.paperItemId.equals(item.id),
              ))
            .getSingleOrNull();
        if (existingItem != null) continue;
        final grade = grades[item.id];
        if (grade == null) continue;
        final kpId = item.knowledgePointId;
        final levelWeight = grade.generationLevel.masteryWeight;
        final linkWeight =
            grade.generationLevel.countsAsNewMastery ? levelWeight : 0.0;
        final recorded = await _mastery.recordAttempt(
          attemptId: '$attemptId:${item.id}',
          questionId: item.questionId,
          questionPartId: grade.questionPartId,
          // 7.15：材料题逐小问写 attempts，并记录所属材料，方便材料页回看作答历史。
          materialId: grade.materialId,
          seedQuestionId: item.seedQuestionId,
          exerciseId: grade.exerciseId,
          paperItemId: item.id,
          context: 'paper',
          userAnswer: grade.userAnswer,
          result: grade.isCorrect == null ? 'pending' : 'graded',
          score: grade.score,
          points: grade.points,
          scoreRate: grade.rate,
          isCorrect: grade.isCorrect,
          knowledgePoints: kpId == null || kpId.isEmpty || linkWeight <= 0
              ? const <AttemptKnowledgeLink>[]
              : <AttemptKnowledgeLink>[
                  AttemptKnowledgeLink(
                    knowledgePointId: kpId,
                    role: 'primary',
                    weight: linkWeight,
                  ),
                ],
          createdAt: now,
          recomputeMastery: grade.isCorrect != null,
        );
        await _syncWrongEntry(
          item: item,
          snapshot: PaperSnapshot.decode(item.questionSnapshotJson),
          isCorrect: grade.isCorrect,
          subjectId: paper?.subjectId ?? '',
        );

        await db.into(db.paperAttemptItems).insert(
              PaperAttemptItemsCompanion.insert(
                id: _uuid.v4(),
                paperAttemptId: attemptId,
                paperItemId: item.id,
                userAnswer: Value(grade.userAnswer),
                isCorrect: Value(grade.isCorrect),
                score: Value(grade.score),
                attemptId: Value(recorded.attemptId),
              ),
            );
      }
      await _refreshAttemptTotals(
        attemptId,
        submittedAt: now,
        durationSeconds: durationSeconds,
      );
    });
    return (await byId(attemptId))!;
  }

  /// 7.13：结果页对解答题进行「我答对了 / 我答错了」自评。
  /// 会补写掌握度、复习计划，并重新汇总卷面成绩；已判定的题目不会被覆盖。
  Future<PaperAttemptRow> selfAssessItem({
    required String attemptId,
    required String paperItemId,
    required bool correct,
  }) async {
    final now = _clock();
    await db.transaction(() async {
      final attempt = await byId(attemptId);
      if (attempt == null) throw StateError('试卷作答不存在');
      final row = await (db.select(db.paperAttemptItems)
            ..where((t) =>
                t.paperAttemptId.equals(attemptId) &
                t.paperItemId.equals(paperItemId)))
          .getSingleOrNull();
      if (row == null || row.isCorrect != null) return;
      final item = await _papers.itemById(paperItemId);
      final points = item?.points ?? 5.0;
      final score = correct ? points : 0.0;
      final rate = correct ? 1.0 : 0.0;
      final kpId = item?.knowledgePointId;
      final paper = await _papers.byId(attempt.paperId);
      final updated = await (db.update(db.paperAttemptItems)
            ..where((t) => t.id.equals(row.id) & t.isCorrect.isNull()))
          .write(PaperAttemptItemsCompanion(
        isCorrect: Value(correct),
        score: Value(score),
      ));
      if (updated == 0) return;
      final attemptRef = row.attemptId;
      if (attemptRef != null) {
        await (db.update(db.attempts)..where((t) => t.id.equals(attemptRef)))
            .write(AttemptsCompanion(
          // D2：试卷自评属于 self_assess（权重 0.3），不推进复习计划。
          context: const Value('self_assess'),
          result: const Value('graded'),
          isCorrect: Value(correct),
          score: Value(score),
          points: Value(points),
          scoreRate: Value(rate),
        ));
        if (kpId != null && kpId.isNotEmpty) {
          await _mastery.recomputePoint(kpId, now: now);
        }
      }
      if (item != null) {
        await _syncWrongEntry(
          item: item,
          snapshot: PaperSnapshot.decode(item.questionSnapshotJson),
          isCorrect: correct,
          subjectId: paper?.subjectId ?? '',
        );
      }
      final itemRows = await itemsOf(attemptId);
      var earned = 0.0;
      var correctCount = 0;
      for (final r in itemRows) {
        if (r.isCorrect == true) {
          correctCount++;
          earned += r.score ?? 0;
        }
      }
      await (db.update(db.paperAttempts)..where((t) => t.id.equals(attemptId)))
          .write(PaperAttemptsCompanion(
        totalScore: Value(earned),
        correctCount: Value(correctCount),
        totalCount: Value(itemRows.length),
      ));
    });
    return (await byId(attemptId))!;
  }

  /// U10：对已判定的试卷题目改判。
  ///
  /// 与自评不同，这里会覆盖已有判定并同步：
  /// - 卷面作答明细、总分、关联 attempts 与掌握度；
  /// - 错题本次错次：改错递增；改对只撤销本次错次，普通已有错题不删除，
  ///   变式错题归零时软删除保留历史。
  Future<PaperAttemptRow> regradeItem({
    required String attemptId,
    required String paperItemId,
    required bool correct,
  }) async {
    final now = _clock();
    await db.transaction(() async {
      final attempt = await byId(attemptId);
      if (attempt == null) throw StateError('试卷作答不存在');
      final row = await (db.select(db.paperAttemptItems)
            ..where((t) =>
                t.paperAttemptId.equals(attemptId) &
                t.paperItemId.equals(paperItemId)))
          .getSingleOrNull();
      if (row == null) throw StateError('该题尚未作答，无法改判');
      if (row.isCorrect == null) throw StateError('题目尚未判定，请先自评');
      if (row.isCorrect == correct) return;
      final item = await _papers.itemById(paperItemId);
      final points = item?.points ?? 5.0;
      final score = correct ? points : 0.0;
      final rate = correct ? 1.0 : 0.0;
      final kpId = item?.knowledgePointId;
      final paper = await _papers.byId(attempt.paperId);
      await (db.update(db.paperAttemptItems)..where((t) => t.id.equals(row.id)))
          .write(PaperAttemptItemsCompanion(
        isCorrect: Value(correct),
        score: Value(score),
      ));
      final attemptRef = row.attemptId;
      if (attemptRef != null) {
        await (db.update(db.attempts)..where((t) => t.id.equals(attemptRef)))
            .write(AttemptsCompanion(
          // 人工改判属于 self_assess，不推进复习计划。
          context: const Value('self_assess'),
          result: const Value('graded'),
          isCorrect: Value(correct),
          score: Value(score),
          points: Value(points),
          scoreRate: Value(rate),
        ));
        if (kpId != null && kpId.isNotEmpty) {
          await _mastery.recomputePoint(kpId, now: now);
        }
      }
      if (item != null) {
        await _syncWrongEntry(
          item: item,
          snapshot: PaperSnapshot.decode(item.questionSnapshotJson),
          isCorrect: correct,
          subjectId: paper?.subjectId ?? '',
          regrade: true,
          previousIsCorrect: row.isCorrect,
          userAnswer: row.userAnswer ?? '',
        );
      }
      await _refreshAttemptTotals(
        attemptId,
        submittedAt: attempt.submittedAt,
        durationSeconds: attempt.durationSeconds,
      );
    });
    return (await byId(attemptId))!;
  }

  Future<void> _refreshAttemptTotals(
    String attemptId, {
    DateTime? submittedAt,
    int? durationSeconds,
  }) async {
    final rows = await itemsOf(attemptId);
    var earned = 0.0;
    var correctCount = 0;
    for (final r in rows) {
      if (r.isCorrect == true) {
        correctCount++;
        earned += r.score ?? 0;
      }
    }
    await (db.update(db.paperAttempts)..where((t) => t.id.equals(attemptId)))
        .write(PaperAttemptsCompanion(
      status: const Value('submitted'),
      submittedAt: Value(submittedAt),
      totalScore: Value(earned),
      correctCount: Value(correctCount),
      totalCount: Value(rows.length),
      durationSeconds: Value(durationSeconds),
    ));
  }

  Future<void> _syncWrongEntry({
    required PaperItemRow item,
    required Map<String, dynamic> snapshot,
    required bool? isCorrect,
    required String subjectId,
    bool regrade = false,
    bool? previousIsCorrect,
    String userAnswer = '',
  }) async {
    if (isCorrect == null) return;
    if (item.source != 'variant') {
      // 原题答错不重复建题，只更新原题错次、下次复习时间与掌握度（掌握度已由 recordAttempt 回写）。
      if (isCorrect) {
        if (!regrade || previousIsCorrect != false) return;
        // 从错改对：只撤销本次错次，不删除已有错题记录。
        final questionId = (item.questionId ?? '').trim();
        if (questionId.isEmpty) return;
        final existing = await (db.select(db.questionRecords)
              ..where((t) => t.id.equals(questionId)))
            .getSingleOrNull();
        if (existing == null) return;
        final remaining =
            existing.reviewCount > 0 ? existing.reviewCount - 1 : 0;
        await (db.update(db.questionRecords)
              ..where((t) => t.id.equals(questionId)))
            .write(QuestionRecordsCompanion(
          reviewCount: Value(remaining),
          updatedAt: Value(_clock()),
        ));
        return;
      }
      final questionId = (item.questionId ?? '').trim();
      if (questionId.isEmpty) return;
      final existing = await (db.select(db.questionRecords)
            ..where((t) => t.id.equals(questionId)))
          .getSingleOrNull();
      if (existing == null) return;
      await (db.update(db.questionRecords)
            ..where((t) => t.id.equals(questionId)))
          .write(QuestionRecordsCompanion(
        reviewCount: Value(existing.reviewCount + 1),
        nextReviewAt: Value(_clock().add(const Duration(days: 1))),
        updatedAt: Value(_clock()),
      ));
      return;
    }
    final answer = item.answerSnapshot.trim().isNotEmpty
        ? item.answerSnapshot.trim()
        : PaperSnapshot.answer(snapshot);
    final exerciseId = snapshot['exerciseId']?.toString() ?? '';
    await _variantWrong.applyOutcome(
      exerciseId: exerciseId,
      prompt: PaperSnapshot.prompt(snapshot),
      options: PaperSnapshot.options(snapshot)
          .map((o) => Map<String, dynamic>.from(o))
          .toList(),
      answer: answer,
      explanation: PaperSnapshot.explanation(snapshot),
      knowledgePointId: item.knowledgePointId,
      originalQuestionId: snapshot['originalQuestionId']?.toString(),
      subjectId: subjectId,
      questionType: PaperSnapshot.questionType(snapshot),
      difficulty: snapshot['difficulty']?.toString() ?? 'standard',
      isCorrect: isCorrect,
      regrade: regrade,
      userAnswer: userAnswer,
    );
  }
}

class _PaperItemGrade {
  const _PaperItemGrade({
    required this.userAnswer,
    required this.isCorrect,
    required this.score,
    required this.rate,
    required this.points,
    required this.questionPartId,
    required this.materialId,
    required this.exerciseId,
    required this.generationLevel,
  });

  final String userAnswer;
  final bool? isCorrect;
  final double? score;
  final double? rate;
  final double points;
  final String? questionPartId;
  final String? materialId;
  final String? exerciseId;
  final ExerciseGenerationLevel generationLevel;
}
