import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/capture_entry_sheet.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/notebook_knowledge_pane.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/shared/widgets/math_content_view.dart';
import '../../../app/theme/design_tokens.dart';

class NotebookScreen extends ConsumerStatefulWidget {
  const NotebookScreen({super.key});

  @override
  ConsumerState<NotebookScreen> createState() => _NotebookScreenState();
}

class _NotebookScreenState extends ConsumerState<NotebookScreen> {
  final _searchController = TextEditingController();
  bool _selectionMode = false;
  final Set<String> _selectedIds = <String>{};

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _enterSelection(String id) {
    setState(() {
      _selectionMode = true;
      _selectedIds.add(id);
    });
  }

  void _toggleSelection(String id) {
    setState(() {
      if (!_selectedIds.remove(id)) _selectedIds.add(id);
      if (_selectedIds.isEmpty) _selectionMode = false;
    });
  }

  void _exitSelection() {
    if (!_selectionMode && _selectedIds.isEmpty) return;
    setState(() {
      _selectionMode = false;
      _selectedIds.clear();
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _batchChangeSubject() async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;
    final subject = await showModalBottomSheet<Subject>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                '批量修改科目（${ids.length} 题）',
                style: const TextStyle(
                  fontSize: AppFontSizes.secondary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: Subject.selectableValues
                    .map(
                      (s) => ListTile(
                        key: Key('batch-subject-${s.name}'),
                        leading: Icon(s.icon, color: s.color),
                        title: Text(s.label),
                        dense: true,
                        onTap: () => Navigator.pop(ctx, s),
                      ),
                    )
                    .toList(),
              ),
            ),
          ],
        ),
      ),
    );
    if (subject == null) return;
    try {
      await ref
          .read(questionBatchServiceProvider)
          .changeSubject(ids, subject: subject);
      _toast('已把 ${ids.length} 道题改为「${subject.label}」');
      _exitSelection();
      invalidateQuestionList(ref);
    } catch (e) {
      _toast('批量改科目失败：$e');
    }
  }

  Future<void> _batchAddTags() async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;
    final controller = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('批量添加标签（${ids.length} 题）'),
        content: TextField(
          key: const Key('batch-tag-field'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: '标签（多个用逗号分隔）',
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('batch-tag-confirm-button'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    final raw = controller.text;
    controller.dispose();
    if (confirmed != true) return;
    final tags = raw
        .split(RegExp(r'[,，、\s]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (tags.isEmpty) {
      _toast('请输入至少一个标签');
      return;
    }
    try {
      await ref.read(questionBatchServiceProvider).addTags(ids, tags);
      _toast('已为 ${ids.length} 道题添加标签');
      _exitSelection();
      invalidateQuestionList(ref);
    } catch (e) {
      _toast('批量加标签失败：$e');
    }
  }

  Future<void> _batchLinkKnowledgePoint() async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;
    final questions = ref.read(filteredQuestionListProvider).valueOrNull ?? [];
    String? subjectId;
    for (final q in questions) {
      if (ids.contains(q.id) && (q.subjectId ?? '').isNotEmpty) {
        subjectId = q.subjectId;
        break;
      }
    }
    if (subjectId == null || subjectId.isEmpty) {
      _toast('请先为所选题目确认科目，再关联知识点');
      return;
    }
    final points = await ref
        .read(taxonomyRepositoryProvider)
        .listPoints(subjectId: subjectId);
    if (!mounted) return;
    final point = await showModalBottomSheet<KnowledgePointRow>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '批量关联知识点（${ids.length} 题）',
                  style: const TextStyle(
                    fontSize: AppFontSizes.secondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Divider(height: 1),
              if (points.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('该科目暂无知识点'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: points.length,
                    itemBuilder: (_, index) {
                      final p = points[index];
                      return ListTile(
                        key: Key('batch-point-${p.id}'),
                        dense: true,
                        title: Text(
                          p.name,
                          style: const TextStyle(
                            fontSize: AppFontSizes.secondary,
                          ),
                        ),
                        subtitle: Text(
                          '${p.grade}年级 · ${p.semester}'
                          '${p.domain.isEmpty ? '' : ' · ${p.domain}'}',
                          style: const TextStyle(
                            fontSize: AppFontSizes.label,
                          ),
                        ),
                        onTap: () => Navigator.pop(ctx, p),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (point == null) return;
    try {
      await ref
          .read(questionBatchServiceProvider)
          .linkKnowledgePoint(ids, point.id);
      _toast('已为 ${ids.length} 道题关联「${point.name}」');
      _exitSelection();
      invalidateQuestionList(ref);
    } catch (e) {
      _toast('批量关联知识点失败：$e');
    }
  }

  Future<void> _batchDelete() async {
    final ids = _selectedIds.toList();
    if (ids.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认批量删除'),
        content: Text('将删除所选的 ${ids.length} 道错题，删除后无法恢复。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            key: const Key('confirm-batch-delete-button'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(questionBatchServiceProvider).deleteAll(ids);
      _toast('已删除 ${ids.length} 道错题');
      _exitSelection();
      invalidateQuestionList(ref);
    } catch (e) {
      invalidateQuestionList(ref);
      _exitSelection();
      _toast('批量删除失败：$e');
    }
  }

  void _confirmDelete(BuildContext context, WidgetRef ref, dynamic question) {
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
              try {
                await ref.read(questionRepositoryProvider).delete(question.id);
                invalidateQuestionList(ref);
                if (ctx.mounted) Navigator.pop(ctx);
              } catch (e) {
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('删除失败：$e');
                invalidateQuestionList(ref);
              }
            },
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<String>(searchQueryProvider, (previous, next) {
      if (_searchController.text != next) {
        _searchController.value = TextEditingValue(
          text: next,
          selection: TextSelection.collapsed(offset: next.length),
        );
      }
    });
    final colorScheme = Theme.of(context).colorScheme;
    final narrow = MediaQuery.sizeOf(context).width < 840;
    final questionsAsync = ref.watch(notebookVisibleQuestionsProvider);
    final showArchived = ref.watch(showArchivedQuestionsProvider);
    final selectedSubject = ref.watch(selectedSubjectFilterProvider);
    final selectedMastery = ref.watch(selectedMasteryFilterProvider);
    final selectedCreatedToday = ref.watch(selectedCreatedTodayFilterProvider);
    final selectedKnowledgePoint =
        ref.watch(selectedKnowledgePointFilterProvider);
    final selectedPointId = ref.watch(selectedNotebookPointProvider);
    final knowledgeIndex = ref.watch(notebookIndexProvider).valueOrNull;
    final selectedPointName = selectedPointId == null
        ? null
        : selectedPointId == NotebookKnowledgeIndex.pendingId
            ? '待整理/通用兜底'
            : knowledgeIndex?.point(selectedPointId)?.name ?? '已选知识点';

    return Scaffold(
      drawer: narrow
          ? Drawer(
              child: SafeArea(
                child: NotebookKnowledgePane(
                  inDrawer: true,
                  onPointSelected: () => Navigator.of(context).maybePop(),
                ),
              ),
            )
          : null,
      appBar: AppBar(
        leading: _selectionMode
            ? IconButton(
                key: const Key('exit-selection-button'),
                icon: const Icon(CupertinoIcons.xmark),
                tooltip: '退出多选',
                onPressed: _exitSelection,
              )
            : narrow
                ? Builder(
                    builder: (ctx) => IconButton(
                      key: const Key('notebook-open-knowledge-button'),
                      icon: const Icon(CupertinoIcons.sidebar_left),
                      tooltip: '知识点',
                      onPressed: () => Scaffold.of(ctx).openDrawer(),
                    ),
                  )
                : null,
        title: Text(_selectionMode ? '已选 ${_selectedIds.length} 项' : '错题本'),
        actions: [
          if (_selectionMode)
            TextButton(
              key: const Key('select-all-questions-button'),
              onPressed: () {
                final all = questionsAsync.valueOrNull ?? <QuestionRecord>[];
                setState(() {
                  if (_selectedIds.length == all.length &&
                      all.every((q) => _selectedIds.contains(q.id))) {
                    _selectedIds.clear();
                    _selectionMode = false;
                  } else {
                    _selectedIds
                      ..clear()
                      ..addAll(all.map((q) => q.id));
                  }
                });
              },
              child: Text(
                _selectionMode &&
                        _selectedIds.length ==
                            (questionsAsync.valueOrNull?.length ?? 0) &&
                        _selectedIds.isNotEmpty
                    ? '取消全选'
                    : '全选',
              ),
            ),
          if (!_selectionMode)
            IconButton(
              key: const Key('notebook-show-archived-toggle'),
              icon: Icon(
                showArchived ? Icons.archive : Icons.archive_outlined,
              ),
              tooltip: showArchived ? '隐藏旧学段归档' : '包含旧学段归档',
              onPressed: () {
                ref.read(showArchivedQuestionsProvider.notifier).state =
                    !showArchived;
              },
            ),
          if (!_selectionMode)
            IconButton(
              icon: const Icon(CupertinoIcons.camera),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => const CaptureEntrySheet(),
              ),
              tooltip: '添加错题',
            ),
        ],
      ),
      bottomNavigationBar: _selectionMode
          ? _BatchActionBar(
              count: _selectedIds.length,
              onChangeSubject: _batchChangeSubject,
              onAddTags: _batchAddTags,
              onLinkKnowledgePoint: _batchLinkKnowledgePoint,
              onDelete: _batchDelete,
            )
          : null,
      body: LayoutBuilder(
        builder: (context, constraints) {
          final content = Column(
            children: <Widget>[
              // Search bar
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 8),
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: '搜索错题',
                    prefixIcon: const Icon(CupertinoIcons.search, size: 20),
                    suffixIcon: _searchController.text.isNotEmpty
                        ? IconButton(
                            icon: const Icon(CupertinoIcons.xmark_circle,
                                size: 18),
                            onPressed: () {
                              _searchController.clear();
                              ref.read(searchQueryProvider.notifier).state = '';
                            },
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                    filled: true,
                    fillColor: colorScheme.surface,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(color: colorScheme.outlineVariant),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                          color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
                  onChanged: (v) {
                    ref.read(searchQueryProvider.notifier).state = v;
                    setState(() {});
                  },
                ),
              ),
              // Filter chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Row(
                  children: <Widget>[
                    _Chip(
                      label: '全部',
                      selected: selectedSubject == null &&
                          selectedMastery == null &&
                          !selectedCreatedToday &&
                          selectedKnowledgePoint == null,
                      onTap: () {
                        ref.read(selectedSubjectFilterProvider.notifier).state =
                            null;
                        ref.read(selectedMasteryFilterProvider.notifier).state =
                            null;
                        ref
                            .read(selectedCreatedTodayFilterProvider.notifier)
                            .state = false;
                        ref
                            .read(selectedKnowledgePointFilterProvider.notifier)
                            .state = null;
                      },
                    ),
                    const SizedBox(width: 8),
                    if (selectedCreatedToday) ...<Widget>[
                      _Chip(
                        label: '今日新增',
                        selected: true,
                        onTap: () {
                          ref
                              .read(selectedCreatedTodayFilterProvider.notifier)
                              .state = false;
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    if (selectedMastery != null) ...<Widget>[
                      _Chip(
                        label: _masteryFilterLabel(selectedMastery),
                        selected: true,
                        onTap: () {
                          ref
                              .read(selectedMasteryFilterProvider.notifier)
                              .state = null;
                        },
                      ),
                      const SizedBox(width: 8),
                    ],
                    ...Subject.selectableValues.map((s) => Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: _Chip(
                            label: s.label,
                            selected: selectedSubject == s,
                            onTap: () {
                              ref
                                  .read(selectedSubjectFilterProvider.notifier)
                                  .state = selectedSubject == s ? null : s;
                            },
                          ),
                        )),
                    // AI 知识点过滤
                    if (selectedKnowledgePoint != null) ...<Widget>[
                      const SizedBox(width: 8),
                      _Chip(
                        label: '📚 $selectedKnowledgePoint',
                        selected: true,
                        onTap: () {
                          ref
                              .read(
                                  selectedKnowledgePointFilterProvider.notifier)
                              .state = null;
                        },
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 8),
              if (selectedPointId != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 4),
                  child: Row(
                    children: <Widget>[
                      Icon(Icons.filter_alt_outlined,
                          size: 18, color: colorScheme.onSurfaceVariant),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '当前知识点：$selectedPointName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      TextButton(
                        key: const Key('notebook-clear-point-filter'),
                        onPressed: () => ref
                            .read(selectedNotebookPointProvider.notifier)
                            .state = null,
                        child: const Text('查看全部题目'),
                      ),
                    ],
                  ),
                ),
              // List
              Expanded(
                child: questionsAsync.when(
                  data: (questions) {
                    if (questions.isEmpty) {
                      if (selectedPointId != null) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: <Widget>[
                                Icon(CupertinoIcons.question,
                                    size: 56,
                                    color: colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.45)),
                                const SizedBox(height: 12),
                                Text(
                                  selectedPointId ==
                                          NotebookKnowledgeIndex.pendingId
                                      ? '待整理错题在当前筛选下为空'
                                      : '该知识点下暂无符合条件的错题',
                                  style: TextStyle(
                                    fontSize: AppFontSizes.secondary,
                                    color: colorScheme.onSurface,
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  selectedPointId ==
                                          NotebookKnowledgeIndex.pendingId
                                      ? '这些错题还没有关联知识点，可通过多选「关联知识点」补充分类。'
                                      : '可以清空搜索/标签等右侧筛选，或选择其他知识点。',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: AppFontSizes.caption,
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }
                      return Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            Icon(CupertinoIcons.question,
                                size: 64,
                                color: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.45)),
                            const SizedBox(height: 16),
                            Text('暂无错题',
                                style: TextStyle(
                                    fontSize: AppFontSizes.secondary,
                                    color: colorScheme.onSurface)),
                            const SizedBox(height: 8),
                            Text('点击 + 拍照添加',
                                style: TextStyle(
                                    fontSize: AppFontSizes.caption,
                                    color: colorScheme.onSurfaceVariant)),
                          ],
                        ),
                      );
                    }
                    return RefreshIndicator(
                      onRefresh: () async {
                        invalidateQuestionList(ref);
                      },
                      child: ListView.builder(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 24, vertical: 4),
                        itemCount: questions.length,
                        itemBuilder: (context, index) {
                          final q = questions[index];
                          return RepaintBoundary(
                            child: _QuestionCard(
                              question: q,
                              knowledgePoints:
                                  knowledgeIndex?.pointsForQuestion(q.id) ??
                                      const <NotebookPointSummary>[],
                              selectionMode: _selectionMode,
                              selected: _selectedIds.contains(q.id),
                              onLongPress: () => _enterSelection(q.id),
                              onTap: () {
                                if (_selectionMode) {
                                  _toggleSelection(q.id);
                                  return;
                                }
                                ref
                                    .read(currentQuestionProvider.notifier)
                                    .state = q;
                                context.go('/notebook/question/${q.id}');
                              },
                              onDelete: () => _confirmDelete(context, ref, q),
                              onKnowledgePointTap: (pointId) {
                                ref.read(searchQueryProvider.notifier).state =
                                    '';
                                ref
                                    .read(
                                        selectedMasteryFilterProvider.notifier)
                                    .state = null;
                                ref
                                    .read(
                                      selectedCreatedTodayFilterProvider
                                          .notifier,
                                    )
                                    .state = false;
                                ref
                                    .read(selectedTagsFilterProvider.notifier)
                                    .state = const <String>[];
                                ref
                                    .read(
                                      selectedKnowledgePointFilterProvider
                                          .notifier,
                                    )
                                    .state = null;
                                ref
                                    .read(
                                        selectedSubjectFilterProvider.notifier)
                                    .state = q.subject;
                                ref
                                    .read(
                                        selectedNotebookPointProvider.notifier)
                                    .state = pointId;
                              },
                            ),
                          );
                        },
                      ),
                    );
                  },
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (e, _) => Center(child: Text('加载失败: $e')),
                ),
              ),
            ],
          );
          if (constraints.maxWidth < 840) {
            // 竖屏：左栏收起进 Drawer，由 AppBar 左侧按钮打开。
            return content;
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              SizedBox(
                width: constraints.maxWidth >= 1200 ? 380 : 340,
                child: const NotebookKnowledgePane(),
              ),
              const VerticalDivider(width: 1, thickness: 1),
              Expanded(child: content),
            ],
          );
        },
      ),
    );
  }
}

