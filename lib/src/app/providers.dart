import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show AppDatabase, ImportTaskRow;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/ai_usage_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_importer.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_point_governance_service.dart';
import 'package:smart_wrong_notebook/src/data/services/wrong_words_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_batch_service.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/review_queue_service.dart';
import 'package:smart_wrong_notebook/src/data/services/actionable_stats_service.dart';
import 'package:smart_wrong_notebook/src/data/services/subject_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/variant_wrong_question_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_generation_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_attempt_service.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_review_service.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_audit_service.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/data/services/import_task_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_image_post_processor.dart';
import 'package:smart_wrong_notebook/src/data/services/follow_up_revision_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_archive_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/shared_prefs_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/shared_prefs_review_log_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/shared_prefs_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/repositories/review_log_repository.dart';
import 'package:smart_wrong_notebook/src/domain/repositories/ai_conversation_repository.dart';
import 'package:smart_wrong_notebook/src/domain/repositories/analysis_job_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/capture_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notification_service.dart';
import 'package:smart_wrong_notebook/src/data/services/ocr_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_split_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_coordinator.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_pipeline.dart';
import 'package:smart_wrong_notebook/src/data/services/scan_task_lifecycle_service.dart';
import 'package:smart_wrong_notebook/src/data/services/ai_learning_task_coordinator.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_task_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_stats.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_job.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/services/mistake_reason_validator.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_split_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_split_session.dart';
import 'package:smart_wrong_notebook/src/domain/models/review_log.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

// --- Repository providers (default implementations) ---

final Provider<QuestionRepository> questionRepositoryProvider =
    Provider<QuestionRepository>((ref) {
  return SharedPrefsQuestionRepository();
});

final Provider<SettingsRepository> settingsRepositoryProvider =
    Provider<SettingsRepository>((ref) {
  return SharedPrefsSettingsRepository.instance;
});

// ReviewLogRepository - stored in SharedPreferences
final Provider<ReviewLogRepository> reviewLogRepositoryProvider =
    Provider<ReviewLogRepository>((ref) {
  return SharedPrefsReviewLogRepository();
});

final Provider<AiConversationRepository> aiConversationRepositoryProvider =
    Provider<AiConversationRepository>((ref) {
  return InMemoryAiConversationRepository();
});

final Provider<AnalysisJobRepository?> analysisJobRepositoryProvider =
    Provider<AnalysisJobRepository?>((ref) => null);

final Provider<ScanTaskLifecycleService> scanTaskLifecycleServiceProvider =
    Provider<ScanTaskLifecycleService>((ref) {
  return ScanTaskLifecycleService(
    analysisJobs: ref.watch(analysisJobRepositoryProvider),
    questions: ref.watch(questionRepositoryProvider),
  );
});

final AutoDisposeFutureProvider<int> scanTaskCountProvider =
    FutureProvider.autoDispose<int>((ref) {
  return ref.watch(scanTaskLifecycleServiceProvider).countTasks();
});

final AutoDisposeFutureProvider<int> failedAnalysisTaskCountProvider =
    FutureProvider.autoDispose<int>((ref) async {
  final repository = ref.watch(analysisJobRepositoryProvider);
  if (repository == null) {
    return 0;
  }
  final jobs = await repository.listAll();
  return jobs.where((job) => job.status == AnalysisJobStatus.failed).length;
});

// --- Service providers ---

final Provider<AiAnalysisService> aiAnalysisServiceProvider =
    Provider<AiAnalysisService>((ref) {
  return AiAnalysisService(
    settingsRepository: ref.read(settingsRepositoryProvider),
    questionRepository: ref.read(questionRepositoryProvider),
    deferConsistencyReview: true,
    usageRecorder: DriftAiUsageRecorder(ref.read(appDatabaseProvider),
        onRecorded: () => ref.invalidate(aiUsageSummaryProvider)),
    materialContextLoader: (materialId) =>
        ref.read(materialServiceProvider).contextText(materialId),
  );
});

final Provider<QuestionAnalysisCoordinator>
    questionAnalysisCoordinatorProvider =
    Provider<QuestionAnalysisCoordinator>((ref) {
  return DirectQuestionAnalysisCoordinator(
    QuestionAnalysisPipeline(ref.read(aiAnalysisServiceProvider)),
  );
});

final Provider<AiLearningTaskCoordinator> aiLearningTaskCoordinatorProvider =
    Provider<AiLearningTaskCoordinator>((ref) {
  return DirectAiLearningTaskCoordinator(
    ref.read(aiAnalysisServiceProvider),
  );
});

