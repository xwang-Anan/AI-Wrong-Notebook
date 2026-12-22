import 'dart:convert';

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
    this.masteredAt,
    this.reopenedAt,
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

  /// R4：掌握达成时间（用于本月新掌握统计与展示）。
  final DateTime? masteredAt;

  /// R1：已掌握点被同主题新错题重开的时间。
  final DateTime? reopenedAt;

  bool get mastered =>
      !isPending && evidenceCount > 0 && band == MasteryBand.mastered;
  bool get hasEvidence => evidenceCount > 0;
  bool get reopened => reopenedAt != null;
  bool get pinned => demotedFromMastered || reopened;

  /// L5：只有“原来已掌握、之后又答错”才算复发；从未掌握不标复发。
  bool get recurred => demotedFromMastered;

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

/// L1：题目详情页「所属知识点」三态。
enum QuestionKnowledgeState { linked, fallback, unlinked }

/// L1：详情页知识点行（名称 + 来源 + 掌握状态）。
class QuestionKnowledgePointView {
  const QuestionKnowledgePointView({
    required this.id,
    required this.name,
    required this.source,
    required this.sourceLabel,
    required this.isFallback,
    required this.band,
    required this.masteryScore,
    required this.evidenceCount,
    required this.grade,
    required this.semester,
    required this.domain,
    required this.description,
    required this.masteryCriteria,
    this.subjectId = '',
  });

  final String id;
  final String name;
  final String source;
  final String sourceLabel;
  final bool isFallback;
  final MasteryBand band;
  final double? masteryScore;
  final int evidenceCount;
  final int grade;
  final String semester;
  final String domain;
  final String description;
  final List<String> masteryCriteria;
  final String subjectId;

  bool get hasEvidence => evidenceCount > 0;
  bool get mastered =>
      !isFallback && hasEvidence && band == MasteryBand.mastered;
}

class QuestionKnowledgeAttribution {
  const QuestionKnowledgeAttribution({
    required this.questionId,
    required this.state,
    required this.points,
    this.reason,
  });

  final String questionId;
  final QuestionKnowledgeState state;
  final List<QuestionKnowledgePointView> points;
  final String? reason;

  bool get hasLinkedPoints =>
      state == QuestionKnowledgeState.linked && points.isNotEmpty;
}

/// L4/L5：左栏领域组（领域组 → 知识点两级）。
class NotebookDomainGroup {
  const NotebookDomainGroup({
    required this.domain,
    required this.points,
    required this.totalQuestionCount,
    required this.unmasteredCount,
    required this.allMastered,
    required this.isPendingGroup,
    required this.latestWrongAt,
  });

  static const String pendingDomain = '待整理/兜底';

  final String domain;
  final List<NotebookPointSummary> points;
  final int totalQuestionCount;
  final int unmasteredCount;
  final bool allMastered;
  final bool isPendingGroup;
  final DateTime? latestWrongAt;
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

