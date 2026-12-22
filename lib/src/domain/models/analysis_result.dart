import 'subject.dart';
import 'analysis_knowledge_point.dart';
import 'wrong_word_record.dart';
import 'mistake_reason.dart';

export 'analysis_knowledge_point.dart';

enum AnalysisConsistencyStatus {
  unchecked,
  consistent,
  repaired,
  needsReview,
  unverifiable,
  reviewing,
}

enum VisualAssumptionStatus {
  none,
  reliable,
  needsReview,
}

class VisualMeasurementAssumption {
  const VisualMeasurementAssumption({
    required this.label,
    required this.meaning,
    this.usedInSolution = false,
    this.evidence = '',
    this.confidence = '',
  });

  factory VisualMeasurementAssumption.fromJson(Map<String, dynamic> json) {
    return VisualMeasurementAssumption(
      label: json['label'] as String? ?? '',
      meaning: json['meaning'] as String? ?? '',
      usedInSolution: json['usedInSolution'] as bool? ?? false,
      evidence: json['evidence'] as String? ?? '',
      confidence: json['confidence'] as String? ?? '',
    );
  }

  final String label;
  final String meaning;
  final bool usedInSolution;
  final String evidence;
  final String confidence;

  Map<String, dynamic> toJson() {
    return {
      'label': label,
      'meaning': meaning,
      'usedInSolution': usedInSolution,
      'evidence': evidence,
      'confidence': confidence,
    };
  }
}

class VisualAssumptions {
  const VisualAssumptions({
    this.targetObject = '',
    this.targetQuestion = '',
    this.measurements = const [],
    this.solutionBasis = const [],
    this.uncertainItems = const [],
    this.needsManualReview = false,
    this.reviewReason = '',
  });

  factory VisualAssumptions.fromJson(Map<String, dynamic> json) {
    final measurementsJson = json['measurements'] as List? ?? const <Object>[];
    return VisualAssumptions(
      targetObject: json['targetObject'] as String? ?? '',
      targetQuestion: json['targetQuestion'] as String? ?? '',
      measurements: measurementsJson
          .whereType<Map>()
          .map((item) => VisualMeasurementAssumption.fromJson(
                Map<String, dynamic>.from(item),
              ))
          .toList(),
      solutionBasis:
          List<String>.from(json['solutionBasis'] as List? ?? const <String>[]),
      uncertainItems: List<String>.from(
          json['uncertainItems'] as List? ?? const <String>[]),
      needsManualReview: json['needsManualReview'] as bool? ?? false,
      reviewReason: json['reviewReason'] as String? ?? '',
    );
  }

  final String targetObject;
  final String targetQuestion;
  final List<VisualMeasurementAssumption> measurements;
  final List<String> solutionBasis;
  final List<String> uncertainItems;
  final bool needsManualReview;
  final String reviewReason;

  bool get hasContent =>
      targetObject.isNotEmpty ||
      targetQuestion.isNotEmpty ||
      measurements.isNotEmpty ||
      solutionBasis.isNotEmpty ||
      uncertainItems.isNotEmpty ||
      reviewReason.isNotEmpty;

  Map<String, dynamic> toJson() {
    return {
      'targetObject': targetObject,
      'targetQuestion': targetQuestion,
      'measurements': measurements.map((item) => item.toJson()).toList(),
      'solutionBasis': solutionBasis,
      'uncertainItems': uncertainItems,
      'needsManualReview': needsManualReview,
      'reviewReason': reviewReason,
    };
  }
}

class AnalysisResult {
  const AnalysisResult({
    required this.finalAnswer,
    required this.steps,
    required this.aiTags,
    required this.knowledgePoints,
    required this.mistakeReason,
    required this.studyAdvice,
    this.subject,
    this.finalAnswerDerivation = '',
    this.reconstructedQuestionText = '',
    this.visualAssumptions,
    this.visualAssumptionStatus = VisualAssumptionStatus.none,
    this.consistencyStatus = AnalysisConsistencyStatus.unchecked,
    this.consistencyNote = '',
    this.wasVerifierUsed = false,
    this.autoReviewAttempted = false,
    this.wrongWords = const <WrongWordRecord>[],
    this.knowledgePointDetails = const <AnalysisKnowledgePoint>[],
    this.mistakeReasonDetail,
    this.localCheckIssues = const <String>[],
    this.localCheckWarnings = const <String>[],
  });

