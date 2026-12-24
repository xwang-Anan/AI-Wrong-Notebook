import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/services/actionable_stats_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_analysis_coordinator.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/capture_entry_sheet.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/background_analysis_section.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/math_content_view.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../app/layout/app_layout.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final questionsAsync = ref.watch(activeQuestionListProvider);
    final dueAsync = ref.watch(dueReviewProvider);
    final statsAsync = ref.watch(actionableStatsProvider);
    final analysisTasksAsync = ref.watch(backgroundAnalysisTasksProvider);

    final layout = AppLayout.of(context);

    return SafeArea(
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          layout.horizontalPadding,
          layout.verticalPadding,
          layout.horizontalPadding,
          layout.verticalPadding,
        ),
        children: <Widget>[
          Text(
            '开始拍错题',
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              builder: (_) => const CaptureEntrySheet(),
            ),
            icon: const Icon(CupertinoIcons.camera),
            label: const Text('拍照录题'),
            style: FilledButton.styleFrom(
                minimumSize: const Size(double.infinity, 52)),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const Key('home-inbox-button'),
            onPressed: () => context.push('/settings/inbox'),
            icon: const Icon(Icons.inbox_outlined, size: 18),
            label: const Text('待整理收件箱'),
          ),
          const SizedBox(height: 20),
          analysisTasksAsync.when(
            data: (tasks) {
              if (tasks.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 20),
                child: BackgroundAnalysisSection(
                  tasks: tasks,
                  onOpenResult: (task) {
                    final result = task.resultQuestion;
                    if (result == null) return;
                    ref.read(currentQuestionProvider.notifier).state = result;
                    context.go('/analysis/result');
                  },
                  onRetry: (task) {
                    _retryTask(context, ref, task);
                  },
                  onDelete: (task) => _deleteTask(context, ref, task),
                ),
              );
            },
            loading: () => const SizedBox.shrink(),
            error: (_, __) => const SizedBox.shrink(),
          ),
          dueAsync.when(
            data: (due) => due.isNotEmpty
                ? _ReviewBanner(
                    count: due.length, onTap: () => context.go('/review'))
                : const SizedBox.shrink(),
            loading: () => const SizedBox.shrink(),
            error: (_, __) => const SizedBox.shrink(),
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('学习统计', style: Theme.of(context).textTheme.titleLarge),
              TextButton(
                onPressed: () => context.go('/analysis/subject'),
                child: const Text('科目分析'),
              ),
              TextButton(
                key: const Key('home-papers-button'),
                onPressed: () => context.push('/papers'),
                child: const Text('试卷'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          RepaintBoundary(
            child: statsAsync.when(
              data: (stats) => _buildStatsSection(context, ref, stats),
              loading: () => const _StatsGridSkeleton(),
              error: (e, _) => Text(
                '统计加载失败：$e',
                key: const Key('home-stats-error'),
              ),
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: <Widget>[
              Text('最近新增', style: Theme.of(context).textTheme.titleLarge),
              TextButton(
                onPressed: () => context.go('/notebook'),
                child: const Text('查看全部'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          questionsAsync.when(
            data: (questions) =>
                _RecentList(questions: questions.take(5).toList(), ref: ref),
            loading: () => const Center(child: CircularProgressIndicator()),
            error: (e, _) => Text('加载失败: $e'),
          ),
        ],
      ),
    );
  }

  Future<void> _retryTask(
    BuildContext context,
    WidgetRef ref,
    QuestionAnalysisTaskSnapshot task,
  ) async {
    try {
      await ref
          .read(scanTaskLifecycleServiceProvider)
          .prepareRetry(task.sourceQuestion);
      ref.read(currentQuestionProvider.notifier).state = task.sourceQuestion;
      if (context.mounted) context.go('/analysis/loading');
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('重新排队失败：$error')),
      );
    }
  }

  Future<void> _deleteTask(
    BuildContext context,
    WidgetRef ref,
    QuestionAnalysisTaskSnapshot task,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('删除扫题任务'),
        content: const Text('确定删除这次扫题及其解析结果吗？此操作不可恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref
          .read(scanTaskLifecycleServiceProvider)
          .discard(task.sourceQuestion);
      ref.invalidate(scanTaskCountProvider);
    } catch (error) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除失败：$error')),
      );
    }
  }

  Widget _buildStatsSection(
    BuildContext context,
    WidgetRef ref,
    ActionableStats stats,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final mistakeTotal = stats.mistakeCategoryCounts.values
        .fold<int>(0, (sum, count) => sum + count);
    final inferredTotal = stats.inferredMistakeCategoryCounts.values
        .fold<int>(0, (sum, count) => sum + count);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: <Widget>[
            _ActionableMetric(
              key: const Key('home-stat-due'),
              label: '今日到期/待复习',
              value: '${stats.dueUnreviewedCount}',
              onTap: () => context.go('/review'),
            ),
            _ActionableMetric(
              key: const Key('home-stat-weak'),
              label: '薄弱知识点',
              value: '${stats.weakPointTotal}',
              onTap: stats.weakTop.isEmpty
                  ? null
                  : () => _openNotebook(
                        context,
                        ref,
                        subject: stats.weakTop.first.point.subject,
                        pointId: stats.weakTop.first.point.id,
                        showArchived: stats.weakTop.first.carried,
                      ),
            ),
            _ActionableMetric(
              key: const Key('home-stat-recurring'),
              label: '复发提醒',
              value: '${stats.recurredTotal}',
              onTap: stats.recurred.isEmpty
                  ? null
                  : () => _openNotebook(
                        context,
                        ref,
                        subject: stats.recurred.first.subject,
                        pointId: stats.recurred.first.id,
                      ),
            ),
            _ActionableMetric(
              key: const Key('home-stat-month-mastered'),
              label: '本月新掌握',
              value: '${stats.monthlyNewlyMasteredCount}',
              onTap: () => _openNotebook(
                context,
                ref,
                masteryLevel: MasteryLevel.mastered,
              ),
            ),
          ],
        ),
        if (stats.weakTop.isNotEmpty) ...<Widget>[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colorScheme.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const Text(
                  '先处理这些薄弱知识点',
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                for (final weak in stats.weakTop) ...<Widget>[
                  InkWell(
                    key: Key('home-weak-${weak.point.id}'),
                    onTap: () => _openNotebook(
                      context,
                      ref,
                      subject: weak.point.subject,
                      pointId: weak.point.id,
                      showArchived: weak.carried,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 6),
                      child: Row(
                        children: <Widget>[
                          Expanded(child: Text(weak.point.name)),
                          if (weak.carried)
                            const Text('旧学段携带', style: TextStyle(fontSize: 12)),
                          const SizedBox(width: 8),
                          Text(
                            weak.point.masteryScore == null
                                ? '未掌握'
                                : '${(weak.point.masteryScore! * 100).round()}%',
                            style: const TextStyle(fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        if (stats.recurred.isNotEmpty) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            '最近复发：${stats.recurred.map((p) => p.name).join('、')}',
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        if (mistakeTotal > 0 || inferredTotal > 0) ...<Widget>[
          const SizedBox(height: 12),
          InkWell(
            key: const Key('home-mistake-stats'),
            onTap: () => context.go('/analysis/subject'),
            child: Text(
              '错因分布：${stats.mistakeCategoryCounts.entries.map((e) => '${e.key} ${e.value}').join('、')}'
              '${inferredTotal > 0 ? '（另有 $inferredTotal 道为 AI 推断错因，待确认）' : ''}',
              style: const TextStyle(fontSize: AppFontSizes.caption),
            ),
          ),
        ],
        if (stats.generationLevelStats.total > 0 ||
            stats.unverifiedExerciseCount > 0) ...<Widget>[
          const SizedBox(height: 12),
          Text(
            '练习生成：严格 ${stats.generationLevelStats.strict} · '
            '降级 ${stats.generationLevelStats.degraded} · '
            '原题重练 ${stats.generationLevelStats.originalRetry} · '
            '旧数据未分级 ${stats.generationLevelStats.legacyUnclassified}'
            '${stats.unverifiedExerciseCount > 0 ? ' · 未验证 ${stats.unverifiedExerciseCount}' : ''}',
            key: const Key('home-generation-level-stats'),
            style: const TextStyle(fontSize: AppFontSizes.caption),
          ),
        ],
      ],
    );
  }

  void _openNotebook(
    BuildContext context,
    WidgetRef ref, {
    MasteryLevel? masteryLevel,
    bool createdToday = false,
    Subject? subject,
    String? pointId,
    bool showArchived = false,
  }) {
    ref.read(showArchivedQuestionsProvider.notifier).state = showArchived;
    ref.read(selectedSubjectFilterProvider.notifier).state = subject;
    ref.read(selectedMasteryFilterProvider.notifier).state = masteryLevel;
    ref.read(selectedCreatedTodayFilterProvider.notifier).state = createdToday;
    ref.read(selectedKnowledgePointFilterProvider.notifier).state = null;
    ref.read(selectedTagsFilterProvider.notifier).state = const <String>[];
    ref.read(selectedNotebookPointProvider.notifier).state = pointId;
    ref.read(searchQueryProvider.notifier).state = '';
    context.go('/notebook');
  }
}

class _ActionableMetric extends StatelessWidget {
  const _ActionableMetric({
    super.key,
    required this.label,
    required this.value,
    this.onTap,
  });

  final String label;
  final String value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.of(context).size.width;
    final width = screenWidth > 700 ? (screenWidth - 72) / 2 : screenWidth - 64;
    return SizedBox(
      width: width,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: colors.outlineVariant),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(value,
                    style: TextStyle(
                      fontSize: AppFontSizes.sectionTitle,
                      fontWeight: FontWeight.bold,
                      color: colors.onSurface,
                    )),
                const SizedBox(height: 4),
                Text(label,
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: colors.onSurfaceVariant,
                    )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _StatsGridSkeleton extends StatelessWidget {
  const _StatsGridSkeleton();

  @override
  Widget build(BuildContext context) {
    return const Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(child: _StatCardSkeleton()),
            SizedBox(width: 12, height: 70),
            Expanded(child: _StatCardSkeleton()),
          ],
        ),
        SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(child: _StatCardSkeleton()),
            SizedBox(width: 12, height: 70),
            Expanded(child: _StatCardSkeleton()),
          ],
        ),
      ],
    );
  }
}

