import 'dart:async';

import 'package:smart_wrong_notebook/src/core/diagnostics/ai_timing.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_local_checker.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';
import 'package:smart_wrong_notebook/src/shared/utils/composite_worksheet_detector.dart';

typedef CandidateAnalysisProgress = void Function(
  int completed,
  int total, {
  int failed,
});

class QuestionAnalysisPipeline {
  const QuestionAnalysisPipeline(this._service);

  final AiAnalysisService _service;

  bool needsExtraction(QuestionRecord source) {
    return source.normalizedQuestionText.isEmpty &&
        !_shouldAnalyzeImageDirectly(source);
  }

  bool requiresImageAnalysis(QuestionRecord source) {
    return _shouldAnalyzeImageDirectly(source) ||
        _shouldUseImageForAnalysis(source);
  }

  Future<QuestionRecord> analyze(
    QuestionRecord source, {
    AiQuestionExtractionResult? extractionResult,
    CandidateAnalysisProgress? onProgress,
    Future<void> Function(QuestionRecord extracted)? onTextExtracted,
    void Function(String partial)? onPartialAnalysis,
  }) async {
    var working = source;
    final shouldAnalyzeImageDirectly = _shouldAnalyzeImageDirectly(working);

    if (needsExtraction(working)) {
      final extractionWatch = Stopwatch()..start();
      final extraction = extractionResult ??
          await _service.extractQuestionStructure(
            subjectName: working.subject.name,
            imagePath: working.imagePath,
            textHint: working.extractedQuestionText,
          );
      working = working.copyWith(
        extractedQuestionText: extraction.extractedQuestionText,
        normalizedQuestionText: extraction.normalizedQuestionText.isNotEmpty
            ? extraction.normalizedQuestionText
            : extraction.extractedQuestionText,
        subject: extraction.subject ?? working.subject,
        splitResult: extraction.splitResult,
        printedQuestionText: extraction.printedQuestionText,
        studentHandwriting: extraction.studentHandwriting,
        teacherMarks: extraction.teacherMarks,
      );
      AiTiming.recordSince('extractDone', extractionWatch);
    }
    if (working.extractedQuestionText.trim().isNotEmpty ||
        working.normalizedQuestionText.trim().isNotEmpty) {
      // 6.7：识题文本一返回就通知上层立即开始候选召回/分类，
      // 与后续拆分/解析并行，且分类失败不能阻断解析。
      final callback = onTextExtracted;
      if (callback != null) {
        unawaited(
          callback(working).catchError((Object error) {
            // 失败隔离：只记录，不影响主解析链路。
            return;
          }),
        );
      }
    }

    if (!(working.splitResult?.hasMultipleCandidates ?? false)) {
      final splitSeed = _splitSeedText(working);
      if (splitSeed.isNotEmpty) {
        final splitResult = await _service.splitQuestionCandidates(
          text: splitSeed,
          subjectName: working.subject.name,
        );
        if (splitResult.hasMultipleCandidates) {
          working = working.copyWith(splitResult: splitResult);
        }
      }
    }

    var candidatePayloads = <CandidateAnalysisPayload>[];
    CandidateAnalysisPayload? firstSuccessfulCandidate;
    if (working.splitResult?.hasMultipleCandidates ?? false) {
      onProgress?.call(
        0,
        working.splitResult!.candidates.length,
        failed: 0,
      );
      candidatePayloads = await _service.analyzeSplitCandidates(
        questionId: working.id,
        subjectName: working.subject.name,
        splitResult: working.splitResult!,
        imagePath: working.imagePath,
        printedQuestionText: working.printedQuestionText,
        studentHandwriting: working.studentHandwriting,
        teacherMarks: working.teacherMarks,
        onProgress: onProgress,
      );
      firstSuccessfulCandidate = candidatePayloads
          .where((payload) => payload.isSuccessful)
          .cast<CandidateAnalysisPayload?>()
          .firstWhere((payload) => payload != null, orElse: () => null);
      if (firstSuccessfulCandidate == null) {
        throw AiAnalysisException('多题解析全部失败，请重试；系统不会保存缺少解析的子题。');
      }
    }

    final shouldUseImageForAnalysis =
        shouldAnalyzeImageDirectly || _shouldUseImageForAnalysis(working);
    final textForAnalysis = shouldUseImageForAnalysis
        ? working.extractedQuestionText
        : working.correctedText;
    final analysisWatch = Stopwatch()..start();
    final analysis = firstSuccessfulCandidate?.analysisResult ??
        await _service.analyzeExtractedQuestion(
          correctedText: textForAnalysis,
          subjectName: working.subject.name,
          imagePath: shouldUseImageForAnalysis ? working.imagePath : null,
          onPartialResponse: onPartialAnalysis,
          studentHandwriting: working.studentHandwriting,
          teacherMarks: working.teacherMarks,
        );
    AiTiming.recordSince('analysisDone', analysisWatch);

    if (firstSuccessfulCandidate == null &&
        analysis.reconstructedQuestionText.trim().isNotEmpty) {
      working = working.copyWith(
        extractedQuestionText: analysis.reconstructedQuestionText,
        normalizedQuestionText: analysis.reconstructedQuestionText,
      );
    }

    final finalSubject = analysis.subject ?? working.subject;
    final finalText = working.normalizedQuestionText.trim().isNotEmpty
        ? working.normalizedQuestionText
        : working.extractedQuestionText;
    var normalizedAnalysis = analysis;
    final rawReason = analysis.mistakeReasonDetail ??
        MistakeReason.tryParse(analysis.mistakeReason);
    if (rawReason != null) {
      final validation = MistakeReasonValidator.validate(
        rawReason,
        questionText: finalText,
        studentHandwriting: working.studentHandwriting,
        wrongWordTexts: [for (final w in analysis.wrongWords) w.word],
      );
      final checkedReason = validation.reason;
      normalizedAnalysis = normalizedAnalysis.copyWith(
        mistakeReason: checkedReason.displayText,
        mistakeReasonDetail: checkedReason,
        localCheckWarnings: validation.violations.isEmpty
            ? normalizedAnalysis.localCheckWarnings
            : [
                ...normalizedAnalysis.localCheckWarnings,
                ...validation.violations.map((v) => '错因门槛：$v'),
              ],
      );
    }
    final local = AnalysisLocalChecker.check(
      normalizedAnalysis,
      questionText: finalText,
    );
    normalizedAnalysis = local.analysis;
    if (local.issues.isNotEmpty) {
      normalizedAnalysis = normalizedAnalysis.copyWith(
        consistencyStatus: AnalysisConsistencyStatus.needsReview,
        consistencyNote: [
          normalizedAnalysis.consistencyNote,
          ...local.issues,
        ].where((e) => e.trim().isNotEmpty).join('；'),
      );
    }
    final existingDecision = working.questionTypeDecision;
    final typeDecision = working.questionTypeLocked && existingDecision != null
        ? existingDecision
        : ExerciseQuestionTypeClassifier.classify(
            questionText: finalText,
            subject: finalSubject,
            aiTags: analysis.aiTags,
            knowledgePointNames: analysis.knowledgePointNames,
            metaText: [
              finalSubject.label,
              if (working.grade != null) '${working.grade}年级',
              if ((working.semester ?? '').trim().isNotEmpty) working.semester!,
            ].join(' '),
          );
    return working.copyWith(
      contentStatus: ContentStatus.ready,
      analysisResult: normalizedAnalysis,
      savedExercises: const [],
      subject: finalSubject,
      aiTags: analysis.aiTags,
      aiKnowledgePoints: analysis.knowledgePointNames,
      questionTypeDecision: typeDecision,
      candidateAnalyses: candidatePayloads.map((payload) {
        final candidateQuestionText =
            payload.questionText.trim().isNotEmpty ? payload.questionText : '';
        var candidateAnalysis = payload.analysisResult;
        if (candidateAnalysis != null) {
          final candidateReason = candidateAnalysis.mistakeReasonDetail ??
              MistakeReason.tryParse(candidateAnalysis.mistakeReason);
          if (candidateReason != null) {
            final validation = MistakeReasonValidator.validate(
              candidateReason,
              questionText: candidateQuestionText,
              studentHandwriting: payload.studentHandwriting.isNotEmpty
                  ? payload.studentHandwriting
                  : working.studentHandwriting,
              wrongWordTexts: [
                for (final w in candidateAnalysis.wrongWords) w.word,
              ],
            );
            candidateAnalysis = candidateAnalysis.copyWith(
              mistakeReason: validation.reason.displayText,
              mistakeReasonDetail: validation.reason,
              localCheckWarnings: validation.violations.isEmpty
                  ? candidateAnalysis.localCheckWarnings
                  : [
                      ...candidateAnalysis.localCheckWarnings,
                      ...validation.violations.map((v) => '错因门槛：$v'),
                    ],
            );
          }
        }
        return CandidateAnalysisSnapshot(
          candidateId: payload.candidateId,
          order: payload.order,
          questionText: payload.questionText,
          analysisResult: candidateAnalysis,
          savedExercises: const [],
          subject: payload.subject,
          aiTags: payload.aiTags,
          aiKnowledgePoints: payload.aiKnowledgePoints,
          printedQuestionText: payload.printedQuestionText.isNotEmpty
              ? payload.printedQuestionText
              : working.printedQuestionText,
          studentHandwriting: payload.studentHandwriting.isNotEmpty
              ? payload.studentHandwriting
              : working.studentHandwriting,
          teacherMarks: payload.teacherMarks.isNotEmpty
              ? payload.teacherMarks
              : working.teacherMarks,
          status: payload.status,
          errorMessage: payload.errorMessage,
        );
      }).toList(),
    );
  }

  bool _shouldAnalyzeImageDirectly(QuestionRecord question) {
    final subject = question.subject;
    final text = question.correctedText.trim();
    if (subject == Subject.english ||
        subject == Subject.chinese ||
        subject == Subject.history ||
        subject == Subject.geography ||
        subject == Subject.politics) {
      return text.isEmpty ||
          isCompositeLanguageWorksheet(text, subject: subject);
    }
    return false;
  }

  bool _shouldUseImageForAnalysis(QuestionRecord question) {
    final text = question.correctedText.trim();
    if (_service.isGraphicalQuestion(
      text,
      question.subject.name,
      imagePath: question.imagePath,
    )) {
      return true;
    }
    if (text.length < 20) return true;

    return RegExp(
      '如图|图中|图示|下图|上图|左图|右图|根据图|观察图|函数图像|坐标系|电路图|表格|统计图|示意图',
    ).hasMatch(text);
  }

  String _splitSeedText(QuestionRecord question) {
    final normalized = question.normalizedQuestionText.trim();
    if (normalized.isNotEmpty) return normalized;
    final extracted = question.extractedQuestionText.trim();
    if (extracted.isNotEmpty) return extracted;
    return question.correctedText.trim();
  }
}
