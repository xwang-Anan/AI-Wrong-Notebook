import 'dart:async';
import 'dart:io';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/core/app_page_titles.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show AnalysisRow, KnowledgePointRow;
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_review_service.dart';
import 'package:smart_wrong_notebook/src/data/services/follow_up_revision_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_conversation_message.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_task_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_job.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/student_profile.dart';
import 'package:smart_wrong_notebook/src/domain/services/exercise_round_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/features/materials/presentation/material_library_sheet.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_controller.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/math_content_view.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/question_image_view.dart';
import '../../../app/theme/design_tokens.dart';

final _exerciseGenerationJobProvider =
    StreamProvider.autoDispose.family<AnalysisJob?, String>((ref, questionId) {
  final repository = ref.watch(analysisJobRepositoryProvider);
  if (repository == null) return Stream<AnalysisJob?>.value(null);
  return repository.watchByParentQuestionId(questionId).map((jobs) {
    final exerciseJobs = jobs
        .where((job) => job.taskSpec.type == AiTaskType.exerciseGeneration)
        .toList()
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return exerciseJobs.isEmpty ? null : exerciseJobs.first;
  });
});

class QuestionDetailScreen extends ConsumerWidget {
  const QuestionDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(currentQuestionProvider);

    if (current == null) {
      return Scaffold(
        appBar: AppBar(title: const Text(AppPageTitles.questionDetail)),
        body: const Center(child: Text('未找到该错题')),
      );
    }