  factory AnalysisResult.fromJson(Map<String, dynamic> json) {
    final subjectStr = json['subject'] as String?;
    Subject? subject;
    if (subjectStr != null && subjectStr.isNotEmpty) {
      subject = _parseSubject(subjectStr);
    }

    final knowledgePointDetails =
        AnalysisKnowledgePoint.parseList(json['knowledgePoints']);
    final displayKnowledgePoints = knowledgePointDetails
        .map((point) => point.displayText)
        .where((text) => text.isNotEmpty)
        .toList();

    final parsedReason = MistakeReason.tryParse(json['mistakeReason']);
    return AnalysisResult(
      subject: subject,
      finalAnswer: json['finalAnswer'] as String? ?? '',
      finalAnswerDerivation: json['finalAnswerDerivation'] as String? ?? '',
      reconstructedQuestionText:
          json['reconstructedQuestionText'] as String? ?? '',
      visualAssumptions: _parseVisualAssumptions(json['visualAssumptions']),
      visualAssumptionStatus: _parseVisualAssumptionStatus(
        json['visualAssumptionStatus'] as String?,
      ),
      steps: List<String>.from(json['steps'] as List? ?? []),
      aiTags: AnalysisKnowledgePoint.normalizeAiTags(
        json['aiTags'],
        knowledgePointNames: knowledgePointDetails
            .where((point) => point.name.isNotEmpty)
            .map((point) => point.name),
        subject: subject,
      ),
      knowledgePoints: displayKnowledgePoints,
      knowledgePointDetails: knowledgePointDetails,
      mistakeReason: parsedReason?.displayText ??
          (json['mistakeReason'] is String
              ? json['mistakeReason'] as String
              : json['mistakeReason']?.toString() ?? ''),
      mistakeReasonDetail: parsedReason,
      studyAdvice: json['studyAdvice'] as String? ?? '',
      consistencyStatus: _parseConsistencyStatus(
        json['consistencyStatus'] as String?,
      ),
      consistencyNote: json['consistencyNote'] as String? ?? '',
      wasVerifierUsed: json['wasVerifierUsed'] as bool? ?? false,
      autoReviewAttempted: json['autoReviewAttempted'] as bool? ?? false,
      wrongWords: WrongWordRecord.listFromJson(json['wrongWords']),
      localCheckIssues: List<String>.from(
          json['localCheckIssues'] as List? ?? const <String>[]),
      localCheckWarnings: List<String>.from(
          json['localCheckWarnings'] as List? ?? const <String>[]),
    );
  }

  static Subject? _parseSubject(String input) {
    final lower = input.toLowerCase();

    for (final s in Subject.values) {
      if (s.label == input || s.name == input) {
        return s;
      }
    }

    if (lower.contains('物理') || lower == 'wuli' || lower == 'physics') {
      return Subject.physics;
    }
    if (lower.contains('语文') || lower == 'chinese' || lower == 'chinese') {
      return Subject.chinese;
    }
    if (lower.contains('英语') ||
        lower == 'english' ||
        lower.contains('english')) {
      return Subject.english;
    }
    if (lower.contains('化学') || lower == 'chemistry') {
      return Subject.chemistry;
    }
    if (lower.contains('生物') || lower == 'biology') {
      return Subject.biology;
    }
    if (lower.contains('历史') || lower == 'history') {
      return Subject.history;
    }
    if (lower.contains('地理') || lower == 'geography') {
      return Subject.geography;
    }
    if (lower.contains('道德与法治') || lower == 'morality') {
      return Subject.morality;
    }
    if (lower.contains('政治') || lower == 'politics') {
      return Subject.politics;
    }
    if (lower.contains('科学') || lower == 'science') {
      return Subject.science;
    }
    if (lower.contains('数学') ||
        lower == 'math' ||
        lower.contains('mathematics')) {
      return Subject.math;
    }

    return null;
  }

  static AnalysisConsistencyStatus _parseConsistencyStatus(String? value) {
    for (final status in AnalysisConsistencyStatus.values) {
      if (status.name == value) return status;
    }
    return AnalysisConsistencyStatus.unchecked;
  }

  static VisualAssumptionStatus _parseVisualAssumptionStatus(String? value) {
    for (final status in VisualAssumptionStatus.values) {
      if (status.name == value) return status;
    }
    return VisualAssumptionStatus.none;
  }

  static VisualAssumptions? _parseVisualAssumptions(Object? value) {
    if (value is Map<String, dynamic>) {
      return VisualAssumptions.fromJson(value);
    }
    if (value is Map) {
      return VisualAssumptions.fromJson(Map<String, dynamic>.from(value));
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'subject': subject?.label ?? subject?.name ?? '',
      'finalAnswer': finalAnswer,
      'finalAnswerDerivation': finalAnswerDerivation,
      'reconstructedQuestionText': reconstructedQuestionText,
      'visualAssumptions': visualAssumptions?.toJson(),
      'visualAssumptionStatus': visualAssumptionStatus.name,
      'steps': steps,
      'aiTags': aiTags,
      'knowledgePoints': knowledgePointDetails.isEmpty
          ? knowledgePoints
          : knowledgePointDetails.map((point) => point.toJson()).toList(),
      'mistakeReason': mistakeReasonDetail != null
          ? mistakeReasonDetail!.toJson()
          : mistakeReason,
      'studyAdvice': studyAdvice,
      'consistencyStatus': consistencyStatus.name,
      'consistencyNote': consistencyNote,
      'wasVerifierUsed': wasVerifierUsed,
      'autoReviewAttempted': autoReviewAttempted,
      'wrongWords': wrongWords.map((e) => e.toJson()).toList(),
      if (localCheckIssues.isNotEmpty) 'localCheckIssues': localCheckIssues,
      if (localCheckWarnings.isNotEmpty)
        'localCheckWarnings': localCheckWarnings,
    };
  }