String _masteryFilterLabel(MasteryLevel level) {
  return switch (level) {
    MasteryLevel.newQuestion => '新题',
    MasteryLevel.reviewing => '复习中',
    MasteryLevel.mastered => '已掌握',
  };
}

class _Chip extends StatelessWidget {
  const _Chip(
      {required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primary
              : colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: AppFontSizes.caption,
            color:
                selected ? colorScheme.onPrimary : colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

class _QuestionCard extends StatelessWidget {
  const _QuestionCard({
    required this.question,
    required this.knowledgePoints,
    required this.onTap,
    required this.onDelete,
    required this.onKnowledgePointTap,
    this.selectionMode = false,
    this.selected = false,
    this.onLongPress,
  });

  final dynamic question;
  final List<NotebookPointSummary> knowledgePoints;
  final VoidCallback onTap;
  final VoidCallback onDelete;
  final void Function(String pointId) onKnowledgePointTap;
  final bool selectionMode;
  final bool selected;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final eink = isEinkMode(context);
    final masteryColor = _masteryColor(context, question.masteryLevel);
    return Dismissible(
      key: ValueKey(question.id),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) async {
        onDelete();
        return false;
      },
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 20),
        margin: const EdgeInsets.only(bottom: 10),
        decoration: BoxDecoration(
          color:
              isDark ? Colors.red.withValues(alpha: 0.14) : Colors.red.shade50,
          borderRadius: BorderRadius.circular(12),
        ),
        child: const Icon(CupertinoIcons.trash, color: Colors.red),
      ),
      child: Semantics(
        button: true,
        label:
            '错题: ${question.correctedText}，科目: ${question.subject.label}，状态: ${_masteryLabel(question.masteryLevel)}，日期: ${_formatDate(question.createdAt)}，左滑删除',
        child: Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: GestureDetector(
            onTap: onTap,
            onLongPress: onLongPress,
            child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                  width: eink ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: <Widget>[
                  if (selectionMode) ...<Widget>[
                    Icon(
                      selected
                          ? CupertinoIcons.checkmark_circle_fill
                          : CupertinoIcons.circle,
                      size: 22,
                      color: selected
                          ? colorScheme.primary
                          : colorScheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 8),
                  ],
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: eink
                          ? colorScheme.surface
                          : question.subject.color.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(22),
                      border: eink
                          ? Border.all(
                              color: question.subject.color, width: 1.5)
                          : null,
                    ),
                    // 墨水屏：去掉 Hero 与半透明底色，改为白底彩色描边图标。
                    child: Icon(question.subject.icon,
                        size: 20, color: question.subject.color),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        MathContentView(
                          question.correctedText,
                          contentFormat: question.contentFormat,
                          mode: MathContentViewMode.compact,
                          maxLines: 1,
                          style: const TextStyle(
                              fontWeight: FontWeight.w500,
                              fontSize: AppFontSizes.label),
                        ),
                        const SizedBox(height: 4),
                        Row(
                          children: <Widget>[
                            Text(
                              '${question.subject.label} · ${_formatDate(question.createdAt)}',
                              style: TextStyle(
                                  fontSize: AppFontSizes.caption,
                                  color: eink
                                      ? colorScheme.onSurface
                                      : question.subject.color),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: eink
                                    ? colorScheme.surface
                                    : masteryColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4),
                                border: eink
                                    ? Border.all(
                                        color: masteryColor, width: 1.5)
                                    : null,
                              ),
                              child: Text(
                                _masteryLabel(question.masteryLevel),
                                style: TextStyle(
                                    fontSize: AppFontSizes.caption,
                                    color: masteryColor,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                        if (_batchLabel(question) != null) ...<Widget>[
                          const SizedBox(height: 4),
                          Text(
                            _batchLabel(question)!,
                            style: TextStyle(
                                fontSize: AppFontSizes.caption,
                                color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                        // L2：关联知识点名（超长截断）；未关联显示“待整理”灰标。
                        const SizedBox(height: 6),
                        if (knowledgePoints.isEmpty)
                          Container(
                            key: ValueKey<String>(
                              'question-card-pending-${question.id}',
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: colorScheme.outlineVariant,
                              ),
                            ),
                            child: Text(
                              '待整理',
                              style: TextStyle(
                                fontSize: AppFontSizes.caption,
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          )
                        else
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: <Widget>[
                              for (final point in knowledgePoints.take(3))
                                GestureDetector(
                                  key: ValueKey<String>(
                                    'question-card-point-${question.id}-${point.id}',
                                  ),
                                  onTap: () => onKnowledgePointTap(point.id),
                                  child: Container(
                                    constraints: const BoxConstraints(
                                      maxWidth: 180,
                                    ),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: colorScheme.surface,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: colorScheme.outline,
                                        width: eink ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Text(
                                      point.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: AppFontSizes.caption,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                  ),
                                ),
                              if (knowledgePoints.length > 3)
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 2,
                                  ),
                                  child: Text(
                                    '+${knowledgePoints.length - 3}',
                                    style: TextStyle(
                                      fontSize: AppFontSizes.caption,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        if ((question.customTags as List?)?.isNotEmpty ??
                            false) ...<Widget>[
                          const SizedBox(height: 4),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: <Widget>[
                              for (final tag
                                  in (question.customTags as List?) ?? const [])
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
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
                                    tag.toString(),
                                    style: TextStyle(
                                      fontSize: AppFontSizes.caption,
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (!selectionMode)
                    Icon(CupertinoIcons.chevron_right,
                        color: colorScheme.onSurfaceVariant
                            .withValues(alpha: 0.65),
                        size: 22),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _formatDate(DateTime date) {
    final now = DateTime.now();
    final diff = now.difference(date);
    if (diff.inDays == 0) return '今天';
    if (diff.inDays == 1) return '昨天';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${date.month}月${date.day}日';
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

  String _masteryLabel(MasteryLevel level) {
    switch (level) {
      case MasteryLevel.newQuestion:
        return '新增';
      case MasteryLevel.reviewing:
        return '复习中';
      case MasteryLevel.mastered:
        return '已掌握';
    }
  }

  String? _batchLabel(QuestionRecord question) {
    if (question.parentQuestionId == null && question.rootQuestionId == null) {
      return null;
    }
    final order = question.splitOrder;
    return order == null ? '来自同一拍照批次' : '来自同一拍照批次 · 第 $order 题';
  }
}

/// 错题多选底部操作栏（3.6）。
class _BatchActionBar extends StatelessWidget {
  const _BatchActionBar({
    required this.count,
    required this.onChangeSubject,
    required this.onAddTags,
    required this.onLinkKnowledgePoint,
    required this.onDelete,
  });

  final int count;
  final VoidCallback onChangeSubject;
  final VoidCallback onAddTags;
  final VoidCallback onLinkKnowledgePoint;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: Container(
        decoration: BoxDecoration(
          color: colorScheme.surface,
          border: Border(
            top: BorderSide(color: colorScheme.outlineVariant, width: 1),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          children: <Widget>[
            Expanded(
              child: TextButton(
                key: const Key('batch-subject-button'),
                onPressed: count == 0 ? null : onChangeSubject,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.book, size: 20),
                    SizedBox(height: 2),
                    Text('改科目',
                        style: TextStyle(fontSize: AppFontSizes.caption)),
                  ],
                ),
              ),
            ),
            Expanded(
              child: TextButton(
                key: const Key('batch-tags-button'),
                onPressed: count == 0 ? null : onAddTags,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.tag, size: 20),
                    SizedBox(height: 2),
                    Text('加标签',
                        style: TextStyle(fontSize: AppFontSizes.caption)),
                  ],
                ),
              ),
            ),
            Expanded(
              child: TextButton(
                key: const Key('batch-kp-button'),
                onPressed: count == 0 ? null : onLinkKnowledgePoint,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.link, size: 20),
                    SizedBox(height: 2),
                    Text('关联知识点',
                        style: TextStyle(fontSize: AppFontSizes.caption)),
                  ],
                ),
              ),
            ),
            Expanded(
              child: TextButton(
                key: const Key('batch-delete-button'),
                onPressed: count == 0 ? null : onDelete,
                child: const Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Icon(CupertinoIcons.trash, size: 20, color: Colors.red),
                    SizedBox(height: 2),
                    Text('删除',
                        style: TextStyle(
                            fontSize: AppFontSizes.caption, color: Colors.red)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
