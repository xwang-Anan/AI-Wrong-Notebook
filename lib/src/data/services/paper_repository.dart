import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

/// T15：试卷列表生命周期摘要（草稿 / 待做 / 已完成归档）。
class PaperSummary {
  const PaperSummary({
    required this.paper,
    required this.subjectName,
    required this.questionCount,
    required this.attemptCount,
    required this.latestSubmittedAttempt,
  });

  final PaperRow paper;
  final String subjectName;
  final int questionCount;
  final int attemptCount;
  final PaperAttemptRow? latestSubmittedAttempt;

  bool get hasSubmittedAttempt => latestSubmittedAttempt != null;
  bool get isDraft => paper.status == 'draft' && !hasSubmittedAttempt;
  bool get isCompleted => hasSubmittedAttempt;
  bool get isPending => !isDraft && !isCompleted;
}

enum PaperLifecycleSegment { draft, pending, completed }

/// 7.7 / 7.12：试卷与题目快照的持久化，以及卷面换题、删题、排序后的重新计分。
class PaperRepository {
  PaperRepository(this.db, {DateTime Function()? clock, Uuid? uuid})
      : _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  final AppDatabase db;
  final DateTime Function() _clock;
  final Uuid _uuid;

  Future<PaperRow> createPaper({
    required PaperBlueprint blueprint,
    required List<PaperSelectedItem> items,
    String source = 'generated',
    String status = 'ready',
    String note = '',
  }) async {
    final now = _clock();
    final paperId = _uuid.v4();
    await db.transaction(() async {
      await db.into(db.papers).insert(
            PapersCompanion.insert(
              id: paperId,
              title: blueprint.title,
              source: Value(source),
              status: Value(status),
              note: Value(note),
              subjectId: Value(blueprint.subjectId),
              blueprintJson: Value(jsonEncode(blueprint.toJson())),
              totalScore: Value(blueprint.totalScore),
              durationMin: Value(blueprint.durationMin),
              createdAt: now,
              updatedAt: now,
            ),
          );
      for (var i = 0; i < items.length; i++) {
        final item = items[i];
        final c = item.candidate;
        await db.into(db.paperItems).insert(
              PaperItemsCompanion.insert(
                id: _uuid.v4(),
                paperId: paperId,
                questionId: Value(c.questionId),
                seedQuestionId: Value(c.seedQuestionId),
                source: Value(c.source),
                sortOrder: Value(i + 1),
                questionSnapshotJson: Value(jsonEncode(<String, dynamic>{
                  ...c.snapshot,
                  'source': c.source,
                  'knowledgePointName':
                      c.snapshot['knowledgePointName'] ?? c.knowledgePointId,
                  'selectionReason': item.reason,
                  'selectionReasonLabel': _selectionReasonLabel(item, now),
                })),
                answerSnapshot: Value(c.answer),
                knowledgePointId: Value(c.knowledgePointId),
                unitId: Value(c.unitId),
                points: Value(item.points),
              ),
            );
      }
    });
    return (await byId(paperId))!;
  }

  Future<PaperRow?> byId(String paperId) {
    return (db.select(db.papers)..where((t) => t.id.equals(paperId)))
        .getSingleOrNull();
  }

  Future<List<PaperRow>> listPapers({String? subjectId}) {
    final query = db.select(db.papers)
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    if (subjectId != null && subjectId.isNotEmpty) {
      query.where((t) => t.subjectId.equals(subjectId));
    }
    return query.get();
  }

  /// T15：列表卡片需要科目名、题量、作答与日期；完成/归档以是否存在已提交
  /// 作答为准，不修改历史试卷快照的 status 语义。
  Future<List<PaperSummary>> listSummaries({
    String? subjectId,
    String query = '',
  }) async {
    final papers = await listPapers(subjectId: subjectId);
    final subjects = await db.select(db.subjects).get();
    final overrides = await db.select(db.subjectOverrides).get();
    final subjectNames = <String, String>{
      for (final row in subjects) row.id: row.name,
    };
    for (final row in overrides) {
      final customName = (row.customName ?? '').trim();
      if (customName.isNotEmpty) subjectNames[row.subjectId] = customName;
    }
    final needle = query.trim().toLowerCase();
    final result = <PaperSummary>[];
    for (final paper in papers) {
      if (needle.isNotEmpty && !paper.title.toLowerCase().contains(needle)) {
        continue;
      }
      final items = await itemsOf(paper.id);
      final attempts = await (db.select(db.paperAttempts)
            ..where((t) => t.paperId.equals(paper.id))
            ..orderBy([(t) => OrderingTerm.desc(t.startedAt)]))
          .get();
      PaperAttemptRow? latestSubmitted;
      for (final attempt in attempts) {
        if (attempt.status == 'submitted' && attempt.submittedAt != null) {
          latestSubmitted = attempt;
          break;
        }
      }
      result.add(PaperSummary(
        paper: paper,
        subjectName: subjectNames[paper.subjectId] ?? paper.subjectId,
        questionCount: items.length,
        attemptCount: attempts.length,
        latestSubmittedAttempt: latestSubmitted,
      ));
    }
    return result;
  }

