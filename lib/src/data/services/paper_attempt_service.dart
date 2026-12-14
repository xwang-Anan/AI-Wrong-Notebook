import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';
import 'package:smart_wrong_notebook/src/domain/services/seed_answer_judge.dart';

import 'mastery_service.dart';
import 'paper_repository.dart';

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
  })  : _mastery = mastery ?? MasteryService(db, clock: clock, uuid: uuid),
        _papers = papers ?? PaperRepository(db, clock: clock, uuid: uuid),
        _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid(),
        _solutionJudge = solutionJudge;

  final AppDatabase db;
  final MasteryService _mastery;
  final PaperRepository _papers;
  final DateTime Function() _clock;
  final Uuid _uuid;
  final PaperSolutionJudge? _solutionJudge;

  /// 重新进入试卷时，在宽限期内继续上次作答；超时则结束旧作答并开启新的一次。
  static const Duration resumeGrace = Duration(seconds: 60);

  Future<PaperAttemptRow?> byId(String attemptId) {
    return (db.select(db.paperAttempts)
          ..where((t) => t.id.equals(attemptId)))
        .getSingleOrNull();
  }

  Future<PaperAttemptRow?> currentAttempt(String paperId) {
    return (db.select(db.paperAttempts)
          ..where((t) => t.paperId.equals(paperId) & t.status.equals('in_progress'))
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
          ..where((t) => t.paperId.equals(paperId) & t.status.equals('submitted'))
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

  /// 开始（或继续）一份试卷的作答。若存在未提交且仍在宽限期内的作答，直接返回；
  /// 超过宽限期的旧作答会被标记为 abandoned，并新建一次作答。
  Future<PaperAttemptRow> startAttempt(String paperId) async {
    final now = _clock();
    final existing = await currentAttempt(paperId);
    if (existing != null) {
      if (now.difference(existing.startedAt) <= resumeGrace) {
        return existing;
      }
      await (db.update(db.paperAttempts)
            ..where((t) => t.id.equals(existing.id)))
          .write(const PaperAttemptsCompanion(status: Value('abandoned')));
    }
    final items = await _papers.itemsOf(paperId);
    final id = _uuid.v4();
    await db.into(db.paperAttempts).insert(
          PaperAttemptsCompanion.insert(
            id: id,
            paperId: paperId,
            startedAt: now,
            totalCount: Value(items.length),
          ),
        );
    return (await byId(id))!;
  }

  /// 7.13：提交整卷。answers 为 paperItemId → 用户作答文本。
  Future<PaperAttemptRow> submitAttempt({
    required String attemptId,
    required Map<String, String> answers,
    int? durationSeconds,
  }) async {
    final attempt = await byId(attemptId);
    if (attempt == null) throw StateError('试卷作答不存在');
    if (attempt.status != 'in_progress') return attempt;
    final items = await _papers.itemsOf(attempt.paperId);
    final now = _clock();

    for (final item in items) {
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
      } else if (type == 'choice' || type == 'fill') {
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
            isCorrect = null;
          }
        }
      }

      final score = isCorrect == null ? null : (isCorrect ? points : 0.0);
      final kpId = item.knowledgePointId;
      final recorded = await _mastery.recordAttempt(
        questionId: item.questionId,
        questionPartId: (snapshot['questionPartId'] ?? snapshot['partId'])
            ?.toString(),
        // 7.15：材料题逐小问写 attempts，并记录所属材料，方便材料页回看作答历史。
        materialId: () {
          final id = PaperSnapshot.materialId(snapshot);
          return id.isEmpty ? null : id;
        }(),
        seedQuestionId: item.seedQuestionId,
        exerciseId: snapshot['exerciseId']?.toString(),
        paperItemId: item.id,
        context: 'paper',
        userAnswer: userAnswer,
        result: isCorrect == null ? 'pending' : 'graded',
        score: score,
        isCorrect: isCorrect,
        knowledgePoints: kpId == null || kpId.isEmpty
            ? const <AttemptKnowledgeLink>[]
            : <AttemptKnowledgeLink>[
                AttemptKnowledgeLink(knowledgePointId: kpId, role: 'primary'),
              ],
        createdAt: now,
        recomputeMastery: isCorrect != null,
      );

      await db.into(db.paperAttemptItems).insert(
            PaperAttemptItemsCompanion.insert(
              id: _uuid.v4(),
              paperAttemptId: attemptId,
              paperItemId: item.id,
              userAnswer: Value(userAnswer),
              isCorrect: Value(isCorrect),
              score: Value(score),
              attemptId: Value(recorded.attemptId),
            ),
          );
    }

    await _refreshAttemptTotals(attemptId, submittedAt: now, durationSeconds: durationSeconds);
    return (await byId(attemptId))!;
  }

  /// 7.13：结果页对解答题进行「我答对了 / 我答错了」自评。
  /// 会补写掌握度、复习计划，并重新汇总卷面成绩；已判定的题目不会被覆盖。
  Future<PaperAttemptRow> selfAssessItem({
    required String attemptId,
    required String paperItemId,
    required bool correct,
  }) async {
    final attempt = await byId(attemptId);
    if (attempt == null) throw StateError('试卷作答不存在');
    final row = await (db.select(db.paperAttemptItems)
          ..where((t) =>
              t.paperAttemptId.equals(attemptId) &
              t.paperItemId.equals(paperItemId)))
        .getSingleOrNull();
    if (row == null || row.isCorrect != null) return attempt;

    final item = await _papers.itemById(paperItemId);
    final points = item?.points ?? 5.0;
    final score = correct ? points : 0.0;
    final kpId = item?.knowledgePointId;

    await db.transaction(() async {
      await (db.update(db.paperAttemptItems)
            ..where((t) => t.id.equals(row.id)))
          .write(PaperAttemptItemsCompanion(
        isCorrect: Value(correct),
        score: Value(score),
      ));
      final attemptRef = row.attemptId;
      if (attemptRef != null) {
        await (db.update(db.attempts)..where((t) => t.id.equals(attemptRef)))
            .write(AttemptsCompanion(
          result: const Value('graded'),
          isCorrect: Value(correct),
          score: Value(score),
        ));
        if (kpId != null && kpId.isNotEmpty) {
          await _mastery.recomputePoint(kpId, now: _clock());
          await _mastery.applyGradedOutcome(kpId, _clock(), correct: correct);
        }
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
      await (db.update(db.paperAttempts)
            ..where((t) => t.id.equals(attemptId)))
          .write(PaperAttemptsCompanion(
        totalScore: Value(earned),
        correctCount: Value(correctCount),
        totalCount: Value(itemRows.length),
      ));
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
    await (db.update(db.paperAttempts)
          ..where((t) => t.id.equals(attemptId)))
        .write(PaperAttemptsCompanion(
      status: const Value('submitted'),
      submittedAt: Value(submittedAt),
      totalScore: Value(earned),
      correctCount: Value(correctCount),
      totalCount: Value(rows.length),
      durationSeconds: Value(durationSeconds),
    ));
  }
}