    final result = current.analysisResult;
    final masteryColor = _masteryColor(context, current.masteryLevel);
    final batchGroups = ref.watch(questionBatchGroupsProvider).valueOrNull;
    final batchGroup = batchGroups?[questionBatchRootId(current)];
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final wide = MediaQuery.sizeOf(context).width >= 840;
    final hasMaterial =
        current.materialId != null && current.materialId!.isNotEmpty;
    final useMaterialSegments = !wide && hasMaterial;
    final children = <Widget>[
      // 统一标签分类框：科目 | AI识别 | 状态
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // 第一行：科目 + AI识别 + 状态
            Row(
              children: <Widget>[
                _TagChip(
                  label: current.subject.label,
                  bgColor: const Color(0xFFEEF2FF),
                  textColor: const Color(0xFF4F46E5),
                ),
                if (result?.subject != null) ...<Widget>[
                  const SizedBox(width: 8),
                  const _TagChip(
                    label: 'AI识别',
                    bgColor: Color(0xFFF0FDF4),
                    textColor: Color(0xFF16A34A),
                  ),
                ],
                const SizedBox(width: 8),
                _TagChip(
                  label: _masteryLabel(current.masteryLevel),
                  bgColor: masteryColor.withValues(alpha: 0.1),
                  textColor: masteryColor,
                ),
                if (_batchLabel(current) != null) ...<Widget>[
                  const SizedBox(width: 8),
                  _TagChip(
                    label: _batchLabel(current)!,
                    bgColor: const Color(0xFFF8FAFC),
                    textColor: const Color(0xFF64748B),
                  ),
                ],
              ],
            ),
            // 自定义标签（蓝色）
            if (current.customTags.isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              Text('自定义标签',
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: Theme.of(context).colorScheme.onSurfaceVariant)),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: current.customTags
                    .map((t) => _TagChip(
                          label: t,
                          bgColor: const Color(0xFFEEF2FF),
                          textColor: const Color(0xFF4F46E5),
                        ))
                    .toList(),
              ),
            ],
            // 添加标签按钮
            const SizedBox(height: 8),
            GestureDetector(
              onTap: () => _showAddTagDialog(context, ref, current),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                      color: Theme.of(context)
                          .colorScheme
                          .onSurfaceVariant
                          .withValues(alpha: 0.5),
                      style: BorderStyle.solid),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.plus,
                        size: 14,
                        color: Theme.of(context).colorScheme.onSurfaceVariant),
                    const SizedBox(width: 4),
                    Text('添加标签',
                        style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: Theme.of(context)
                                .colorScheme
                                .onSurfaceVariant)),
                  ],
                ),
              ),
            ),
            if (result != null &&
                (current.subject == Subject.chinese ||
                    current.subjectId == 'chinese')) ...<Widget>[
              const SizedBox(height: 8),
              GestureDetector(
                key: const Key('edit-wrong-words-button'),
                onTap: () => _showWrongWordsDialog(context, ref, current),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.5),
                        style: BorderStyle.solid),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(CupertinoIcons.pencil,
                          size: 14,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text('错字记录（${result.wrongWords.length}）',
                          style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ],
            if (current.printedQuestionText.trim().isNotEmpty ||
                current.studentHandwriting.trim().isNotEmpty ||
                current.teacherMarks.trim().isNotEmpty) ...<Widget>[
              const SizedBox(height: 8),
              GestureDetector(
                key: const Key('question-parts-button'),
                onTap: () => _showQuestionPartsDialog(context, current),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: Theme.of(context)
                            .colorScheme
                            .onSurfaceVariant
                            .withValues(alpha: 0.5),
                        style: BorderStyle.solid),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(CupertinoIcons.doc_text,
                          size: 14,
                          color:
                              Theme.of(context).colorScheme.onSurfaceVariant),
                      const SizedBox(width: 4),
                      Text('题干 / 手写 / 批改',
                          style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant)),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      if (batchGroup != null) ...<Widget>[
        const SizedBox(height: 12),
        _BatchSiblingCard(
          current: current,
          group: batchGroup,
          onSelect: (question) {
            ref.read(currentQuestionProvider.notifier).state = question;
            context.go('/notebook/question/${question.id}');
          },
        ),
      ],
      if (result == null) ...<Widget>[
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border:
                Border.all(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          child: Column(
            children: <Widget>[
              Icon(CupertinoIcons.sparkles,
                  size: 40,
                  color: Theme.of(context)
                      .colorScheme
                      .onSurfaceVariant
                      .withValues(alpha: 0.5)),
              const SizedBox(height: 12),
              const Text('暂无 AI 解析结果',
                  style: TextStyle(fontSize: AppFontSizes.label)),
              const SizedBox(height: 8),
              FilledButton.icon(
                onPressed: () {
                  ref.read(currentQuestionProvider.notifier).state = current;
                  context.go('/capture/correction');
                },
                icon: const Icon(CupertinoIcons.camera),
                label: const Text('去添加'),
              ),
            ],
          ),
        ),
      ],
      const SizedBox(height: 10),
      // L1：所属知识点区块不依赖解析结果，无解析时也必须显示待整理原因。
      _QuestionKnowledgeSection(question: current),
      if (result != null) ...<Widget>[
        const SizedBox(height: 16),
        // 原题（包含图片和文本）
        if (!wide && !useMaterialSegments)
          _InfoCard(
            icon: CupertinoIcons.doc_text,
            iconColor: const Color(0xFF6366F1),
            bg: const Color(0xFFEEF2FF),
            border: const Color(0xFFC7D2FE),
            title: '原题',
            titleColor: const Color(0xFF4338CA),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // 图片预览（6.7：优先灰度展示图）
                if (questionDisplayImagePath(current).isNotEmpty)
                  GestureDetector(
                    onTap: () => _showFullImage(
                        context, questionDisplayImagePath(current)),
                    child: Container(
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Stack(
                        children: <Widget>[
                          EinkFriendlyImageFilter(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(8),
                              child: Image.file(
                                File(questionDisplayImagePath(current)),
                                width: double.infinity,
                                cacheWidth: 720,
                                filterQuality: FilterQuality.medium,
                                // T2：按栏目宽度等比完整显示，高度随原图比例。
                                fit: BoxFit.fitWidth,
                                errorBuilder: (_, __, ___) => Center(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: <Widget>[
                                      Icon(CupertinoIcons.photo,
                                          size: 30,
                                          color: colorScheme.onSurfaceVariant),
                                      const SizedBox(height: 4),
                                      Text('图片加载失败',
                                          style: TextStyle(
                                              color:
                                                  colorScheme.onSurfaceVariant,
                                              fontSize: AppFontSizes.caption)),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.58),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: <Widget>[
                                  Icon(CupertinoIcons.zoom_in,
                                      size: 12, color: Colors.white),
                                  SizedBox(width: 3),
                                  Text('查看原图',
                                      style: TextStyle(
                                          fontSize: AppFontSizes.caption,
                                          color: Colors.white)),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                if (current.imagePath.isNotEmpty) const SizedBox(height: 10),
                MathContentView(
                  current.correctedText,
                  contentFormat: current.contentFormat,
                  style: TextStyle(
                      fontSize: AppFontSizes.questionStem,
                      color: Theme.of(context).colorScheme.onSurface,
                      height: 1.55),
                ),
                const SizedBox(height: 8),
                Row(
                  children: <Widget>[
                    if (current.materialId != null &&
                        current.materialId!.isNotEmpty) ...<Widget>[
                      const Icon(CupertinoIcons.book, size: 16),
                      const SizedBox(width: 6),
                      const Expanded(child: Text('已关联阅读材料')),
                      TextButton(
                        key: const Key('view-material-button'),
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => MaterialViewScreen(
                              materialId: current.materialId!,
                            ),
                          ),
                        ),
                        child: const Text('查看原文'),
                      ),
                    ] else
                      TextButton.icon(
                        key: const Key('attach-material-button'),
                        onPressed: () async {
                          await showMaterialLibrarySheet(
                            context,
                            ref,
                            subjectId: current.subjectId,
                            attachQuestionId: current.id,
                          );
                          final updated = await ref
                              .read(questionRepositoryProvider)
                              .getById(current.id);
                          if (updated != null) {
                            ref.read(currentQuestionProvider.notifier).state =
                                updated;
                          }
                        },
                        icon: const Icon(CupertinoIcons.link, size: 16),
                        label: const Text('关联阅读材料'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        // Answer
        _InfoCard(
          icon: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? CupertinoIcons.exclamationmark_triangle
              : CupertinoIcons.checkmark_circle,
          iconColor: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? const Color(0xFFEA580C)
              : const Color(0xFF16A34A),
          bg: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? const Color(0xFFFFF7ED)
              : const Color(0xFFF0FDF4),
          border: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? const Color(0xFFFED7AA)
              : const Color(0xFFBBF7D0),
          title: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? '可能解法'
              : '正确答案',
          titleColor: result.visualAssumptionStatus ==
                  VisualAssumptionStatus.needsReview
              ? const Color(0xFF9A3412)
              : const Color(0xFF166534),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              MathContentView(
                result.finalAnswer,
                style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: isDark
                        ? colorScheme.onSurface
                        : const Color(0xFF15803D),
                    fontWeight: FontWeight.w600),
              ),
              if (_consistencyNotice(result) != null) ...<Widget>[
                const SizedBox(height: 10),
                _ConsistencyNotice(
                  notice: _consistencyNotice(result)!,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Mistake reason
        _InfoCard(
          icon: CupertinoIcons.exclamationmark_triangle,
          iconColor: const Color(0xFFEA580C),
          bg: const Color(0xFFFFF7ED),
          border: const Color(0xFFFED7AA),
          title: '错因分析',
          titleColor: const Color(0xFF9A3412),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              if (result.mistakeReasonDetail?.evidence ==
                  MistakeReasonEvidence.inferred) ...<Widget>[
                Text(
                  '推测（未确认，不计入错因分布）',
                  key: const Key('mistake-reason-inferred-label'),
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      fontWeight: FontWeight.w600,
                      color: isDark
                          ? colorScheme.onSurfaceVariant
                          : const Color(0xFF9A3412)),
                ),
                const SizedBox(height: 4),
              ],
              MathContentView(
                result.mistakeReason,
                style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: isDark
                        ? colorScheme.onSurface
                        : const Color(0xFFC2410C),
                    height: 1.5),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        // Study advice
        _InfoCard(
          icon: CupertinoIcons.lightbulb,
          iconColor: const Color(0xFFD97706),
          bg: const Color(0xFFFFFBEB),
          border: const Color(0xFFFDE68A),
          title: '学习建议',
          titleColor: const Color(0xFF92400E),
          child: MathContentView(
            result.studyAdvice,
            style: TextStyle(
                fontSize: AppFontSizes.caption,
                color: isDark ? colorScheme.onSurface : const Color(0xFFB45309),
                height: 1.5),
          ),
        ),
        // Knowledge points
        if (result.knowledgePoints.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text('解析说明',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: result.knowledgePoints
                .map((p) => Container(
                      margin: const EdgeInsets.only(bottom: 6),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: isDark
                            ? colorScheme.surface
                            : const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isDark
                              ? colorScheme.outlineVariant
                              : const Color(0xFFC7D2FE),
                        ),
                      ),
                      child: MathContentView(
                        p,
                        style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            height: 1.45,
                            color: isDark
                                ? colorScheme.onSurface
                                : const Color(0xFF4F46E5)),
                      ),
                    ))
                .toList(),
          ),
        ],
        // Steps
        if (result.steps.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Text('解题步骤',
              style: Theme.of(context)
                  .textTheme
                  .titleSmall
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 10),
          ...result.steps.asMap().entries.map((e) => Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? colorScheme.surface : const Color(0xFFFAFAFF),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? colorScheme.outlineVariant
                        : const Color(0xFFE0E7FF),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        color: isDark
                            ? colorScheme.primary.withValues(alpha: 0.14)
                            : const Color(0xFFEEF2FF),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Center(
                          child: Text('${e.key + 1}',
                              style: TextStyle(
                                  fontSize: AppFontSizes.caption,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? colorScheme.primary
                                      : const Color(0xFF4F46E5)))),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                        child: MathContentView(e.value,
                            style: TextStyle(
                                fontSize: AppFontSizes.caption,
                                color: colorScheme.onSurface,
                                height: 1.5))),
                  ],
                ),
              )),
        ],
        // L2：aiTags 退到详情页底部「题型/方法」一行
        if (current.aiTags.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '题型/方法',
                style: Theme.of(context)
                    .textTheme
                    .titleSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: <Widget>[
                    for (final tag in current.aiTags)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: colorScheme.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: colorScheme.outlineVariant,
                          ),
                        ),
                        child: Text(
                          tag,
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: colorScheme.onSurface,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        _AskAiCard(current: current),
        const SizedBox(height: 16),
        _AnalysisVersionCard(current: current),
        const SizedBox(height: 16),
        _PracticeSummaryCard(current: current),
        const SizedBox(height: 16),
        _MasteryActions(
          current: current,
          onMarkReviewing: () => _markResult(context, ref, current, false),
          onMarkMastered: () => _markResult(context, ref, current, true),
        ),
      ],
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text(AppPageTitles.questionDetail),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => context.go('/notebook'),
        ),
        actions: <Widget>[
          IconButton(
            icon: const Icon(CupertinoIcons.pencil),
            onPressed: () => _editQuestion(context, ref, current),
          ),
          PopupMenuButton<String>(
            onSelected: (value) {
              if (value == 'delete') _confirmDelete(context, ref, current);
              if (value == 'school') {
                _editSchoolSnapshot(context, ref, current);
              }
              if (value == 'knowledge') {
                _editKnowledgePoints(context, ref, current);
              }
              if (value == 'question_type') {
                _editQuestionType(context, ref, current);
              }
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'knowledge',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.tag, size: 20),
                    SizedBox(width: 8),
                    Text('编辑知识点'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'school',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.calendar, size: 20),
                    SizedBox(width: 8),
                    Text('修正年级/学期'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'question_type',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.square_list, size: 20),
                    SizedBox(width: 8),
                    Text('修正题型/锁定'),
                  ],
                ),
              ),
              const PopupMenuItem(
                value: 'delete',
                child: Row(
                  children: [
                    Icon(CupertinoIcons.trash, color: Colors.red, size: 20),
                    SizedBox(width: 8),
                    Text('删除', style: TextStyle(color: Colors.red)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
      body: wide
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Expanded(
                  flex: 46,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: <Widget>[
                      if (hasMaterial) ...<Widget>[
                        _MaterialPassagePane(
                          materialId: current.materialId!,
                        ),
                        const SizedBox(height: 16),
                      ],
                      _OriginalQuestionPane(current: current),
                    ],
                  ),
                ),
                const VerticalDivider(width: 1, thickness: 1),
                Expanded(
                  flex: 54,
                  child: ListView(
                    padding: const EdgeInsets.all(24),
                    children: children,
                  ),
                ),
              ],
            )
          : useMaterialSegments
              ? _MaterialDetailBody(
                  current: current,
                  children: children,
                )
              : Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: ListView(
                      padding: const EdgeInsets.all(24),
                      children: children,
                    ),
                  ),
                ),
    );
  }

  _ConsistencyNoticeData? _consistencyNotice(AnalysisResult result) {
    switch (result.consistencyStatus) {
      case AnalysisConsistencyStatus.repaired:
        if (result.visualAssumptionStatus ==
            VisualAssumptionStatus.needsReview) {
          return _ConsistencyNoticeData(
            text: result.consistencyNote.isNotEmpty
                ? result.consistencyNote
                : 'AI 已复核答案；图中关键标注含义仍需核对',
            icon: CupertinoIcons.exclamationmark_triangle,
            color: const Color(0xFFEA580C),
            background: const Color(0xFFFFF7ED),
          );
        }
        return const _ConsistencyNoticeData(
          text: 'AI 已复核并修正答案',
          icon: CupertinoIcons.checkmark_shield,
          color: Color(0xFF16A34A),
          background: Color(0xFFEFFDF5),
        );
      case AnalysisConsistencyStatus.needsReview:
        if (result.visualAssumptionStatus ==
            VisualAssumptionStatus.needsReview) {
          return _ConsistencyNoticeData(
            text: result.consistencyNote.isNotEmpty
                ? result.consistencyNote
                : '图中关键标注含义需核对，当前为可能解法',
            icon: CupertinoIcons.exclamationmark_triangle,
            color: const Color(0xFFEA580C),
            background: const Color(0xFFFFF7ED),
          );
        }
        return _ConsistencyNoticeData(
          text: result.consistencyNote.isNotEmpty
              ? result.consistencyNote
              : '答案与步骤仍不一致，请人工核对',
          icon: CupertinoIcons.exclamationmark_triangle,
          color: Color(0xFFDC2626),
          background: Color(0xFFFEF2F2),
        );
      case AnalysisConsistencyStatus.reviewing:
        return _ConsistencyNoticeData(
          text: result.consistencyNote.isNotEmpty
              ? result.consistencyNote
              : '解析复核中，当前解析仍可使用',
          icon: CupertinoIcons.hourglass,
          color: const Color(0xFF2563EB),
          background: const Color(0xFFEFF6FF),
        );
      case AnalysisConsistencyStatus.consistent:
        return _ConsistencyNoticeData(
          text: result.wasVerifierUsed
              ? '本次解析已自动复核：答案与步骤一致'
              : '本地检查未发现答案与步骤矛盾（未调用自动复核）',
          icon: CupertinoIcons.checkmark_shield,
          color: const Color(0xFF16A34A),
          background: const Color(0xFFEFFDF5),
        );
      case AnalysisConsistencyStatus.unverifiable:
        return _ConsistencyNoticeData(
          text: '本次解析未完成复核：'
              '${result.consistencyNote.isNotEmpty ? result.consistencyNote : '未提取到明确答案结论'}',
          icon: CupertinoIcons.info_circle,
          color: const Color(0xFFEA580C),
          background: const Color(0xFFFFF7ED),
        );
      case AnalysisConsistencyStatus.unchecked:
        return _ConsistencyNoticeData(
          text: '本次解析未完成复核：'
              '${result.consistencyNote.isNotEmpty ? result.consistencyNote : '未触发自动复核条件'}',
          icon: CupertinoIcons.info_circle,
          color: const Color(0xFF64748B),
          background: const Color(0xFFF8FAFC),
        );
    }
  }

  String _masteryLabel(MasteryLevel level) {
    switch (level) {
      case MasteryLevel.newQuestion:
        return '待复习';
      case MasteryLevel.reviewing:
        return '待复习';
      case MasteryLevel.mastered:
        return '已掌握';
    }
  }

  Color _masteryColor(BuildContext context, MasteryLevel level) {
    final colorScheme = Theme.of(context).colorScheme;
    switch (level) {
      case MasteryLevel.newQuestion:
        return colorScheme.onSurfaceVariant;
      case MasteryLevel.reviewing:
        return const Color(0xFFD97706);
      case MasteryLevel.mastered:
        return const Color(0xFF16A34A);
    }
  }

  String? _batchLabel(QuestionRecord question) {
    if (question.parentQuestionId == null && question.rootQuestionId == null) {
      return null;
    }
    final order = question.splitOrder;
    return order == null ? '拍照批次' : '拍照批次 · 第 $order 题';
  }

  void _editQuestion(
      BuildContext context, WidgetRef ref, QuestionRecord question) {
    final controller = TextEditingController(text: question.correctedText);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('编辑题目'),
        content: TextFormField(
          controller: controller,
          maxLines: 4,
          decoration: const InputDecoration(border: OutlineInputBorder()),
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final updated = question.copyWith(
                  normalizedQuestionText: controller.text.trim());
              await ref.read(questionRepositoryProvider).update(updated);
              ref.read(currentQuestionProvider.notifier).state = updated;
              invalidateQuestionList(ref);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
  }

  void _editSchoolSnapshot(
      BuildContext context, WidgetRef ref, QuestionRecord question) {
    final now = DateTime.now();
    var grade = question.grade ?? SchoolCalendar.resolve(now, null).grade;
    var semester = question.semester ?? SchoolCalendar.semesterFor(now);
    showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setState) => AlertDialog(
          title: const Text('修正年级/学期'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              DropdownButtonFormField<int>(
                initialValue: grade,
                decoration: const InputDecoration(labelText: '所属年级'),
                items: <DropdownMenuItem<int>>[
                  for (var g = 1; g <= 12; g++)
                    DropdownMenuItem(
                      value: g,
                      child: Text('${SchoolStage.fromGrade(g).label}${g}年级'),
                    ),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => grade = value);
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: semester,
                decoration: const InputDecoration(labelText: '所属学期'),
                items: const <DropdownMenuItem<String>>[
                  DropdownMenuItem(value: '上学期', child: Text('上学期')),
                  DropdownMenuItem(value: '下学期', child: Text('下学期')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => semester = value);
                },
              ),
              const SizedBox(height: 12),
              const Text(
                '此修改仅影响这道题的历史学籍快照，不会改变设置中的入学年份。',
                style: TextStyle(fontSize: AppFontSizes.caption),
              ),
            ],
          ),
          actions: <Widget>[
            TextButton(
                onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
            FilledButton(
              onPressed: () async {
                final profile = StudentProfile.parse(
                  await ref
                      .read(settingsRepositoryProvider)
                      .getString(StudentProfile.settingsKey),
                );
                final current =
                    SchoolCalendar.resolve(now, profile.enrollmentYear);
                String schoolYear;
                if (profile.isConfigured) {
                  schoolYear = SchoolCalendar.schoolYearLabel(
                      profile.enrollmentYear! + grade - 1);
                } else if (grade == current.grade) {
                  schoolYear = current.schoolYear;
                } else {
                  schoolYear = question.schoolYear ?? current.schoolYear;
                }
                final updated = question.copyWith(
                  stage: SchoolStage.fromGrade(grade).name,
                  grade: grade,
                  semester: semester,
                  schoolYear: schoolYear,
                );
                await ref.read(questionRepositoryProvider).update(updated);
                ref.read(currentQuestionProvider.notifier).state = updated;
                invalidateQuestionList(ref);
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(
      BuildContext context, WidgetRef ref, QuestionRecord question) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: const Text('删除后无法恢复，确定要删除这道错题吗？'),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () async {
              final messenger = ScaffoldMessenger.of(context);
              try {
                await ref.read(questionRepositoryProvider).delete(question.id);
                invalidateQuestionList(ref);
                if (ctx.mounted) Navigator.pop(ctx);
                if (context.mounted) context.go('/notebook');
              } catch (e) {
                // 数据库可能已删除但图片清理失败：仍返回列表并显示错误。
                invalidateQuestionList(ref);
                if (ctx.mounted) Navigator.pop(ctx);
                messenger.showSnackBar(SnackBar(content: Text('删除失败：$e')));
                if (context.mounted) context.go('/notebook');
              }
            },
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  void _showAddTagDialog(
      BuildContext context, WidgetRef ref, QuestionRecord question) {
    final controller = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('添加标签'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            TextField(
              controller: controller,
              autofocus: true,
              decoration: const InputDecoration(
                hintText: '输入标签名称',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            Text('已有标签',
                style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: Theme.of(context).colorScheme.onSurfaceVariant)),
            const SizedBox(height: 4),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                ...question.aiTags
                    .map((tag) => _dialogTagChip(tag, Colors.orange)),
                ...question.aiKnowledgePoints
                    .map((kp) => _dialogTagChip(kp, Colors.orange)),
                ...question.customTags
                    .map((t) => _dialogTagChip(t, Colors.indigo)),
              ],
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          FilledButton(
            onPressed: () async {
              final tag = controller.text.trim();
              if (tag.isEmpty) return;

              // 检查是否已存在（去重）
              final allTags = [
                ...question.aiTags,
                ...question.aiKnowledgePoints,
                ...question.customTags
              ];
              if (allTags.contains(tag)) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('标签已存在')),
                );
                return;
              }

              final newTags = [...question.customTags, tag];
              final updated = question.copyWith(customTags: newTags);
              await ref.read(questionRepositoryProvider).update(updated);
              ref.read(currentQuestionProvider.notifier).state = updated;
              invalidateQuestionList(ref);
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('添加'),
          ),
        ],
      ),
    );
  }

  Widget _dialogTagChip(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(label,
          style: TextStyle(fontSize: AppFontSizes.caption, color: color)),
    );
  }

  Future<void> _showWrongWordsDialog(
      BuildContext context, WidgetRef ref, QuestionRecord question) async {
    final analysis = question.analysisResult;
    if (analysis == null) return;
    final words = <WrongWordRecord>[...analysis.wrongWords];
    final controller = TextEditingController();
    var selectedType = WrongWordRecord.errorTypes.first;
    final saved = await showDialog<List<WrongWordRecord>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('编辑错字/错词记录'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                TextField(
                  key: const Key('wrong-word-input'),
                  controller: controller,
                  decoration: const InputDecoration(
                    hintText: '输入错字或错词',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 8),
                DropdownButton<String>(
                  value: selectedType,
                  isExpanded: true,
                  items: <DropdownMenuItem<String>>[
                    for (final type in WrongWordRecord.errorTypes)
                      DropdownMenuItem<String>(
                        value: type,
                        child: Text(type),
                      ),
                  ],
                  onChanged: (value) {
                    if (value != null) {
                      setDialogState(() => selectedType = value);
                    }
                  },
                ),
                const SizedBox(height: 8),
                FilledButton.icon(
                  key: const Key('add-wrong-word-button'),
                  onPressed: () {
                    final word = controller.text.trim();
                    if (word.isEmpty) return;
                    if (words.any(
                        (w) => w.word == word && w.errorType == selectedType)) {
                      return;
                    }
                    setDialogState(() {
                      words.add(WrongWordRecord(
                        word: word,
                        errorType: selectedType,
                      ));
                      controller.clear();
                    });
                  },
                  icon: const Icon(CupertinoIcons.add, size: 16),
                  label: const Text('添加'),
                ),
                const SizedBox(height: 12),
                if (words.isEmpty)
                  const Text('暂无错字记录')
                else
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: <Widget>[
                      for (var i = 0; i < words.length; i++)
                        InputChip(
                          label:
                              Text('${words[i].word} · ${words[i].errorType}'),
                          onDeleted: () =>
                              setDialogState(() => words.removeAt(i)),
                        ),
                    ],
                  ),
              ],
            ),
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('save-wrong-words-button'),
              onPressed: () =>
                  Navigator.pop(ctx, List<WrongWordRecord>.from(words)),
              child: const Text('保存'),
            ),
          ],
        ),
      ),
    );
    if (saved == null) return;
    try {
      final updated = question.copyWith(
        analysisResult: analysis.copyWith(wrongWords: saved),
      );
      await ref.read(questionRepositoryProvider).update(updated);
      await ref.read(wrongWordsServiceProvider).replaceForQuestion(
            question.id,
            saved,
            subjectId: updated.subjectId ?? '',
            grade: updated.grade ?? 0,
          );
      ref.read(currentQuestionProvider.notifier).state = updated;
      invalidateQuestionList(ref);
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('错字记录已更新')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('保存错字记录失败：$e')),
        );
      }
    }
  }

  void _showFullImage(BuildContext context, String imagePath) {
    // 6.7：墨水屏不做黑白闪屏；默认灰度查看、可切换黑白二值并记住选择。
    showQuestionFullImage(context, imagePath);
  }

  void _markResult(BuildContext context, WidgetRef ref, QuestionRecord question,
      bool mastered) async {
    MasteryService? masteryService;
    try {
      masteryService = ref.read(masteryServiceProvider);
    } catch (_) {
      masteryService = null;
    }
    final controller = ReviewController(
      repository: ref.read(questionRepositoryProvider),
      logRepository: ref.read(reviewLogRepositoryProvider),
      masteryService: masteryService,
    );
    final updated = mastered
        ? await controller.markMastered(question.id)
        : await controller.markReviewing(question.id);
    invalidateQuestionList(ref);
    ref.read(currentQuestionProvider.notifier).state = updated;
    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(mastered ? '已标记为已掌握' : '已标记为待复习')),
    );
  }

  Future<void> _editKnowledgePoints(
      BuildContext context, WidgetRef ref, QuestionRecord question) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _KnowledgePointEditorSheet(question: question),
    );
    if (saved == true && context.mounted) {
      invalidateQuestionList(ref);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('知识点已更新并锁定，后续 AI 分析不会覆盖')),
      );
    }
  }

  Future<void> _editQuestionType(
      BuildContext context, WidgetRef ref, QuestionRecord question) async {
    final existing = question.questionTypeDecision;
    final displayDecision = existing ??
        ExerciseQuestionTypeClassifier.classify(
          questionText: question.normalizedQuestionText.trim().isNotEmpty
              ? question.normalizedQuestionText
              : question.extractedQuestionText,
          subject: question.subject,
          aiTags: question.aiTags,
          knowledgePointNames:
              question.analysisResult?.knowledgePointNames ?? const <String>[],
        );
    final selected = await showModalBottomSheet<ExerciseQuestionType>(
      context: context,
      isScrollControlled: true,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                const Text(
                  '修正题型',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  '当前：${displayDecision.type.label}'
                  '（${displayDecision.source.label}，'
                  '${displayDecision.confidence.label}置信）'
                  '${question.questionTypeLocked ? '，已锁定' : ''}',
                ),
                const SizedBox(height: 6),
                const Text(
                  '选择后将锁定，后续自动判定不会覆盖；题型会影响举一反三的生成方式。',
                  style: TextStyle(fontSize: 13),
                ),
                const SizedBox(height: 8),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: <Widget>[
                      for (final type in ExerciseQuestionType.values)
                        ListTile(
                          dense: true,
                          leading: Icon(
                            type == displayDecision.type
                                ? Icons.radio_button_checked
                                : Icons.radio_button_unchecked,
                            size: 20,
                          ),
                          title: Text(type.label),
                          onTap: () => Navigator.of(sheetContext).pop(type),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (selected == null) return;
    final sourceText = question.normalizedQuestionText.trim().isNotEmpty
        ? question.normalizedQuestionText.trim()
        : question.extractedQuestionText.trim();
    final decision = (existing ?? displayDecision)
        .withParentCorrection(selected, questionText: sourceText);
    final updated = question.copyWith(
      questionTypeDecision: decision,
      questionTypeLocked: true,
    );
    try {
      await ref.read(questionRepositoryProvider).update(updated);
      ref.read(currentQuestionProvider.notifier).state = updated;
      invalidateQuestionList(ref);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('题型已修正为“${selected.label}”并锁定')),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('题型保存失败：$e')),
      );
    }
  }
}

