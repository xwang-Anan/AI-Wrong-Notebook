import 'dart:convert';

import 'exercise_generation_spec.dart';
import '../services/exercise_options_codec.dart';

enum ExerciseGenerationMode {
  practice,
  similar,
  followUp,
  mistakeFocused,

  /// 7.15：基于同一阅读材料原文换问法（不生成新短文）。
  materialRequestion,

  /// 7.15：生成新短文 + 新题（完整自带材料）。
  materialNewPassage,
}

extension ExerciseGenerationModeLabel on ExerciseGenerationMode {
  String get label {
    switch (this) {
      case ExerciseGenerationMode.materialRequestion:
        return '同原文换问法';
      case ExerciseGenerationMode.materialNewPassage:
        return '新材料新题';
      case ExerciseGenerationMode.similar:
        return '同类变式';
      case ExerciseGenerationMode.followUp:
        return '追问变式';
      case ExerciseGenerationMode.mistakeFocused:
        return '错题强化';
      case ExerciseGenerationMode.practice:
        return '';
    }
  }

  bool get isMaterialMode =>
      this == ExerciseGenerationMode.materialRequestion ||
      this == ExerciseGenerationMode.materialNewPassage;
}

class GeneratedExercise {
  const GeneratedExercise({
    required this.id,
    required this.questionId,
    required this.generationMode,
    required this.difficulty,
    required this.question,
    required this.answer,
    required this.explanation,
    required this.createdAt,
    this.order,
    this.isCorrect,
    this.options,
    this.userAnswer,
    this.roundIndex,
    this.roundTotal,
    this.roundGroupId,
    this.sourceExerciseId,
    this.diagramData,
    this.knowledgePointId,
    this.source,
    this.seedQuestionId,
    this.analysisVersion,
    this.qualityStatus,
    this.questionType,
    this.generationLevel,
    this.plan,
    this.verification,
  });