final StreamProvider<List<QuestionAnalysisTaskSnapshot>>
    backgroundAnalysisTasksProvider =
    StreamProvider<List<QuestionAnalysisTaskSnapshot>>((ref) {
  final repository = ref.watch(analysisJobRepositoryProvider);
  final coordinator = ref.watch(questionAnalysisCoordinatorProvider);
  if (repository == null ||
      coordinator is! BackgroundQuestionAnalysisCoordinator) {
    return Stream<List<QuestionAnalysisTaskSnapshot>>.value(
      const <QuestionAnalysisTaskSnapshot>[],
    );
  }

  return repository.watchAll().map((jobs) {
    final jobsById = <String, AnalysisJob>{
      for (final job in jobs) job.id: job,
    };
    final latestByQuestion = <String, AnalysisJob>{};
    for (final job in jobs) {
      if (job.taskSpec.type != AiTaskType.firstPassAnalysis) continue;
      final questionId = job.taskSpec.parentQuestionId;
      final existing = latestByQuestion[questionId];
      if (existing == null || job.createdAt.isAfter(existing.createdAt)) {
        latestByQuestion[questionId] = job;
      }
    }

    final snapshots = <QuestionAnalysisTaskSnapshot>[];
    for (final job in latestByQuestion.values) {
      try {
        snapshots.add(coordinator.snapshotFromJob(
          job,
          dependencyJobs: job.taskSpec.dependencyJobIds
              .map((id) => jobsById[id])
              .whereType<AnalysisJob>(),
          relatedJobs: jobs.where(
            (item) =>
                item.taskSpec.parentQuestionId == job.taskSpec.parentQuestionId,
          ),
        ));
      } catch (_) {
        // A malformed legacy task must not break the whole home screen.
      }
    }
    snapshots.sort(_compareAnalysisTasks);
    return snapshots;
  });
});

int _compareAnalysisTasks(
  QuestionAnalysisTaskSnapshot left,
  QuestionAnalysisTaskSnapshot right,
) {
  final leftRank = _analysisTaskRank(left.job.status);
  final rightRank = _analysisTaskRank(right.job.status);
  if (leftRank != rightRank) return leftRank.compareTo(rightRank);
  if (left.job.status == AnalysisJobStatus.queued) {
    return left.job.createdAt.compareTo(right.job.createdAt);
  }
  return right.job.createdAt.compareTo(left.job.createdAt);
}

int _analysisTaskRank(AnalysisJobStatus status) => switch (status) {
      AnalysisJobStatus.running => 0,
      AnalysisJobStatus.queued => 1,
      AnalysisJobStatus.completed => 2,
      AnalysisJobStatus.failed => 3,
      AnalysisJobStatus.cancelled => 4,
    };

final Provider<ImageStorageService> imageStorageServiceProvider =
    Provider<ImageStorageService>((ref) {
  return ImageStorageService();
});

final Provider<OcrService> ocrServiceProvider = Provider<OcrService>((ref) {
  return OcrService();
});

final Provider<QuestionSplitService> questionSplitServiceProvider =
    Provider<QuestionSplitService>((ref) {
  return QuestionSplitService(
      aiAnalysisService: ref.read(aiAnalysisServiceProvider));
});

final Provider<NotificationService> notificationServiceProvider =
    Provider<NotificationService>((ref) {
  return NotificationService(
      questionRepository: ref.read(questionRepositoryProvider));
});

final Provider<CaptureService> captureServiceProvider =
    Provider<CaptureService>((ref) {
  return CaptureService(storage: ref.read(imageStorageServiceProvider));
});

// --- Current question flow ---

final StateProvider<QuestionRecord?> currentQuestionProvider =
    StateProvider<QuestionRecord?>((ref) => null);

enum PracticeContextSource { analysis, notebook }

class PracticeContext {
  const PracticeContext({
    required this.source,
    this.candidateId,
    this.candidateOrder,
    required this.returnRoute,
  });

  final PracticeContextSource source;
  final String? candidateId;
  final int? candidateOrder;
  final String returnRoute;
}

final StateProvider<PracticeContext?> currentPracticeContextProvider =
    StateProvider<PracticeContext?>((ref) => null);

final StateProvider<QuestionSplitSession?> currentQuestionSplitSessionProvider =
    StateProvider<QuestionSplitSession?>((ref) => null);

Future<QuestionSplitSession> buildQuestionSplitSession(
  QuestionRecord source, {
  QuestionSplitService splitter = const QuestionSplitService(),
}) async {
  final result = source.splitResult ??
      await _resolveSplitResult(source, splitter: splitter);

  final hasMultipleCandidates = result.hasMultipleCandidates;
  var failedCandidateCount = 0;
  var retryingCandidateCount = 0;
  final drafts = <QuestionSplitDraft>[];
  for (final candidate in result.candidates) {
    final snapshot = source.candidateAnalyses
        .where((analysis) => analysis.order == candidate.order)
        .cast<CandidateAnalysisSnapshot?>()
        .firstWhere((analysis) => analysis != null, orElse: () => null);
    final canSave = !hasMultipleCandidates || (snapshot?.isSuccessful ?? false);
    final isRetrying = snapshot?.status == CandidateAnalysisStatus.queued ||
        snapshot?.status == CandidateAnalysisStatus.running;
    if (isRetrying) {
      retryingCandidateCount++;
      continue;
    }
    if (!canSave) {
      failedCandidateCount++;
      continue;
    }
    drafts.add(QuestionSplitDraft(
      id: '${source.id}-${candidate.order - 1}',
      text: candidate.text,
      selected: true,
      originalOrder: candidate.order,
      contentFormat: source.contentFormat,
    ));
  }

  return QuestionSplitSession(
    source: source,
    strategy: result.strategy,
    drafts: drafts,
    failedCandidateCount: failedCandidateCount,
    retryingCandidateCount: retryingCandidateCount,
  );
}

Future<QuestionSplitResult> _resolveSplitResult(
  QuestionRecord source, {
  required QuestionSplitService splitter,
}) async {
  final normalized = source.normalizedQuestionText.trim();
  final extracted = source.extractedQuestionText.trim();
  final seedText = normalized.isNotEmpty ? normalized : extracted;
  return splitter.split(seedText, subject: source.subject);
}

