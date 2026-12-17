import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';

/// H2：知识点掌握筛选（默认未掌握）。
enum NotebookPointFilter { all, unmastered, mastered }

/// H4：左栏排序方式。
enum NotebookPointSort { priority, chapter }

/// H4：知识点行内展示的未掌握先修点。
class NotebookPrerequisite {
  const NotebookPrerequisite({
    required this.id,
    required this.name,
    required this.subjectId,
  });

  final String id;
  final String name;
  final String subjectId;
}

/// H1–H4：左栏单个知识点摘要（只包含已有错题涉及的知识点）。
class NotebookPointSummary {
  const NotebookPointSummary({
    required this.id,
    required this.name,
    required this.subject,
    required this.subjectId,
    required this.grade,
    required this.semester,
    required this.domain,
    required this.questionCount,
    required this.lastWrongAt,
    required this.lastAttemptAt,
    required this.evidenceCount,
    required this.masteryScore,
    required this.cause,
    required this.band,
    required this.consecutiveCorrect,
    required this.lastAttemptWrong,
    required this.demotedFromMastered,
    required this.due,
    required this.unmasteredPrerequisites,
    required this.questionIds,
    this.isPending = false,
  });

  final String id;
  final String name;
  final Subject subject;
  final String subjectId;
  final int grade;
  final String semester;
  final String domain;
  final int questionCount;
  final DateTime? lastWrongAt;
  final DateTime? lastAttemptAt;
  final int evidenceCount;
  final double? masteryScore;
  final String cause;
  final MasteryBand band;
  final int consecutiveCorrect;
  final bool lastAttemptWrong;
  final bool demotedFromMastered;
  final bool due;
  final List<NotebookPrerequisite> unmasteredPrerequisites;
  final Set<String> questionIds;
  final bool isPending;

  bool get mastered => !isPending &&
      evidenceCount > 0 &&
      band == MasteryBand.mastered;
  bool get hasEvidence => evidenceCount > 0;
  bool get pinned => lastAttemptWrong || demotedFromMastered;

  bool matches(NotebookPointFilter filter) {
    switch (filter) {
      case NotebookPointFilter.all:
        return true;
      case NotebookPointFilter.unmastered:
        return !mastered;
      case NotebookPointFilter.mastered:
        return mastered;
    }
  }
}

class NotebookSubjectGroup {
  const NotebookSubjectGroup({
    required this.subject,
    required this.points,
    required this.pending,
  });

  final Subject subject;
  final List<NotebookPointSummary> points;
  final NotebookPointSummary pending;
}

/// H1/H6：错题本知识点索引，左栏与右栏过滤共用同一份题目 ID 映射。
class NotebookKnowledgeIndex {
  const NotebookKnowledgeIndex({
    required this.groups,
    required this.pointsById,
    required this.pendingQuestionIds,
    required this.subjects,
    this.warning,
  });

  static const String pendingId = '__notebook_pending__';

  final List<NotebookSubjectGroup> groups;
  final Map<String, NotebookPointSummary> pointsById;
  final Set<String> pendingQuestionIds;
  final List<Subject> subjects;
  final String? warning;

  bool get isEmpty => groups.isEmpty;

  NotebookPointSummary? point(String id) => pointsById[id];

  List<NotebookPointSummary> pointsFor(
    NotebookPointFilter filter, {
    Subject? subject,
  }) {
    final out = <NotebookPointSummary>[];
    for (final group in groups) {
      if (subject != null && group.subject != subject) continue;
      for (final point in group.points) {
        if (point.matches(filter) && !out.any((p) => p.id == point.id)) {
          out.add(point);
        }
      }
      if (group.pending.questionCount > 0 &&
          group.pending.matches(filter)) {
        out.add(group.pending);
      }
    }
    return out;
  }

  int masteredCount({Subject? subject}) =>
      pointsFor(NotebookPointFilter.mastered, subject: subject).length;

  int unmasteredCount({Subject? subject}) {
    final points = pointsFor(NotebookPointFilter.all, subject: subject);
    return points.where((p) => !p.mastered).length;
  }