  /// T15：同一蓝图重复生成提示已有未做卷。比较时忽略随机种子与标题，
  /// 仅有未提交（草稿或待做）的同蓝图试卷才算“已有未做卷”。
  Future<PaperRow?> findOpenPaperByBlueprint(PaperBlueprint blueprint) async {
    final target = _blueprintFingerprint(blueprint.toJson());
    final papers = await listPapers();
    for (final paper in papers) {
      final attempts = await (db.select(db.paperAttempts)
            ..where((t) => t.paperId.equals(paper.id)))
          .get();
      if (attempts
          .any((a) => a.status == 'submitted' && a.submittedAt != null)) {
        continue;
      }
      try {
        final decoded = jsonDecode(paper.blueprintJson);
        if (decoded is! Map) continue;
        if (_blueprintFingerprint(Map<String, dynamic>.from(decoded)) ==
            target) {
          return paper;
        }
      } catch (_) {
        // 旧卷蓝图 JSON 损坏时不影响其它卷的重复检测。
        continue;
      }
    }
    return null;
  }

  static String _blueprintFingerprint(Map<String, dynamic> json) {
    final copy = Map<String, dynamic>.from(json)
      ..remove('randomSeed')
      ..remove('title');
    return jsonEncode(copy);
  }

  Future<List<PaperItemRow>> itemsOf(String paperId) {
    return (db.select(db.paperItems)
          ..where((t) => t.paperId.equals(paperId))
          ..orderBy([
            (t) => OrderingTerm.asc(t.sortOrder),
            (t) => OrderingTerm.asc(t.id),
          ]))
        .get();
  }

  Future<void> deletePaper(String paperId) async {
    await db.transaction(() async {
      await (db.delete(db.paperItems)..where((t) => t.paperId.equals(paperId)))
          .go();
      await (db.delete(db.papers)..where((t) => t.id.equals(paperId))).go();
    });
  }

  /// T15：删卷连同作答记录。刻意不重建掌握度：作答已写入的掌握度不回滚，
  /// 调用方必须在二次确认文案中明示这一点。
  Future<void> deletePaperWithAttempts(String paperId) async {
    await db.transaction(() async {
      final items = await itemsOf(paperId);
      final itemIds = items.map((item) => item.id).toList();
      if (itemIds.isNotEmpty) {
        final attemptRows = await (db.select(db.attempts)
              ..where((t) => t.paperItemId.isIn(itemIds)))
            .get();
        final attemptIds = attemptRows.map((row) => row.id).toList();
        if (attemptIds.isNotEmpty) {
          await (db.delete(db.attemptKnowledgePoints)
                ..where((t) => t.attemptId.isIn(attemptIds)))
              .go();
          await (db.delete(db.attempts)..where((t) => t.id.isIn(attemptIds)))
              .go();
        }
      }
      final paperAttemptsRows = await (db.select(db.paperAttempts)
            ..where((t) => t.paperId.equals(paperId)))
          .get();
      final paperAttemptIds = paperAttemptsRows.map((row) => row.id).toList();
      if (paperAttemptIds.isNotEmpty) {
        await (db.delete(db.paperAttemptItems)
              ..where((t) => t.paperAttemptId.isIn(paperAttemptIds)))
            .go();
      }
      await (db.delete(db.paperAttempts)
            ..where((t) => t.paperId.equals(paperId)))
          .go();
      await (db.delete(db.paperItems)..where((t) => t.paperId.equals(paperId)))
          .go();
      await (db.delete(db.papers)..where((t) => t.id.equals(paperId))).go();
    });
  }

  Future<PaperItemRow?> itemById(String itemId) {
    return (db.select(db.paperItems)..where((t) => t.id.equals(itemId)))
        .getSingleOrNull();
  }

