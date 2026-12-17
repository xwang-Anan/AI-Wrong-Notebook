import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/taxonomy/presentation/subject_knowledge_map_screen.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';

/// H2/H4：错题本左侧知识点栏。
///
/// - 只列“已有错题涉及”的知识点；未关联/兜底点题目进“待整理/通用兜底”；
/// - 默认筛选未掌握，可切换已掌握/全部、按最该复习或按章节排序；
/// - 竖屏时放在 Drawer 中，横屏平板时固定在左侧。
class NotebookKnowledgePane extends ConsumerWidget {
  const NotebookKnowledgePane({
    super.key,
    this.inDrawer = false,
    this.onPointSelected,
  });

  final bool inDrawer;
  final VoidCallback? onPointSelected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colorScheme = Theme.of(context).colorScheme;
    final indexAsync = ref.watch(notebookIndexProvider);
    final filter = ref.watch(notebookPointFilterProvider);
    final sort = ref.watch(notebookPointSortProvider);
    final selectedSubject = ref.watch(selectedSubjectFilterProvider);
    final selectedPointId = ref.watch(selectedNotebookPointProvider);

    return Container(
      color: colorScheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '知识点',
                    style: TextStyle(
                      fontSize: AppFontSizes.secondary,
                      fontWeight: FontWeight.w700,
                      color: colorScheme.onSurface,
                    ),
                  ),
                ),
                TextButton.icon(
                  key: const Key('notebook-knowledge-reference-button'),
                  onPressed: () => _openReference(
                    context,
                    ref,
                    indexAsync.valueOrNull,
                    selectedSubject,
                  ),
                  icon: const Icon(Icons.menu_book_outlined, size: 18),
                  label: const Text('全部知识点'),
                ),
              ],
            ),
          ),
          const Divider(height: 1),
          indexAsync.when(
            loading: () => const Expanded(
              child: Center(child: CircularProgressIndicator()),
            ),
            error: (e, _) => Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Text('知识点加载失败：$e'),
                ),
              ),
            ),
            data: (index) {
              if (index.isEmpty) {
                return Expanded(
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(
                        '暂无已关联知识点的错题。\n请先给错题补充分类或手动关联知识点。',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppFontSizes.caption,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                );
              }
              // 学科标签只展示实际存在错题的学科。
              final tabSubjects = index.subjects;
              final effectiveSubject = selectedSubject;
              final points = index.sortedFor(
                filter,
                subject: effectiveSubject,
                sort: sort,
              );
              return Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    if (index.warning != null)
                      Container(
                        key: const Key('notebook-knowledge-warning'),
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        color: colorScheme.surfaceContainerHighest,
                        child: Text(
                          index.warning!,
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    // 学科 tabs：只来自已有错题的学科。
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
                      child: Row(
                        children: <Widget>[
                          _SubjectTab(
                            key: const Key('notebook-subject-tab-all'),
                            label: '全部',
                            selected: effectiveSubject == null,
                            onTap: () {
                              ref
                                  .read(selectedSubjectFilterProvider.notifier)
                                  .state = null;
                              ref
                                  .read(selectedNotebookPointProvider.notifier)
                                  .state = null;
                              ref
                                  .read(selectedKnowledgePointFilterProvider
                                      .notifier)
                                  .state = null;
                            },
                          ),
                          for (final subject in tabSubjects)
                            _SubjectTab(
                              key: ValueKey<String>(
                                'notebook-subject-tab-${subject.name}',
                              ),
                              label: subject.label,
                              selected: effectiveSubject == subject,
                              onTap: () {
                                ref
                                    .read(selectedSubjectFilterProvider.notifier)
                                    .state = effectiveSubject == subject
                                        ? null
                                        : subject;
                                ref
                                    .read(selectedNotebookPointProvider.notifier)
                                    .state = null;
                                ref
                                    .read(selectedKnowledgePointFilterProvider
                                        .notifier)
                                    .state = null;
                              },
                            ),
                        ],
                      ),
                    ),
                    // 掌握度筛选：默认未掌握。
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _FilterButton(
                              key: const Key('notebook-point-filter-unmastered'),
                              label:
                                  '未掌握 ${index.unmasteredCount(subject: effectiveSubject)}',
                              selected: filter == NotebookPointFilter.unmastered,
                              onTap: () => ref
                                  .read(notebookPointFilterProvider.notifier)
                                  .state = NotebookPointFilter.unmastered,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _FilterButton(
                              key: const Key('notebook-point-filter-mastered'),
                              label:
                                  '已掌握 ${index.masteredCount(subject: effectiveSubject)}',
                              selected: filter == NotebookPointFilter.mastered,
                              onTap: () => ref
                                  .read(notebookPointFilterProvider.notifier)
                                  .state = NotebookPointFilter.mastered,
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: _FilterButton(
                              key: const Key('notebook-point-filter-all'),
                              label:
                                  '全部 ${index.allCount(subject: effectiveSubject)}',
                              selected: filter == NotebookPointFilter.all,
                              onTap: () => ref
                                  .read(notebookPointFilterProvider.notifier)
                                  .state = NotebookPointFilter.all,
                            ),
                          ),
                        ],
                      ),
                    ),
                    // 排序切换：最该复习 / 按章节。
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
                      child: Row(
                        children: <Widget>[
                          Expanded(
                            child: _SortChip(
                              key: const Key('notebook-point-sort-priority'),
                              label: '最该复习',
                              selected: sort == NotebookPointSort.priority,
                              icon: Icons.local_fire_department_outlined,
                              onTap: () => ref
                                  .read(notebookPointSortProvider.notifier)
                                  .state = NotebookPointSort.priority,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: _SortChip(
                              key: const Key('notebook-point-sort-chapter'),
                              label: '按章节',
                              selected: sort == NotebookPointSort.chapter,
                              icon: Icons.account_tree_outlined,
                              onTap: () => ref
                                  .read(notebookPointSortProvider.notifier)
                                  .state = NotebookPointSort.chapter,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Expanded(
                      child: points.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    Text(
                                      filter == NotebookPointFilter.unmastered
                                          ? '暂无未掌握知识点'
                                          : filter == NotebookPointFilter.mastered
                                              ? '暂无已掌握知识点'
                                              : '暂无知识点',
                                      style: TextStyle(
                                        fontSize: AppFontSizes.secondary,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                    if (filter != NotebookPointFilter.all) ...<Widget>[
                                      const SizedBox(height: 8),
                                      TextButton(
                                        onPressed: () => ref
                                            .read(
                                              notebookPointFilterProvider
                                                  .notifier,
                                            )
                                            .state = NotebookPointFilter.all,
                                        child: const Text('查看全部'),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              itemCount: points.length,
                              itemBuilder: (context, index0) {
                                final point = points[index0];
                                return _PointTile(
                                  point: point,
                                  selected: selectedPointId == point.id,
                                  onTap: () {
                                    final notifier = ref.read(
                                      selectedNotebookPointProvider.notifier,
                                    );
                                    notifier.state =
                                        selectedPointId == point.id
                                            ? null
                                            : point.id;
                                    if (selectedPointId != point.id) {
                                      ref
                                          .read(
                                            selectedSubjectFilterProvider
                                                .notifier,
                                          )
                                          .state = point.subject;
                                      ref
                                          .read(
                                            selectedKnowledgePointFilterProvider
                                                .notifier,
                                          )
                                          .state = null;
                                    }
                                    onPointSelected?.call();
                                  },
                                  onPrerequisiteTap: (prereq) {
                                    final target = index.point(prereq.id);
                                    if (target != null) {
                                      ref
                                          .read(
                                            selectedNotebookPointProvider
                                                .notifier,
                                          )
                                          .state = target.id;
                                      ref
                                          .read(
                                            selectedSubjectFilterProvider
                                                .notifier,
                                          )
                                          .state = target.subject;
                                      ref
                                          .read(
                                            selectedKnowledgePointFilterProvider
                                                .notifier,
                                          )
                                          .state = null;
                                      onPointSelected?.call();
                                    } else {
                                      _openReference(
                                        context,
                                        ref,
                                        null,
                                        null,
                                        subjectIdOverride: prereq.subjectId,
                                      );
                                    }
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Future<void> _openReference(
    BuildContext context,
    WidgetRef ref,
    NotebookKnowledgeIndex? index,
    Subject? subject, {
    String? subjectIdOverride,
  }) async {
    final repo = ref.read(taxonomyRepositoryProvider);
    final subjects = await repo.listSubjects();
    if (!context.mounted) return;
    String? targetId = subjectIdOverride;
    if (targetId == null && subject != null) {
      targetId = taxonomySubjectIdFor(subject) ?? subject.name;
      // 有错题学科优先用索引里记录的真实 subjectId（自定义学科/年级映射更可靠）。
      NotebookSubjectGroup? group;
      for (final candidate in index?.groups ?? const <NotebookSubjectGroup>[]) {
        if (candidate.subject == subject) {
          group = candidate;
          break;
        }
      }
      if (group != null) {
        final withId = group.points.where((p) => p.subjectId.isNotEmpty);
        if (withId.isNotEmpty) targetId = withId.first.subjectId;
      }
    }
    SubjectView? target;
    if (targetId != null) {
      for (final s in subjects) {
        if (s.id == targetId) {
          target = s;
          break;
        }
      }
    }
    if (target == null) {
      if (subjects.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('还没有可参考的知识点体系')),
        );
        return;
      }
      target = await showModalBottomSheet<SubjectView>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  '选择要查看的学科知识点',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
              ),
              const Divider(height: 1),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: <Widget>[
                    for (final s in subjects)
                      ListTile(
                        key: ValueKey<String>('reference-subject-${s.id}'),
                        title: Text(s.name),
                        onTap: () => Navigator.pop(ctx, s),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (target == null || !context.mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SubjectKnowledgeMapScreen(subject: target!),
      ),
    );
  }
}

class _SubjectTab extends StatelessWidget {
  const _SubjectTab({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(right: 6),
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(0, 34),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          backgroundColor:
              selected ? colorScheme.primary : colorScheme.surface,
          foregroundColor:
              selected ? colorScheme.onPrimary : colorScheme.onSurface,
          side: BorderSide(
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
            width: 1.5,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(8)),
          ),
          textStyle: TextStyle(
            fontSize: AppFontSizes.caption,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        child: Text(label),
      ),
    );
  }
}

class _FilterButton extends StatelessWidget {
  const _FilterButton({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: 36,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          padding: EdgeInsets.zero,
          backgroundColor: selected
              ? colorScheme.primary
              : colorScheme.surface,
          foregroundColor:
              selected ? colorScheme.onPrimary : colorScheme.onSurface,
          side: BorderSide(
            color: selected ? colorScheme.primary : colorScheme.outlineVariant,
            width: 1.5,
          ),
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(6)),
          ),
          textStyle: TextStyle(
            fontSize: AppFontSizes.caption,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          ),
        ),
        child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }
}

class _SortChip extends StatelessWidget {
  const _SortChip({
    super.key,
    required this.label,
    required this.selected,
    required this.icon,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return TextButton.icon(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 32),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        foregroundColor:
            selected ? colorScheme.primary : colorScheme.onSurfaceVariant,
        textStyle: TextStyle(
          fontSize: AppFontSizes.caption,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
        ),
      ),
      icon: Icon(icon, size: 16),
      label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
    );
  }
}

class _PointTile extends StatelessWidget {
  const _PointTile({
    required this.point,
    required this.selected,
    required this.onTap,
    required this.onPrerequisiteTap,
  });

  final NotebookPointSummary point;
  final bool selected;
  final VoidCallback onTap;
  final void Function(NotebookPrerequisite) onPrerequisiteTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final masteryText = point.questionCount == 0
        ? '暂无错题'
        : '错题 ${point.questionCount} 道';
    final scoreText = point.isPending
        ? '待补分类'
        : !point.hasEvidence
            ? '暂无作答证据'
            : '${point.band.label} · 掌握度 ${(point.masteryScore! * 100).round()}% · 证据 ${point.evidenceCount} 次';
    final date = point.lastWrongAt;
    final dateText = date == null
        ? ''
        : '最近错题 ${date.month}月${date.day}日';
    return Material(
      color: selected
          ? colorScheme.primary.withValues(alpha: 0.10)
          : colorScheme.surface,
      child: InkWell(
        key: ValueKey<String>(
          point.isPending ? 'notebook-point-pending' : 'notebook-point-${point.id}',
        ),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          decoration: BoxDecoration(
            border: Border(
              left: BorderSide(
                width: 4,
                color: selected
                    ? colorScheme.primary
                    : Colors.transparent,
              ),
              bottom: BorderSide(
                color: colorScheme.outlineVariant.withValues(alpha: 0.6),
                width: 0.5,
              ),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      point.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: AppFontSizes.secondary,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w600,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (point.pinned)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        border: Border.all(color: colorScheme.outline),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        point.demotedFromMastered ? '掌握回落' : '最近答错',
                        style: TextStyle(
                          fontSize: AppFontSizes.caption,
                          color: colorScheme.onSurface,
                        ),
                      ),
                    ),
                  if (point.due) ...<Widget>[
                    const SizedBox(width: 4),
                    Icon(Icons.schedule, size: 16, color: colorScheme.primary),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                point.isPending
                    ? masteryText
                    : '$masteryText · $scoreText',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              if (dateText.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  dateText,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (point.cause.isNotEmpty) ...<Widget>[
                const SizedBox(height: 2),
                Text(
                  point.cause,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (point.unmasteredPrerequisites.isNotEmpty) ...<Widget>[
                const SizedBox(height: 4),
                Wrap(
                  spacing: 4,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    Text(
                      '先修未掌握：',
                      style: TextStyle(
                        fontSize: AppFontSizes.caption,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    for (final prereq in point.unmasteredPrerequisites)
                      InkWell(
                        key: ValueKey<String>(
                          'notebook-prerequisite-${prereq.id}',
                        ),
                        onTap: () => onPrerequisiteTap(prereq),
                        child: Text(
                          prereq.name,
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            fontWeight: FontWeight.w600,
                            color: colorScheme.primary,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