  int allCount({Subject? subject}) =>
      pointsFor(NotebookPointFilter.all, subject: subject).length;

  List<NotebookPointSummary> sortedFor(
    NotebookPointFilter filter, {
    Subject? subject,
    NotebookPointSort sort = NotebookPointSort.priority,
  }) {
    final points = pointsFor(filter, subject: subject);
    points.sort((a, b) => NotebookKnowledgeService.comparePoints(a, b, sort));
    return points;
  }
}

/// H1–H4：把错题题库与知识点主数据合并成「按学科 → 已有错题知识点」索引。
class NotebookKnowledgeService {
  NotebookKnowledgeService(this.db);

  final AppDatabase db;

  Future<NotebookKnowledgeIndex> load({
    required List<QuestionRecord> questions,
    DateTime? now,
  }) async {
    final reference = now ?? DateTime.now();
    final active = questions
        .where((q) => q.deletedAt == null)
        .toList(growable: false);
    if (active.isEmpty) {
      return const NotebookKnowledgeIndex(
        groups: <NotebookSubjectGroup>[],
        pointsById: <String, NotebookPointSummary>{},
        pendingQuestionIds: <String>{},
        subjects: <Subject>[],
      );
    }
    final qById = <String, QuestionRecord>{
      for (final q in active) q.id: q,
    };
    final qids = qById.keys.toList();
    final taxonomySubjectByQuestion = <String, String>{};
    for (final q in active) {
      final explicit = (q.subjectId ?? '').trim();
      final sid = explicit.isNotEmpty
          ? explicit
          : taxonomySubjectIdFor(q.subject, grade: q.grade);
      if (sid != null) taxonomySubjectByQuestion[q.id] = sid;
    }
    final subjectIds = taxonomySubjectByQuestion.values.toSet();
    final repo = TaxonomyRepository(db);
    final allPointRows = <String, KnowledgePointRow>{};
    for (final sid in subjectIds) {
      for (final point in await repo.listVisiblePoints(subjectId: sid)) {
        if (point.type == 'fallback' || point.source == 'fallback') continue;
        allPointRows[point.id] = point;
      }
    }

    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.isIn(qids)))
        .get();
    final visiblePointIdsByQuestion = <String, Set<String>>{};
    for (final link in links) {
      if (allPointRows.containsKey(link.knowledgePointId)) {
        visiblePointIdsByQuestion
            .putIfAbsent(link.questionId, () => <String>{})
            .add(link.knowledgePointId);
      }
    }
    final pointQuestionIds = <String, Set<String>>{};
    final pendingBySubject = <Subject, Set<String>>{};
    for (final q in active) {
      final pointIds = visiblePointIdsByQuestion[q.id] ?? const <String>{};
      if (pointIds.isEmpty) {
        // H4：未关联 / 仅关联兜底点 / 关联到隐藏或合并点的题，归入待整理桶。
        pendingBySubject.putIfAbsent(q.subject, () => <String>{}).add(q.id);
        continue;
      }
      for (final pointId in pointIds) {
        pointQuestionIds
            .putIfAbsent(pointId, () => <String>{})
            .add(q.id);
      }
    }
    final pointIds = pointQuestionIds.keys.toSet();
    if (pointIds.isEmpty) {
      return _buildIndex(
        active: active,
        points: const <NotebookPointSummary>[],
        pendingBySubject: pendingBySubject,
        reference: reference,
      );
    }

    final prereqRows = await (db.select(db.knowledgePrerequisites)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final prereqIds = <String>{
      for (final row in prereqRows) row.prerequisiteId,
    };
    final hiddenIds = <String>{
      for (final row in await (db.select(db.knowledgePointOverrides)
            ..where((t) => t.hidden.equals(true)))
          .get())
        row.knowledgePointId,
    };
    final missingPrereqIds = prereqIds
        .where((id) => !allPointRows.containsKey(id) && !hiddenIds.contains(id))
        .toList();
    if (missingPrereqIds.isNotEmpty) {
      final rows = await (db.select(db.knowledgePoints)
            ..where((t) => t.id.isIn(missingPrereqIds) & t.isActive.equals(true)))
          .get();
      for (final row in rows) {
        if (row.type == 'fallback' || row.source == 'fallback') continue;
        allPointRows[row.id] = row;
      }
    }

    final masteryIds = <String>{...pointIds, ...prereqIds};
    final masteryByPoint = await _computeMastery(
      masteryIds,
      reference: reference,
    );
    final scheduleRows = await (db.select(db.knowledgePointSchedules)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final nextReviewByPoint = <String, DateTime?>{
      for (final row in scheduleRows)
        row.knowledgePointId: row.nextReviewAt,
    };

    final points = <NotebookPointSummary>[];
    for (final pointId in pointIds) {
      final point = allPointRows[pointId];
      if (point == null) continue;
      final pointQids = pointQuestionIds[pointId] ?? const <String>{};
      final linkedQuestions = <QuestionRecord>[
        for (final id in pointQids)
          if (qById[id] != null) qById[id]!,
      ];
      if (linkedQuestions.isEmpty) continue;
      final snapshot = masteryByPoint[pointId] ??
          const MasterySnapshot(
            score: 0,
            evidenceCount: 0,
            cause: '暂无作答证据',
            band: MasteryBand.weak,
          );
      var lastWrongAt = linkedQuestions.first.createdAt;
      for (final q in linkedQuestions) {
        if (q.createdAt.isAfter(lastWrongAt)) lastWrongAt = q.createdAt;
      }
      final prerequisites = <NotebookPrerequisite>[];
      for (final row in prereqRows) {
        if (row.knowledgePointId != pointId) continue;
        final promptPoint = allPointRows[row.prerequisiteId];
        if (promptPoint == null) continue;
        final promptSnapshot = masteryByPoint[promptPoint.id];
        final prereqMastered = promptSnapshot != null &&
            promptSnapshot.hasEvidence &&
            promptSnapshot.band == MasteryBand.mastered;
        if (prereqMastered) continue;
        prerequisites.add(
          NotebookPrerequisite(
            id: promptPoint.id,
            name: promptPoint.name,
            subjectId: promptPoint.subjectId,
          ),
        );
      }
      final due = nextReviewByPoint[pointId];
      final subject = _primarySubject(linkedQuestions);
      points.add(
        NotebookPointSummary(
          id: point.id,
          name: point.name,
          subject: subject,
          subjectId: point.subjectId,
          grade: point.grade,
          semester: point.semester,
          domain: point.domain,
          questionCount: linkedQuestions.length,
          lastWrongAt: lastWrongAt,
          lastAttemptAt: snapshot.lastAttemptAt,
          evidenceCount: snapshot.evidenceCount,
          masteryScore: snapshot.hasEvidence ? snapshot.score : null,
          cause: snapshot.cause,
          band: snapshot.band,
          consecutiveCorrect: snapshot.consecutiveCorrect,
          lastAttemptWrong: snapshot.lastAttemptWrong,
          demotedFromMastered: snapshot.demotedFromMastered,
          due: due != null && !due.isAfter(reference),
          unmasteredPrerequisites: prerequisites,
          questionIds: pointQids,
        ),
      );
    }
    return _buildIndex(
      active: active,
      points: points,
      pendingBySubject: pendingBySubject,
      reference: reference,
    );
  }

  /// 无数据库（例如纯内存仓库的轻量测试）时的退路：按题目 AI 知识点文本归类，
  /// 并带回显式 warning，绝不把“没查到”伪装成“没有错题”。
  NotebookKnowledgeIndex fallback(
    List<QuestionRecord> questions, {
    required String warning,
  }) {
    final active = questions
        .where((q) => q.deletedAt == null)
        .toList(growable: false);
    final pendingBySubject = <Subject, Set<String>>{};
    final pointsByKey = <String, Map<String, Object?>>{};
    for (final q in active) {
      final names = q.aiKnowledgePoints
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toSet();
      if (names.isEmpty) {
        pendingBySubject.putIfAbsent(q.subject, () => <String>{}).add(q.id);
        continue;
      }
      for (final name in names) {
        final id = 'text:${q.subject.name}:$name';
        final existing = pointsByKey[id];
        if (existing == null) {
          pointsByKey[id] = <String, Object?>{
            'name': name,
            'subject': q.subject,
            'questions': <String>{q.id},
            'createdAt': q.createdAt,
          };
        } else {
          (existing['questions'] as Set<String>).add(q.id);
          final created = existing['createdAt'] as DateTime;
          if (q.createdAt.isAfter(created)) existing['createdAt'] = q.createdAt;
        }
      }
    }
    final points = <NotebookPointSummary>[
      for (final entry in pointsByKey.entries)
        NotebookPointSummary(
          id: entry.key,
          name: entry.value['name'] as String,
          subject: entry.value['subject'] as Subject,
          subjectId: '',
          grade: 0,
          semester: '',
          domain: '',
          questionCount: (entry.value['questions'] as Set<String>).length,
          lastWrongAt: entry.value['createdAt'] as DateTime,
          lastAttemptAt: null,
          evidenceCount: 0,
          masteryScore: null,
          cause: '暂无知识点掌握度，先补充分类',
          band: MasteryBand.weak,
          consecutiveCorrect: 0,
          lastAttemptWrong: false,
          demotedFromMastered: false,
          due: false,
          unmasteredPrerequisites: const <NotebookPrerequisite>[],
          questionIds: entry.value['questions'] as Set<String>,
        ),
    ];
    return _buildIndex(
      active: active,
      points: points,
      pendingBySubject: pendingBySubject,
      reference: DateTime.now(),
      warning: warning,
    );
  }

  NotebookKnowledgeIndex _buildIndex({
    required List<QuestionRecord> active,
    required Iterable<NotebookPointSummary> points,
    required Map<Subject, Set<String>> pendingBySubject,
    required DateTime reference,
    String? warning,
  }) {
    final pointList = points.toList(growable: false);
    final pointsById = <String, NotebookPointSummary>{
      for (final p in pointList) p.id: p,
    };
    final qById = <String, QuestionRecord>{
      for (final q in active) q.id: q,
    };
    final subjects = <Subject>[];
    for (final q in active) {
      if (!subjects.contains(q.subject)) subjects.add(q.subject);
    }
    subjects.sort((a, b) => a.index.compareTo(b.index));
    final groups = <NotebookSubjectGroup>[];
    for (final subject in subjects) {
      final qidsInSubject = <String>{
        for (final q in active)
          if (q.subject == subject) q.id,
      };
      final groupPoints = <NotebookPointSummary>[];
      for (final point in pointList) {
        if (point.questionIds.any(qidsInSubject.contains)) {
          groupPoints.add(point);
        }
      }
      final pendingQids = <String>{
        ...?pendingBySubject[subject],
        // fallback() 生成的 points 可能包含跨学科题目，这里兜底收集无有效点题。
        for (final qid in qidsInSubject)
          if (!pointList.any((p) => p.questionIds.contains(qid))) qid,
      };
      final pendingQuestions = <QuestionRecord>[
        for (final id in pendingQids)
          if (qById[id] != null) qById[id]!,
      ];
      var lastWrongAt = pendingQuestions.isEmpty
          ? null
          : pendingQuestions.first.createdAt;
      for (final q in pendingQuestions) {
        if (lastWrongAt == null || q.createdAt.isAfter(lastWrongAt)) {
          lastWrongAt = q.createdAt;
        }
      }
      final pending = NotebookPointSummary(
        id: NotebookKnowledgeIndex.pendingId,
        name: '待整理/通用兜底',
        subject: subject,
        subjectId: '',
        grade: 0,
        semester: '',
        domain: '',
        questionCount: pendingQuestions.length,
        lastWrongAt: lastWrongAt,
        lastAttemptAt: null,
        evidenceCount: 0,
        masteryScore: null,
        cause: '还没有关联知识点，请先补充分类',
        band: MasteryBand.weak,
        consecutiveCorrect: 0,
        lastAttemptWrong: false,
        demotedFromMastered: false,
        due: false,
        unmasteredPrerequisites: const <NotebookPrerequisite>[],
        questionIds: pendingQids,
        isPending: true,
      );
      if (groupPoints.isEmpty && pendingQuestions.isEmpty) continue;
      groups.add(
        NotebookSubjectGroup(
          subject: subject,
          points: groupPoints,
          pending: pending,
        ),
      );
    }
    final allPending = <String>{
      for (final group in groups) ...group.pending.questionIds,
    };
    return NotebookKnowledgeIndex(
      groups: groups,
      pointsById: pointsById,
      pendingQuestionIds: allPending,
      subjects: <Subject>[for (final g in groups) g.subject],
      warning: warning,
    );
  }

  Future<Map<String, MasterySnapshot>> _computeMastery(
    Set<String> pointIds, {
    required DateTime reference,
  }) async {
    if (pointIds.isEmpty) return const <String, MasterySnapshot>{};
    final ids = pointIds.toList();
    final rows = await (db.select(db.attemptKnowledgePoints).join([
      innerJoin(
        db.attempts,
        db.attempts.id.equalsExp(db.attemptKnowledgePoints.attemptId),
      ),
    ])
          ..where(db.attemptKnowledgePoints.knowledgePointId.isIn(ids)))
        .get();
    final evidences = <String, List<MasteryAttemptEvidence>>{};
    for (final row in rows) {
      final attempt = row.readTable(db.attempts);
      final link = row.readTable(db.attemptKnowledgePoints);
      if (attempt.result == 'pending' || attempt.result == 'skipped') continue;
      evidences.putIfAbsent(link.knowledgePointId, () => []).add(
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
              weight: link.weight *
                  (attempt.context == 'self_assess' ? 0.3 : 1.0),
              errorType: attempt.errorType,
              automated: attempt.context != 'self_assess',
            ),
          );
    }
    final out = <String, MasterySnapshot>{};
    for (final id in ids) {
      out[id] = KnowledgeMasteryModel.compute(
        evidences[id] ?? const <MasteryAttemptEvidence>[],
        now: reference,
      );
    }
    return out;
  }

  Subject _primarySubject(List<QuestionRecord> questions) {
    final counts = <Subject, int>{};
    for (final q in questions) {
      counts[q.subject] = (counts[q.subject] ?? 0) + 1;
    }
    var best = questions.first.subject;
    var bestCount = 0;
    for (final entry in counts.entries) {
      if (entry.value > bestCount ||
          (entry.value == bestCount && entry.key.index < best.index)) {
        best = entry.key;
        bestCount = entry.value;
      }
    }
    return best;
  }

  static int comparePoints(
    NotebookPointSummary a,
    NotebookPointSummary b,
    NotebookPointSort sort,
  ) {
    if (sort == NotebookPointSort.chapter) {
      if (a.isPending != b.isPending) return a.isPending ? 1 : -1;
      var cmp = a.grade.compareTo(b.grade);
      if (cmp != 0) return cmp;
      cmp = a.semester.compareTo(b.semester);
      if (cmp != 0) return cmp;
      cmp = a.domain.compareTo(b.domain);
      if (cmp != 0) return cmp;
      return a.name.compareTo(b.name);
    }
    if (a.isPending != b.isPending) return a.isPending ? 1 : -1;
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    if (a.due != b.due) return a.due ? -1 : 1;
    if (a.mastered != b.mastered) return a.mastered ? 1 : -1;
    // H6：无作答记录不按 0.5 打平，也不伪装成已有掌握度。
    if (a.hasEvidence != b.hasEvidence) return a.hasEvidence ? -1 : 1;
    final scoreA = a.masteryScore ?? 0;
    final scoreB = b.masteryScore ?? 0;
    if (scoreA != scoreB) return scoreA.compareTo(scoreB);
    if (a.questionCount != b.questionCount) {
      return b.questionCount.compareTo(a.questionCount);
    }
    final lastA = a.lastWrongAt?.millisecondsSinceEpoch ?? 0;
    final lastB = b.lastWrongAt?.millisecondsSinceEpoch ?? 0;
    if (lastA != lastB) return lastB.compareTo(lastA);
    return a.name.compareTo(b.name);
  }
}
