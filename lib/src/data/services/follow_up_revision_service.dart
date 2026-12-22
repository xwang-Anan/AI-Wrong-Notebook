import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_knowledge_point.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_candidate_recall.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';

/// 阶段 5.2/5.3：追问修正的修订提案（含新旧 diff 数据）。
class FollowUpRevisionProposal {
  const FollowUpRevisionProposal({
    required this.primaryKnowledgePointId,
    required this.primaryKnowledgePointName,
    required this.currentPrimaryKnowledgePointId,
    required this.currentPrimaryKnowledgePointName,
    required this.secondaryKnowledgePointIds,
    required this.secondaryKnowledgePointNames,
    required this.currentSecondaryKnowledgePointIds,
    required this.currentSecondaryKnowledgePointNames,
    required this.oldSteps,
    required this.newSteps,
    required this.oldMistakeReason,
    required this.newMistakeReason,
    required this.oldStudyAdvice,
    required this.newStudyAdvice,
    required this.oldDifficulty,
    required this.newDifficulty,
    required this.oldFinalAnswer,
    required this.newFinalAnswer,
    required this.oldTags,
    required this.newTags,
    required this.changes,
    required this.needsReview,
    required this.warnings,
    this.oldMistakeReasonDetail,
    this.newMistakeReasonDetail,
    this.mistakeReasonWarnings = const <String>[],
  });

  final String? primaryKnowledgePointId;
  final String primaryKnowledgePointName;
  final String? currentPrimaryKnowledgePointId;
  final String currentPrimaryKnowledgePointName;
  final List<String> secondaryKnowledgePointIds;
  final List<String> secondaryKnowledgePointNames;
  final List<String> currentSecondaryKnowledgePointIds;
  final List<String> currentSecondaryKnowledgePointNames;
  final List<String> oldSteps;
  final List<String> newSteps;
  final String oldMistakeReason;
  final String newMistakeReason;
  final String oldStudyAdvice;
  final String newStudyAdvice;
  final String oldDifficulty;
  final String newDifficulty;
  final String oldFinalAnswer;
  final String newFinalAnswer;
  final List<String> oldTags;
  final List<String> newTags;
  final List<String> changes;
  final bool needsReview;
  final List<String> warnings;
  final MistakeReason? oldMistakeReasonDetail;
  final MistakeReason? newMistakeReasonDetail;
  final List<String> mistakeReasonWarnings;

  bool get primaryKnowledgePointChanged =>
      primaryKnowledgePointId != null &&
      primaryKnowledgePointId != currentPrimaryKnowledgePointId;

  bool get secondaryKnowledgePointsChanged =>
      _listKey(secondaryKnowledgePointIds) !=
      _listKey(currentSecondaryKnowledgePointIds);

  bool get stepsChanged => _listKey(oldSteps) != _listKey(newSteps);
  bool get mistakeReasonChanged =>
      oldMistakeReason.trim() != newMistakeReason.trim();
  bool get studyAdviceChanged => oldStudyAdvice.trim() != newStudyAdvice.trim();
  bool get difficultyChanged =>
      _normDifficulty(oldDifficulty) != _normDifficulty(newDifficulty);
  bool get finalAnswerChanged => oldFinalAnswer.trim() != newFinalAnswer.trim();
  bool get tagsChanged => _listKey(oldTags) != _listKey(newTags);

  bool get hasAnyChange =>
      primaryKnowledgePointChanged ||
      secondaryKnowledgePointsChanged ||
      stepsChanged ||
      mistakeReasonChanged ||
      studyAdviceChanged ||
      difficultyChanged ||
      finalAnswerChanged ||
      tagsChanged ||
      changes.isNotEmpty;

  static String _listKey(List<String> list) =>
      list.map((e) => e.trim()).where((e) => e.isNotEmpty).join('\u0001');