  factory GeneratedExercise.fromJson(Map<String, dynamic> json) {
    final options = json['options'] == null
        ? null
        : ExerciseOptionsCodec.normalize(
            (json['options'] as List?) ?? const <Object?>[],
          );

    final modeName = json['generationMode'] as String?;
    final generationMode = ExerciseGenerationMode.values.firstWhere(
      (mode) => mode.name == modeName,
      orElse: () => ExerciseGenerationMode.practice,
    );

    return GeneratedExercise(
      id: json['id'] as String? ?? '',
      questionId: json['questionId'] as String? ?? '',
      generationMode: generationMode,
      difficulty: json['difficulty'] as String? ?? '',
      question: json['question'] as String? ?? '',
      answer: json['answer'] as String? ?? '',
      explanation: json['explanation'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      order: json['order'] as int?,
      isCorrect: json['isCorrect'] as bool?,
      options: options,
      userAnswer: json['userAnswer'] as String?,
      roundIndex: json['roundIndex'] as int?,
      roundTotal: json['roundTotal'] as int?,
      roundGroupId: json['roundGroupId'] as String?,
      sourceExerciseId: json['sourceExerciseId'] as String?,
      diagramData: _parseDiagramDataField(json['diagramData']),
      knowledgePointId: json['knowledgePointId'] as String?,
      source: json['source'] as String?,
      seedQuestionId: json['seedQuestionId'] as String?,
      analysisVersion: json['analysisVersion'] as String?,
      qualityStatus: json['qualityStatus'] as String?,
      questionType: json['questionType'] as String?,
      generationLevel: json['generationLevel'] == null
          ? null
          : ExerciseGenerationLevelSpec.parse(json['generationLevel']),
      plan: _parseMapField(json['plan']),
      verification: _parseMapField(json['verification']),
    );
  }

  static Map<String, dynamic>? _parseMapField(Object? value) {
    if (value == null) return null;
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String && value.isNotEmpty) {
      try {
        final decoded = const JsonDecoder().convert(value);
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  static Map<String, dynamic>? _parseDiagramDataField(Object? value) {
    if (value == null) return null;
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return Map<String, dynamic>.from(value);
    if (value is String && value.isNotEmpty) {
      try {
        final decoded = const JsonDecoder().convert(value);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) return Map<String, dynamic>.from(decoded);
      } catch (_) {}
    }
    return null;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'questionId': questionId,
      'generationMode': generationMode.name,
      'difficulty': difficulty,
      'question': question,
      'answer': answer,
      'explanation': explanation,
      'createdAt': createdAt.toIso8601String(),
      'order': order,
      'isCorrect': isCorrect,
      'options': options,
      'userAnswer': userAnswer,
      'roundIndex': roundIndex,
      'roundTotal': roundTotal,
      'roundGroupId': roundGroupId,
      'sourceExerciseId': sourceExerciseId,
      'diagramData': diagramData,
      'knowledgePointId': knowledgePointId,
      'source': source,
      'seedQuestionId': seedQuestionId,
      'analysisVersion': analysisVersion,
      'qualityStatus': qualityStatus,
      'questionType': questionType,
      'generationLevel': generationLevel?.name,
      'plan': plan,
      'verification': verification,
    };
  }

  final String id;
  final String questionId;
  final ExerciseGenerationMode generationMode;
  final String difficulty;
  final String question;
  final String answer;
  final String explanation;
  final DateTime createdAt;
  final int? order;
  final bool? isCorrect;
  final List<String>? options;
  final String? userAnswer;
  final int? roundIndex;
  final int? roundTotal;
  final String? roundGroupId;
  final String? sourceExerciseId;
  final Map<String, dynamic>? diagramData;
  final String? knowledgePointId;
  final String? source;
  final String? seedQuestionId;
  final String? analysisVersion;
  final String? qualityStatus;
  final String? questionType;

  /// J11：生成等级；旧练习为 null（读取时按 strict 处理，统计单列旧数据）。
  final ExerciseGenerationLevel? generationLevel;

  /// J11：先 plan 调试字段，随批保存、不展示。
  final Map<String, dynamic>? plan;

  /// J11：语义验证结论（pass/failedCriteria/evidence/repairHint）。
  final Map<String, dynamic>? verification;

  ExerciseGenerationLevel get effectiveGenerationLevel =>
      generationLevel ?? ExerciseGenerationLevel.strict;

  GeneratedExercise copyWith({
    String? id,
    String? questionId,
    ExerciseGenerationMode? generationMode,
    int? order,
    Object? isCorrect = _sentinel,
    List<String>? options,
    Object? userAnswer = _sentinel,
    int? roundIndex,
    int? roundTotal,
    String? roundGroupId,
    String? sourceExerciseId,
    Object? diagramData = _sentinel,
    Object? knowledgePointId = _sentinel,
    Object? source = _sentinel,
    Object? seedQuestionId = _sentinel,
    Object? analysisVersion = _sentinel,
    Object? qualityStatus = _sentinel,
    Object? questionType = _sentinel,
    Object? generationLevel = _sentinel,
    Object? plan = _sentinel,
    Object? verification = _sentinel,
  }) {
    return GeneratedExercise(
      id: id ?? this.id,
      questionId: questionId ?? this.questionId,
      generationMode: generationMode ?? this.generationMode,
      difficulty: difficulty,
      question: question,
      answer: answer,
      explanation: explanation,
      createdAt: createdAt,
      order: order ?? this.order,
      isCorrect:
          identical(isCorrect, _sentinel) ? this.isCorrect : isCorrect as bool?,
      options: options ?? this.options,
      userAnswer: identical(userAnswer, _sentinel)
          ? this.userAnswer
          : userAnswer as String?,
      roundIndex: roundIndex ?? this.roundIndex,
      roundTotal: roundTotal ?? this.roundTotal,
      roundGroupId: roundGroupId ?? this.roundGroupId,
      sourceExerciseId: sourceExerciseId ?? this.sourceExerciseId,
      diagramData: identical(diagramData, _sentinel)
          ? this.diagramData
          : diagramData as Map<String, dynamic>?,
      knowledgePointId: identical(knowledgePointId, _sentinel)
          ? this.knowledgePointId
          : knowledgePointId as String?,
      source: identical(source, _sentinel) ? this.source : source as String?,
      seedQuestionId: identical(seedQuestionId, _sentinel)
          ? this.seedQuestionId
          : seedQuestionId as String?,
      analysisVersion: identical(analysisVersion, _sentinel)
          ? this.analysisVersion
          : analysisVersion as String?,
      qualityStatus: identical(qualityStatus, _sentinel)
          ? this.qualityStatus
          : qualityStatus as String?,
      questionType: identical(questionType, _sentinel)
          ? this.questionType
          : questionType as String?,
      generationLevel: identical(generationLevel, _sentinel)
          ? this.generationLevel
          : generationLevel as ExerciseGenerationLevel?,
      plan: identical(plan, _sentinel)
          ? this.plan
          : plan as Map<String, dynamic>?,
      verification: identical(verification, _sentinel)
          ? this.verification
          : verification as Map<String, dynamic>?,
    );
  }
}

const Object _sentinel = Object();