QuestionRecord buildSplitQuestionRecord({
  required QuestionRecord source,
  required QuestionSplitDraft draft,
  required int sortOrder,
}) {
  final trimmedText = draft.text.trim();
  final now = DateTime.now();
  final candidateSnapshot = source.candidateAnalyses
      .where((candidate) {
        return candidate.order == draft.originalOrder;
      })
      .cast<CandidateAnalysisSnapshot?>()
      .firstWhere(
        (candidate) => candidate != null,
        orElse: () => null,
      );
  final hasMultipleCandidates =
      source.splitResult?.hasMultipleCandidates ?? false;
  if (hasMultipleCandidates && !(candidateSnapshot?.isSuccessful ?? false)) {
    throw StateError('解析失败的子题不能保存到错题本。');
  }
  final analysisResult = candidateSnapshot?.analysisResult ??
      (hasMultipleCandidates ? null : source.analysisResult);
  final savedExercises = (candidateSnapshot?.savedExercises ??
          (hasMultipleCandidates
              ? const <GeneratedExercise>[]
              : source.savedExercises))
      .asMap()
      .entries
      .map((entry) {
    final order = entry.value.order ?? entry.key;
    final roundIndex = entry.value.roundIndex ?? 1;
    return entry.value.copyWith(
      id: '${source.id}-$sortOrder-round-$roundIndex-exercise-${order + 1}',
      questionId: '${source.id}-$sortOrder',
      order: order,
    );
  }).toList();
  final aiTags = candidateSnapshot?.aiTags ??
      (hasMultipleCandidates ? const <String>[] : source.aiTags);
  final aiKnowledgePoints = candidateSnapshot?.aiKnowledgePoints ??
      (hasMultipleCandidates ? const <String>[] : source.aiKnowledgePoints);
  final subject =
      candidateSnapshot?.subject ?? analysisResult?.subject ?? source.subject;
  final printedQuestionText = candidateSnapshot != null &&
          candidateSnapshot.printedQuestionText.isNotEmpty
      ? candidateSnapshot.printedQuestionText
      : source.printedQuestionText;
  final isSplitCandidate = candidateSnapshot != null || hasMultipleCandidates;
  final studentHandwriting = hasMultipleCandidates
      ? (candidateSnapshot?.studentHandwriting ?? '')
      : candidateSnapshot != null &&
              candidateSnapshot.studentHandwriting.isNotEmpty
          ? candidateSnapshot.studentHandwriting
          : source.studentHandwriting;
  final teacherMarks =
      candidateSnapshot != null && candidateSnapshot.teacherMarks.isNotEmpty
          ? candidateSnapshot.teacherMarks
          : source.teacherMarks;
  // Q3：拆分保存前按子题自己的三字段再过一次 K4 错因门槛，避免旧快照
  // 或未经校验的分析结果绕过校验直接落库。
  var savedAnalysis = analysisResult;
  if (analysisResult != null) {
    final rawReason = analysisResult.mistakeReasonDetail ??
        MistakeReason.tryParse(analysisResult.mistakeReason);
    if (rawReason != null) {
      final validation = MistakeReasonValidator.validate(
        rawReason,
        questionText: trimmedText,
        studentHandwriting: studentHandwriting,
        forceInferredWhenEmptyHandwriting: isSplitCandidate,
        wrongWordTexts: [for (final w in analysisResult.wrongWords) w.word],
      );
      savedAnalysis = analysisResult.copyWith(
        mistakeReason: validation.reason.displayText,
        mistakeReasonDetail: validation.reason,
        localCheckWarnings: validation.violations.isEmpty
            ? analysisResult.localCheckWarnings
            : [
                ...analysisResult.localCheckWarnings,
                ...validation.violations.map((v) => '错因门槛：$v'),
              ],
      );
    }
  }

  return QuestionRecord(
    id: '${source.id}-$sortOrder',
    imagePath: source.imagePath,
    subject: subject,
    extractedQuestionText: trimmedText,
    normalizedQuestionText: trimmedText,
    printedQuestionText: printedQuestionText,
    studentHandwriting: studentHandwriting,
    teacherMarks: teacherMarks,
    contentFormat: draft.contentFormat ?? source.contentFormat,
    tags: source.tags,
    createdAt: now,
    updatedAt: now,
    lastReviewedAt: null,
    reviewCount: 0,
    isFavorite: false,
    contentStatus: source.contentStatus,
    masteryLevel: MasteryLevel.newQuestion,
    analysisResult: savedAnalysis,
    savedExercises: savedExercises,
    aiTags: aiTags,
    aiKnowledgePoints: aiKnowledgePoints,
    customTags: source.customTags,
    parentQuestionId: source.id,
    rootQuestionId: source.rootQuestionId ?? source.id,
    splitOrder: sortOrder,
    subjectId:
        taxonomySubjectIdFor(subject, grade: source.grade) ?? source.subjectId,
    stage: source.stage,
    grade: source.grade,
    semester: source.semester,
    schoolYear: source.schoolYear,
    materialId: source.materialId,
  );
}

// --- Internal version counter for cache invalidation ---

final StateProvider<int> _listVersionProvider = StateProvider<int>((ref) => 0);

/// Call after any mutation (save, delete, review) to refresh list/review providers.
void invalidateQuestionList(WidgetRef ref) {
  ref.read(_listVersionProvider.notifier).state++;
}