  static String _normDifficulty(String value) {
    final v = value.trim().toLowerCase();
    if (v == 'easy' || v == 'basic' || v == '简单' || v == '基础') return 'basic';
    if (v == 'hard' || v == 'challenge' || v == '困难' || v == '提高')
      return 'challenge';
    if (v == 'medium' || v == 'standard' || v == '中等' || v == '同级')
      return 'standard';
    return v.isEmpty ? 'standard' : v;
  }
}

/// 阶段 5.2/5.3/5.6：追问修正服务。
///
/// - [propose]：加载候选知识点、当前关联、材料/小问上下文，调用 AI 产出修订提案；
/// - [apply]：把提案写入新解析版本，并更新 `question_knowledge_points`（锁定项不受影响）；
/// - [rollback]：回滚到历史版本（分类关联一并恢复）；
/// - [knowledgeContextFor]：为追问提示词注入当前知识点掌握标准与先修知识。
class FollowUpRevisionService {
  FollowUpRevisionService({
    required this.aiService,
    required this.db,
    required this.taxonomyRepository,
    required this.versionService,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AiAnalysisService aiService;
  final AppDatabase db;
  final TaxonomyRepository taxonomyRepository;
  final AnalysisVersionService versionService;
  final DateTime Function() _clock;

  /// 生成修订提案（不落库）。
  Future<FollowUpRevisionProposal> propose({
    required QuestionRecord question,
    required List<AiFollowUpMessage> history,
  }) async {
    if (history.every((m) => m.content.trim().isEmpty)) {
      throw AiAnalysisException('请先完成一轮追问并得到 AI 回答，再采纳修正');
    }
    final subjectId = question.subjectId ??
        taxonomySubjectIdFor(question.subject, grade: question.grade);
    if (subjectId == null) {
      throw AiAnalysisException('题目尚未关联标准科目，无法加载候选知识点');
    }
    final points = await taxonomyRepository.listPoints(
      subjectId: subjectId,
      activeOnly: true,
    );
    final pointMap = <String, KnowledgePointRow>{
      for (final p in points) p.id: p,
    };
    final query = <String>[
      question.extractedQuestionText,
      question.normalizedQuestionText,
      for (final m in history) m.content,
    ].where((e) => e.trim().isNotEmpty).join('\n');
    final scored = KnowledgeCandidateRecall.scoreCandidates(
      points: points,
      query: query,
      currentGrade: question.grade,
      currentSemester: question.semester,
    );
    final candidateIds = <String>{for (final s in scored) s.point.id};

    final linkRows = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(question.id)))
        .get();
    String? currentPrimaryId;
    final currentSecondary = <String>[];
    for (final row in linkRows) {
      if (row.role == 'primary' && currentPrimaryId == null) {
        currentPrimaryId = row.knowledgePointId;
      } else if (row.role != 'primary') {
        currentSecondary.add(row.knowledgePointId);
      }
    }
    final currentIds = <String>{
      if (currentPrimaryId != null) currentPrimaryId,
      ...currentSecondary,
    };
    final currentMissing =
        currentIds.where((id) => !pointMap.containsKey(id)).toList();
    if (currentMissing.isNotEmpty) {
      final extra = await taxonomyRepository.pointsByIds(currentMissing);
      for (final p in extra) {
        pointMap[p.id] = p;
      }
    }
    final knowledgeContext = await _buildKnowledgeContext(
      question,
      currentPrimaryId: currentPrimaryId,
      pointMap: pointMap,
    );

    final materialContext = await _materialContext(question);
    final partsContext = await _questionPartsContext(question);

    final map = await aiService.proposeFollowUpRevision(
      question: question,
      history: history,
      candidateContext: buildCandidateContext(scored),
      knowledgeContext: knowledgeContext,
      materialContext: materialContext,
      questionPartsContext: partsContext,
    );

    final warnings = <String>[];
    final rawPrimary = (map['primaryKnowledgePointId'] ?? '').toString().trim();
    String? primaryId;
    if (rawPrimary.isEmpty) {
      primaryId = null;
    } else if (candidateIds.contains(rawPrimary)) {
      primaryId = rawPrimary;
    } else {
      warnings.add('AI 返回的主知识点不在候选集内，已丢弃：$rawPrimary');
    }
    final rawSecondary = map['secondaryKnowledgePointIds'];
    final secondaryIds = <String>[];
    final rawSecondaryList = rawSecondary is List
        ? rawSecondary
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList()
        : (rawSecondary is String && rawSecondary.trim().isNotEmpty
            ? rawSecondary
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList()
            : const <String>[]);
    for (final id in rawSecondaryList) {
      if (id == primaryId) continue;
      if (!candidateIds.contains(id)) {
        warnings.add('AI 返回的副知识点不在候选集内，已丢弃：$id');
        continue;
      }
      if (!secondaryIds.contains(id) && secondaryIds.length < 2) {
        secondaryIds.add(id);
      }
    }

    String readString(String key, String fallback) {
      final v = map[key];
      if (v == null) return fallback;
      final s = v.toString().trim();
      return s.isEmpty ? fallback : s;
    }

    List<String> readList(String key, List<String> fallback) {
      final v = map[key];
      if (v is List) {
        final list = v
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      }
      if (v is String && v.trim().isNotEmpty) {
        final list = v
            .split(RegExp(r'[\n；;]+'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      }
      return fallback;
    }

    final analysis = question.analysisResult;
    final oldSteps = analysis?.steps ?? const <String>[];
    final oldTags = analysis?.aiTags ?? const <String>[];
    final newSteps = readList('steps', oldSteps);
    final newTags = readList('tags', oldTags);
    final oldReasonDetail = analysis?.mistakeReasonDetail ??
        MistakeReason.tryParse(analysis?.mistakeReason);
    final rawReasonDetail = map['mistakeReasonDetail'];
    MistakeReason? proposedReasonDetail;
    if (rawReasonDetail != null) {
      proposedReasonDetail = MistakeReason.tryParse(rawReasonDetail);
    }
    var newMistakeReason =
        readString('mistakeReason', analysis?.mistakeReason ?? '');
    if (newMistakeReason == (analysis?.mistakeReason ?? '') &&
        proposedReasonDetail?.detail.trim().isNotEmpty == true) {
      newMistakeReason = proposedReasonDetail!.detail.trim();
    }
    if (proposedReasonDetail == null &&
        newMistakeReason.trim().isNotEmpty &&
        newMistakeReason.trim() != (analysis?.mistakeReason ?? '').trim()) {
      proposedReasonDetail = MistakeReason(
        category: oldReasonDetail?.category ?? '',
        detail: newMistakeReason,
        evidence: oldReasonDetail?.evidence ?? MistakeReasonEvidence.inferred,
        divergencePoint: oldReasonDetail?.divergencePoint ?? '',
        confidence: oldReasonDetail?.confidence ?? MistakeReasonConfidence.low,
      );
    }
    MistakeReason? validatedReasonDetail;
    final reasonWarnings = <String>[];
    if (proposedReasonDetail != null) {
      final validated = MistakeReasonValidator.validate(
        proposedReasonDetail,
        questionText: question.normalizedQuestionText.trim().isNotEmpty
            ? question.normalizedQuestionText
            : question.extractedQuestionText,
        studentHandwriting: question.studentHandwriting,
        wrongWordTexts: [
          for (final w in question.analysisResult?.wrongWords ??
              const <WrongWordRecord>[])
            w.word,
        ],
      );
      validatedReasonDetail = validated.reason;
      reasonWarnings.addAll(validated.violations);
      warnings.addAll(
        validated.violations.map((v) => '错因修订已降级：$v'),
      );
    }
    final newStudyAdvice =
        readString('studyAdvice', analysis?.studyAdvice ?? '');
    final newFinalAnswer =
        readString('finalAnswer', analysis?.finalAnswer ?? '');
    final newDifficulty = FollowUpRevisionProposal._normDifficulty(
      readString('difficulty', question.difficulty ?? 'standard'),
    );
    final changes = readList('changes', const <String>[]);
    final needsReview = map['needsReview'] == true;

    String nameOf(String? id) {
      if (id == null) return '';
      final p = pointMap[id];
      return p?.name ?? id;
    }

    return FollowUpRevisionProposal(
      primaryKnowledgePointId: primaryId,
      primaryKnowledgePointName: primaryId == null ? '' : nameOf(primaryId),
      currentPrimaryKnowledgePointId: currentPrimaryId,
      currentPrimaryKnowledgePointName: nameOf(currentPrimaryId),
      secondaryKnowledgePointIds: secondaryIds,
      secondaryKnowledgePointNames: secondaryIds.map(nameOf).toList(),
      currentSecondaryKnowledgePointIds: currentSecondary,
      currentSecondaryKnowledgePointNames:
          currentSecondary.map(nameOf).toList(),
      oldSteps: oldSteps,
      newSteps: newSteps,
      oldMistakeReason: analysis?.mistakeReason ?? '',
      newMistakeReason: newMistakeReason,
      oldStudyAdvice: analysis?.studyAdvice ?? '',
      newStudyAdvice: newStudyAdvice,
      oldDifficulty: question.difficulty ?? 'standard',
      newDifficulty: newDifficulty,
      oldFinalAnswer: analysis?.finalAnswer ?? '',
      newFinalAnswer: newFinalAnswer,
      oldTags: oldTags,
      newTags: newTags,
      changes: changes,
      needsReview: needsReview,
      warnings: warnings,
      oldMistakeReasonDetail: oldReasonDetail,
      newMistakeReasonDetail: validatedReasonDetail,
      mistakeReasonWarnings: reasonWarnings,
    );
  }

  /// 应用修订：写入新解析版本并更新知识点关联（locked 关联保持不变）。
  Future<AnalysisRow> apply({
    required QuestionRecord question,
    required FollowUpRevisionProposal proposal,
  }) async {
    final now = _clock();
    final old = question.analysisResult ??
        AnalysisResult(
          subject: question.subject,
          finalAnswer: proposal.oldFinalAnswer,
          finalAnswerDerivation: '',
          reconstructedQuestionText: question.normalizedQuestionText,
          visualAssumptions: null,
          visualAssumptionStatus: VisualAssumptionStatus.none,
          steps: const <String>[],
          aiTags: const <String>[],
          knowledgePoints: const <String>[],
          mistakeReason: '',
          studyAdvice: '',
          consistencyStatus: AnalysisConsistencyStatus.unchecked,
          consistencyNote: '',
          wasVerifierUsed: false,
        );
    final existingKnowledgeNames = <String>[
      if (proposal.primaryKnowledgePointName.isNotEmpty)
        proposal.primaryKnowledgePointName,
      ...proposal.secondaryKnowledgePointNames,
    ];
    final previousByName = <String, AnalysisKnowledgePoint>{
      for (final point in old.resolvedKnowledgePointDetails)
        if (point.name.isNotEmpty) point.name: point,
    };
    final revisedDetails = <AnalysisKnowledgePoint>[];
    if (existingKnowledgeNames.isNotEmpty) {
      for (var i = 0; i < existingKnowledgeNames.length; i++) {
        final name = existingKnowledgeNames[i].trim();
        if (name.isEmpty) continue;
        final previous = previousByName[name];
        revisedDetails.add(AnalysisKnowledgePoint(
          name: name,
          note: previous?.note ?? '',
          role: i == 0
              ? AnalysisKnowledgePointRole.primary
              : AnalysisKnowledgePointRole.secondary,
          mistakeRelated: previous?.mistakeRelated ?? true,
        ));
      }
    } else {
      revisedDetails.addAll(old.resolvedKnowledgePointDetails);
    }
    var reasonDetail = proposal.newMistakeReasonDetail;
    if (reasonDetail == null && proposal.newMistakeReason.trim().isNotEmpty) {
      reasonDetail = MistakeReason.tryParse(proposal.newMistakeReason);
    }
    MistakeReason? validatedReason;
    if (reasonDetail != null) {
      validatedReason = MistakeReasonValidator.validate(
        reasonDetail,
        questionText: question.normalizedQuestionText.trim().isNotEmpty
            ? question.normalizedQuestionText
            : question.extractedQuestionText,
        studentHandwriting: question.studentHandwriting,
        wrongWordTexts: [
          for (final w in question.analysisResult?.wrongWords ??
              const <WrongWordRecord>[])
            w.word,
        ],
      ).reason;
    }
    final revisedReasonText = validatedReason?.detail.trim().isNotEmpty == true
        ? validatedReason!.detail.trim()
        : proposal.newMistakeReason;
    final revised = old.copyWith(
      finalAnswer: proposal.newFinalAnswer.trim().isEmpty
          ? old.finalAnswer
          : proposal.newFinalAnswer,
      steps: proposal.newSteps,
      aiTags: proposal.newTags,
      knowledgePointDetails: revisedDetails,
      knowledgePoints:
          revisedDetails.map((point) => point.displayText).toList(),
      mistakeReason: revisedReasonText,
      mistakeReasonDetail: validatedReason,
      clearMistakeReasonDetail: validatedReason == null,
      studyAdvice: proposal.newStudyAdvice,
    );
    final resultJson = <String, dynamic>{
      ...revised.toJson(),
      if (proposal.primaryKnowledgePointId != null)
        'primaryKnowledgePointId': proposal.primaryKnowledgePointId,
      if (proposal.primaryKnowledgePointId == null)
        'primaryKnowledgePointId': '',
      'secondaryKnowledgePointIds': proposal.secondaryKnowledgePointIds,
      'difficulty': proposal.newDifficulty,
      'changeSummary': proposal.changes,
      'revisionSource': AnalysisVersionService.sourceFollowupRevision,
      'revisedAt': now.toIso8601String(),
      'needsReview': proposal.needsReview,
      'finalAnswer': proposal.newFinalAnswer.trim().isEmpty
          ? old.finalAnswer
          : proposal.newFinalAnswer,
    };
    final model = await aiService.currentModelName();
    final row = await versionService.saveVersion(
      questionId: question.id,
      resultJson: resultJson,
      model: model,
      promptVersion: 'followup-revision-v1',
      source: AnalysisVersionService.sourceFollowupRevision,
      applyToQuestion: true,
    );
    // 卡片字段（难度、错因）同步。
    await (db.update(db.questionRecords)
          ..where((t) => t.id.equals(question.id)))
        .write(QuestionRecordsCompanion(
      difficulty: Value(proposal.newDifficulty),
      errorType: Value(revisedReasonText.trim().isEmpty
          ? question.errorType
          : revisedReasonText.trim()),
      updatedAt: Value(now),
    ));
    return row;
  }

  /// 回滚到历史版本（解析与分类关联一并恢复）。
  Future<AnalysisRow?> rollback(String questionId, int version) {
    return versionService.rollback(questionId, version);
  }

  /// 5.6：当前知识点掌握标准与先修知识（注入追问提示词）。
  Future<String> knowledgeContextFor(QuestionRecord question) async {
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(question.id)))
        .get();
    String? primaryId;
    for (final l in links) {
      if (l.role == 'primary') {
        primaryId = l.knowledgePointId;
        break;
      }
    }
    if (primaryId == null && links.isNotEmpty) {
      primaryId = links.first.knowledgePointId;
    }
    final points = primaryId == null
        ? const <KnowledgePointRow>[]
        : await taxonomyRepository.pointsByIds([primaryId]);
    if (points.isEmpty) return '';
    final point = points.first;
    final prereqs =
        await taxonomyRepository.directPrerequisites(point.id, hardOnly: true);
    return buildKnowledgeContextText(point, prereqs);
  }