class _KnowledgePointEditorSheet extends ConsumerStatefulWidget {
  const _KnowledgePointEditorSheet({required this.question});

  final QuestionRecord question;

  @override
  ConsumerState<_KnowledgePointEditorSheet> createState() =>
      _KnowledgePointEditorSheetState();
}

class _KnowledgePointEditorSheetState
    extends ConsumerState<_KnowledgePointEditorSheet> {
  final TextEditingController _searchController = TextEditingController();
  List<KnowledgePointRow> _points = const <KnowledgePointRow>[];
  List<String> _selected = <String>[];
  final Map<String, bool> _mistakeRelated = <String, bool>{};
  bool _loading = true;
  bool _saving = false;
  String? _error;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String? _subjectId() {
    final id = widget.question.subjectId;
    if (id != null && id.isNotEmpty) return id;
    return taxonomySubjectIdFor(
      widget.question.subject,
      grade: widget.question.grade,
    );
  }

  Future<void> _load() async {
    try {
      final subjectId = _subjectId();
      if (subjectId == null) {
        if (mounted) {
          setState(() {
            _loading = false;
            _error = '该题尚未设置科目，请先在题目信息中设置科目。';
          });
        }
        return;
      }
      final visiblePoints = (await ref
              .read(taxonomyRepositoryProvider)
              .listVisiblePoints(subjectId: subjectId))
          .where((p) => p.type != 'fallback' && p.source != 'fallback')
          .toList();
      final links = await ref
          .read(knowledgeLinkEditorProvider)
          .linksOf(widget.question.id);
      final linkedIds = <String>{
        for (final link in links) link.knowledgePointId,
      }..removeAll({for (final p in visiblePoints) p.id});
      final extraPoints = <KnowledgePointRow>[];
      if (linkedIds.isNotEmpty) {
        final db = ref.read(appDatabaseProvider);
        final rows = await (db.select(db.knowledgePoints)
              ..where((t) => t.id.isIn(linkedIds)))
            .get();
        for (final row in rows) {
          if (row.type == 'fallback' || row.source == 'fallback') continue;
          extraPoints.add(row);
        }
      }
      final points = <KnowledgePointRow>[...visiblePoints, ...extraPoints];
      final visibleIds = <String>{for (final p in points) p.id};
      if (!mounted) return;
      setState(() {
        _points = points;
        _selected = links
            .where((e) => visibleIds.contains(e.knowledgePointId))
            .map((e) => e.knowledgePointId)
            .toList();
        _mistakeRelated
          ..clear()
          ..addEntries(links
              .where((e) => visibleIds.contains(e.knowledgePointId))
              .map((link) =>
                  MapEntry(link.knowledgePointId, link.mistakeRelated)));
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '读取知识点失败：$e';
        });
      }
    }
  }

  void _toggle(String id) {
    setState(() {
      if (_selected.contains(id)) {
        _selected.remove(id);
      } else {
        _selected.add(id);
      }
    });
  }

  Future<void> _createPoint() async {
    final subjectId = _subjectId();
    if (subjectId == null) {
      setState(() => _error = '该题尚未设置科目，无法新建知识点。');
      return;
    }
    final nameController = TextEditingController();
    final domainController = TextEditingController(text: '综合');
    final created = await showDialog<({String name, String domain})>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新建知识点'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('knowledge-point-create-name'),
              controller: nameController,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: '知识点名称',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('knowledge-point-create-domain'),
              controller: domainController,
              decoration: const InputDecoration(
                labelText: '领域（用于左栏分组）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('knowledge-point-create-confirm'),
            onPressed: () {
              final name = nameController.text.trim();
              if (name.isEmpty) return;
              final domain = domainController.text.trim();
              Navigator.pop(
                ctx,
                (name: name, domain: domain.isEmpty ? '综合' : domain),
              );
            },
            child: const Text('创建并勾选'),
          ),
        ],
      ),
    );
    nameController.dispose();
    domainController.dispose();
    if (created == null) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final result =
          await ref.read(knowledgePointGovernanceServiceProvider).findOrCreate(
                subjectId: subjectId,
                name: created.name,
                grade: widget.question.grade ?? 0,
                semester: widget.question.semester ?? '',
                domain: created.domain,
                source: 'custom',
                type: 'conceptual',
              );
      if (!mounted) return;
      setState(() {
        if (!_points.any((p) => p.id == result.point.id)) {
          _points = <KnowledgePointRow>[..._points, result.point];
        }
        if (!_selected.contains(result.point.id)) {
          _selected.add(result.point.id);
        }
        _mistakeRelated[result.point.id] = true;
        _saving = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '新建知识点失败：$e';
        });
      }
    }
  }

  String _pointName(String id) {
    for (final point in _points) {
      if (point.id == id) return point.name;
    }
    return id;
  }

  Future<void> _save() async {
    if (_selected.isEmpty) {
      setState(() => _error = '请至少选择一个知识点');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ref.read(knowledgeLinkEditorProvider).setManualLinks(
            questionId: widget.question.id,
            primaryId: _selected.first,
            secondaryIds: _selected.skip(1).toList(),
            mistakeRelatedById: _mistakeRelated,
          );
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存失败：$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _query.isEmpty
        ? _points
        : _points
            .where((p) =>
                p.name.contains(_query) ||
                p.id.toLowerCase().contains(_query.toLowerCase()))
            .toList();
    final maxHeight = MediaQuery.of(context).size.height * 0.8;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 12,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '编辑知识点（已选 ${_selected.length}）',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: '关闭',
                    onPressed: () => Navigator.of(context).pop(false),
                    icon: const Icon(CupertinoIcons.xmark),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  key: const Key('knowledge-point-create-button'),
                  onPressed: _saving || _loading ? null : _createPoint,
                  icon: const Icon(CupertinoIcons.add, size: 16),
                  label: const Text('新建知识点'),
                ),
              ),
              const SizedBox(height: 4),
              TextField(
                controller: _searchController,
                decoration: const InputDecoration(
                  prefixIcon: Icon(CupertinoIcons.search, size: 18),
                  hintText: '搜索知识点名称或编号',
                ),
                onChanged: (value) => setState(() => _query = value.trim()),
              ),
              const SizedBox(height: 8),
              if (_error != null) ...<Widget>[
                Text(
                  _error!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
                const SizedBox(height: 8),
              ],
              if (_loading)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(child: Text('正在加载知识点…')),
                )
              else if (!_errorSafe(_error)) ...[
                const SizedBox(height: 4),
                Text(
                  '第一个勾选的知识点为主考点，其余为次考点。关闭“计入错因链路”后仅展示，不计入掌握度与薄弱统计，仍保留归属并可用于组卷。',
                  style: theme.textTheme.bodySmall,
                ),
                if (_selected.any(_mistakeRelated.containsKey))
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 170),
                    child: ListView(
                      shrinkWrap: true,
                      children: <Widget>[
                        for (final id in _selected)
                          if (_mistakeRelated.containsKey(id))
                            SwitchListTile(
                              value: _mistakeRelated[id] ?? true,
                              onChanged: (value) =>
                                  setState(() => _mistakeRelated[id] = value),
                              title: Text(_pointName(id)),
                              subtitle: const Text('计入错因链路（掌握度/薄弱统计）'),
                              dense: true,
                            ),
                      ],
                    ),
                  ),
                const SizedBox(height: 4),
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: filtered.length,
                    itemBuilder: (context, index) {
                      final p = filtered[index];
                      final checked = _selected.contains(p.id);
                      return CheckboxListTile(
                        value: checked,
                        onChanged: (_) => _toggle(p.id),
                        title: Text(p.name),
                        subtitle: Text(
                          '${p.grade}年级·${p.semester} ${p.domain}'.trim(),
                        ),
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                      );
                    },
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => Navigator.of(context).pop(false),
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving || _loading ? null : _save,
                      child: Text(_saving ? '保存中…' : '保存并锁定'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  bool _errorSafe(String? error) => error != null && error.contains('失败');
}

