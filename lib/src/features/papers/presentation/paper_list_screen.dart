import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';

import 'paper_blueprint_screen.dart';
import 'paper_preview_screen.dart';

/// 7.12：试卷列表与新建入口。
///
/// 墨水屏友好：白底卡片 + 深色描边，不使用阴影与动画，状态用文字明确表达。
/// T15：按生命周期分段（草稿 / 待做 / 已完成归档），已完成默认折叠；
/// 支持标题搜索、科目筛选与删除（连同作答记录，掌握度不回滚并明示）。
class PaperListScreen extends ConsumerStatefulWidget {
  const PaperListScreen({super.key});

  @override
  ConsumerState<PaperListScreen> createState() => _PaperListScreenState();
}

class _PaperListScreenState extends ConsumerState<PaperListScreen> {
  Future<List<PaperSummary>>? _future;
  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  String? _subjectId;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<List<PaperSummary>> _load() {
    return ref.read(paperRepositoryProvider).listSummaries(
          subjectId: _subjectId,
          query: _query,
        );
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _openBlueprint() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PaperBlueprintScreen()),
    );
    _reload();
  }

  Future<void> _deletePaper(PaperSummary summary) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: const Text('删除试卷？'),
        content: Text(
          '「${summary.paper.title}」及其作答记录将一并删除。\n'
          '已写入的掌握度不会回滚，仅保留历史掌握度结果。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('paper-delete-confirm'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(paperRepositoryProvider)
          .deletePaperWithAttempts(summary.paper.id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('试卷已删除；已写入的掌握度不回滚。')),
      );
      _reload();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('删除试卷失败：$error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final subjects = ref.watch(subjectsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('试卷'),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: FilledButton(
              key: const Key('paper-create-button'),
              onPressed: _openBlueprint,
              child: const Text('新建试卷'),
            ),
          ),
        ],
      ),
      body: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.sm,
              AppSpacing.md,
              AppSpacing.xs,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  maxWidth: AppLayoutTokens.maxLandscapeWidth,
                ),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: TextField(
                        key: const Key('paper-search-field'),
                        controller: _searchController,
                        decoration: const InputDecoration(
                          labelText: '搜索试卷标题',
                          prefixIcon: Icon(Icons.search),
                        ),
                        onChanged: (value) {
                          _query = value;
                          _reload();
                        },
                      ),
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    subjects.when(
                      loading: () => const Text('科目…'),
                      error: (error, _) => Text('科目加载失败：$error'),
                      data: (list) => DropdownButton<String?>(
                        key: const Key('paper-subject-filter'),
                        value: _subjectId,
                        items: <DropdownMenuItem<String?>>[
                          const DropdownMenuItem<String?>(
                            value: null,
                            child: Text('全部科目'),
                          ),
                          for (final subject in list)
                            DropdownMenuItem<String?>(
                              value: subject.id,
                              child: Text(subject.name),
                            ),
                        ],
                        onChanged: (value) {
                          _subjectId = value;
                          _reload();
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Expanded(
            child: FutureBuilder<List<PaperSummary>>(
              future: _future,
              builder: (BuildContext context,
                  AsyncSnapshot<List<PaperSummary>> snapshot) {
                if (snapshot.connectionState != ConnectionState.done) {
                  return const Center(child: Text('加载中…'));
                }
                if (snapshot.hasError) {
                  return Center(child: Text('加载失败：${snapshot.error}'));
                }
                final all = snapshot.data ?? const <PaperSummary>[];
                if (all.isEmpty) {
                  return _EmptyState(
                    filtered: _query.trim().isNotEmpty || _subjectId != null,
                    onCreate: _openBlueprint,
                  );
                }
                final drafts =
                    all.where((s) => s.isDraft).toList(growable: false);
                final pending =
                    all.where((s) => s.isPending).toList(growable: false);
                final completed =
                    all.where((s) => s.isCompleted).toList(growable: false);
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      maxWidth: AppLayoutTokens.maxLandscapeWidth,
                    ),
                    child: ListView(
                      padding: const EdgeInsets.all(AppSpacing.md),
                      children: <Widget>[
                        if (drafts.isNotEmpty) ...<Widget>[
                          _SectionHeader(
                            title: '草稿',
                            count: drafts.length,
                            key: const Key('paper-drafts-header'),
                          ),
                          for (final summary in drafts)
                            Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.sm),
                              child: _PaperCard(
                                key: ValueKey<String>(
                                    'paper-card-${summary.paper.id}'),
                                summary: summary,
                                onDelete: () => _deletePaper(summary),
                                onChanged: _reload,
                              ),
                            ),
                        ],
                        if (pending.isNotEmpty) ...<Widget>[
                          _SectionHeader(
                            title: '待做',
                            count: pending.length,
                            key: const Key('paper-pending-header'),
                          ),
                          for (final summary in pending)
                            Padding(
                              padding:
                                  const EdgeInsets.only(bottom: AppSpacing.sm),
                              child: _PaperCard(
                                key: ValueKey<String>(
                                    'paper-card-${summary.paper.id}'),
                                summary: summary,
                                onDelete: () => _deletePaper(summary),
                                onChanged: _reload,
                              ),
                            ),
                        ],
                        if (drafts.isEmpty && pending.isEmpty) ...<Widget>[
                          const Padding(
                            padding:
                                EdgeInsets.symmetric(vertical: AppSpacing.md),
                            child: Text(
                              '暂无草稿或待做试卷。',
                              style: TextStyle(
                                fontSize: AppFontSizes.secondary,
                                color: AppColors.inkSecondary,
                              ),
                            ),
                          ),
                        ],
                        if (completed.isNotEmpty)
                          Card(
                            key: const Key('paper-archived-section'),
                            elevation: 0,
                            color: AppColors.paper,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(AppRadii.lg),
                              side: const BorderSide(
                                color: AppColors.border,
                                width: AppBorderWidths.thin,
                              ),
                            ),
                            child: ExpansionTile(
                              key: const Key('paper-archived-tile'),
                              initiallyExpanded: false,
                              title: Text('已完成归档（${completed.length}）'),
                              childrenPadding: const EdgeInsets.fromLTRB(
                                AppSpacing.sm,
                                0,
                                AppSpacing.sm,
                                AppSpacing.sm,
                              ),
                              children: <Widget>[
                                for (final summary in completed)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                        bottom: AppSpacing.sm),
                                    child: _PaperCard(
                                      key: ValueKey<String>(
                                          'paper-card-${summary.paper.id}'),
                                      summary: summary,
                                      onDelete: () => _deletePaper(summary),
                                      onChanged: _reload,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.filtered, required this.onCreate});

  final bool filtered;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.xl),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Text(
              filtered ? '没有匹配的试卷' : '还没有试卷',
              style: const TextStyle(
                fontSize: AppFontSizes.sectionTitle,
                fontWeight: FontWeight.w700,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: AppSpacing.sm),
            Text(
              filtered ? '请调整搜索关键字或科目筛选。' : '按知识点或薄弱点组卷，支持 A/B 平行卷与本地种子题。',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: AppFontSizes.secondary,
                color: AppColors.inkSecondary,
              ),
            ),
            if (!filtered) ...<Widget>[
              const SizedBox(height: AppSpacing.lg),
              FilledButton(
                onPressed: onCreate,
                child: const Text('新建试卷'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({super.key, required this.title, required this.count});

  final String title;
  final int count;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacing.xs),
      child: Text(
        '$title（$count）',
        style: const TextStyle(
          fontSize: AppFontSizes.label,
          fontWeight: FontWeight.w700,
          color: AppColors.inkSecondary,
        ),
      ),
    );
  }
}

class _PaperCard extends StatelessWidget {
  const _PaperCard({
    super.key,
    required this.summary,
    required this.onDelete,
    required this.onChanged,
  });

  final PaperSummary summary;
  final VoidCallback onDelete;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final paper = summary.paper;
    final completed = summary.isCompleted;
    final statusLabel = completed ? '已完成' : (summary.isDraft ? '草稿' : '待做');
    final statusColor = completed
        ? AppColors.success
        : (summary.isDraft ? AppColors.warning : AppColors.ink);
    final latest = summary.latestSubmittedAttempt;
    final meta = <String>[
      if (summary.subjectName.isNotEmpty) summary.subjectName,
      '${summary.questionCount} 题',
      if (latest != null && paper.totalScore != null && paper.totalScore! > 0)
        '得分 ${latest.totalScore ?? 0}/${paper.totalScore!.toStringAsFixed(0)}'
      else if (latest != null)
        '得分 ${latest.totalScore ?? 0}',
      _dateLabel(completed
          ? (latest?.submittedAt ?? paper.createdAt)
          : paper.createdAt),
    ];
    return Card(
      elevation: 0,
      color: AppColors.paper,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: const BorderSide(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    paper.title,
                    style: const TextStyle(
                      fontSize: AppFontSizes.body,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                _StatusChip(label: statusLabel, color: statusColor),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              meta.join(' · '),
              style: const TextStyle(
                fontSize: AppFontSizes.label,
                color: AppColors.inkSecondary,
              ),
            ),
            if (paper.note.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpacing.xs),
              Text(
                paper.note,
                style: const TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: AppColors.warning,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => PaperPreviewScreen(paperId: paper.id),
                      ),
                    );
                    onChanged();
                  },
                  child: const Text('预览'),
                ),
                if (!completed)
                  FilledButton(
                    onPressed: () async {
                      await Navigator.of(context).push<void>(
                        MaterialPageRoute<void>(
                          builder: (_) => PaperPreviewScreen(
                            paperId: paper.id,
                            autoStart: true,
                          ),
                        ),
                      );
                      onChanged();
                    },
                    child: const Text('做卷'),
                  ),
                TextButton(
                  key: ValueKey<String>('paper-delete-${paper.id}'),
                  onPressed: onDelete,
                  child: const Text('删除'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _dateLabel(DateTime date) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: color, width: AppBorderWidths.thin),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppFontSizes.caption,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