// --- All questions list ---

final FutureProvider<List<QuestionRecord>> questionListProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  ref.watch(_listVersionProvider);
  return ref.read(questionRepositoryProvider).listAll();
});

/// N4：是否在错题本/首页显示旧学段归档题目。默认只看当前学段。
final StateProvider<bool> showArchivedQuestionsProvider =
    StateProvider<bool>((ref) => false);

/// N4：当前学段题目（升学后旧学段自动归档，不删除）。
final FutureProvider<List<QuestionRecord>> activeQuestionListProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  ref.watch(_listVersionProvider);
  final all = await ref.read(questionRepositoryProvider).listAll();
  final term = ref.watch(currentSchoolTermProvider);
  return const SchoolArchiveService().active(all, term: term);
});

/// N4：旧学段归档题目（供“薄弱节点携带”与归档查看）。
final FutureProvider<List<QuestionRecord>> archivedQuestionListProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  ref.watch(_listVersionProvider);
  final all = await ref.read(questionRepositoryProvider).listAll();
  final term = ref.watch(currentSchoolTermProvider);
  return const SchoolArchiveService().archived(all, term: term);
});

final FutureProvider<List<ReviewLog>> reviewLogListProvider =
    FutureProvider<List<ReviewLog>>((ref) async {
  ref.watch(_listVersionProvider);
  return ref.read(reviewLogRepositoryProvider).listAll();
});

class QuestionBatchGroup {
  const QuestionBatchGroup({required this.rootId, required this.questions});

  final String rootId;
  final List<QuestionRecord> questions;
}

final FutureProvider<Map<String, QuestionBatchGroup>>
    questionBatchGroupsProvider =
    FutureProvider<Map<String, QuestionBatchGroup>>((ref) async {
  ref.watch(_listVersionProvider);
  final all = await ref.read(questionRepositoryProvider).listAll();
  return buildQuestionBatchGroups(all);
});

Map<String, QuestionBatchGroup> buildQuestionBatchGroups(
    List<QuestionRecord> questions) {
  final grouped = <String, List<QuestionRecord>>{};

  for (final question in questions) {
    final rootId = _questionBatchRootId(question);
    if (rootId == null) continue;
    grouped.putIfAbsent(rootId, () => <QuestionRecord>[]).add(question);
  }

  final result = <String, QuestionBatchGroup>{};
  for (final entry in grouped.entries) {
    if (entry.value.length < 2) continue;
    final sorted = [...entry.value]..sort(_compareBatchQuestions);
    result[entry.key] =
        QuestionBatchGroup(rootId: entry.key, questions: sorted);
  }
  return result;
}

String? questionBatchRootId(QuestionRecord question) =>
    _questionBatchRootId(question);

String? _questionBatchRootId(QuestionRecord question) {
  final rootId = question.rootQuestionId ?? question.parentQuestionId;
  return rootId == null || rootId.isEmpty ? null : rootId;
}

int _compareBatchQuestions(QuestionRecord a, QuestionRecord b) {
  final orderA = a.splitOrder;
  final orderB = b.splitOrder;
  if (orderA != null && orderB != null && orderA != orderB) {
    return orderA.compareTo(orderB);
  }
  if (orderA != null && orderB == null) return -1;
  if (orderA == null && orderB != null) return 1;
  final created = a.createdAt.compareTo(b.createdAt);
  if (created != 0) return created;
  return a.id.compareTo(b.id);
}

// --- Questions due for review ---

final FutureProvider<List<QuestionRecord>> dueReviewProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  final queue = await ref.watch(reviewQueueProvider.future);
  return queue.questions;
});

// --- Notebook filter state ---

final StateProvider<Subject?> selectedSubjectFilterProvider =
    StateProvider<Subject?>((ref) => null);

final StateProvider<MasteryLevel?> selectedMasteryFilterProvider =
    StateProvider<MasteryLevel?>((ref) => null);

final StateProvider<bool> selectedCreatedTodayFilterProvider =
    StateProvider<bool>((ref) => false);

final StateProvider<String> searchQueryProvider =
    StateProvider<String>((ref) => '');

final StateProvider<String?> selectedKnowledgePointFilterProvider =
    StateProvider<String?>((ref) => null);

// 多选标签过滤
final StateProvider<List<String>> selectedTagsFilterProvider =
    StateProvider<List<String>>((ref) => []);

// --- All tags provider ---
final FutureProvider<List<String>> allTagsProvider =
    FutureProvider<List<String>>((ref) async {
  ref.watch(_listVersionProvider);
  final all = await ref.read(questionRepositoryProvider).listAll();
  final tags = <String>{};
  for (final q in all) {
    // 添加 AI 短标签
    tags.addAll(q.aiTags);
    // 添加 AI 知识点
    tags.addAll(q.aiKnowledgePoints);
    // 添加自定义标签
    tags.addAll(q.customTags);
  }
  return tags.toList()..sort();
});

// --- Filtered notebook list ---