  /// 7.10：单题换题（保留快照），不整卷重来。
  Future<void> replaceItem({
    required String itemId,
    required PaperCandidate candidate,
  }) async {
    final existing = await itemById(itemId);
    if (existing == null) return;
    await (db.update(db.paperItems)..where((t) => t.id.equals(itemId))).write(
      PaperItemsCompanion(
        questionId: Value(candidate.questionId),
        seedQuestionId: Value(candidate.seedQuestionId),
        source: Value(candidate.source),
        questionSnapshotJson: Value(jsonEncode(<String, dynamic>{
          ...candidate.snapshot,
          'source': candidate.source,
          'knowledgePointName': candidate.snapshot['knowledgePointName'] ??
              candidate.knowledgePointId,
          'selectionReason': 'replaced',
          'selectionReasonLabel': '手动换题',
        })),
        answerSnapshot: Value(candidate.answer),
        knowledgePointId: Value(candidate.knowledgePointId),
        unitId: Value(candidate.unitId),
      ),
    );
    await _touch(existing.paperId);
  }

  /// 7.12：删题后重排，并重新计算总分。
  Future<void> removeItem(String itemId) async {
    final existing = await itemById(itemId);
    if (existing == null) return;
    await db.transaction(() async {
      await (db.delete(db.paperItems)..where((t) => t.id.equals(itemId))).go();
      await _renumber(existing.paperId);
      await _recalculateTotal(existing.paperId);
    });
  }

  Future<void> reorderItems({
    required String paperId,
    required List<String> orderedItemIds,
  }) async {
    await db.transaction(() async {
      for (var i = 0; i < orderedItemIds.length; i++) {
        await (db.update(db.paperItems)
              ..where((t) =>
                  t.id.equals(orderedItemIds[i]) & t.paperId.equals(paperId)))
            .write(PaperItemsCompanion(sortOrder: Value(i + 1)));
      }
      await _touch(paperId);
    });
  }

  Future<void> updateItemPoints({
    required String itemId,
    required double points,
  }) async {
    final existing = await itemById(itemId);
    if (existing == null) return;
    await db.transaction(() async {
      await (db.update(db.paperItems)..where((t) => t.id.equals(itemId)))
          .write(PaperItemsCompanion(points: Value(points)));
      await _recalculateTotal(existing.paperId);
    });
  }

  Future<void> updateItemAnswer({
    required String itemId,
    required String answerSnapshot,
  }) async {
    await (db.update(db.paperItems)..where((t) => t.id.equals(itemId)))
        .write(PaperItemsCompanion(answerSnapshot: Value(answerSnapshot)));
  }

  /// 重新汇总试卷总分（用于换题/改分后的卷面重算）。
  Future<void> recalculateTotal(String paperId) async {
    await db.transaction(() async {
      await _recalculateTotal(paperId);
    });
  }

  Future<void> _recalculateTotal(String paperId) async {
    final items = await itemsOf(paperId);
    final total =
        items.fold<double>(0, (sum, item) => sum + (item.points ?? 0));
    await _touch(paperId, totalScore: total);
  }

  Future<void> _renumber(String paperId) async {
    final items = await itemsOf(paperId);
    for (var i = 0; i < items.length; i++) {
      await (db.update(db.paperItems)..where((t) => t.id.equals(items[i].id)))
          .write(PaperItemsCompanion(sortOrder: Value(i + 1)));
    }
  }

  Future<void> _touch(String paperId, {double? totalScore}) async {
    await (db.update(db.papers)..where((t) => t.id.equals(paperId))).write(
      PapersCompanion(
        updatedAt: Value(_clock()),
        totalScore:
            totalScore == null ? const Value.absent() : Value(totalScore),
      ),
    );
  }

  /// G6：把技术性入选原因转成学生能读懂的理由（只使用真实信号）。
  static String _selectionReasonLabel(PaperSelectedItem item, DateTime at) {
    final reason = item.reason;
    final c = item.candidate;
    if (reason == 'originalMinRatio') return '原题保底比例';
    if (reason == 'blueprint:difficulty+source') return '同时满足难度与来源目标';
    if (reason.startsWith('difficulty:')) {
      return '难度目标（${reason.substring('difficulty:'.length)}）';
    }
    if (reason.startsWith('source:')) {
      return '来源目标（${reason.substring('source:'.length)}）';
    }
    if (reason.startsWith('questionType:')) {
      return '题型目标（${reason.substring('questionType:'.length)}）';
    }
    final signals = <String>[];
    if (c.nextReviewAt != null && !c.nextReviewAt!.isAfter(at)) {
      signals.add('复习到期');
    }
    if (c.masteryScore >= 0 && c.masteryScore < 0.6) {
      signals.add('掌握度偏低');
    }
    if (c.lastCorrect == false) signals.add('最近出错');
    if (c.wrongCount > 0) signals.add('错题 ${c.wrongCount} 次');
    if (c.paperUseCount == 0) signals.add('尚未组卷');
    if (signals.isEmpty) return '综合优先级';
    return '综合优先级：${signals.join('、')}';
  }
}