/// L1/L3/L6：详情页「所属知识点」区块。
class _QuestionKnowledgeSection extends ConsumerWidget {
  const _QuestionKnowledgeSection({required this.question});

  final QuestionRecord question;

  Future<void> _edit(BuildContext context, WidgetRef ref) async {
    final saved = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _KnowledgePointEditorSheet(question: question),
    );
    if (saved == true && context.mounted) {
      invalidateQuestionList(ref);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('知识点已更新并锁定，后续 AI 分析不会覆盖')),
      );
    }
  }

  void _drill(
      BuildContext context, WidgetRef ref, QuestionKnowledgePointView point) {
    if (point.isFallback) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('兜底知识点请先改选具体知识点')),
      );
      return;
    }
    ref.read(searchQueryProvider.notifier).state = '';
    ref.read(selectedMasteryFilterProvider.notifier).state = null;
    ref.read(selectedCreatedTodayFilterProvider.notifier).state = false;
    ref.read(selectedTagsFilterProvider.notifier).state = const <String>[];
    ref.read(selectedKnowledgePointFilterProvider.notifier).state = null;
    ref.read(selectedSubjectFilterProvider.notifier).state = question.subject;
    ref.read(selectedNotebookPointProvider.notifier).state = point.id;
    context.go('/notebook');
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final async = ref.watch(questionKnowledgeAttributionProvider(question.id));
    return Container(
      key: const Key('question-knowledge-section'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  '所属知识点',
                  style: TextStyle(
                    fontSize: AppFontSizes.secondary,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
              TextButton(
                key: const Key('question-knowledge-edit-button'),
                onPressed: () => _edit(context, ref),
                child: const Text('改'),
              ),
            ],
          ),
          async.when(
            loading: () => Text(
              '读取知识点…',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            error: (e, _) => Text(
              '知识点读取失败：$e',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                color: colorScheme.error,
              ),
            ),
            data: (attr) {
              if (attr.state == QuestionKnowledgeState.unlinked ||
                  attr.points.isEmpty) {
                return Container(
                  key: const Key('question-knowledge-unlinked'),
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: colorScheme.outlineVariant),
                  ),
                  child: Text(
                    '待整理：${attr.reason ?? '尚未关联知识点'}',
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[
                  for (final point in attr.points) ...<Widget>[
                    _buildPointRow(context, ref, attr, point),
                    const SizedBox(height: 4),
                  ],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildPointRow(
    BuildContext context,
    WidgetRef ref,
    QuestionKnowledgeAttribution attr,
    QuestionKnowledgePointView point,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final mastery = !point.isFallback && point.hasEvidence
        ? '${point.band.label} · 掌握度 ${(point.masteryScore! * 100).round()}% · 证据 ${point.evidenceCount} 次'
        : point.isFallback
            ? '兜底 · 待补分类'
            : '暂无作答证据';
    return Container(
      key: ValueKey<String>('question-knowledge-point-${point.id}'),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          GestureDetector(
            onTap: () => _drill(context, ref, point),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    point.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: colorScheme.outline),
                  ),
                  child: Text(
                    point.subjectId.isNotEmpty &&
                            question.subjectId != null &&
                            question.subjectId!.isNotEmpty &&
                            point.subjectId != question.subjectId
                        ? '来源：${point.sourceLabel} · 跨科'
                        : '来源：${point.sourceLabel}',
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 2),
          Text(
            mastery,
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          if (attr.state == QuestionKnowledgeState.fallback &&
              attr.points.first.id == point.id)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                attr.reason ?? '当前仅关联兜底知识点，请改选具体知识点',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          Theme(
            data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
            child: ExpansionTile(
              key: ValueKey<String>('question-knowledge-meta-${point.id}'),
              tilePadding: EdgeInsets.zero,
              childrenPadding: const EdgeInsets.only(bottom: 4),
              dense: true,
              title: Text(
                '知识点元数据',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              children: <Widget>[
                _metaRow('年级', '${point.grade}年级'),
                _metaRow(
                  '章节',
                  '${point.semester} ${point.domain}'.trim(),
                ),
                _metaRow('说明', point.description),
                _metaRow(
                  '掌握标准',
                  point.masteryCriteria.join('；'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _metaRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(width: 64, child: Text('$label：')),
          Expanded(child: Text(value.isEmpty ? '暂无' : value)),
        ],
      ),
    );
  }
}

class _AskAiCard extends ConsumerStatefulWidget {
  const _AskAiCard({required this.current});

  final QuestionRecord current;

  @override
  ConsumerState<_AskAiCard> createState() => _AskAiCardState();
}

class _AskAiMessage {
  const _AskAiMessage({
    required this.role,
    required this.content,
    required this.createdAt,
  });

  final String role;
  final String content;
  final DateTime createdAt;
}

class _AskAiCardState extends ConsumerState<_AskAiCard> {
  final TextEditingController _controller = TextEditingController();
  final List<_AskAiMessage> _messages = <_AskAiMessage>[];
  bool _isExpanded = false;
  bool _isSending = false;
  bool _isLoadingHistory = true;
  bool _isProposingRevision = false;
  int _historyLoadToken = 0;

  @override
  void initState() {
    super.initState();
    _loadHistory();
  }

  @override
  void didUpdateWidget(covariant _AskAiCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current.id != widget.current.id) {
      _loadHistory();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadHistory() async {
    final token = ++_historyLoadToken;
    setState(() {
      _isLoadingHistory = true;
      _messages.clear();
    });

    try {
      final stored = await ref
          .read(aiConversationRepositoryProvider)
          .getByQuestionId(widget.current.id);
      if (!mounted || token != _historyLoadToken) return;
      setState(() {
        _messages
          ..clear()
          ..addAll(stored.map((message) => _AskAiMessage(
                role: message.role == AiConversationRole.assistant
                    ? 'assistant'
                    : 'user',
                content: message.content,
                createdAt: message.createdAt,
              )));
        _isLoadingHistory = false;
      });
    } catch (e) {
      if (!mounted || token != _historyLoadToken) return;
      setState(() => _isLoadingHistory = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('读取 AI 答疑历史失败：$e')),
      );
    }
  }

  Future<void> _sendQuestion() async {
    final question = _controller.text.trim();
    if (question.isEmpty || _isSending) return;
    final askedAt = DateTime.now();
    final userMessage = _AskAiMessage(
      role: 'user',
      content: question,
      createdAt: askedAt,
    );

    setState(() {
      _isSending = true;
      _messages.add(userMessage);
      _controller.clear();
    });

    try {
      // 5.6：追问上下文注入当前知识点掌握标准与先修知识（仅影响发往 AI 的文本，
      // 界面与历史记录仍展示用户原始问题）。
      String aiQuestion = question;
      try {
        final knowledgeContext = await ref
            .read(followUpRevisionServiceProvider)
            .knowledgeContextFor(widget.current)
            .timeout(const Duration(milliseconds: 800));
        if (knowledgeContext.trim().isNotEmpty) {
          aiQuestion = '【当前知识点掌握标准与先修知识（供参考）】\n'
              '$knowledgeContext\n\n$question';
        }
      } catch (_) {
        // 无知识点上下文时退回原始问题。
      }
      final answer = await ref
          .read(aiLearningTaskCoordinatorProvider)
          .answerQuestionFollowUp(
            question: widget.current,
            userQuestion: aiQuestion,
            history: _messages
                .take(_messages.length - 1)
                .map((message) => AiFollowUpMessage(
                      role: message.role == 'assistant' ? 'assistant' : 'user',
                      content: message.content,
                    ))
                .toList(),
          );
      if (!mounted) return;
      final answeredAt = DateTime.now();
      final assistantMessage = _AskAiMessage(
        role: 'assistant',
        content: answer,
        createdAt: answeredAt,
      );

      await ref.read(aiConversationRepositoryProvider).insertAll(
        <AiConversationMessage>[
          _toStoredMessage(userMessage, suffix: 'u'),
          _toStoredMessage(assistantMessage, suffix: 'a'),
        ],
      );
      if (!mounted) return;
      setState(() {
        _messages.add(assistantMessage);
        _isSending = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSending = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('AI 答疑失败：$e')),
      );
    }
  }

  Future<void> _proposeRevision() async {
    if (_isProposingRevision) return;
    setState(() => _isProposingRevision = true);
    try {
      final service = ref.read(followUpRevisionServiceProvider);
      final history = _messages
          .map((message) => AiFollowUpMessage(
                role: message.role == 'assistant' ? 'assistant' : 'user',
                content: message.content,
              ))
          .toList();
      final proposal = await service.propose(
        question: widget.current,
        history: history,
      );
      if (!mounted) return;
      setState(() => _isProposingRevision = false);
      if (!proposal.hasAnyChange) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('AI 未发现需要修正的内容')),
        );
        return;
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => _RevisionDiffDialog(proposal: proposal),
      );
      if (confirmed != true || !mounted) return;
      final row = await service.apply(
        question: widget.current,
        proposal: proposal,
      );
      final refreshed =
          await ref.read(questionRepositoryProvider).getById(widget.current.id);
      if (!mounted) return;
      if (refreshed != null) {
        ref.read(currentQuestionProvider.notifier).state = refreshed;
      }
      invalidateQuestionList(ref);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已采纳修正，保存为解析版本 v${row.version}')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProposingRevision = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('修订失败：$e')),
      );
    }
  }

  AiConversationMessage _toStoredMessage(
    _AskAiMessage message, {
    required String suffix,
  }) {
    return AiConversationMessage(
      id: '${widget.current.id}-${message.createdAt.microsecondsSinceEpoch}-$suffix',
      questionId: widget.current.id,
      role: message.role == 'assistant'
          ? AiConversationRole.assistant
          : AiConversationRole.user,
      content: message.content,
      createdAt: message.createdAt,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const accent = Color(0xFF0F766E);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.18 : 0.1),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(CupertinoIcons.chat_bubble_2,
                    size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Text('AI 答疑',
                  style: TextStyle(
                      fontSize: AppFontSizes.secondary,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface)),
              const Spacer(),
              Text(_messages.isEmpty ? '可追问' : '${_messages.length ~/ 2} 轮',
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colorScheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '围绕这道错题继续追问，后续会自动带入题干、答案、步骤、错因和知识点。',
            style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.45,
                color: colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () {
                setState(() => _isExpanded = !_isExpanded);
              },
              icon: const Icon(CupertinoIcons.chat_bubble_text),
              label: Text(_isExpanded ? '收起追问' : '追问这道题'),
            ),
          ),
          if (_isExpanded) ...<Widget>[
            const SizedBox(height: 14),
            if (_isLoadingHistory) ...<Widget>[
              Row(
                children: <Widget>[
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: colorScheme.primary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '正在读取历史追问...',
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
            ],
            if (_messages.isNotEmpty) ...<Widget>[
              ..._messages.map((message) => _AskAiMessageBubble(
                    message: message,
                  )),
              const SizedBox(height: 4),
            ],
            if (_messages.isNotEmpty &&
                _messages.last.role == 'assistant' &&
                !_isSending) ...<Widget>[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  key: const Key('adopt-revision-button'),
                  onPressed: _isProposingRevision ? null : _proposeRevision,
                  icon: _isProposingRevision
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(CupertinoIcons.checkmark_alt),
                  label:
                      Text(_isProposingRevision ? '正在生成修订方案...' : '采纳修正，更新解析'),
                ),
              ),
              const SizedBox(height: 4),
            ],
            TextField(
              controller: _controller,
              minLines: 3,
              maxLines: 6,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              decoration: InputDecoration(
                hintText: '哪里没看懂？可以继续追问哦～',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                isDense: true,
              ),
            ),
            const SizedBox(height: 10),
            SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _isSending ? null : _sendQuestion,
                icon: _isSending
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(CupertinoIcons.paperplane_fill),
                label: Text(_isSending ? '正在回答...' : '发送追问'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _AskAiMessageBubble extends StatelessWidget {
  const _AskAiMessageBubble({required this.message});

  final _AskAiMessage message;

  @override
  Widget build(BuildContext context) {
    final isUser = message.role == 'user';
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isUser
        ? colorScheme.primary.withValues(alpha: isDark ? 0.18 : 0.1)
        : isDark
            ? colorScheme.surface
            : const Color(0xFFF8FAFC);
    final borderColor = isUser
        ? colorScheme.primary.withValues(alpha: 0.22)
        : colorScheme.outlineVariant;
    final align = isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start;

    return Column(
      crossAxisAlignment: align,
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.only(left: 2, right: 2, bottom: 4),
          child: Text(
            isUser ? '你' : 'AI 解答',
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              fontWeight: FontWeight.w600,
              color:
                  isUser ? colorScheme.primary : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          constraints: BoxConstraints(
            maxWidth: isUser ? 360 : double.infinity,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: isUser
              ? Text(
                  message.content,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    height: 1.45,
                    color: colorScheme.onSurface,
                  ),
                )
              : _AskAiAnswerView(content: message.content),
        ),
      ],
    );
  }
}

class _AskAiAnswerView extends StatelessWidget {
  const _AskAiAnswerView({required this.content});

  final String content;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final blocks = _splitAnswerBlocks(_normalizeAnswerContent(content));

    if (blocks.isEmpty) {
      return Text(
        '',
        style: TextStyle(
          fontSize: AppFontSizes.caption,
          height: 1.55,
          color: colorScheme.onSurface,
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: blocks.asMap().entries.map((entry) {
        final block = entry.value;
        final isFormula = _isDisplayFormulaBlock(block);
        final child = isFormula
            ? Container(
                width: double.infinity,
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  color: colorScheme.surface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: colorScheme.outlineVariant),
                ),
                child: MathContentView(
                  _displayFormulaForMathView(block),
                  style: TextStyle(
                    fontSize: AppFontSizes.label,
                    height: 1.45,
                    color: colorScheme.onSurface,
                  ),
                ),
              )
            : _AskAiTextBlock(block: block);

        if (entry.key == blocks.length - 1) return child;
        return Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: child,
        );
      }).toList(),
    );
  }

  static List<String> _splitAnswerBlocks(String text) {
    final normalized = text.trim();
    if (normalized.isEmpty) return const <String>[];
    return normalized
        .split(RegExp(r'\n\s*\n'))
        .map((block) => block.trim())
        .where((block) => block.isNotEmpty)
        .toList();
  }

  static bool _isDisplayFormulaBlock(String block) {
    final trimmed = block.trim();
    if (RegExp(r'^\\\[[\s\S]*\\\]$').hasMatch(trimmed) ||
        RegExp(r'^\$\$[\s\S]*\$\$$').hasMatch(trimmed)) {
      return true;
    }
    if (RegExp(r'^\\\([\s\S]*\\\)$').hasMatch(trimmed) ||
        RegExp(r'^\$[^\$]+\$$').hasMatch(trimmed)) {
      return RegExp(r'[=+\-*/^]|\\frac|\\sqrt|\\times|\\begin')
          .hasMatch(trimmed);
    }
    if (trimmed.length > 80 || trimmed.contains(RegExp(r'[\u4e00-\u9fa5]'))) {
      return false;
    }
    return RegExp(r'[=<>]|\\frac|\\sqrt|\\begin|\^').hasMatch(trimmed) &&
        RegExp(r'^[A-Za-z0-9\\{}\[\]().,，:：;；+\-*/=<>_^|\s]+$')
            .hasMatch(trimmed);
  }

  static String _displayFormulaForMathView(String block) {
    final trimmed = block.trim();
    if (RegExp(r'^\\\[[\s\S]*\\\]$').hasMatch(trimmed) ||
        RegExp(r'^\$\$[\s\S]*\$\$$').hasMatch(trimmed)) {
      return trimmed;
    }
    if (RegExp(r'^\\\([\s\S]*\\\)$').hasMatch(trimmed)) {
      return '\\[${trimmed.substring(2, trimmed.length - 2).trim()}\\]';
    }
    if (RegExp(r'^\$[^\$]+\$$').hasMatch(trimmed)) {
      return '\\[${trimmed.substring(1, trimmed.length - 1).trim()}\\]';
    }
    return '\\[$trimmed\\]';
  }

  static String _normalizeAnswerContent(String value) {
    var text = value.replaceAll('\r\n', '\n').trim();
    text = text.replaceAllMapped(
      RegExp(r'\\\[\s*([\s\S]*?)\s*\\\]'),
      (match) => '\n\n\\[${match.group(1)!.trim()}\\]\n\n',
    );
    text = text.replaceAllMapped(
      RegExp(r'\$\$\s*([\s\S]*?)\s*\$\$'),
      (match) => '\n\n\$\$${match.group(1)!.trim()}\$\$\n\n',
    );
    text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    return text;
  }
}

class _AskAiTextBlock extends StatelessWidget {
  const _AskAiTextBlock({required this.block});

  final String block;

  @override
  Widget build(BuildContext context) {
    final normalized = block.trim();
    if (_isBulletBlock(normalized)) {
      return _AskAiBulletList(block: normalized);
    }

    final colorScheme = Theme.of(context).colorScheme;
    final heading = _headingText(normalized);
    if (heading != null) {
      return _AskAiInlineText(
        heading,
        style: TextStyle(
          fontSize: AppFontSizes.caption,
          height: 1.45,
          fontWeight: FontWeight.w700,
          color: colorScheme.onSurface,
        ),
      );
    }

    return _AskAiInlineText(
      normalized.replaceAll(RegExp(r'\s*\n\s*'), ' '),
      style: TextStyle(
        fontSize: AppFontSizes.caption,
        height: 1.62,
        color: colorScheme.onSurface,
      ),
    );
  }

  static bool _isBulletBlock(String value) {
    final lines = value
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();
    if (lines.isEmpty) return false;
    return lines
        .every((line) => RegExp(r'^([-*•]\s+|\d+[.)、]\s+)').hasMatch(line));
  }

  static String? _headingText(String value) {
    final markdownHeading = RegExp(r'^\s{0,3}#{1,4}\s+(.+)$').firstMatch(value);
    if (markdownHeading != null) return markdownHeading.group(1)!.trim();
    if (!value.contains('\n') && value.length <= 18 && value.endsWith('：')) {
      return value;
    }
    return null;
  }
}

class _AskAiBulletList extends StatelessWidget {
  const _AskAiBulletList({required this.block});

  final String block;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final lines = block
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: lines.map((line) {
        final text =
            line.replaceFirst(RegExp(r'^([-*•]\s+|\d+[.)、]\s+)'), '').trim();
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.only(top: 7),
                child: Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: colorScheme.primary.withValues(alpha: 0.75),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _AskAiInlineText(
                  text,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    height: 1.55,
                    color: colorScheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}

class _AskAiInlineText extends StatelessWidget {
  const _AskAiInlineText(
    this.text, {
    required this.style,
  });

  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(children: _inlineSpans(text, style)),
      style: style,
    );
  }

  static List<InlineSpan> _inlineSpans(String value, TextStyle style) {
    final spans = <InlineSpan>[];
    final pattern = RegExp(r'\\\(([\s\S]*?)\\\)|(?<!\\)\$([^\$]+)\$');
    var cursor = 0;
    for (final match in pattern.allMatches(value)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: value.substring(cursor, match.start)));
      }
      final formula = match.group(1) ?? match.group(2) ?? '';
      spans.add(TextSpan(
        text: _inlineFormulaToReadable(formula),
        style: style.copyWith(fontWeight: FontWeight.w500),
      ));
      cursor = match.end;
    }
    if (cursor < value.length) {
      spans.add(TextSpan(text: value.substring(cursor)));
    }
    return spans;
  }

  static String _inlineFormulaToReadable(String value) {
    var text = value.trim();
    text = text
        .replaceAll(r'\left', '')
        .replaceAll(r'\right', '')
        .replaceAll(r'\,', ' ')
        .replaceAll(r'\;', ' ')
        .replaceAll(r'\quad', ' ')
        .replaceAll(r'\qquad', ' ')
        .replaceAllMapped(
          RegExp(r'\\mathrm\{([^}]*)\}'),
          (match) => match.group(1)!,
        )
        .replaceAllMapped(
          RegExp(r'\\text\{([^}]*)\}'),
          (match) => match.group(1)!,
        )
        .replaceAllMapped(
          RegExp(r'\\frac\{([^}]*)\}\{([^}]*)\}'),
          (match) => '${match.group(1)!}/${match.group(2)!}',
        )
        .replaceAllMapped(
          RegExp(r'\\sqrt\{([^}]*)\}'),
          (match) => '√${match.group(1)!}',
        )
        .replaceAll(r'\times', '×')
        .replaceAll(r'\cdot', '·')
        .replaceAll(r'\div', '÷')
        .replaceAll(r'\pm', '±')
        .replaceAll(r'\mp', '∓')
        .replaceAll(r'\leq', '≤')
        .replaceAll(r'\geq', '≥')
        .replaceAll(r'\neq', '≠')
        .replaceAll(r'\approx', '≈')
        .replaceAll(r'\angle', '∠')
        .replaceAll(r'\triangle', '△')
        .replaceAll(r'\circ', '°')
        .replaceAll(r'\pi', 'π')
        .replaceAll(r'\Delta', 'Δ')
        .replaceAll(r'\alpha', 'α')
        .replaceAll(r'\beta', 'β')
        .replaceAll(r'\gamma', 'γ')
        .replaceAll(r'\theta', 'θ');
    text = text.replaceAllMapped(
      RegExp(r'\^\{?([0-9+\-]+)\}?'),
      (match) => _superscript(match.group(1)!),
    );
    text = text.replaceAllMapped(
      RegExp(r'_\{?([0-9+\-]+)\}?'),
      (match) => _subscript(match.group(1)!),
    );
    return text
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll(r'\ ', ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static String _superscript(String value) {
    const map = <String, String>{
      '0': '⁰',
      '1': '¹',
      '2': '²',
      '3': '³',
      '4': '⁴',
      '5': '⁵',
      '6': '⁶',
      '7': '⁷',
      '8': '⁸',
      '9': '⁹',
      '+': '⁺',
      '-': '⁻',
    };
    return value.split('').map((char) => map[char] ?? char).join();
  }

  static String _subscript(String value) {
    const map = <String, String>{
      '0': '₀',
      '1': '₁',
      '2': '₂',
      '3': '₃',
      '4': '₄',
      '5': '₅',
      '6': '₆',
      '7': '₇',
      '8': '₈',
      '9': '₉',
      '+': '₊',
      '-': '₋',
    };
    return value.split('').map((char) => map[char] ?? char).join();
  }
}

class _MasteryActions extends StatelessWidget {
  const _MasteryActions({
    required this.current,
    required this.onMarkReviewing,
    required this.onMarkMastered,
  });

  final QuestionRecord current;
  final VoidCallback onMarkReviewing;
  final VoidCallback onMarkMastered;

  @override
  Widget build(BuildContext context) {
    if (current.masteryLevel == MasteryLevel.mastered) {
      return SizedBox(
        width: double.infinity,
        child: OutlinedButton(
          onPressed: onMarkReviewing,
          child: const Text('仍需复习'),
        ),
      );
    }

    return Row(
      children: <Widget>[
        Expanded(
          child: OutlinedButton(
            onPressed: onMarkReviewing,
            child: const Text('仍需复习'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton(
            onPressed: onMarkMastered,
            child: const Text('已掌握'),
          ),
        ),
      ],
    );
  }
}

class _PracticeSummaryCard extends ConsumerStatefulWidget {
  const _PracticeSummaryCard({required this.current});

  final QuestionRecord current;

  @override
  ConsumerState<_PracticeSummaryCard> createState() =>
      _PracticeSummaryCardState();
}

class _PracticeSummaryCardState extends ConsumerState<_PracticeSummaryCard> {
  bool _isGenerating = false;
  bool _hasStaleExercises = false;
  String? _statusMessage;
  bool _statusIsError = false;
  String? _lastSyncedCompletedExerciseJobId;

  @override
  void initState() {
    super.initState();
    unawaited(_loadStaleFlag());
  }

  @override
  void didUpdateWidget(covariant _PracticeSummaryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_loadStaleFlag());
  }

  Future<void> _loadStaleFlag() async {
    try {
      final stale = await ref
          .read(analysisVersionServiceProvider)
          .hasStaleExercises(widget.current.id);
      if (mounted && stale != _hasStaleExercises) {
        setState(() => _hasStaleExercises = stale);
      }
    } catch (_) {
      // 测试或数据库未就绪时忽略缓存提示。
    }
  }

  Future<void> _generateAndStartPractice({bool forceNew = false}) async {
    if (_isGenerating) return;

    final current = widget.current;
    if (current.savedExercises.isNotEmpty && !forceNew) {
      _startPractice(current);
      return;
    }

    // 7.15：材料题的举一反三要区分「同材料换问法」与「新材料新题」。
    ExerciseGenerationMode? materialMode;
    if ((current.materialId ?? '').trim().isNotEmpty) {
      materialMode = await _chooseMaterialExerciseMode();
      if (materialMode == null || !mounted) return;
    }

    setState(() {
      _isGenerating = true;
      _statusMessage = '正在生成练习题，请稍等...';
      _statusIsError = false;
    });
    try {
      final exercises = await ref
          .read(aiLearningTaskCoordinatorProvider)
          .generateExercisesForQuestion(
            current,
            forceNew: forceNew,
            generationMode: materialMode,
          );
      if (!mounted) return;

      if (exercises.isEmpty ||
          (forceNew && exercises.length <= current.savedExercises.length)) {
        const message = '举一反三生成失败：AI 未返回可用练习题或全部未通过质量校验';
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(message)),
        );
        setState(() {
          _isGenerating = false;
          _statusMessage = message;
          _statusIsError = true;
        });
        return;
      }

      final latest =
          await ref.read(questionRepositoryProvider).getById(current.id);
      final updated = (latest ?? current).copyWith(savedExercises: exercises);
      await ref.read(questionRepositoryProvider).saveExercises(
            current.id,
            exercises,
          );
      if (!mounted) return;

      ref.read(currentQuestionProvider.notifier).state = updated;
      invalidateQuestionList(ref);
      final latestGeneratedRound = latestExerciseRound(exercises);
      final generatedCount = latestGeneratedRound.isEmpty
          ? exercises.length
          : latestGeneratedRound.length;
      setState(() {
        _isGenerating = false;
        _statusMessage = '已生成 $generatedCount 道练习题，可以开始练习。';
        _statusIsError = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('举一反三已生成，可以开始练习')),
      );
    } catch (e) {
      if (!mounted) return;
      final message = _exerciseFailureMessage(e);
      setState(() {
        _isGenerating = false;
        _statusMessage = message;
        _statusIsError = true;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(message)),
      );
    }
  }

  String _exerciseFailureMessage(Object? error) {
    var detail = (error ?? '').toString().trim();
    var changed = true;
    while (changed) {
      changed = false;
      for (final prefix in const <String>[
        'Exception: ',
        'AI 生成材料题举一反三失败：',
        'AI 生成举一反三失败：',
        '举一反三生成失败：',
        '再生成一组失败：',
      ]) {
        if (detail.startsWith(prefix)) {
          detail = detail.substring(prefix.length).trim();
          changed = true;
          break;
        }
      }
    }
    if (detail.isEmpty) detail = '未记录具体错误，请稍后重试';
    return '举一反三生成失败：$detail';
  }

  Future<ExerciseGenerationMode?> _chooseMaterialExerciseMode() {
    return showDialog<ExerciseGenerationMode>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('材料题举一反三'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            OutlinedButton(
              key: const Key('material-mode-requestion'),
              onPressed: () => Navigator.of(dialogContext)
                  .pop(ExerciseGenerationMode.materialRequestion),
              child: const Text('同材料换问法'),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '沿用原阅读材料，换一个问法再练。',
              style: AppTextStyles.secondary(color: AppColors.inkSecondary),
            ),
            const SizedBox(height: AppSpacing.md),
            OutlinedButton(
              key: const Key('material-mode-new-passage'),
              onPressed: () => Navigator.of(dialogContext)
                  .pop(ExerciseGenerationMode.materialNewPassage),
              child: const Text('新材料新题'),
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              '换一篇同主题的新材料，再出新题。',
              style: AppTextStyles.secondary(color: AppColors.inkSecondary),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  void _startPractice(QuestionRecord current) {
    ref.read(currentPracticeContextProvider.notifier).state = PracticeContext(
      source: PracticeContextSource.notebook,
      returnRoute: '/notebook/question/${current.id}',
    );
    ref.read(currentQuestionProvider.notifier).state = current;
    context.go('/exercise/practice');
  }

  Future<void> _syncCompletedExerciseJob(AnalysisJob job) async {
    if (_lastSyncedCompletedExerciseJobId == job.id) return;
    _lastSyncedCompletedExerciseJobId = job.id;

    final latest =
        await ref.read(questionRepositoryProvider).getById(widget.current.id);
    if (!mounted || latest == null || latest.savedExercises.isEmpty) return;

    ref.read(currentQuestionProvider.notifier).state = latest;
    invalidateQuestionList(ref);
    setState(() {
      _isGenerating = false;
      _statusMessage = '已生成 ${latest.savedExercises.length} 道练习题，可以开始练习。';
      _statusIsError = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = widget.current;
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hasExercises = current.savedExercises.isNotEmpty;
    final latestRound = latestExerciseRound(current.savedExercises);
    final latestRoundCompleted =
        isLatestExerciseRoundCompleted(current.savedExercises);
    final generationJob =
        ref.watch(_exerciseGenerationJobProvider(current.id)).valueOrNull;
    ref.listen<AsyncValue<AnalysisJob?>>(
      _exerciseGenerationJobProvider(current.id),
      (_, next) {
        final job = next.valueOrNull;
        if (job?.status == AnalysisJobStatus.completed) {
          unawaited(_syncCompletedExerciseJob(job!));
        }
      },
    );
    final isQueued = generationJob?.status == AnalysisJobStatus.queued;
    final isRunning = generationJob?.status == AnalysisJobStatus.running;
    final hasActiveGenerationJob = isQueued || isRunning;
    final isSubmitting = _isGenerating && generationJob == null;
    final isGenerating = isSubmitting || hasActiveGenerationJob;
    final jobStatusMessage = _exerciseGenerationStatusMessage(
      generationJob,
      hasExercises: hasExercises,
    );
    final effectiveStatusMessage = hasActiveGenerationJob
        ? jobStatusMessage
        : (_statusMessage ?? jobStatusMessage);
    final effectiveStatusIsError = (!hasActiveGenerationJob &&
            _statusIsError) ||
        generationJob?.status == AnalysisJobStatus.failed ||
        (generationJob?.status == AnalysisJobStatus.completed &&
            !hasExercises &&
            (generationJob?.resultJson?.contains('"exercises":[]') ?? false));
    final inlineStatusIsLoading = isSubmitting || isRunning;
    final answeredCount = latestRound.where((e) => e.isCorrect != null).length;
    final totalCount = latestRound.isNotEmpty
        ? latestRound.length
        : current.savedExercises.length;
    const accent = Color(0xFF6366F1);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: isDark ? 0.16 : 0.1),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(CupertinoIcons.arrow_2_circlepath,
                    size: 16, color: accent),
              ),
              const SizedBox(width: 10),
              Text('举一反三',
                  style: TextStyle(
                      fontSize: AppFontSizes.secondary,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurface)),
              const Spacer(),
              Text(
                hasExercises
                    ? '$answeredCount/$totalCount 已答'
                    : isQueued
                        ? '排队中'
                        : isGenerating
                            ? '生成中'
                            : generationJob?.status == AnalysisJobStatus.failed
                                ? '生成失败'
                                : '未生成',
                style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: colorScheme.onSurfaceVariant),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            hasExercises
                ? latestRoundCompleted
                    ? '本轮练习已完成，可以再生成一组新的举一反三。'
                    : '已基于这道错题生成 $totalCount 道练习，继续完成剩余题目。'
                : '根据这道错题的题干、知识点和解析生成练习；宁可少生成，也不展示低质量练习。',
            style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.45,
                color: colorScheme.onSurfaceVariant),
          ),
          if (hasExercises) ...<Widget>[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                _PracticeStatusChip(
                  icon: CupertinoIcons.square_list,
                  label: '$totalCount 题',
                  color: accent,
                ),
                _PracticeStatusChip(
                  icon: CupertinoIcons.check_mark_circled,
                  label: '$answeredCount 已答',
                  color: answeredCount == totalCount
                      ? const Color(0xFF059669)
                      : colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          ],
          if (effectiveStatusMessage != null) ...<Widget>[
            const SizedBox(height: 12),
            _PracticeInlineStatus(
              message: effectiveStatusMessage,
              isError: effectiveStatusIsError,
              isLoading: inlineStatusIsLoading,
            ),
          ],
          if (_hasStaleExercises) ...<Widget>[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: colorScheme.errorContainer
                    .withValues(alpha: isDark ? 0.25 : 0.6),
                borderRadius: BorderRadius.circular(10),
                border:
                    Border.all(color: colorScheme.error.withValues(alpha: 0.4)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Icon(CupertinoIcons.exclamationmark_triangle,
                      size: 15, color: colorScheme.error),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '当前练习题基于旧解析生成，建议重新生成一组以匹配最新解析与知识点。',
                      style: TextStyle(
                        fontSize: AppFontSizes.caption,
                        height: 1.35,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: isGenerating
                  ? null
                  : hasExercises
                      ? latestRoundCompleted
                          ? () => _generateAndStartPractice(forceNew: true)
                          : () => _startPractice(current)
                      : _generateAndStartPractice,
              icon: isQueued
                  ? const Icon(CupertinoIcons.clock)
                  : isGenerating
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(hasExercises
                          ? CupertinoIcons.play_fill
                          : CupertinoIcons.add_circled),
              label: Text(isGenerating
                  ? isQueued
                      ? '排队中...'
                      : isSubmitting
                          ? '提交中...'
                          : '正在生成...'
                  : hasExercises
                      ? latestRoundCompleted
                          ? '再生成一组'
                          : '继续练习'
                      : '生成举一反三'),
            ),
          ),
          if (!hasExercises && !isGenerating) ...<Widget>[
            const SizedBox(height: 8),
            Center(
              child: Text(
                '生成练习不会影响原题解析。',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  String? _exerciseGenerationStatusMessage(
    AnalysisJob? job, {
    required bool hasExercises,
  }) {
    if (job == null) return null;
    return switch (job.status) {
      AnalysisJobStatus.queued => '已加入 AI 队列，会在前面的任务完成后继续；你可以先返回首页继续使用。',
      AnalysisJobStatus.running => '正在生成练习题，请稍等...',
      AnalysisJobStatus.completed =>
        hasExercises ? null : '举一反三生成失败：AI 未返回可用练习题或全部未通过质量校验',
      AnalysisJobStatus.failed => _exerciseFailureMessage(job.errorMessage),
      AnalysisJobStatus.cancelled => '生成任务已取消，可以重新生成。',
    };
  }
}

class _PracticeStatusChip extends StatelessWidget {
  const _PracticeStatusChip({
    required this.icon,
    required this.label,
    required this.color,
  });

  final IconData icon;
  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.1),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Icon(icon, size: 13, color: color),
          const SizedBox(width: 5),
          Text(
            label,
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              fontWeight: FontWeight.w600,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _PracticeInlineStatus extends StatelessWidget {
  const _PracticeInlineStatus({
    required this.message,
    required this.isError,
    required this.isLoading,
  });

  final String message;
  final bool isError;
  final bool isLoading;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final color = isError ? colorScheme.error : const Color(0xFF6366F1);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (isLoading)
            SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: color,
              ),
            )
          else
            Icon(
              isError
                  ? CupertinoIcons.exclamationmark_triangle
                  : CupertinoIcons.check_mark_circled,
              size: 15,
              color: color,
            ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.35,
                color: isError ? colorScheme.error : colorScheme.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoCard extends StatelessWidget {
  const _InfoCard({
    required this.icon,
    required this.iconColor,
    required this.bg,
    required this.border,
    required this.title,
    required this.titleColor,
    this.child,
  });

  final IconData icon;
  final Color iconColor;
  final Color bg;
  final Color border;
  final String title;
  final Color titleColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? colorScheme.surface : bg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? iconColor.withValues(alpha: 0.28) : border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color:
                      isDark ? iconColor.withValues(alpha: 0.16) : Colors.white,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 15, color: iconColor),
              ),
              const SizedBox(width: 8),
              Text(title,
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      fontWeight: FontWeight.w600,
                      color: isDark ? colorScheme.onSurface : titleColor)),
            ],
          ),
          const SizedBox(height: 10),
          if (child != null) child! else const SizedBox.shrink(),
        ],
      ),
    );
  }
}

class _ConsistencyNoticeData {
  const _ConsistencyNoticeData({
    required this.text,
    required this.icon,
    required this.color,
    required this.background,
  });

  final String text;
  final IconData icon;
  final Color color;
  final Color background;
}

class _ConsistencyNotice extends StatelessWidget {
  const _ConsistencyNotice({required this.notice});

  final _ConsistencyNoticeData notice;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color:
            isDark ? notice.color.withValues(alpha: 0.14) : notice.background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: notice.color.withValues(alpha: 0.28)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(notice.icon, size: 15, color: notice.color),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              notice.text,
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.35,
                color: isDark
                    ? Theme.of(context).colorScheme.onSurface
                    : notice.color,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BatchSiblingCard extends StatelessWidget {
  const _BatchSiblingCard(
      {required this.current, required this.group, required this.onSelect});

  final QuestionRecord current;
  final QuestionBatchGroup group;
  final void Function(QuestionRecord question) onSelect;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(CupertinoIcons.square_grid_2x2,
                  size: 16, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Text('同批题目',
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      fontWeight: FontWeight.w600,
                      color: colorScheme.onSurfaceVariant)),
              const SizedBox(width: 6),
              Text('${group.questions.length} 题',
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colorScheme.onSurfaceVariant)),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: group.questions.map((question) {
              final selected = question.id == current.id;
              return GestureDetector(
                onTap: selected ? null : () => onSelect(question),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected ? colorScheme.primary : colorScheme.surface,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                        color: selected
                            ? colorScheme.primary
                            : colorScheme.outlineVariant),
                  ),
                  child: Text(
                    _siblingLabel(question),
                    style: TextStyle(
                        fontSize: AppFontSizes.caption,
                        color: selected
                            ? colorScheme.onPrimary
                            : colorScheme.onSurfaceVariant,
                        fontWeight: FontWeight.w500),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  String _siblingLabel(QuestionRecord question) {
    final order = question.splitOrder;
    return order == null ? '同批题' : '第 $order 题';
  }
}

Future<void> _showQuestionPartsDialog(
    BuildContext context, QuestionRecord question) {
  return showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('题干 / 手写 / 批改'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            _QuestionPartBlock(
              key: const Key('question-part-printed'),
              title: '印刷题干',
              text: question.printedQuestionText,
            ),
            const SizedBox(height: 12),
            _QuestionPartBlock(
              key: const Key('question-part-handwriting'),
              title: '学生手写',
              text: question.studentHandwriting,
            ),
            const SizedBox(height: 12),
            _QuestionPartBlock(
              key: const Key('question-part-teacher'),
              title: '教师批改',
              text: question.teacherMarks,
            ),
          ],
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}

class _QuestionPartBlock extends StatelessWidget {
  const _QuestionPartBlock({
    super.key,
    required this.title,
    required this.text,
  });

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final trimmed = text.trim();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        SelectableText(trimmed.isEmpty ? '未识别到' : trimmed),
      ],
    );
  }
}

class _TagChip extends StatelessWidget {
  const _TagChip(
      {required this.label, required this.bgColor, required this.textColor});

  final String label;
  final Color bgColor;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: isDark ? textColor.withValues(alpha: 0.14) : bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isDark
              ? textColor.withValues(alpha: 0.24)
              : colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: isDark ? colorScheme.onSurface : textColor,
              fontWeight: FontWeight.w500)),
    );
  }
}