final FutureProvider<List<QuestionRecord>> filteredQuestionListProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  final all = await ref.watch(notebookAllQuestionsProvider.future);

  final subject = ref.watch(selectedSubjectFilterProvider);
  final mastery = ref.watch(selectedMasteryFilterProvider);
  final createdToday = ref.watch(selectedCreatedTodayFilterProvider);
  final query = ref.watch(searchQueryProvider).toLowerCase();
  final knowledgePoint = ref.watch(selectedKnowledgePointFilterProvider);
  final selectedTags = ref.watch(selectedTagsFilterProvider);

  final now = DateTime.now();
  return all.where((QuestionRecord q) {
    if (subject != null && q.subject != subject) return false;
    if (mastery != null && q.masteryLevel != mastery) return false;
    if (createdToday &&
        (q.createdAt.year != now.year ||
            q.createdAt.month != now.month ||
            q.createdAt.day != now.day)) {
      return false;
    }
    if (query.isNotEmpty &&
        !q.normalizedQuestionText.toLowerCase().contains(query)) {
      return false;
    }
    // AI 知识点过滤：匹配任意一个知识点
    if (knowledgePoint != null && knowledgePoint.isNotEmpty) {
      final kps = q.aiKnowledgePoints;
      if (!kps.any((kp) => kp.contains(knowledgePoint))) return false;
    }
    // 多选标签过滤：必须包含所有选中的标签
    if (selectedTags.isNotEmpty) {
      final allQTags = [...q.aiKnowledgePoints, ...q.customTags];
      for (final tag in selectedTags) {
        if (!allQTags.any((t) => t.contains(tag))) return false;
      }
    }
    return true;
  }).toList();
});

// --- H: 错题本知识点索引与筛选状态 ---

final StateProvider<NotebookPointFilter> notebookPointFilterProvider =
    StateProvider<NotebookPointFilter>((ref) => NotebookPointFilter.unmastered);

final StateProvider<NotebookPointSort> notebookPointSortProvider =
    StateProvider<NotebookPointSort>((ref) => NotebookPointSort.priority);

/// null 表示左栏显示全部学科；`__notebook_pending__` 表示待整理/通用兜底桶。
final StateProvider<String?> selectedNotebookPointProvider =
    StateProvider<String?>((ref) => null);

/// 左栏学科标签只从「实际存在错题」的题目中推导，不读种子库全量学科。
final FutureProvider<List<QuestionRecord>> notebookAllQuestionsProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  if (ref.watch(showArchivedQuestionsProvider)) {
    return ref.watch(questionListProvider.future);
  }
  return ref.watch(activeQuestionListProvider.future);
});

final FutureProvider<NotebookKnowledgeIndex> notebookIndexProvider =
    FutureProvider<NotebookKnowledgeIndex>((ref) async {
  final questions = await ref.watch(notebookAllQuestionsProvider.future);
  try {
    return await ref
        .read(notebookKnowledgeServiceProvider)
        .load(questions: questions);
  } catch (error) {
    // 纯内存仓库测试 / 数据库初始化失败时，退路仍按题目已有知识点文本显示，
    // 并返回 warning 供界面显式提示，不伪装成“没有知识点”。
    return ref
        .read(notebookKnowledgeServiceProvider)
        .fallback(questions, warning: '知识点数据暂不可用，已按题目已有知识点文本归类：$error');
  }
});

final Provider<NotebookKnowledgeService> notebookKnowledgeServiceProvider =
    Provider<NotebookKnowledgeService>((ref) {
  return NotebookKnowledgeService(ref.watch(appDatabaseProvider));
});

/// L1：题目详情页「所属知识点」三态（已关联/仅兜底/未关联）。
final AutoDisposeFutureProviderFamily<QuestionKnowledgeAttribution, String>
    questionKnowledgeAttributionProvider =
    FutureProvider.autoDispose.family<QuestionKnowledgeAttribution, String>(
  (ref, questionId) async {
    ref.watch(_listVersionProvider);
    final question =
        await ref.read(questionRepositoryProvider).getById(questionId);
    if (question == null) {
      throw StateError('错题不存在：$questionId');
    }
    return ref
        .read(notebookKnowledgeServiceProvider)
        .loadQuestionAttribution(question: question);
  },
);

final FutureProvider<List<QuestionRecord>> notebookVisibleQuestionsProvider =
    FutureProvider<List<QuestionRecord>>((ref) async {
  final filtered = await ref.watch(filteredQuestionListProvider.future);
  final selected = ref.watch(selectedNotebookPointProvider);
  if (selected == null) return filtered;
  final index = await ref.watch(notebookIndexProvider.future);
  if (selected == NotebookKnowledgeIndex.pendingId) {
    return filtered
        .where((q) => index.pendingQuestionIds.contains(q.id))
        .toList();
  }
  final point = index.point(selected);
  if (point == null) return const <QuestionRecord>[];
  return filtered.where((q) => point.questionIds.contains(q.id)).toList();
});

// --- Theme mode ---

final StateNotifierProvider<ThemeModeNotifier, ThemeMode> themeModeProvider =
    StateNotifierProvider<ThemeModeNotifier, ThemeMode>((ref) {
  return ThemeModeNotifier(ref.read(settingsRepositoryProvider));
});

class ThemeModeNotifier extends StateNotifier<ThemeMode> {
  ThemeModeNotifier(this._settingsRepo) : super(ThemeMode.system) {
    _load();
  }

  final SettingsRepository _settingsRepo;

  Future<void> _load() async {
    final value = await _settingsRepo.getString('theme_mode');
    final mode = switch (value) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
    state = mode;
  }

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };
    await _settingsRepo.setString('theme_mode', value);
  }
}

// --- 知识点体系 / 种子导入 / 学生档案 ---

