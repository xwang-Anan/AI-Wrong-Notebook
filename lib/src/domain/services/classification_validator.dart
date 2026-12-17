import 'dart:convert';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_candidate_recall.dart';

String? _nonEmpty(String? value) {
  final v = value?.trim();
  return (v == null || v.isEmpty || v == 'null') ? null : v;
}

/// 4.3：AI 解析/分类输出的结构化分类部分。
class AiPartClassification {
  const AiPartClassification({
    required this.label,
    required this.stem,
    required this.answer,
    this.primaryKnowledgePointId,
    this.secondaryKnowledgePointIds = const <String>[],
  });

  final String label;
  final String stem;
  final String answer;
  final String? primaryKnowledgePointId;
  final List<String> secondaryKnowledgePointIds;

  factory AiPartClassification.fromJson(Map<String, dynamic> map) {
    final secondary = <String>[];
    final rawSecondary = map['secondaryKnowledgePointIds'];
    if (rawSecondary is List) {
      for (final item in rawSecondary) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty && !secondary.contains(s)) secondary.add(s);
      }
    }
    return AiPartClassification(
      label: map['label']?.toString() ?? '',
      stem: map['stem']?.toString() ?? '',
      answer: map['answer']?.toString() ?? '',
      primaryKnowledgePointId:
          _nonEmpty(map['primaryKnowledgePointId']?.toString()),
      secondaryKnowledgePointIds: secondary.take(2).toList(),
    );
  }
}

/// AI 输出的结构化分类字段。
class AiClassificationResult {
  const AiClassificationResult({
    required this.subjectId,
    required this.primaryKnowledgePointId,
    required this.secondaryKnowledgePointIds,
    required this.questionType,
    required this.difficulty,
    required this.errorType,
    required this.confidence,
    required this.classificationEvidence,
    required this.isOutOfScope,
    required this.parts,
    required this.newKnowledgePointSuggestions,
    this.prerequisiteSuggestions = const <Map<String, dynamic>>[],
  });

  final String? subjectId;
  final String? primaryKnowledgePointId;
  final List<String> secondaryKnowledgePointIds;
  final String questionType;
  final String difficulty;
  final String errorType;

  /// 0..1。
  final double confidence;
  final String classificationEvidence;
  final bool isOutOfScope;
  final List<AiPartClassification> parts;

  /// AI 认为没有合适候选时可提出的新节点建议，需用户确认后才创建。
  final List<Map<String, dynamic>> newKnowledgePointSuggestions;

  /// G2：F1 自动建点时由 AI 建议的先修知识点（仅作候选，需代码校验后落 custom 边）。
  final List<Map<String, dynamic>> prerequisiteSuggestions;

  /// 从解析 JSON 中提取分类字段；字段缺失时安全降级为空值。
  factory AiClassificationResult.fromAnalysisJson(Map<String, dynamic> map) {
    final secondary = <String>[];
    final rawSecondary = map['secondaryKnowledgePointIds'];
    if (rawSecondary is List) {
      for (final item in rawSecondary) {
        final s = item?.toString().trim() ?? '';
        if (s.isNotEmpty && !secondary.contains(s)) secondary.add(s);
      }
    }
    final parts = <AiPartClassification>[];
    final rawParts = map['parts'];
    if (rawParts is List) {
      for (final item in rawParts) {
        if (item is Map) {
          parts.add(AiPartClassification.fromJson(
              Map<String, dynamic>.from(item)));
        }
      }
    }
    final suggestions = <Map<String, dynamic>>[];
    final rawSuggestions = map['newKnowledgePointSuggestions'];
    if (rawSuggestions is List) {
      for (final item in rawSuggestions) {
        if (item is Map) {
          suggestions.add(Map<String, dynamic>.from(item));
        } else if (item != null) {
          suggestions.add(<String, dynamic>{'name': item.toString()});
        }
      }
    }
    final prerequisites = <Map<String, dynamic>>[];
    final rawPrerequisites = map['prerequisiteSuggestions'];
    if (rawPrerequisites is List) {
      for (final item in rawPrerequisites) {
        if (item is Map) {
          prerequisites.add(Map<String, dynamic>.from(item));
        } else if (item != null) {
          prerequisites.add(<String, dynamic>{'name': item.toString()});
        }
      }
    }
    return AiClassificationResult(
      subjectId: _nonEmpty(map['subjectId']?.toString()),
      primaryKnowledgePointId:
          _nonEmpty(map['primaryKnowledgePointId']?.toString()),
      secondaryKnowledgePointIds: secondary.take(2).toList(),
      questionType: map['questionType']?.toString() ?? '',
      difficulty: map['difficulty']?.toString() ?? '',
      errorType: map['errorType']?.toString() ?? '',
      confidence: _parseConfidence(map['confidence']),
      classificationEvidence: map['classificationEvidence']?.toString() ?? '',
      isOutOfScope: map['isOutOfScope'] == true ||
          map['isOutOfScope']?.toString().toLowerCase() == 'true',
      parts: parts,
      newKnowledgePointSuggestions: suggestions,
      prerequisiteSuggestions: prerequisites,
    );
  }

  static double _parseConfidence(Object? raw) {
    if (raw is num) {
      final v = raw.toDouble();
      return v > 1 ? (v / 100).clamp(0.0, 1.0) : v.clamp(0.0, 1.0);
    }
    final parsed = double.tryParse(raw?.toString() ?? '');
    if (parsed == null) return 0;
    return parsed > 1
        ? (parsed / 100).clamp(0.0, 1.0)
        : parsed.clamp(0.0, 1.0);
  }
}