class _StatCardSkeleton extends StatelessWidget {
  const _StatCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      height: 70,
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }
}

class _RecentList extends StatelessWidget {
  const _RecentList({required this.questions, required this.ref});

  final List<QuestionRecord> questions;
  final WidgetRef ref;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    if (questions.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(32),
        decoration: BoxDecoration(
          color: colorScheme.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: colorScheme.outlineVariant),
        ),
        child: Column(
          children: <Widget>[
            Icon(CupertinoIcons.question,
                size: 48,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.45)),
            const SizedBox(height: 12),
            Text('暂无错题，拍照开始添加',
                style: TextStyle(color: colorScheme.onSurfaceVariant)),
          ],
        ),
      );
    }
    final columns = AppLayout.of(context).isLandscape ? 3 : 2;
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: questions.length,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        mainAxisSpacing: 8,
        crossAxisSpacing: 12,
        mainAxisExtent: 92,
      ),
      itemBuilder: (context, index) {
        final q = questions[index];
        return _RecentQuestionCard(
          key: ValueKey(q.id),
          question: q,
          onTap: () {
            ref.read(currentQuestionProvider.notifier).state = q;
            context.go('/notebook/question/${q.id}');
          },
        );
      },
    );
  }
}

class _RecentQuestionCard extends ConsumerWidget {
  const _RecentQuestionCard(
      {super.key, required this.question, required this.onTap});