  Future<String> _buildKnowledgeContext(
    QuestionRecord question, {
    required String? currentPrimaryId,
    required Map<String, KnowledgePointRow> pointMap,
  }) async {
    if (currentPrimaryId == null) return '';
    final point = pointMap[currentPrimaryId];
    if (point == null) return '';
    final prereqs =
        await taxonomyRepository.directPrerequisites(point.id, hardOnly: true);
    return buildKnowledgeContextText(point, prereqs);
  }

  static String buildKnowledgeContextText(
    KnowledgePointRow point,
    List<KnowledgePointRow> prerequisites,
  ) {
    final criteria = _decodeStringList(point.masteryCriteriaJson);
    final buffer = StringBuffer();
    buffer.writeln(
        '当前知识点：${point.name}（${point.id}，${point.grade}年级${point.semester}）');
    if (criteria.isNotEmpty) {
      buffer.writeln('掌握标准：${criteria.join('；')}');
    } else if (point.description.trim().isNotEmpty) {
      buffer.writeln('知识点说明：${point.description.trim()}');
    }
    if (prerequisites.isNotEmpty) {
      buffer.writeln(
          '先修知识：${prerequisites.map((p) => '${p.name}（${p.grade}年级）').join('、')}');
    }
    return buffer.toString().trim();
  }