/// 5.3：修订 diff 预览对话框。
class _RevisionDiffDialog extends StatelessWidget {
  const _RevisionDiffDialog({required this.proposal});

  final FollowUpRevisionProposal proposal;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final sections = <Widget>[];
    if (proposal.changes.isNotEmpty) {
      sections.add(_DiffBlock(
        title: '变更说明',
        oldText: '',
        newText: proposal.changes.map((e) => '· $e').join('\n'),
        onlyNew: true,
      ));
    }
    if (proposal.primaryKnowledgePointChanged ||
        proposal.secondaryKnowledgePointsChanged) {
      final oldText = <String>[
        if (proposal.currentPrimaryKnowledgePointName.isNotEmpty)
          '主：${proposal.currentPrimaryKnowledgePointName}',
        if (proposal.currentSecondaryKnowledgePointNames.isNotEmpty)
          '副：${proposal.currentSecondaryKnowledgePointNames.join('、')}',
      ].join('\n');
      final newText = <String>[
        if (proposal.primaryKnowledgePointName.isNotEmpty)
          '主：${proposal.primaryKnowledgePointName}',
        if (proposal.secondaryKnowledgePointNames.isNotEmpty)
          '副：${proposal.secondaryKnowledgePointNames.join('、')}',
      ].join('\n');
      sections
          .add(_DiffBlock(title: '知识点', oldText: oldText, newText: newText));
    }
    if (proposal.stepsChanged) {
      sections.add(_DiffBlock(
        title: '解题步骤',
        oldText: proposal.oldSteps
            .asMap()
            .entries
            .map((e) => '${e.key + 1}. ${e.value}')
            .join('\n'),
        newText: proposal.newSteps
            .asMap()
            .entries
            .map((e) => '${e.key + 1}. ${e.value}')
            .join('\n'),
      ));
    }
    if (proposal.mistakeReasonChanged) {
      sections.add(_DiffBlock(
        title: '错因',
        oldText: proposal.oldMistakeReason,
        newText: proposal.newMistakeReason,
      ));
    }
    if (proposal.studyAdviceChanged) {
      sections.add(_DiffBlock(
        title: '学习建议',
        oldText: proposal.oldStudyAdvice,
        newText: proposal.newStudyAdvice,
      ));
    }
    if (proposal.finalAnswerChanged) {
      sections.add(_DiffBlock(
        title: '答案',
        oldText: proposal.oldFinalAnswer,
        newText: proposal.newFinalAnswer,
      ));
    }
    if (proposal.difficultyChanged) {
      sections.add(_DiffBlock(
        title: '难度',
        oldText: proposal.oldDifficulty,
        newText: proposal.newDifficulty,
      ));
    }
    if (proposal.tagsChanged) {
      sections.add(_DiffBlock(
        title: '标签',
        oldText: proposal.oldTags.join('、'),
        newText: proposal.newTags.join('、'),
      ));
    }
    return AlertDialog(
      title: const Text('修订预览'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (sections.isEmpty)
                Text(
                  '未生成具体差异项。',
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ...sections,
              if (proposal.warnings.isNotEmpty) ...<Widget>[
                const SizedBox(height: 8),
                _DiffBlock(
                  title: '提示',
                  oldText: '',
                  newText: proposal.warnings.map((e) => '· $e').join('\n'),
                  onlyNew: true,
                  warning: true,
                ),
              ],
              if (proposal.needsReview) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  'AI 建议人工核对本次修订后再用于后续复习。',
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    height: 1.4,
                    color: colorScheme.error,
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Text(
                '确认后将保存为新的解析版本，并同步更新知识点关联（手动锁定的关联不受影响）。',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  height: 1.4,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('取消'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: const Text('采纳修正'),
        ),
      ],
    );
  }
}

class _DiffBlock extends StatelessWidget {
  const _DiffBlock({
    required this.title,
    required this.oldText,
    required this.newText,
    this.onlyNew = false,
    this.warning = false,
  });

