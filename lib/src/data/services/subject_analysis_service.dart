import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';
import 'package:smart_wrong_notebook/src/domain/services/weak_point_ranking.dart';
import 'dart:convert';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';

/// 科目分析聚合结果（6.4 / 6.5 / 6.8）。
class SubjectAnalysisReport {
  const SubjectAnalysisReport({
    required this.subjectId,
    required this.subjectName,
    required this.questionCount,
    required this.unmasteredQuestionCount,
    required this.attemptCount,
    required this.correctAttemptCount,
    required this.errorTypeCounts,
    required this.weakPoints,
    required this.chapters,
    this.mistakeCategoryCounts = const <String, int>{},
    this.inferredMistakeCategoryCounts = const <String, int>{},
    this.recurrenceHints = const <String>[],
  });

  final String subjectId;
  final String subjectName;
  final int questionCount;
  final int unmasteredQuestionCount;
  final int attemptCount;
  final int correctAttemptCount;
  final Map<String, int> errorTypeCounts;
  final List<WeakPointRow> weakPoints;
  final List<ChapterHeatCell> chapters;
  final Map<String, int> mistakeCategoryCounts;
  final Map<String, int> inferredMistakeCategoryCounts;
  final List<String> recurrenceHints;

  /// 无作答时返回 null（“暂无作答”，不能当成 0%）。
  double? get accuracy =>
      attemptCount == 0 ? null : correctAttemptCount / attemptCount;
}

/// 薄弱知识点排行中的一行：排序数据 + 关联题目掌握情况。
class WeakPointRow {
  const WeakPointRow({
    required this.entry,
    required this.totalQuestions,
    required this.unmasteredQuestions,
  });

  final WeakPointEntry entry;
  final int totalQuestions;
  final int unmasteredQuestions;

  int get evidenceCount => entry.totalAttempts;

  /// 未掌握占比：该知识点下未掌握错题 / 关联错题总数；无关联题时为 null。
  double? get unmasteredShare =>
      totalQuestions == 0 ? null : unmasteredQuestions / totalQuestions;

  /// 6.4：无近期练习时明确显示“近期未练习”，不能把无数据当成 0%。
  String get recentLabel => entry.recentAccuracy == null
      ? '近期未练习'
      : '近30天正确率 ${(entry.recentAccuracy! * 100).round()}%';
}

/// 章节热力图单元（6.5）。
class ChapterHeatCell {
  const ChapterHeatCell({
    required this.unitId,
    required this.name,
    required this.grade,
    required this.semester,
    required this.questionCount,
    required this.attemptCount,
    required this.correctAttemptCount,
  });

  final String? unitId;
  final String name;
  final int grade;
  final String semester;
  final int questionCount;
  final int attemptCount;
  final int correctAttemptCount;

  double? get accuracy =>
      attemptCount == 0 ? null : correctAttemptCount / attemptCount;

  /// 无错题 → 未诊断；有错题但无作答 → 有错题·未作答；其余按正确率分级。
  /// 不把无数据章节直接显示“已掌握”。
  String get statusLabel {
    if (questionCount == 0) return '未诊断';
    if (attemptCount == 0) return '有错题·未作答';
    final band = KnowledgeMasteryModel.bandForScore(
      correctAttemptCount / attemptCount,
      evidenceCount: attemptCount,
    );
    return band.label;
  }

  /// 墨水屏热力等级 0–3：同时用数值+边框浓度+文字表达，不只靠颜色。
  int get heatLevel {
    if (questionCount == 0) return 0;
    if (attemptCount == 0) return 1;
    final acc = correctAttemptCount / attemptCount;
    if (acc < 0.4) return 3;
    if (acc < 0.65) return 2;
    return 1;
  }
}

/// 6.4 科目分析 + 6.5 章节热力图 + 6.8 学年/学期过滤。
class SubjectAnalysisService {
  SubjectAnalysisService(this.db, this.taxonomy, this.mastery);

  final AppDatabase db;
  final TaxonomyRepository taxonomy;
  final MasteryService mastery;