  final Subject? subject;
  final String finalAnswer;
  final String finalAnswerDerivation;
  final String reconstructedQuestionText;
  final VisualAssumptions? visualAssumptions;
  final VisualAssumptionStatus visualAssumptionStatus;
  final List<String> steps;
  final List<String> aiTags;
  final List<String> knowledgePoints;
  final List<AnalysisKnowledgePoint> knowledgePointDetails;
  final String mistakeReason;
  final MistakeReason? mistakeReasonDetail;
  final List<String> localCheckIssues;
  final List<String> localCheckWarnings;
  final String studyAdvice;
  final AnalysisConsistencyStatus consistencyStatus;
  final String consistencyNote;
  final bool wasVerifierUsed;
  final bool autoReviewAttempted;
  final List<WrongWordRecord> wrongWords;

  /// 兼容只填了旧字符串 knowledgePoints 的结果；新解析结果直接使用详情。
  List<AnalysisKnowledgePoint> get resolvedKnowledgePointDetails {
    if (knowledgePointDetails.isNotEmpty) return knowledgePointDetails;
    return AnalysisKnowledgePoint.parseList(knowledgePoints);
  }

  List<String> get knowledgePointNames => resolvedKnowledgePointDetails
      .where((point) => point.name.isNotEmpty)
      .map((point) => point.name)
      .toList(growable: false);

  AnalysisResult copyWith({
    Subject? subject,
    String? finalAnswer,
    String? finalAnswerDerivation,
    String? reconstructedQuestionText,
    VisualAssumptions? visualAssumptions,
    VisualAssumptionStatus? visualAssumptionStatus,
    List<String>? steps,
    List<String>? aiTags,
    List<String>? knowledgePoints,
    String? mistakeReason,
    MistakeReason? mistakeReasonDetail,
    bool clearMistakeReasonDetail = false,
    List<String>? localCheckIssues,
    List<String>? localCheckWarnings,
    String? studyAdvice,
    AnalysisConsistencyStatus? consistencyStatus,
    String? consistencyNote,
    bool? wasVerifierUsed,
    bool? autoReviewAttempted,
    List<WrongWordRecord>? wrongWords,
    List<AnalysisKnowledgePoint>? knowledgePointDetails,
  }) {
    final effectiveMistakeReasonDetail = clearMistakeReasonDetail
        ? null
        : mistakeReasonDetail ??
            ((mistakeReason != null && mistakeReason != this.mistakeReason)
                ? null
                : this.mistakeReasonDetail);
    return AnalysisResult(
      subject: subject ?? this.subject,
      finalAnswer: finalAnswer ?? this.finalAnswer,
      finalAnswerDerivation:
          finalAnswerDerivation ?? this.finalAnswerDerivation,
      reconstructedQuestionText:
          reconstructedQuestionText ?? this.reconstructedQuestionText,
      visualAssumptions: visualAssumptions ?? this.visualAssumptions,
      visualAssumptionStatus:
          visualAssumptionStatus ?? this.visualAssumptionStatus,
      steps: steps ?? this.steps,
      aiTags: aiTags ?? this.aiTags,
      knowledgePoints: knowledgePoints ?? this.knowledgePoints,
      knowledgePointDetails: knowledgePointDetails ??
          (knowledgePoints != null
              ? const <AnalysisKnowledgePoint>[]
              : this.knowledgePointDetails),
      mistakeReason: mistakeReason ?? this.mistakeReason,
      mistakeReasonDetail: effectiveMistakeReasonDetail,
      studyAdvice: studyAdvice ?? this.studyAdvice,
      consistencyStatus: consistencyStatus ?? this.consistencyStatus,
      consistencyNote: consistencyNote ?? this.consistencyNote,
      wasVerifierUsed: wasVerifierUsed ?? this.wasVerifierUsed,
      autoReviewAttempted: autoReviewAttempted ?? this.autoReviewAttempted,
      wrongWords: wrongWords ?? this.wrongWords,
      localCheckIssues: localCheckIssues ?? this.localCheckIssues,
      localCheckWarnings: localCheckWarnings ?? this.localCheckWarnings,
    );
  }
}