final Provider<AppDatabase> appDatabaseProvider =
    Provider<AppDatabase>((ref) => AppDatabase());

final Provider<TaxonomyRepository> taxonomyRepositoryProvider =
    Provider<TaxonomyRepository>((ref) {
  return TaxonomyRepository(ref.watch(appDatabaseProvider));
});

final Provider<SeedImporter> seedImporterProvider =
    Provider<SeedImporter>((ref) {
  return SeedImporter(ref.watch(appDatabaseProvider));
});

/// 种子数据的版本、来源与许可信息（供「关于与数据来源」页面展示）。
final FutureProvider<Map<String, String?>> seedLicenseInfoProvider =
    FutureProvider<Map<String, String?>>((ref) {
  return ref.watch(seedImporterProvider).licenseInfo();
});

/// 阶段 5.1：种子数据完整性状态（关于页展示校验结果与修复入口）。
final FutureProvider<SeedStatus> seedStatusProvider =
    FutureProvider<SeedStatus>((ref) {
  return ref.watch(seedImporterProvider).inspect();
});

/// 学科列表（含用户覆盖）。
final FutureProvider<List<SubjectView>> subjectsProvider =
    FutureProvider<List<SubjectView>>((ref) {
  return ref.watch(taxonomyRepositoryProvider).listSubjects();
});

class StudentProfileNotifier extends StateNotifier<StudentProfile> {
  StudentProfileNotifier(this._settingsRepo) : super(const StudentProfile()) {
    _load();
  }

  final SettingsRepository _settingsRepo;

  Future<void> _load() async {
    try {
      final raw = await _settingsRepo.getString(StudentProfile.settingsKey);
      final profile = StudentProfile.parse(raw);
      if (mounted) state = profile;
    } catch (_) {
      // 损坏的档案不阻塞应用，回退为未配置。
    }
  }

  Future<void> save(StudentProfile profile) async {
    state = profile;
    await _settingsRepo.setString(
      StudentProfile.settingsKey,
      profile.encode(),
    );
  }

  Future<void> setEnrollmentYear(int? year) async {
    await save(state.copyWith(
      enrollmentYear: year,
      clearEnrollmentYear: year == null,
    ));
  }

  Future<void> setTextbookVersion(String subjectId, String version) async {
    final next = Map<String, String>.from(state.textbookVersions);
    if (version.trim().isEmpty) {
      next.remove(subjectId);
    } else {
      next[subjectId] = version.trim();
    }
    await save(state.copyWith(textbookVersions: next));
  }

  Future<void> markSchoolYearPrompted(int schoolYearStartYear) async {
    await save(state.copyWith(lastSchoolYearPrompted: schoolYearStartYear));
  }
}

final StateNotifierProvider<StudentProfileNotifier, StudentProfile>
    studentProfileProvider =
    StateNotifierProvider<StudentProfileNotifier, StudentProfile>((ref) {
  return StudentProfileNotifier(ref.read(settingsRepositoryProvider));
});

/// 保存错题后的知识点分类钩子：本地候选召回 → AI 选择 → 校验落库。
///
/// 默认空实现，真实实现在 main.dart 的 ProviderScope 中覆盖（注入数据库与设置仓库），
/// 这样单元/组件测试默认不会触发数据库访问或网络请求。
typedef QuestionClassificationRunner = Future<void> Function(
    List<QuestionRecord> records);

final Provider<QuestionClassificationRunner>
    questionClassificationRunnerProvider =
    Provider<QuestionClassificationRunner>((ref) {
  return (List<QuestionRecord> records) async {};
});