  Future<SubjectAnalysisReport> build({
    required String subjectId,
    int? grade,
    String? semester,
    String? schoolYear,
    DateTime? now,
  }) async {
    final reference = now ?? DateTime.now();

    final subjects = await taxonomy.listSubjects(
      includeArchived: true,
      includeHidden: true,
    );
    String subjectName = subjectId;
    for (final s in subjects) {
      if (s.id == subjectId) {
        subjectName = s.name;
        break;
      }
    }

    final points = await taxonomy.listPoints(
      subjectId: subjectId,
      grade: grade,
      semester: semester,
    );
    final pointIds = <String>[for (final p in points) p.id];
    final pointSet = pointIds.toSet();
    final pointById = <String, KnowledgePointRow>{
      for (final p in points) p.id: p,
    };

    // 1) 科目错题：按快照年级/学期过滤（6.8 历史学年可查）。
    final qQuery = db.select(db.questionRecords)
      ..where((t) => t.subjectId.equals(subjectId) & t.deletedAt.isNull());
    if (grade != null) qQuery.where((t) => t.grade.equals(grade));
    if (semester != null && semester.isNotEmpty) {
      qQuery.where((t) => t.semester.equals(semester));
    }
    if (schoolYear != null && schoolYear.isNotEmpty) {
      qQuery.where((t) => t.schoolYear.equals(schoolYear));
    }
    final questions = await qQuery.get();
    final questionById = <String, QuestionRecord>{
      for (final q in questions) q.id: q,
    };

    int unmasteredQuestions = 0;
    final errorTypeCounts = <String, int>{};
    final mistakeCategoryCounts = <String, int>{};
    final inferredMistakeCategoryCounts = <String, int>{};
    for (final q in questions) {
      if (q.masteryLevel != 'mastered') unmasteredQuestions++;
      final type = (q.errorType ?? '').trim();
      if (type.isNotEmpty) {
        errorTypeCounts[type] = (errorTypeCounts[type] ?? 0) + 1;
      }
      final raw = q.aiAnalysisJson;
      if (raw != null && raw.trim().isNotEmpty) {
        try {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final analysis =
                AnalysisResult.fromJson(Map<String, dynamic>.from(decoded));
            final reason = analysis.mistakeReasonDetail;
            final category = MistakeReason.categoryForDistribution(
              reason,
              localCheckWarnings: analysis.localCheckWarnings,
            );
            if (category != null && category.isNotEmpty) {
              if (reason!.evidence == MistakeReasonEvidence.inferred) {
                inferredMistakeCategoryCounts[category] =
                    (inferredMistakeCategoryCounts[category] ?? 0) + 1;
              } else {
                mistakeCategoryCounts[category] =
                    (mistakeCategoryCounts[category] ?? 0) + 1;
              }
            }
          }
        } on FormatException {
          // 旧数据或损坏 JSON 不计入错因分布。
        }
      }
    }
    final recurrenceHints = <String>[
      for (final entry in mistakeCategoryCounts.entries)
        if (entry.value >= 3 &&
            MistakeReason.conceptRecurrenceCategories.contains(entry.key))
          '「${entry.key}」已复发 ${entry.value} 次，可能为概念不懂，请家长确认后改判',
    ];