  final QuestionRecord question;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final customTags = question.customTags;
    final attribution = ref
        .watch(questionKnowledgeAttributionProvider(question.id))
        .valueOrNull;
    final knowledgeNames = attribution?.hasLinkedPoints == true
        ? [
            for (final point in attribution!.points)
              if (!point.isFallback) point.name,
          ].take(2).toList()
        : const <String>['待整理'];
    final allTags = [...knowledgeNames, ...customTags];

    return Semantics(
      button: true,
      label: '错题: ${question.correctedText}，科目: ${question.subject.label}',
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Container(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: ListTile(
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            leading: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: question.subject.color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(question.subject.icon,
                  size: 16, color: question.subject.color),
            ),
            title: MathContentView(
              question.correctedText,
              contentFormat: question.contentFormat,
              mode: MathContentViewMode.compact,
              maxLines: 1,
              style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  fontWeight: FontWeight.w500,
                  color: colorScheme.onSurface),
            ),
            subtitle: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: <Widget>[
                Text(question.subject.label,
                    style: TextStyle(
                        fontSize: AppFontSizes.caption,
                        color: question.subject.color)),
                if (allTags.isNotEmpty) ...<Widget>[
                  ...allTags.take(2).map((tag) {
                    final isKnowledge = knowledgeNames.contains(tag);
                    final tagColor = isKnowledge
                        ? colorScheme.onSurface
                        : const Color(0xFF4F46E5);
                    final tagBackground = isDark
                        ? tagColor.withValues(alpha: 0.14)
                        : isKnowledge
                            ? colorScheme.surfaceContainerHighest
                            : const Color(0xFFEEF2FF);
                    return Container(
                      key: isKnowledge
                          ? ValueKey<String>(
                              'home-knowledge-${question.id}-$tag')
                          : null,
                      margin: const EdgeInsets.only(right: 4),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: tagBackground,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: isDark
                              ? tagColor.withValues(alpha: 0.22)
                              : colorScheme.outlineVariant
                                  .withValues(alpha: 0.5),
                        ),
                      ),
                      child: MathContentView(
                        tag,
                        mode: MathContentViewMode.compact,
                        style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: isDark ? colorScheme.onSurface : tagColor),
                      ),
                    );
                  }),
                ],
              ],
            ),
            trailing: Icon(CupertinoIcons.chevron_right,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65)),
            onTap: onTap,
          ),
        ),
      ),
    );
  }
}

class _ReviewBanner extends StatelessWidget {
  const _ReviewBanner({required this.count, required this.onTap});

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    const orange = Color(0xFFF97316);

    return Semantics(
      button: true,
      label: '待复习 $count 道错题，点击进入复习',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark
                ? orange.withValues(alpha: 0.12)
                : const Color(0xFFFFF7ED),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color: isDark
                    ? orange.withValues(alpha: 0.35)
                    : const Color(0xFFFED7AA)),
          ),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isDark
                      ? orange.withValues(alpha: 0.18)
                      : const Color(0xFFFFEDD5),
                  borderRadius: BorderRadius.circular(22),
                ),
                child: const Icon(CupertinoIcons.arrow_2_circlepath,
                    color: Color(0xFFF97316), size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('待复习',
                        style: TextStyle(
                            fontSize: AppFontSizes.secondary,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.onSurface)),
                    Text('$count 道错题等待巩固',
                        style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: isDark
                                ? colorScheme.onSurfaceVariant
                                : const Color(0xFFC2410C))),
                  ],
                ),
              ),
              const Icon(CupertinoIcons.chevron_right,
                  color: Color(0xFFF97316), size: 22),
            ],
          ),
        ),
      ),
    );
  }
}