  final String title;
  final String oldText;
  final String newText;
  final bool onlyNew;
  final bool warning;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const newColor = Color(0xFF0B6B2E);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
          if (!onlyNew && oldText.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              '原：$oldText',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.4,
                color: AppColors.error,
              ),
            ),
          ],
          if (newText.trim().isNotEmpty) ...<Widget>[
            const SizedBox(height: 4),
            Text(
              onlyNew ? newText : '新：$newText',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                height: 1.4,
                color: warning ? AppColors.warning : newColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 5.1/5.3：解析版本历史与回滚卡片。
class _AnalysisVersionCard extends ConsumerStatefulWidget {
  const _AnalysisVersionCard({required this.current});

  final QuestionRecord current;

  @override
  ConsumerState<_AnalysisVersionCard> createState() =>
      _AnalysisVersionCardState();
}

class _AnalysisVersionCardState extends ConsumerState<_AnalysisVersionCard> {
  List<AnalysisRow>? _versions;
  bool _busy = false;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _AnalysisVersionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    unawaited(_load());
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    try {
      final rows = await ref
          .read(analysisVersionServiceProvider)
          .versionsOf(widget.current.id);
      if (!mounted || token != _loadToken) return;
      setState(() => _versions = rows);
    } catch (_) {
      if (!mounted || token != _loadToken) return;
      setState(() => _versions = const <AnalysisRow>[]);
    }
  }

  Future<void> _rollback(int version) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final row = await ref
          .read(analysisVersionServiceProvider)
          .rollback(widget.current.id, version);
      if (!mounted) return;
      if (row == null) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('未找到该历史版本')),
        );
        return;
      }
      final refreshed =
          await ref.read(questionRepositoryProvider).getById(widget.current.id);
      if (!mounted) return;
      if (refreshed != null) {
        ref.read(currentQuestionProvider.notifier).state = refreshed;
      }
      invalidateQuestionList(ref);
      setState(() => _busy = false);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已基于版本 v$version 生成新解析版本 v${row.version}')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('回滚失败：$e')),
      );
    }
  }

  Future<void> _review() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final updated = await ref
          .read(analysisReviewServiceProvider)
          .reviewNow(widget.current.id);
      if (!mounted) return;
      if (updated != null) {
        ref.read(currentQuestionProvider.notifier).state = updated;
      }
      invalidateQuestionList(ref);
      setState(() => _busy = false);
      await _load();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已重新复核解析')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('复核失败，已保留原解析：$e')),
      );
    }
  }

  String _sourceLabel(String source) {
    switch (source) {
      case AnalysisVersionService.sourceInitial:
        return '初始解析';
      case AnalysisVersionService.sourceFollowupRevision:
        return '追问修正';
      case AnalysisVersionService.sourceManual:
        return '手动修正';
      case AnalysisVersionService.sourceRollback:
        return '回滚';
      case AnalysisReviewService.sourceAutoReview:
        return '自动复核';
      case AnalysisReviewService.sourceManualReview:
        return '手动复核';
      default:
        return source.isEmpty ? '解析' : source;
    }
  }

  String _formatTime(DateTime dateTime) {
    String two(int value) => value.toString().padLeft(2, '0');
    return '${dateTime.year}-${two(dateTime.month)}-${two(dateTime.day)} '
        '${two(dateTime.hour)}:${two(dateTime.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final versions = _versions ?? const <AnalysisRow>[];
    final latestVersion = versions.isEmpty ? null : versions.first.version;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(CupertinoIcons.time,
                  size: 16, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 8),
              Text(
                '解析版本',
                style: TextStyle(
                  fontSize: AppFontSizes.secondary,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              Text(
                '${versions.length} 个版本',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextButton.icon(
            key: const Key('manual-analysis-review-button'),
            onPressed: _busy ? null : _review,
            icon: const Icon(CupertinoIcons.arrow_clockwise, size: 16),
            label: Text(_busy ? '复核中...' : '解析有问题？重新复核'),
          ),
          const SizedBox(height: 8),
          if (_versions == null)
            Text(
              '正在读取版本记录...',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else if (versions.isEmpty)
            Text(
              '暂无历史版本记录。',
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                color: colorScheme.onSurfaceVariant,
              ),
            )
          else
            ...versions.map((row) => Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Text(
                              'v${row.version} · ${_sourceLabel(row.source)}',
                              style: TextStyle(
                                fontSize: AppFontSizes.caption,
                                fontWeight: FontWeight.w600,
                                color: colorScheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              _formatTime(row.createdAt),
                              style: TextStyle(
                                fontSize: AppFontSizes.caption,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (row.version == latestVersion)
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(
                            '当前',
                            style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              fontWeight: FontWeight.w600,
                              color: colorScheme.primary,
                            ),
                          ),
                        )
                      else
                        TextButton(
                          onPressed:
                              _busy ? null : () => _rollback(row.version),
                          child: const Text('回滚'),
                        ),
                    ],
                  ),
                )),
        ],
      ),
    );
  }
}