  /// L2：题目卡片上展示的关联知识点（按主/次链接顺序稳定输出）。
  List<NotebookPointSummary> pointsForQuestion(String questionId) {
    final out = <NotebookPointSummary>[];
    for (final point in pointsById.values) {
      if (point.questionIds.contains(questionId)) out.add(point);
    }
    out.sort((a, b) {
      final cmp = a.name.compareTo(b.name);
      return cmp != 0 ? cmp : a.id.compareTo(b.id);
    });
    return out;
  }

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
      if (group.pending.questionCount > 0 && group.pending.matches(filter)) {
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

  /// L4/L5：按领域归并为两级左栏；默认只返回当前筛选下有内容的领域组。
  List<NotebookDomainGroup> domainGroupsFor(
    NotebookPointFilter filter, {
    Subject? subject,
    NotebookPointSort sort = NotebookPointSort.priority,
  }) {
    final groups = <NotebookDomainGroup>[];
    for (final subjectGroup in this.groups) {
      if (subject != null && subjectGroup.subject != subject) continue;
      final byDomain = <String, List<NotebookPointSummary>>{};
      for (final point in subjectGroup.points) {
        final domain = point.domain.trim().isEmpty ? '综合' : point.domain.trim();
        byDomain.putIfAbsent(domain, () => <NotebookPointSummary>[]).add(point);
      }
      for (final entry in byDomain.entries) {
        final allPoints = entry.value;
        final filtered = allPoints.where((p) => p.matches(filter)).toList()
          ..sort((a, b) => NotebookKnowledgeService.comparePoints(a, b, sort));
        if (filtered.isEmpty) continue;
        final questionIds = <String>{};
        DateTime? latestWrongAt;
        for (final point in allPoints) {
          questionIds.addAll(point.questionIds);
          final at = point.lastWrongAt;
          if (at != null &&
              (latestWrongAt == null || at.isAfter(latestWrongAt))) {
            latestWrongAt = at;
          }
        }
        final unmastered = allPoints.where((p) => !p.mastered).length;
        groups.add(
          NotebookDomainGroup(
            domain: entry.key,
            points: filtered,
            totalQuestionCount: questionIds.length,
            unmasteredCount: unmastered,
            allMastered: unmastered == 0,
            isPendingGroup: false,
            latestWrongAt: latestWrongAt,
          ),
        );
      }
      final pending = subjectGroup.pending;
      if (pending.questionCount > 0 && pending.matches(filter)) {
        groups.add(
          NotebookDomainGroup(
            domain: NotebookDomainGroup.pendingDomain,
            points: <NotebookPointSummary>[pending],
            totalQuestionCount: pending.questionCount,
            unmasteredCount: 1,
            allMastered: false,
            isPendingGroup: true,
            latestWrongAt: pending.lastWrongAt,
          ),
        );
      }
    }
    groups.sort((a, b) {
      if (a.isPendingGroup != b.isPendingGroup) {
        return a.isPendingGroup ? 1 : -1;
      }
      if (a.allMastered != b.allMastered) return a.allMastered ? 1 : -1;
      if (sort == NotebookPointSort.chapter) {
        final cmp = a.domain.compareTo(b.domain);
        if (cmp != 0) return cmp;
      } else {
        final aAt = a.latestWrongAt?.millisecondsSinceEpoch ?? 0;
        final bAt = b.latestWrongAt?.millisecondsSinceEpoch ?? 0;
        if (aAt != bAt) return bAt.compareTo(aAt);
        final cmp = a.domain.compareTo(b.domain);
        if (cmp != 0) return cmp;
      }
      return a.domain.compareTo(b.domain);
    });
    return groups;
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
    final active =
        questions.where((q) => q.deletedAt == null).toList(growable: false);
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
        pointQuestionIds.putIfAbsent(pointId, () => <String>{}).add(q.id);
      }
    }
    final pendingCauses = await _pendingCausesBySubject(pendingBySubject);
    final pointIds = pointQuestionIds.keys.toSet();
    if (pointIds.isEmpty) {
      return _buildIndex(
        active: active,
        points: const <NotebookPointSummary>[],
        pendingBySubject: pendingBySubject,
        pendingCauses: pendingCauses,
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
            ..where(
                (t) => t.id.isIn(missingPrereqIds) & t.isActive.equals(true)))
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
      for (final row in scheduleRows) row.knowledgePointId: row.nextReviewAt,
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
      if (snapshot.lastAttemptWrong &&
          snapshot.lastAttemptAt != null &&
          snapshot.lastAttemptAt!.isAfter(lastWrongAt)) {
        lastWrongAt = snapshot.lastAttemptAt!;
      }
      if (snapshot.reopenedAt != null &&
          snapshot.reopenedAt!.isAfter(lastWrongAt)) {
        lastWrongAt = snapshot.reopenedAt!;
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
          masteredAt: snapshot.masteredAt,
          reopenedAt: snapshot.reopenedAt,
        ),
      );
    }
    return _buildIndex(
      active: active,
      points: points,
      pendingBySubject: pendingBySubject,
      pendingCauses: pendingCauses,
      reference: reference,
    );
  }

  /// 无数据库（例如纯内存仓库的轻量测试）时的退路：按题目 AI 知识点文本归类，
  /// 并带回显式 warning，绝不把“没查到”伪装成“没有错题”。
  NotebookKnowledgeIndex fallback(
    List<QuestionRecord> questions, {
    required String warning,
  }) {
    final active =
        questions.where((q) => q.deletedAt == null).toList(growable: false);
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

  /// L1：读取单题当前关联知识点，区分已关联 / 仅兜底 / 未关联三态。
  Future<QuestionKnowledgeAttribution> loadQuestionAttribution({
    required QuestionRecord question,
    DateTime? now,
  }) async {
    final reference = now ?? DateTime.now();
    final explicit = (question.subjectId ?? '').trim();
    final subjectId = explicit.isNotEmpty
        ? explicit
        : taxonomySubjectIdFor(question.subject, grade: question.grade);
    if (subjectId == null) {
      return QuestionKnowledgeAttribution(
        questionId: question.id,
        state: QuestionKnowledgeState.unlinked,
        points: const <QuestionKnowledgePointView>[],
        reason: '该题尚未设置科目，无法读取所属知识点',
      );
    }
    // 关联按 id 读取，不做科目过滤：跨科手动锁定的关联也必须可见。
    final pointRows = await (db.select(db.knowledgePoints)
          ..where((t) => t.isActive.equals(true)))
        .get();
    final pointById = <String, KnowledgePointRow>{
      for (final row in pointRows) row.id: row,
    };
    final hiddenIds = <String>{
      for (final row in await (db.select(db.knowledgePointOverrides)
            ..where((t) => t.hidden.equals(true)))
          .get())
        row.knowledgePointId,
    };
    final linkRows = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(question.id)))
        .get();
    final linkedIds = <String>[];
    for (final link in linkRows) {
      if (hiddenIds.contains(link.knowledgePointId)) continue;
      if (!pointById.containsKey(link.knowledgePointId)) continue;
      if (!linkedIds.contains(link.knowledgePointId)) {
        linkedIds.add(link.knowledgePointId);
      }
    }
    final regularIds = <String>[];
    final fallbackIds = <String>[];
    for (final id in linkedIds) {
      final row = pointById[id]!;
      if (row.source == 'fallback' || row.type == 'fallback') {
        fallbackIds.add(id);
      } else {
        regularIds.add(id);
      }
    }
    if (regularIds.isEmpty && fallbackIds.isEmpty) {
      final reason = linkRows.isEmpty
          ? (question.aiKnowledgePoints.isEmpty
              ? '尚未关联知识点，请从题库选择或新建'
              : '解析里只有知识点文本，尚未写入关联表，请确认归属')
          : '原关联知识点已隐藏、合并或失效，请重新选择';
      return QuestionKnowledgeAttribution(
        questionId: question.id,
        state: QuestionKnowledgeState.unlinked,
        points: const <QuestionKnowledgePointView>[],
        reason: reason,
      );
    }
    final selectedIds = regularIds.isNotEmpty ? regularIds : fallbackIds;
    final mastery = await _computeMastery(
      selectedIds.toSet(),
      reference: reference,
    );
    final views = <QuestionKnowledgePointView>[];
    for (final id in selectedIds) {
      final row = pointById[id]!;
      final snapshot = mastery[id] ??
          const MasterySnapshot(
            score: 0,
            evidenceCount: 0,
            cause: '暂无作答证据',
            band: MasteryBand.weak,
          );
      final isFallback = row.source == 'fallback' || row.type == 'fallback';
      final source = row.source;
      final sourceLabel = switch (source) {
        'seed' => '种子',
        'fallback' => '兜底',
        'custom' => '自建',
        'ai_created' => '自建',
        _ => '自建',
      };
      views.add(
        QuestionKnowledgePointView(
          id: row.id,
          name: row.name,
          source: source,
          sourceLabel: sourceLabel,
          isFallback: isFallback,
          band: snapshot.band,
          masteryScore: snapshot.hasEvidence ? snapshot.score : null,
          evidenceCount: snapshot.evidenceCount,
          grade: row.grade,
          semester: row.semester,
          domain: row.domain,
          description: row.description,
          masteryCriteria: _decodeStringList(row.masteryCriteriaJson),
          subjectId: row.subjectId,
        ),
      );
    }
    if (regularIds.isEmpty) {
      return QuestionKnowledgeAttribution(
        questionId: question.id,
        state: QuestionKnowledgeState.fallback,
        points: views,
        reason: '当前仅关联兜底知识点，请改选具体知识点',
      );
    }
    return QuestionKnowledgeAttribution(
      questionId: question.id,
      state: QuestionKnowledgeState.linked,
      points: views,
    );
  }

  static List<String> _decodeStringList(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList(growable: false);
      }
    } catch (_) {
      // 旧数据或手工数据可能不是合法 JSON，按空列表处理。
    }
    return const <String>[];
  }

  NotebookKnowledgeIndex _buildIndex({
    required List<QuestionRecord> active,
    required Iterable<NotebookPointSummary> points,
    required Map<Subject, Set<String>> pendingBySubject,
    required DateTime reference,
    Map<Subject, String> pendingCauses = const <Subject, String>{},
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
      var lastWrongAt =
          pendingQuestions.isEmpty ? null : pendingQuestions.first.createdAt;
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
        cause: pendingCauses[subject] ?? '待补充知识点分类',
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

  /// R3：待整理原因读取已持久化的 pending_classification 记录，不再写死文案。
  Future<Map<Subject, String>> _pendingCausesBySubject(
    Map<Subject, Set<String>> pendingBySubject,
  ) async {
    if (pendingBySubject.isEmpty) return const <Subject, String>{};
    final allPendingIds = <String>{
      for (final ids in pendingBySubject.values) ...ids,
    };
    final rows = await db.select(db.settingsEntries).get();
    final textsByQuestion = <String, String>{};
    for (final row in rows) {
      if (!row.key.startsWith('pending_classification_')) continue;
      final questionId = row.key.substring('pending_classification_'.length);
      if (!allPendingIds.contains(questionId)) continue;
      final value = row.value.trim();
      if (value.isEmpty) continue;
      final texts = <String>[];
      try {
        final raw = jsonDecode(value);
        if (raw is Map<String, dynamic>) {
          for (final reason in (raw['reasons'] as List<dynamic>? ?? const [])) {
            final text = reason.toString().trim();
            if (text.isNotEmpty && !texts.contains(text)) texts.add(text);
          }
          final error = (raw['error'] ?? '').toString().trim();
          if (error.isNotEmpty && !texts.contains(error)) texts.add(error);
        }
      } catch (_) {
        texts.add(value);
      }
      if (texts.isNotEmpty) textsByQuestion[questionId] = texts.join('；');
    }
    final out = <Subject, String>{};
    for (final entry in pendingBySubject.entries) {
      final causes = <String>[];
      for (final id in entry.value) {
        final text = textsByQuestion[id];
        if (text != null && !causes.contains(text)) causes.add(text);
      }
      out[entry.key] = causes.isEmpty ? '待补充知识点分类' : causes.join('；');
    }
    return out;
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
              weight:
                  link.weight * (attempt.context == 'self_assess' ? 0.3 : 1.0),
              errorType: attempt.errorType,
              automated: attempt.context != 'self_assess',
            ),
          );
    }
    final out = <String, MasterySnapshot>{};
    final storedRows = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.isIn(ids)))
        .get();
    final storedById = <String, KnowledgeMasteryRow>{
      for (final row in storedRows) row.knowledgePointId: row,
    };
    for (final id in ids) {
      var snapshot = KnowledgeMasteryModel.compute(
        evidences[id] ?? const <MasteryAttemptEvidence>[],
        now: reference,
      );
      final stored = storedById[id];
      var reopenedAt = stored?.reopenedAt;
      if (reopenedAt != null &&
          (evidences[id] ?? const <MasteryAttemptEvidence>[])
              .any((e) => !e.createdAt.isBefore(reopenedAt!))) {
        reopenedAt = null;
      }
      if (reopenedAt != null) {
        final score = snapshot.score < 0.59 ? snapshot.score : 0.59;
        var cause = snapshot.cause;
        if (!cause.contains('同主题新错题待重练')) {
          cause = '$cause；同主题新错题待重练';
        }
        snapshot = MasterySnapshot(
          score: score,
          evidenceCount: snapshot.evidenceCount,
          cause: cause,
          band: KnowledgeMasteryModel.bandForScore(
            score,
            evidenceCount: snapshot.evidenceCount,
          ),
          consecutiveCorrect: snapshot.consecutiveCorrect,
          lastAttemptAt: snapshot.lastAttemptAt,
          lastAttemptWrong: snapshot.lastAttemptWrong,
          demotedFromMastered: snapshot.demotedFromMastered,
          masteredAt: null,
          reopenedAt: reopenedAt,
        );
      } else {
        snapshot = MasterySnapshot(
          score: snapshot.score,
          evidenceCount: snapshot.evidenceCount,
          cause: snapshot.cause,
          band: snapshot.band,
          consecutiveCorrect: snapshot.consecutiveCorrect,
          lastAttemptAt: snapshot.lastAttemptAt,
          lastAttemptWrong: snapshot.lastAttemptWrong,
          demotedFromMastered: snapshot.demotedFromMastered,
          masteredAt: snapshot.band == MasteryBand.mastered
              ? (stored?.masteredAt ?? snapshot.lastAttemptAt)
              : null,
          reopenedAt: null,
        );
      }
      out[id] = snapshot;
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
    // L5：组内未掌握优先，其次最近出错。
    if (a.mastered != b.mastered) return a.mastered ? 1 : -1;
    if (a.pinned != b.pinned) return a.pinned ? -1 : 1;
    if (a.due != b.due) return a.due ? -1 : 1;
    final recentA = a.lastWrongAt?.millisecondsSinceEpoch ?? 0;
    final recentB = b.lastWrongAt?.millisecondsSinceEpoch ?? 0;
    if (recentA != recentB) return recentB.compareTo(recentA);
    // H6：无作答记录不按 0.5 打平，也不伪装成已有掌握度。
    if (a.hasEvidence != b.hasEvidence) return a.hasEvidence ? -1 : 1;
    final scoreA = a.masteryScore ?? 0;
    final scoreB = b.masteryScore ?? 0;
    if (scoreA != scoreB) return scoreA.compareTo(scoreB);
    if (a.questionCount != b.questionCount) {
      return b.questionCount.compareTo(a.questionCount);
    }
    return a.name.compareTo(b.name);
  }
}