    // 2) 题目-知识点关联：用于薄弱排行的未掌握数/总数与章节错题数。
    final totalQuestionsByPoint = <String, int>{};
    final unmasteredByPoint = <String, int>{};
    final questionIdsByUnit = <String, Set<String>>{};
    if (pointIds.isNotEmpty) {
      final linkRows = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.knowledgePointId.isIn(pointIds)))
          .get();
      for (final link in linkRows) {
        final question = questionById[link.questionId];
        if (question == null) continue;
        totalQuestionsByPoint[link.knowledgePointId] =
            (totalQuestionsByPoint[link.knowledgePointId] ?? 0) + 1;
        if (question.masteryLevel != 'mastered') {
          unmasteredByPoint[link.knowledgePointId] =
              (unmasteredByPoint[link.knowledgePointId] ?? 0) + 1;
        }
        final unitId = pointById[link.knowledgePointId]?.unitId;
        if (unitId != null && unitId.isNotEmpty) {
          questionIdsByUnit
              .putIfAbsent(unitId, () => <String>{})
              .add(question.id);
        }
      }
    }

    // 3) 作答统计：attempts × attempt_knowledge_points，按 attempt 去重聚合。
    // 作答必须归属当前筛选范围内且未软删除的题目（D1）。
    final attemptCorrect = <String, bool>{};
    final attemptIdsByPoint = <String, Set<String>>{};
    if (pointIds.isNotEmpty) {
      final rows = await (db.select(db.attemptKnowledgePoints).join([
        innerJoin(
          db.attempts,
          db.attempts.id.equalsExp(db.attemptKnowledgePoints.attemptId),
        ),
      ])
            ..where(db.attemptKnowledgePoints.knowledgePointId.isIn(pointIds)))
          .get();
      for (final row in rows) {
        final attempt = row.readTable(db.attempts);
        final link = row.readTable(db.attemptKnowledgePoints);
        if (attempt.result == 'pending' || attempt.result == 'skipped') {
          continue;
        }
        final qid = attempt.questionId;
        if (qid == null || !questionById.containsKey(qid)) {
          continue;
        }
        final correct = attempt.isCorrect ??
            (attempt.scoreRate != null && attempt.scoreRate! >= 0.6);
        attemptCorrect[attempt.id] = correct;
        attemptIdsByPoint
            .putIfAbsent(link.knowledgePointId, () => <String>{})
            .add(attempt.id);
      }
    }

    final attemptIds = attemptCorrect.keys.toSet();
    final attemptCount = attemptIds.length;
    final correctAttemptCount =
        attemptIds.where((id) => attemptCorrect[id] == true).length;

    // 4) 薄弱排行：薄弱分综合掌握度、近 30 天正确率与未练习，无数据不当 0%。
    final inputs = (await mastery.weakPointInputsForSubject(
      subjectId,
      now: reference,
      allowedQuestionIds: questionById.keys.toSet(),
    ))
        .where((i) =>
            pointSet.contains(i.knowledgePointId) &&
            (i.totalAttempts > 0 ||
                (totalQuestionsByPoint[i.knowledgePointId] ?? 0) > 0))
        .toList();
    final ranked = WeakPointRanking.rank(inputs, now: reference, limit: 20);
    final weakPoints = <WeakPointRow>[
      for (final entry in ranked)
        WeakPointRow(
          entry: entry,
          totalQuestions: totalQuestionsByPoint[entry.knowledgePointId] ?? 0,
          unmasteredQuestions: unmasteredByPoint[entry.knowledgePointId] ?? 0,
        ),
    ];

    // 5) 章节热力图：当前年级/学期的单元 + 未归章兜底。
    final units = await taxonomy.listUnits(
      subjectId: subjectId,
      grade: grade,
      semester: semester,
    );
    final chapters = <ChapterHeatCell>[];
    final unitsById = <String, CurriculumUnitRow>{
      for (final u in units) u.id: u
    };
    for (final unit in units) {
      int qCount = 0;
      for (final id in questionIdsByUnit[unit.id] ?? const <String>{}) {
        if (questionById.containsKey(id)) qCount++;
      }
      int total = 0;
      int correct = 0;
      final unitAttemptIds = <String>{};
      for (final point in points) {
        if (point.unitId != unit.id) continue;
        unitAttemptIds.addAll(attemptIdsByPoint[point.id] ?? const <String>{});
      }
      for (final id in unitAttemptIds) {
        total += 1;
        if (attemptCorrect[id] == true) correct += 1;
      }
      chapters.add(
        ChapterHeatCell(
          unitId: unit.id,
          name: unit.name,
          grade: unit.grade,
          semester: unit.semester,
          questionCount: qCount,
          attemptCount: total,
          correctAttemptCount: correct,
        ),
      );
    }

    // 未归入任何当前单元的知识点：单独聚合，避免错题丢失。
    int orphanQuestions = 0;
    final orphanAttemptIds = <String>{};
    final orphanQuestionIds = <String>{};
    for (final p in points) {
      final inUnit = p.unitId != null &&
          p.unitId!.isNotEmpty &&
          unitsById.containsKey(p.unitId);
      if (inUnit) continue;
      orphanAttemptIds.addAll(attemptIdsByPoint[p.id] ?? const <String>{});
      final linkRows = totalQuestionsByPoint[p.id];
      if (linkRows != null) {
        // 统计归属于该知识点的题目（去重）。
        final qLinks = await (db.select(db.questionKnowledgePoints)
              ..where((t) =>
                  t.knowledgePointId.equals(p.id) &
                  t.questionId.isIn(questionById.keys)))
            .get();
        for (final l in qLinks) {
          orphanQuestionIds.add(l.questionId);
        }
      }
    }
    final orphanAttempts = orphanAttemptIds.length;
    final orphanCorrect =
        orphanAttemptIds.where((id) => attemptCorrect[id] == true).length;
    orphanQuestions = orphanQuestionIds.length;
    if (orphanQuestions > 0 || orphanAttempts > 0) {
      chapters.add(
        ChapterHeatCell(
          unitId: null,
          name: '未归入当前章节',
          grade: grade ?? 0,
          semester: semester ?? '',
          questionCount: orphanQuestions,
          attemptCount: orphanAttempts,
          correctAttemptCount: orphanCorrect,
        ),
      );
    }

    return SubjectAnalysisReport(
      subjectId: subjectId,
      subjectName: subjectName,
      questionCount: questions.length,
      unmasteredQuestionCount: unmasteredQuestions,
      attemptCount: attemptCount,
      correctAttemptCount: correctAttemptCount,
      errorTypeCounts: errorTypeCounts,
      weakPoints: weakPoints,
      chapters: chapters,
      mistakeCategoryCounts: mistakeCategoryCounts,
      inferredMistakeCategoryCounts: inferredMistakeCategoryCounts,
      recurrenceHints: recurrenceHints,
    );
  }

  /// Q4：家长按当前分析范围批量改判错因类别。返回实际更新题数。
  /// 不动 evidence/detail 等其它字段，仅替换类别并保证旧校验警告不残留。
  Future<int> overrideMistakeCategory({
    required String subjectId,
    required String fromCategory,
    required String toCategory,
    int? grade,
    String? semester,
    String? schoolYear,
  }) async {
    final target = toCategory.trim();
    if (!MistakeReason.categories.contains(target)) {
      throw ArgumentError.value(toCategory, 'toCategory', '不在 11 词错因类别内');
    }
    if (fromCategory.trim().isEmpty) return 0;
    final qQuery = db.select(db.questionRecords)
      ..where((t) => t.subjectId.equals(subjectId) & t.deletedAt.isNull());
    if (grade != null) qQuery.where((t) => t.grade.equals(grade));
    if (semester != null && semester.isNotEmpty) {
      qQuery.where((t) => t.semester.equals(semester));
    }
    if (schoolYear != null && schoolYear.isNotEmpty) {
      qQuery.where((t) => t.schoolYear.equals(schoolYear));
    }
    final rows = await qQuery.get();
    var updated = 0;
    for (final row in rows) {
      final raw = row.aiAnalysisJson;
      if (raw == null || raw.trim().isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        final analysis =
            AnalysisResult.fromJson(Map<String, dynamic>.from(decoded));
        final reason = analysis.mistakeReasonDetail;
        if (reason == null ||
            MistakeReason.categoryForDistribution(
                  reason,
                  localCheckWarnings: analysis.localCheckWarnings,
                ) !=
                fromCategory.trim()) {
          continue;
        }
        final newReason = reason.copyWith(category: target);
        final newAnalysis = analysis.copyWith(
          mistakeReason: newReason.displayText,
          mistakeReasonDetail: newReason,
          localCheckWarnings: analysis.localCheckWarnings
              .where((w) => !w.contains('错因类别'))
              .toList(growable: false),
        );
        await (db.update(db.questionRecords)..where((t) => t.id.equals(row.id)))
            .write(QuestionRecordsCompanion(
          aiAnalysisJson: Value(jsonEncode(newAnalysis.toJson())),
          updatedAt: Value(DateTime.now()),
        ));
        updated++;
      } on FormatException {
        // 损坏 JSON 无法改判，跳过且不计入 updated。
      }
    }
    return updated;
  }
}