class _OriginalQuestionPane extends ConsumerWidget {
  const _OriginalQuestionPane({required this.current});

  final QuestionRecord current;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '原题',
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          if (questionDisplayImagePath(current).isNotEmpty)
            GestureDetector(
              onTap: () => showQuestionFullImage(
                  context, questionDisplayImagePath(current)),
              child: EinkFriendlyImageFilter(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.file(
                    File(questionDisplayImagePath(current)),
                    width: double.infinity,
                    cacheWidth: 1200,
                    filterQuality: FilterQuality.medium,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) => const Padding(
                      padding: EdgeInsets.all(24),
                      child: Center(child: Text('图片加载失败')),
                    ),
                  ),
                ),
              ),
            ),
          if (questionDisplayImagePath(current).isNotEmpty)
            const SizedBox(height: 12),
          MathContentView(
            current.correctedText,
            contentFormat: current.contentFormat,
            style: TextStyle(
              fontSize: AppFontSizes.questionStem,
              color: colorScheme.onSurface,
              height: 1.55,
            ),
          ),
          const SizedBox(height: 8),
          if (current.materialId != null && current.materialId!.isNotEmpty)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('view-material-button'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        MaterialViewScreen(materialId: current.materialId!),
                  ),
                ),
                icon: const Icon(CupertinoIcons.book, size: 16),
                label: const Text('查看原文'),
              ),
            )
          else
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const Key('attach-material-button'),
                onPressed: () async {
                  await showMaterialLibrarySheet(
                    context,
                    ref,
                    subjectId: current.subjectId,
                    attachQuestionId: current.id,
                  );
                  final updated = await ref
                      .read(questionRepositoryProvider)
                      .getById(current.id);
                  if (updated != null) {
                    ref.read(currentQuestionProvider.notifier).state = updated;
                  }
                },
                icon: const Icon(CupertinoIcons.link, size: 16),
                label: const Text('关联阅读材料'),
              ),
            ),
        ],
      ),
    );
  }
}