  /// 候选知识点上下文（供提示词注入与单测）。
  static String buildCandidateContext(List<KnowledgeCandidateScore> scored) {
    final buffer = StringBuffer();
    for (final s in scored) {
      final p = s.point;
      final aliases = _decodeStringList(p.aliasesJson);
      final criteria = _decodeStringList(p.masteryCriteriaJson);
      buffer.write('- ${p.id}｜${p.name}｜${p.grade}年级${p.semester}｜${p.domain}');
      if (aliases.isNotEmpty) buffer.write('｜别名：${aliases.join('、')}');
      if (criteria.isNotEmpty) buffer.write('｜掌握标准：${criteria.join('；')}');
      if (p.description.trim().isNotEmpty) {
        final desc = p.description.trim();
        buffer
            .write('｜${desc.length > 60 ? '${desc.substring(0, 60)}…' : desc}');
      }
      buffer.writeln();
    }
    return buffer.toString().trim();
  }

  Future<String> _materialContext(QuestionRecord question) async {
    final materialId = question.materialId;
    if (materialId == null || materialId.isEmpty) return '';
    final material = await (db.select(db.stimulusMaterials)
          ..where((t) => t.id.equals(materialId)))
        .getSingleOrNull();
    if (material == null) return '';
    final buffer = StringBuffer();
    if (material.title.trim().isNotEmpty) {
      buffer.writeln('材料标题：${material.title.trim()}');
    }
    if (material.ocrText.trim().isNotEmpty) {
      buffer.writeln('材料全文：');
      buffer.writeln(material.ocrText.trim());
    }
    final pages = await (db.select(db.materialPages)
          ..where((t) => t.materialId.equals(materialId))
          ..orderBy([(t) => OrderingTerm.asc(t.pageOrder)]))
        .get();
    for (final page in pages) {
      if (page.ocrText.trim().isEmpty) continue;
      buffer.writeln('第${page.pageOrder + 1}页：');
      buffer.writeln(page.ocrText.trim());
    }
    return buffer.toString().trim();
  }

  Future<String> _questionPartsContext(QuestionRecord question) async {
    final parts = await (db.select(db.questionParts)
          ..where((t) => t.questionId.equals(question.id))
          ..orderBy([(t) => OrderingTerm.asc(t.partNo)]))
        .get();
    if (parts.isEmpty) return '';
    final buffer = StringBuffer();
    for (final part in parts) {
      final label =
          part.label.trim().isEmpty ? '第${part.partNo}问' : part.label.trim();
      buffer.writeln('$label：${part.stem.trim()}');
      if (part.answer.trim().isNotEmpty) {
        buffer.writeln('参考答案：${part.answer.trim()}');
      }
    }
    return buffer.toString().trim();
  }

  static List<String> _decodeStringList(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded
            .map((e) => e?.toString().trim() ?? '')
            .where((e) => e.isNotEmpty)
            .toList();
      }
    } catch (_) {}
    return text
        .split(RegExp(r'[\n；;]+'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }
}
