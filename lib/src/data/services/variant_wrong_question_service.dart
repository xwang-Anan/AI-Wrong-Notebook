import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/exercise_options_codec.dart';

/// 变式题答错自动进入错题本，并保存可重复作答的选项。
///
/// - 同一变式（按 exerciseId，缺省时按题干指纹）只建一条记录，再错累加错次；
/// - 错因无手写过程证据，固定 inferred/low，不伪造 student_work；
/// - 原题答错不复制题目，只在原题记录上累加错次并刷新下次复习时间；
/// - 普通答对不改写已有错题（U10）；只有明确改判才按单次错次递增/递减；
/// - 错次归零只软删除记录并保留题干、选项与重做练习，不整删历史。
class VariantWrongQuestionService {
  VariantWrongQuestionService(this._db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final DateTime Function() _clock;

  static const String sourcePaperVariant = 'paper_variant';

  String _idFor(String exerciseId, String prompt) {
    final key = exerciseId.trim().isNotEmpty
        ? 'id:${exerciseId.trim()}'
        : 'prompt:${prompt.replaceAll(RegExp(r'\s+'), '')}';
    var hash = 0x811c9dc5;
    for (final code in key.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return 'paper_variant_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  /// 记录一次作答结果（试卷提交/自评/练习改判共用）。
  Future<void> applyOutcome({
    required String exerciseId,
    required String prompt,
    required List<Object?> options,
    required String answer,
    required String explanation,
    required String? knowledgePointId,
    required String? originalQuestionId,
    required String subjectId,
    required String questionType,
    required String difficulty,
    required bool? isCorrect,
    String userAnswer = '',
    bool regrade = false,
  }) async {
    if (isCorrect == null) return;
    final now = _clock();
    final normalized = prompt.replaceAll(RegExp(r'\s+'), '');
    if (exerciseId.trim().isEmpty && normalized.isEmpty) return;
    final id = _idFor(exerciseId, prompt);
    if (isCorrect) {
      if (regrade) await _revokeOne(id);
      return;
    }
    await (_db.transaction(() async {
      final existing = await (_db.select(_db.questionRecords)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      final primaryKp = (knowledgePointId ?? '').trim().isNotEmpty
          ? knowledgePointId!.trim()
          : await _primaryKnowledgePointOf(originalQuestionId);
      final reason = MistakeReason(
        category: '',
        detail: '试卷变式题作答错误，暂无手写过程，错因待确认',
        evidence: MistakeReasonEvidence.inferred,
        confidence: MistakeReasonConfidence.low,
      );
      final analysis = AnalysisResult(
        finalAnswer: answer,
        steps: explanation.trim().isEmpty
            ? const <String>[]
            : <String>[explanation.trim()],
        aiTags: const <String>['变式题', '试卷变式'],
        knowledgePoints: const <String>[],
        mistakeReason: reason.displayText,
        mistakeReasonDetail: reason,
        studyAdvice: '请回顾原题与解析，下次注意同类步骤。',
        reconstructedQuestionText: prompt,
      );
      final subject = Subject.values.firstWhere(
        (s) => s.name == subjectId,
        orElse: () => Subject.unknown,
      );
      final normalizedLength = normalized.length;
      if (existing == null) {
        await _db.into(_db.questionRecords).insert(
              QuestionRecordsCompanion.insert(
                id: id,
                subject: subject.name,
                originalText: prompt,
                correctedText: prompt,
                masteryLevel: 'newQuestion',
                contentStatus: ContentStatus.ready.name,
                reviewCount: const Value(1),
                nextReviewAt: Value(now.add(const Duration(days: 1))),
                createdAt: now,
                updatedAt: now,
                aiAnalysisJson: Value(jsonEncode(analysis.toJson())),
                aiTags: Value(jsonEncode(const <String>['变式题', '试卷变式'])),
                aiKnowledgePoints: Value(jsonEncode(primaryKp == null
                    ? const <String>[]
                    : <String>[primaryKp])),
                subjectId:
                    Value(subjectId.trim().isEmpty ? null : subjectId.trim()),
                questionType: Value(questionType),
                difficulty: Value(difficulty),
                errorType: const Value('试卷变式答错'),
                source: const Value(sourcePaperVariant),
                normalizedHash: Value('pv_${normalized.hashCode}'),
                normalizedLength: Value(normalizedLength),
                parentQuestionId: Value(
                  (originalQuestionId ?? '').trim().isEmpty
                      ? null
                      : originalQuestionId!.trim(),
                ),
                printedQuestionText: const Value(''),
                studentHandwriting: const Value(''),
                teacherMarks: const Value(''),
              ),
            );
      } else {
        await (_db.update(_db.questionRecords)..where((t) => t.id.equals(id)))
            .write(
          QuestionRecordsCompanion(
            reviewCount: Value(existing.reviewCount + 1),
            nextReviewAt: Value(now.add(const Duration(days: 1))),
            updatedAt: Value(now),
            deletedAt: const Value(null),
          ),
        );
      }
      if (primaryKp != null) {
        final link = await (_db.select(_db.questionKnowledgePoints)
              ..where((t) =>
                  t.questionId.equals(id) &
                  t.knowledgePointId.equals(primaryKp) &
                  t.role.equals('primary')))
            .getSingleOrNull();
        if (link == null) {
          await _db.into(_db.questionKnowledgePoints).insert(
                QuestionKnowledgePointsCompanion.insert(
                  questionId: id,
                  knowledgePointId: primaryKp,
                  role: const Value('primary'),
                  source: const Value('paper_variant'),
                  createdAt: now,
                  updatedAt: now,
                ),
              );
        }
      }
      await _upsertRedoExercise(
        id: id,
        exerciseId: exerciseId.trim(),
        prompt: prompt,
        options: options,
        answer: answer,
        explanation: explanation,
        knowledgePointId: primaryKp,
        originalQuestionId: originalQuestionId,
        questionType: questionType,
        difficulty: difficulty,
        now: now,
      );
    }));
  }

  Future<void> _upsertRedoExercise({
    required String id,
    required String exerciseId,
    required String prompt,
    required List<Object?> options,
    required String answer,
    required String explanation,
    required String? knowledgePointId,
    required String? originalQuestionId,
    required String questionType,
    required String difficulty,
    required DateTime now,
  }) async {
    final exerciseKey = '${id}_redo';
    final optionsJson = ExerciseOptionsCodec.encode(options);
    final existing = await (_db.select(_db.generatedExercises)
          ..where((t) => t.id.equals(exerciseKey)))
        .getSingleOrNull();
    final sourceExerciseId = exerciseId.isEmpty ? null : exerciseId;
    final seedQuestionId = (originalQuestionId ?? '').trim().isEmpty
        ? null
        : originalQuestionId!.trim();
    if (existing == null) {
      await _db.into(_db.generatedExercises).insert(
            GeneratedExercisesCompanion.insert(
              id: exerciseKey,
              questionId: id,
              generationMode: const Value('practice'),
              orderIndex: const Value(0),
              difficulty: difficulty.trim().isEmpty ? 'standard' : difficulty,
              question: prompt,
              answer: answer,
              explanation:
                  Value(explanation.trim().isEmpty ? null : explanation.trim()),
              optionsJson: Value(optionsJson),
              roundIndex: const Value(1),
              roundTotal: const Value(1),
              roundGroupId: Value('$id-redo'),
              sourceExerciseId: Value(sourceExerciseId),
              knowledgePointId: Value(knowledgePointId),
              source: const Value(sourcePaperVariant),
              seedQuestionId: Value(seedQuestionId),
              questionType: Value(questionType),
              createdAt: now,
            ),
          );
      return;
    }
    await (_db.update(_db.generatedExercises)
          ..where((t) => t.id.equals(exerciseKey)))
        .write(
      GeneratedExercisesCompanion(
        difficulty: Value(difficulty.trim().isEmpty ? 'standard' : difficulty),
        question: Value(prompt),
        answer: Value(answer),
        explanation:
            Value(explanation.trim().isEmpty ? null : explanation.trim()),
        optionsJson: Value(optionsJson),
        userAnswer: const Value(null),
        isCorrect: const Value(null),
        sourceExerciseId: Value(sourceExerciseId),
        knowledgePointId: Value(knowledgePointId),
        source: const Value(sourcePaperVariant),
        seedQuestionId: Value(seedQuestionId),
        questionType: Value(questionType),
      ),
    );
  }

  /// 改判为对：只撤销这一次错次；归零时软删除保留历史，不整删错题与错次。
  Future<void> _revokeOne(String id) async {
    await _db.transaction(() async {
      final existing = await (_db.select(_db.questionRecords)
            ..where((t) => t.id.equals(id)))
          .getSingleOrNull();
      if (existing == null || existing.source != sourcePaperVariant) return;
      final remaining = existing.reviewCount - 1;
      if (remaining > 0) {
        await (_db.update(_db.questionRecords)..where((t) => t.id.equals(id)))
            .write(
          QuestionRecordsCompanion(
            reviewCount: Value(remaining),
            updatedAt: Value(_clock()),
          ),
        );
        return;
      }
      await (_db.delete(_db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(id)))
          .go();
      await (_db.update(_db.questionRecords)..where((t) => t.id.equals(id)))
          .write(
        QuestionRecordsCompanion(
          reviewCount: const Value(0),
          deletedAt: Value(_clock()),
          updatedAt: Value(_clock()),
        ),
      );
    });
  }

  Future<void> applyExerciseOutcome({
    required String exerciseId,
    required String prompt,
    required List<Object?> options,
    required String answer,
    required String explanation,
    required String? originalQuestionId,
    required bool isCorrect,
    String? knowledgePointId,
    String questionType = 'choice',
    String difficulty = 'standard',
    bool regrade = false,
  }) async {
    if (exerciseId.trim().isEmpty) return;
    if (isCorrect) {
      if (regrade) await _revokeOne(_idFor(exerciseId, prompt));
      return;
    }
    final source = await (_db.select(_db.questionRecords)
          ..where((t) => t.id.equals(originalQuestionId ?? '')))
        .getSingleOrNull();
    await applyOutcome(
      exerciseId: exerciseId,
      prompt: prompt,
      options: options,
      answer: answer,
      explanation: explanation,
      knowledgePointId: knowledgePointId,
      originalQuestionId: originalQuestionId,
      subjectId: source?.subjectId ?? '',
      questionType: questionType,
      difficulty: difficulty,
      isCorrect: false,
      regrade: regrade,
    );
  }

  Future<String?> _primaryKnowledgePointOf(String? questionId) async {
    final id = (questionId ?? '').trim();
    if (id.isEmpty) return null;
    final row = await (_db.select(_db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(id))
          ..orderBy([(t) => OrderingTerm.desc(t.mistakeRelated)])
          ..limit(1))
        .getSingleOrNull();
    return row?.knowledgePointId;
  }
}