/// 竖屏阅读材料题：原文 / 题目 / 解析 分段切换，避免原文与小问长距离滚动。
class _MaterialDetailBody extends StatefulWidget {
  const _MaterialDetailBody({
    required this.current,
    required this.children,
  });

  final QuestionRecord current;
  final List<Widget> children;

  @override
  State<_MaterialDetailBody> createState() => _MaterialDetailBodyState();
}

class _MaterialDetailBodyState extends State<_MaterialDetailBody> {
  int _segment = 1;

  static const List<String> _labels = <String>['原文', '题目', '解析'];
  static const List<Key> _keys = <Key>[
    Key('detail-segment-passage'),
    Key('detail-segment-question'),
    Key('detail-segment-analysis'),
  ];

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      children: <Widget>[
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(
            children: <Widget>[
              for (var i = 0; i < _labels.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    key: _keys[i],
                    onPressed: () => setState(() => _segment = i),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(40),
                      backgroundColor:
                          _segment == i ? colorScheme.primary : null,
                      foregroundColor:
                          _segment == i ? colorScheme.onPrimary : null,
                      side: BorderSide(
                        color: _segment == i
                            ? colorScheme.primary
                            : colorScheme.outlineVariant,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                    ),
                    child: Text(
                      _labels[i],
                      style: const TextStyle(
                        fontSize: AppFontSizes.label,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 760),
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: switch (_segment) {
                  0 => <Widget>[
                      _MaterialPassagePane(
                        materialId: widget.current.materialId!,
                      ),
                    ],
                  1 => <Widget>[
                      _OriginalQuestionPane(current: widget.current),
                    ],
                  _ => widget.children,
                },
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _MaterialPassagePane extends ConsumerWidget {
  const _MaterialPassagePane({required this.materialId});

  final String materialId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final service = ref.watch(materialServiceProvider);
    return FutureBuilder<MaterialWithPages?>(
      future: service.byId(materialId),
      builder: (context, snapshot) {
        final data = snapshot.data;
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '原文',
                      style: Theme.of(context)
                          .textTheme
                          .titleSmall
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  TextButton.icon(
                    key: const Key('view-material-full-button'),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            MaterialViewScreen(materialId: materialId),
                      ),
                    ),
                    icon: const Icon(CupertinoIcons.photo, size: 16),
                    label: const Text('材料页图片'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              if (snapshot.hasError)
                Text('材料加载失败：${snapshot.error}')
              else if (data == null &&
                  snapshot.connectionState == ConnectionState.done)
                const Text('未找到阅读材料')
              else if (data == null)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Center(child: Text('正在加载原文…')),
                )
              else ...<Widget>[
                if (data.material.title.trim().isNotEmpty) ...<Widget>[
                  Text(
                    data.material.title.trim(),
                    style: Theme.of(context)
                        .textTheme
                        .titleSmall
                        ?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                ],
                // 6.1 起材料级 ocrText 是页面 OCR 的汇总；已有页面文本时
                // 只按页展示，避免同一段原文出现两次。
                if (!data.pages.any((p) => p.ocrText.trim().isNotEmpty) &&
                    data.material.ocrText.trim().isNotEmpty) ...<Widget>[
                  Text(
                    data.material.ocrText.trim(),
                    style: TextStyle(
                      fontSize: 19,
                      height: 1.7,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: 12),
                ],
                for (var i = 0; i < data.pages.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          '第 ${i + 1} 页',
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 4),
                        if (data.pages[i].ocrText.trim().isNotEmpty)
                          Text(
                            data.pages[i].ocrText.trim(),
                            style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              height: 1.6,
                              color: colorScheme.onSurface,
                            ),
                          )
                        else
                          Text(
                            '本页暂无文字（查看材料页图片或补拍文字）',
                            style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        );
      },
    );
  }
}