enum ClassificationStatus {
  /// 通过校验，可写入 question_knowledge_points（source=ai）。
  accepted,

  /// 进入「待整理」，不自动落库为核心分类。
  pendingReview,
}

class ClassificationValidationResult {
  const ClassificationValidationResult({
    required this.status,
    required this.reasons,
    required this.acceptedPrimaryId,
    required this.acceptedSecondaryIds,
    required this.rejectedIds,
    required this.droppedSecondaries,
  });

  final ClassificationStatus status;
  final List<String> reasons;
  final String? acceptedPrimaryId;
  final List<String> acceptedSecondaryIds;
  final List<String> rejectedIds;
  final List<String> droppedSecondaries;

  bool get isAccepted => status == ClassificationStatus.accepted;
}

/// 4.5：代码校验分类结果。
/// - ID 必须在候选集内，且科目与期望科目一致；
/// - 次知识点最多 2 个，不在候选集内的直接丢弃并记录；
/// - 置信度低于阈值（默认 0.7）、越界年级或主知识点缺失 → 待整理；
/// - AI 不能编造新 ID；新节点建议由分类服务校验后自动建点或兜底归属（阶段 F）。
class ClassificationValidator {
  const ClassificationValidator({this.minConfidence = 0.7});

  final double minConfidence;

  ClassificationValidationResult validate({
    required AiClassificationResult result,
    required String expectedSubjectId,
    required Map<String, KnowledgePointRow> candidates,
    int? currentGrade,
    int gradeWindow = 3,
  }) {
    final reasons = <String>[];
    final rejected = <String>[];
    final dropped = <String>[];

    final normalizedSubject = normalizeTaxonomySubjectIdText(result.subjectId) ??
        (result.subjectId?.trim() ?? '');
    if (result.subjectId != null &&
        normalizedSubject.isNotEmpty &&
        normalizedSubject != expectedSubjectId) {
      reasons.add('AI 返回的科目与当前科目不一致');
      return ClassificationValidationResult(
        status: ClassificationStatus.pendingReview,
        reasons: reasons,
        acceptedPrimaryId: null,
        acceptedSecondaryIds: const [],
        rejectedIds: result.primaryKnowledgePointId == null
            ? const []
            : <String>[result.primaryKnowledgePointId!],
        droppedSecondaries: result.secondaryKnowledgePointIds,
      );
    }

    String? primary;
    final rawPrimary = result.primaryKnowledgePointId;
    if (rawPrimary == null) {
      reasons.add('未选择主知识点');
    } else {
      final point = candidates[rawPrimary];
      if (point == null) {
        reasons.add('主知识点 ID 不在候选集内');
        rejected.add(rawPrimary);
      } else if (point.subjectId != expectedSubjectId) {
        reasons.add('主知识点科目异常');
        rejected.add(rawPrimary);
      } else {
        primary = rawPrimary;
        if (currentGrade != null &&
            (point.grade - currentGrade).abs() > gradeWindow) {
          reasons.add('主知识点年级与当前年级相差超过 $gradeWindow 年');
        }
      }
    }

    final secondaries = <String>[];
    for (final id in result.secondaryKnowledgePointIds) {
      if (id == primary) continue;
      final point = candidates[id];
      if (point == null || point.subjectId != expectedSubjectId) {
        rejected.add(id);
        dropped.add(id);
        continue;
      }
      secondaries.add(id);
    }
    if (dropped.isNotEmpty) {
      reasons.add('丢弃了不在候选集内的次知识点');
    }

    if (result.isOutOfScope) {
      reasons.add('AI 标记为超纲，需要给出本年级替代解法');
    }
    if (result.confidence < minConfidence) {
      reasons.add('置信度 ${result.confidence.toStringAsFixed(2)} 低于阈值 '
          '${minConfidence.toStringAsFixed(2)}');
    }
    final hardFailure = primary == null || rejected.contains(rawPrimary);
    final pending = hardFailure ||
        result.confidence < minConfidence ||
        reasons.any((r) => r.contains('相差超过'));
    return ClassificationValidationResult(
      status:
          pending ? ClassificationStatus.pendingReview : ClassificationStatus.accepted,
      reasons: reasons,
      acceptedPrimaryId: pending ? null : primary,
      acceptedSecondaryIds: pending ? const [] : secondaries.take(2).toList(),
      rejectedIds: rejected,
      droppedSecondaries: dropped,
    );
  }

  /// 把候选集编码为提示词中的紧凑列表（ID + 名称 + 年级/学期 + 领域）。
  static String candidatesPromptBlock(
    List<KnowledgeCandidateScore> candidates,
  ) {
    final buffer = StringBuffer();
    buffer.writeln('候选知识点（只能从中选择 ID，禁止编造）：');
    for (final c in candidates) {
      final p = c.point;
      buffer.writeln(
        '- ${p.id} | ${p.name} | ${p.grade}年级${p.semester} | ${p.domain}'
        ' | 来源:${p.source}',
      );
    }
    return buffer.toString();
  }
}

/// 供调试/测试使用的候选 JSON 解析（防御损坏输入）。
Map<String, dynamic> safeDecodeJsonMap(String raw) {
  try {
    final decoded = jsonDecode(raw);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return <String, dynamic>{};
}