/// 知识点分类服务（阶段 2 整改：单题补分类/未关联题批量补分类共用）。
final Provider<QuestionClassificationService>
    questionClassificationServiceProvider =
    Provider<QuestionClassificationService>((ref) {
  return QuestionClassificationService(
    db: ref.watch(appDatabaseProvider),
    taxonomy: ref.watch(taxonomyRepositoryProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
    usageRecorder: DriftAiUsageRecorder(ref.watch(appDatabaseProvider),
        onRecorded: () => ref.invalidate(aiUsageSummaryProvider)),
    governance: ref.watch(knowledgePointGovernanceServiceProvider),
  );
});

/// 阶段 F：知识点自动建点/查重/合并/兜底。
final Provider<KnowledgePointGovernanceService>
    knowledgePointGovernanceServiceProvider =
    Provider<KnowledgePointGovernanceService>((ref) {
  return KnowledgePointGovernanceService(
    db: ref.watch(appDatabaseProvider),
    taxonomy: ref.watch(taxonomyRepositoryProvider),
  );
});

/// 阶段 F7：语文错字记录与统计。
final Provider<WrongWordsService> wrongWordsServiceProvider =
    Provider<WrongWordsService>((ref) {
  return WrongWordsService(ref.watch(appDatabaseProvider));
});

/// 当前学生档案解析出的年级/学期（未配置时为 null）。
final Provider<SchoolTerm?> currentSchoolTermProvider = Provider((ref) {
  final profile = ref.watch(studentProfileProvider);
  if (!profile.isConfigured) return null;
  final enrollmentYear = profile.enrollmentYear;
  if (enrollmentYear == null) return null;
  return SchoolCalendar.resolve(DateTime.now(), enrollmentYear);
});

/// 作答事件与掌握度服务（阶段 6：统一 attempts 事件源）。
final Provider<MasteryService> masteryServiceProvider =
    Provider<MasteryService>((ref) {
  return MasteryService(ref.watch(appDatabaseProvider));
});

/// N1：今日复习队列（到期 + 薄弱自动排序）。
final Provider<ReviewQueueService> reviewQueueServiceProvider =
    Provider<ReviewQueueService>((ref) {
  return ReviewQueueService(
    ref.watch(appDatabaseProvider),
    mastery: ref.watch(masteryServiceProvider),
  );
});

final FutureProvider<ReviewQueue> reviewQueueProvider =
    FutureProvider<ReviewQueue>((ref) async {
  final active = await ref.watch(activeQuestionListProvider.future);
  // 失败必须显式抛出给消费方提示，不能静默降级出错误的复习队列。
  return ref.read(reviewQueueServiceProvider).build(
        activeQuestions: active,
      );
});

/// N2：可行动统计（薄弱/复发/到期/本月新掌握/错因分布）。
final Provider<ActionableStatsService> actionableStatsServiceProvider =
    Provider<ActionableStatsService>((ref) {
  return ActionableStatsService(
    ref.watch(appDatabaseProvider),
    mastery: ref.watch(masteryServiceProvider),
  );
});

final FutureProvider<ActionableStats> actionableStatsProvider =
    FutureProvider<ActionableStats>((ref) async {
  final active = await ref.watch(activeQuestionListProvider.future);
  final archived = await ref.watch(archivedQuestionListProvider.future);
  // 失败必须显式抛出给消费方提示，不能返回空统计伪装成“0 薄弱”。
  return ref.read(actionableStatsServiceProvider).build(
        activeQuestions: active,
        archivedQuestions: archived,
      );
});

/// 科目分析服务（6.4 错因与薄弱排行 / 6.5 章节热力图 / 6.8 学期过滤）。
final Provider<SubjectAnalysisService> subjectAnalysisServiceProvider =
    Provider<SubjectAnalysisService>((ref) {
  return SubjectAnalysisService(
    ref.watch(appDatabaseProvider),
    ref.watch(taxonomyRepositoryProvider),
    ref.watch(masteryServiceProvider),
  );
});

/// 组卷仓库（阶段 7：paper_blueprints / papers / paper_items）。
final Provider<PaperRepository> paperRepositoryProvider =
    Provider<PaperRepository>((ref) {
  return PaperRepository(ref.watch(appDatabaseProvider));
});

/// 7.8：组卷候选集构建（原题 / 变式题 / 种子题 / 诊断题）。
final Provider<PaperCandidateService> paperCandidateServiceProvider =
    Provider<PaperCandidateService>((ref) {
  final profile = ref.watch(studentProfileProvider);
  return PaperCandidateService(
    ref.watch(appDatabaseProvider),
    currentTerm: () => profile.isConfigured
        ? SchoolCalendar.resolve(DateTime.now(), profile.enrollmentYear)
        : null,
  );
});

/// 7.10：变式题位 AI 生成（举一反三管线）。
final Provider<PaperVariantFiller> paperVariantFillerProvider =
    Provider<PaperVariantFiller>((ref) {
  return PaperVariantFiller(
    db: ref.watch(appDatabaseProvider),
    aiService: ref.watch(aiAnalysisServiceProvider),
    loadQuestion: (id) => ref.read(questionRepositoryProvider).getById(id),
  );
});

/// 7.8–7.11：蓝图 → 选题 → 试卷（含 A/B 平行卷）。
final Provider<PaperGenerationService> paperGenerationServiceProvider =
    Provider<PaperGenerationService>((ref) {
  return PaperGenerationService(
    ref.watch(appDatabaseProvider),
    candidateService: ref.watch(paperCandidateServiceProvider),
    repository: ref.watch(paperRepositoryProvider),
  );
});

/// 7.13：做卷、判分、掌握度回写与自评补判。
final Provider<PaperAttemptService> paperAttemptServiceProvider =
    Provider<PaperAttemptService>((ref) {
  return PaperAttemptService(
    ref.watch(appDatabaseProvider),
    mastery: ref.watch(masteryServiceProvider),
    papers: ref.watch(paperRepositoryProvider),
    solutionJudge: ({
      required String prompt,
      required String userAnswer,
      required String correctAnswer,
      required List<String> options,
    }) {
      return ref.read(aiAnalysisServiceProvider).judgeAnswer(
            question: prompt,
            userAnswer: userAnswer,
            correctAnswer: correctAnswer,
            options: options.isEmpty ? null : options,
          );
    },
    variantWrong: ref.watch(variantWrongQuestionServiceProvider),
  );
});

/// T16：试卷/练习变式题答错自动进入错题本，并同步家长改判。
final Provider<VariantWrongQuestionService>
    variantWrongQuestionServiceProvider =
    Provider<VariantWrongQuestionService>((ref) {
  return VariantWrongQuestionService(ref.watch(appDatabaseProvider));
});

/// 解析版本服务（阶段 5：逐题版本化、回滚、练习题失效感知）。
final Provider<AnalysisVersionService> analysisVersionServiceProvider =
    Provider<AnalysisVersionService>((ref) {
  return AnalysisVersionService(ref.watch(appDatabaseProvider));
});

/// K8：后台解析复核队列（失败保留原解析，手动复核入口在题目详情页）。
final Provider<AnalysisReviewService> analysisReviewServiceProvider =
    Provider<AnalysisReviewService>((ref) {
  final service = AnalysisReviewService(
    questions: ref.read(questionRepositoryProvider),
    ai: ref.read(aiAnalysisServiceProvider),
    versions: ref.read(analysisVersionServiceProvider),
    onChanged: () => ref.invalidate(questionListProvider),
  );
  unawaited(service.resumePending());
  return service;
});

/// Q5：复核统计消费方（自动触发/已修复/需人工/人工复核率可见）。
final FutureProvider<AnalysisReviewStats> analysisReviewStatsProvider =
    FutureProvider<AnalysisReviewStats>((ref) async {
  ref.watch(questionListProvider);
  final service = ref.watch(analysisReviewServiceProvider);
  return service.stats();
});

final Provider<AiUsageRepository> aiUsageRepositoryProvider =
    Provider<AiUsageRepository>((ref) {
  return AiUsageRepository(ref.watch(appDatabaseProvider));
});

/// V3：数据管理页的 Token 消耗汇总。
final AutoDisposeFutureProvider<AiUsageSummary> aiUsageSummaryProvider =
    FutureProvider.autoDispose<AiUsageSummary>((ref) async {
  final repository = ref.watch(aiUsageRepositoryProvider);
  final records = await repository.allRecords();
  return buildAiUsageSummary(records);
});

/// 手动编辑知识点关联与锁定（5.4）。
final Provider<KnowledgeLinkEditor> knowledgeLinkEditorProvider =
    Provider<KnowledgeLinkEditor>((ref) {
  return KnowledgeLinkEditor(ref.watch(appDatabaseProvider));
});

/// 追问修正服务（阶段 5：修订提案、diff、新版本与知识点回写）。
final Provider<FollowUpRevisionService> followUpRevisionServiceProvider =
    Provider<FollowUpRevisionService>((ref) {
  return FollowUpRevisionService(
    aiService: ref.watch(aiAnalysisServiceProvider),
    db: ref.watch(appDatabaseProvider),
    taxonomyRepository: ref.watch(taxonomyRepositoryProvider),
    versionService: ref.watch(analysisVersionServiceProvider),
  );
});

/// 完整备份/恢复服务（8.1：数据库 + 图片 + 非敏感设置）。
final Provider<BackupService> backupServiceProvider =
    Provider<BackupService>((ref) {
  return BackupService(ref.watch(appDatabaseProvider));
});

/// 「待整理」收件箱（3.7）。
final Provider<InboxService> inboxServiceProvider =
    Provider<InboxService>((ref) {
  return InboxService(
    ref.watch(appDatabaseProvider),
    links: ref.watch(knowledgeLinkEditorProvider),
    taxonomy: ref.watch(taxonomyRepositoryProvider),
    onSubjectAssigned: (questionId) async {
      final question =
          await ref.read(questionRepositoryProvider).getById(questionId);
      if (question == null) return;
      await ref.read(questionClassificationRunnerProvider)([question]);
    },
    onClassificationConfirmed: (questionId) async {
      await ref
          .read(questionImagePostProcessorProvider)
          .processQuestion(questionId);
    },
  );
});

/// 种子数据发布前抽样审核（8.4）。
final Provider<SeedAuditService> seedAuditServiceProvider =
    Provider<SeedAuditService>((ref) {
  return SeedAuditService(ref.watch(appDatabaseProvider));
});

/// 错题批量操作（3.6）。
final Provider<QuestionBatchService> questionBatchServiceProvider =
    Provider<QuestionBatchService>((ref) {
  return QuestionBatchService(
    ref.watch(appDatabaseProvider),
    ref.watch(questionRepositoryProvider),
    onSubjectChanged: (ids) async {
      final repo = ref.read(questionRepositoryProvider);
      final questions = <QuestionRecord>[];
      for (final id in ids) {
        final q = await repo.getById(id);
        if (q != null) questions.add(q);
      }
      if (questions.isNotEmpty) {
        await ref.read(questionClassificationRunnerProvider)(questions);
      }
    },
  );
});

/// 阅读材料存储与关联（3.11 / 4.9）。
final Provider<MaterialService> materialServiceProvider =
    Provider<MaterialService>((ref) {
  return MaterialService(ref.watch(appDatabaseProvider));
});

/// 阶段 6.7：题目图片入库后处理（灰度展示图/删原图/例外/审计/存量迁移）。
final Provider<QuestionImagePostProcessor> questionImagePostProcessorProvider =
    Provider<QuestionImagePostProcessor>((ref) {
  return QuestionImagePostProcessor(
    ref.watch(appDatabaseProvider),
    imageStorage: ref.watch(imageStorageServiceProvider),
    settingsRepository: ref.watch(settingsRepositoryProvider),
  );
});

/// 导入任务：幂等受理、草稿校对与两阶段保存（4.8）。
final Provider<ImportTaskService> importTaskServiceProvider =
    Provider<ImportTaskService>((ref) {
  return ImportTaskService(ref.watch(appDatabaseProvider));
});

/// 未完成的导入任务（analyzing/review/saving/failed），供收件箱与校对页展示。
final AutoDisposeFutureProvider<List<ImportTaskRow>> importTasksProvider =
    FutureProvider.autoDispose<List<ImportTaskRow>>((ref) {
  return ref.watch(importTaskServiceProvider).listPending();
});
