import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:convert';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show PaperAttemptRow, PaperItemRow, PaperRow;
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

import 'paper_attempt_screen.dart';
import 'paper_material_card.dart';
import 'paper_result_screen.dart';

class _PreviewData {
  const _PreviewData({
    required this.paper,
    required this.items,
    required this.attempts,
  });

  final PaperRow paper;
  final List<PaperItemRow> items;
  final List<PaperAttemptRow> attempts;
}

/// 7.12：试卷预览 —— 打印式排版展示题目/选项/分值，可切换答案，
/// 并可开始做卷或查看历史作答记录。
class PaperPreviewScreen extends ConsumerStatefulWidget {
  const PaperPreviewScreen(
      {super.key, required this.paperId, this.autoStart = false});

  final String paperId;
  final bool autoStart;

  @override
  ConsumerState<PaperPreviewScreen> createState() => _PaperPreviewScreenState();
}

class _PaperPreviewScreenState extends ConsumerState<PaperPreviewScreen> {
  Future<_PreviewData>? _future;
  bool _showAnswers = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
    if (widget.autoStart) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _startAttempt();
      });
    }
  }

  Future<_PreviewData> _load() async {
    final repo = ref.read(paperRepositoryProvider);
    final paper = await repo.byId(widget.paperId);
    if (paper == null) {
      throw StateError('试卷不存在或已删除');
    }
    final items = await repo.itemsOf(widget.paperId);
    final attempts =
        await ref.read(paperAttemptServiceProvider).attemptsOf(widget.paperId);
    return _PreviewData(paper: paper, items: items, attempts: attempts);
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  void _startAttempt() {
    Navigator.of(context)
        .push<void>(
      MaterialPageRoute<void>(
        builder: (_) => PaperAttemptScreen(paperId: widget.paperId),
      ),
    )
        .then((_) {
      if (mounted) _reload();
    });
  }

  PaperBlueprint? _blueprintOf(PaperRow paper) {
    try {
      final raw = jsonDecode(paper.blueprintJson);
      if (raw is Map<String, dynamic>) {
        return PaperBlueprint.fromJson(raw);
      }
      if (raw is Map) {
        return PaperBlueprint.fromJson(
            raw.map((k, v) => MapEntry(k.toString(), v)));
      }
    } catch (_) {
      // 旧数据或损坏蓝图：由调用方显式提示，不静默忽略。
    }
    return null;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _replaceItem(_PreviewData data, int index) async {
    final blueprint = _blueprintOf(data.paper);
    if (blueprint == null) {
      _showMessage('试卷蓝图缺失，无法按蓝图换题');
      return;
    }
    final current = data.items[index];
    List<PaperCandidate> all;
    try {
      all = await ref
          .read(paperCandidateServiceProvider)
          .loadCandidates(blueprint);
    } catch (error) {
      _showMessage('加载候选题失败：$error');
      return;
    }
    final used = <String>{
      for (var i = 0; i < data.items.length; i++)
        if (i != index)
          '${data.items[i].source}:${QuestionIdentity.forPaperItem(
            questionId: data.items[i].questionId,
            seedQuestionId: data.items[i].seedQuestionId,
            exerciseId: _snapshotExerciseId(data.items[i]),
            knowledgePointId: data.items[i].knowledgePointId,
            prompt: PaperSnapshot.prompt(
              PaperSnapshot.decode(data.items[i].questionSnapshotJson),
            ),
          )}',
    };
    final currentId =
        '${current.source}:${QuestionIdentity.forPaperItem(
          questionId: current.questionId,
          seedQuestionId: current.seedQuestionId,
          exerciseId: _snapshotExerciseId(current),
          knowledgePointId: current.knowledgePointId,
          prompt: PaperSnapshot.prompt(
            PaperSnapshot.decode(current.questionSnapshotJson),
          ),
        )}';
    final candidates = all.where((c) {
      final id = '${c.source}:${c.identity}';
      return id != currentId && !used.contains(id);
    }).toList();
    if (candidates.isEmpty) {
      _showMessage('没有可替换的候选题');
      return;
    }
    final selected = await showDialog<PaperCandidate>(
      context: context,
      builder: (BuildContext dialogContext) => SimpleDialog(
        title: const Text('选择替换题目'),
        children: <Widget>[
          for (var i = 0; i < candidates.length && i < 60; i++)
            SimpleDialogOption(
              key: ValueKey<String>('paper-replace-option-$index-$i'),
              onPressed: () => Navigator.of(dialogContext).pop(candidates[i]),
              child: Text(
                '${PaperSnapshot.sourceLabel(candidates[i].source)} · '
                '${candidates[i].prompt.trim().isEmpty ? '(无题干)' : candidates[i].prompt.trim()}',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(paperRepositoryProvider).replaceItem(
            itemId: current.id,
            candidate: selected,
          );
      if (!mounted) return;
      _showMessage('已换题');
      _reload();
    } catch (error) {
      _showMessage('换题失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _moveItem(_PreviewData data, int index, int delta) async {
    final target = index + delta;
    if (target < 0 || target >= data.items.length) return;
    final ids = data.items.map((item) => item.id).toList();
    final moved = ids.removeAt(index);
    ids.insert(target, moved);
    setState(() => _busy = true);
    try {
      await ref.read(paperRepositoryProvider).reorderItems(
            paperId: data.paper.id,
            orderedItemIds: ids,
          );
      _reload();
    } catch (error) {
      _showMessage('调整顺序失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteItem(_PreviewData data, int index) async {
    final item = data.items[index];
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除这道题？'),
        content: const Text('删除后将从本试卷移除，原题与错题本不受影响。'),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('paper-remove-item-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ref.read(paperRepositoryProvider).removeItem(item.id);
      _showMessage('已从试卷删除该题');
      _reload();
    } catch (error) {
      _showMessage('删除题目失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _editPoints(PaperItemRow item) async {
    final controller = TextEditingController(
      text: item.points == null ? '' : item.points!.toStringAsFixed(0),
    );
    final value = await showDialog<double>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('修改分值'),
        content: TextField(
          key: const Key('paper-points-field'),
          controller: controller,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: '分值'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('paper-points-confirm'),
            onPressed: () {
              final parsed = double.tryParse(controller.text.trim());
              if (parsed == null || parsed <= 0) return;
              Navigator.of(dialogContext).pop(parsed);
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null || !mounted) return;
    try {
      await ref.read(paperRepositoryProvider).updateItemPoints(
            itemId: item.id,
            points: value,
          );
      _showMessage('分值已更新');
      _reload();
    } catch (error) {
      _showMessage('修改分值失败：$error');
    }
  }

  Future<void> _deletePaper(PaperRow paper) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('删除试卷？'),
        content: Text(
          '「${paper.title}」及其作答记录将一并删除。\n'
          '已写入的掌握度不会回滚，仅保留历史掌握度结果。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('paper-preview-delete-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('确认删除'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final messenger = ScaffoldMessenger.of(context);
      final navigator = Navigator.of(context);
      await ref.read(paperRepositoryProvider).deletePaperWithAttempts(paper.id);
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        const SnackBar(content: Text('试卷已删除；已写入的掌握度不回滚。')),
      );
    } catch (error) {
      _showMessage('删除试卷失败：$error');
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _isCompleted(_PreviewData data) => data.attempts.any(
        (attempt) =>
            attempt.status == 'submitted' && attempt.submittedAt != null,
      );

  String? _snapshotExerciseId(PaperItemRow item) {
    final value = PaperSnapshot.decode(item.questionSnapshotJson)['exerciseId'];
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<void> _regenerate(PaperRow paper, List<PaperItemRow> items) async {
    final blueprint = _blueprintOf(paper);
    if (blueprint == null) {
      _showMessage('试卷蓝图缺失，无法再组一份');
      return;
    }
    setState(() => _busy = true);
    try {
      final next = PaperBlueprint(
        title: blueprint.title.endsWith('（再组）')
            ? blueprint.title
            : '${blueprint.title}（再组）',
        subjectId: blueprint.subjectId,
        grade: blueprint.grade,
        semester: blueprint.semester,
        knowledgePointIds: blueprint.knowledgePointIds,
        totalQuestions: blueprint.totalQuestions,
        totalScore: blueprint.totalScore,
        durationMin: blueprint.durationMin,
        difficultyRatios: blueprint.difficultyRatios,
        sourceRatios: blueprint.sourceRatios,
        maxPerKnowledgePoint: blueprint.maxPerKnowledgePoint,
        scopeMode: blueprint.scopeMode,
        includePending: blueprint.includePending,
        randomSeed: DateTime.now().millisecondsSinceEpoch,
        originalMinRatio: blueprint.originalMinRatio,
        questionTypeRatios: blueprint.questionTypeRatios,
      );
      final result = await ref.read(paperGenerationServiceProvider).generate(
        blueprint: next,
        variantFiller: ref.read(paperVariantFillerProvider),
        excludedIdentities: <String>{
          for (final item in items)
            QuestionIdentity.forPaperItem(
              questionId: item.questionId,
              seedQuestionId: item.seedQuestionId,
              exerciseId: _snapshotExerciseId(item),
              knowledgePointId: item.knowledgePointId,
              prompt: PaperSnapshot.prompt(
                PaperSnapshot.decode(item.questionSnapshotJson),
              ),
            ),
        },
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute<void>(
          builder: (_) => PaperPreviewScreen(paperId: result.paper.id),
        ),
      );
    } catch (error) {
      _showMessage('按蓝图再组失败：$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 7.15：材料题按材料聚合展示原文，小问紧随其后。
  List<Widget> _itemWidgets(_PreviewData data) {
    final widgets = <Widget>[];
    final shownMaterials = <String>{};
    final locked = _isCompleted(data);
    for (var i = 0; i < data.items.length; i++) {
      final item = data.items[i];
      final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
      final materialId =
          item.source == 'original' ? PaperSnapshot.materialId(snapshot) : '';
      if (materialId.isNotEmpty && shownMaterials.add(materialId)) {
        final count = data.items.where((other) {
          if (other.source != 'original') return false;
          return PaperSnapshot.materialId(
                  PaperSnapshot.decode(other.questionSnapshotJson)) ==
              materialId;
        }).length;
        widgets.add(PaperMaterialCard(snapshot: snapshot, count: count));
      }
      widgets.add(_PreviewItemCard(
        index: i + 1,
        item: item,
        showAnswer: _showAnswers,
        busy: _busy,
        locked: locked,
        canMoveUp: i > 0,
        canMoveDown: i < data.items.length - 1,
        onReplace: () => _replaceItem(data, i),
        onMoveUp: () => _moveItem(data, i, -1),
        onMoveDown: () => _moveItem(data, i, 1),
        onDelete: () => _deleteItem(data, i),
        onEditPoints: () => _editPoints(item),
      ));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('试卷预览'),
        actions: <Widget>[
          TextButton(
            key: const Key('paper-toggle-answers-button'),
            onPressed: () => setState(() => _showAnswers = !_showAnswers),
            child: Text(_showAnswers ? '隐藏答案' : '显示答案'),
          ),
          IconButton(
            key: const Key('paper-preview-delete-button'),
            tooltip: '删除试卷',
            onPressed: _future == null
                ? null
                : () async {
                    final data = await _future;
                    if (data != null && mounted) await _deletePaper(data.paper);
                  },
            icon: const Icon(Icons.delete_outline),
          ),
        ],
      ),
      body: FutureBuilder<_PreviewData>(
        future: _future,
        builder: (BuildContext context, AsyncSnapshot<_PreviewData> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: Text('加载中…'));
          }
          if (snapshot.hasError) {
            return Center(child: Text('加载失败：${snapshot.error}'));
          }
          final data = snapshot.data!;
          final paper = data.paper;
          final locked = _isCompleted(data);
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayoutTokens.maxReadingWidth,
              ),
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.md),
                children: <Widget>[
                  Text(
                    paper.title,
                    style: AppTextStyles.pageTitle(color: AppColors.ink),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    <String>[
                      if (paper.subjectId.isNotEmpty) paper.subjectId,
                      '${data.items.length} 题',
                      if (paper.totalScore != null)
                        '总分 ${paper.totalScore!.toStringAsFixed(0)}',
                      if (paper.durationMin != null) '${paper.durationMin} 分钟',
                    ].join(' · '),
                    style:
                        AppTextStyles.secondary(color: AppColors.inkSecondary),
                  ),
                  if (paper.note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '提示：${paper.note}',
                      style: AppTextStyles.label(color: AppColors.warning),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.sm),
                  Wrap(
                    spacing: AppSpacing.xs,
                    runSpacing: AppSpacing.xs,
                    children: <Widget>[
                      OutlinedButton(
                        key: const Key('paper-regenerate-button'),
                        onPressed:
                            _busy ? null : () => _regenerate(paper, data.items),
                        child: const Text('按同蓝图再组一份'),
                      ),
                      OutlinedButton(
                        key: const Key('paper-preview-delete-text-button'),
                        onPressed: _busy ? null : () => _deletePaper(paper),
                        child: const Text('删除试卷'),
                      ),
                    ],
                  ),
                  if (locked) ...<Widget>[
                    const SizedBox(height: AppSpacing.xs),
                    const Text(
                      '已完成试卷不可改卷面（换题/移动/改分/删题已锁定），可再组一份或继续做卷。',
                      key: Key('paper-completed-locked-notice'),
                      style: TextStyle(
                        fontSize: AppFontSizes.label,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                  ],
                  const SizedBox(height: AppSpacing.md),
                  ..._itemWidgets(data),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton(
                    key: const Key('paper-start-attempt-button'),
                    onPressed: _startAttempt,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppLayoutTokens.primaryButtonHeight,
                      ),
                    ),
                    child: const Text('开始做卷'),
                  ),
                  const SizedBox(height: AppSpacing.lg),
                  Text(
                    '历史作答',
                    style: AppTextStyles.sectionTitle(color: AppColors.ink),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  if (data.attempts.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: AppSpacing.sm),
                      child: Text(
                        '暂无作答记录',
                        style: TextStyle(
                          fontSize: AppFontSizes.secondary,
                          color: AppColors.inkSecondary,
                        ),
                      ),
                    )
                  else
                    for (final attempt in data.attempts)
                      Card(
                        elevation: 0,
                        color: AppColors.paper,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadii.md),
                          side: const BorderSide(
                            color: AppColors.border,
                            width: AppBorderWidths.thin,
                          ),
                        ),
                        child: ListTile(
                          title: Text(
                            attempt.status == 'submitted'
                                ? '得分 ${_fmt(attempt.totalScore)} · 答对 ${attempt.correctCount}/${attempt.totalCount}'
                                : attempt.status == 'in_progress'
                                    ? '进行中'
                                    : '已放弃',
                            style: const TextStyle(
                              fontSize: AppFontSizes.body,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          subtitle: Text(
                            _dateLabel(attempt.startedAt),
                            style: const TextStyle(
                              fontSize: AppFontSizes.label,
                              color: AppColors.inkSecondary,
                            ),
                          ),
                          trailing: attempt.status == 'submitted'
                              ? const Icon(Icons.chevron_right,
                                  color: AppColors.inkSecondary)
                              : null,
                          onTap: attempt.status == 'submitted'
                              ? () {
                                  Navigator.of(context).push<void>(
                                    MaterialPageRoute<void>(
                                      builder: (_) => PaperResultScreen(
                                        attemptId: attempt.id,
                                      ),
                                    ),
                                  );
                                }
                              : null,
                        ),
                      ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  static String _fmt(double? value) =>
      value == null ? '--' : value.toStringAsFixed(1);

  static String _dateLabel(DateTime date) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)} '
        '${two(date.hour)}:${two(date.minute)}';
  }
}

class _PreviewItemCard extends StatelessWidget {
  const _PreviewItemCard({
    required this.index,
    required this.item,
    required this.showAnswer,
    required this.busy,
    required this.locked,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onReplace,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onDelete,
    required this.onEditPoints,
  });

  final int index;
  final PaperItemRow item;
  final bool showAnswer;
  final bool busy;
  final bool locked;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onReplace;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback onDelete;
  final VoidCallback onEditPoints;

  @override
  Widget build(BuildContext context) {
    final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
    final prompt = PaperSnapshot.prompt(snapshot);
    final options = PaperSnapshot.options(snapshot);
    final answer = item.answerSnapshot.trim().isNotEmpty
        ? item.answerSnapshot.trim()
        : PaperSnapshot.answer(snapshot);
    final explanation = PaperSnapshot.explanation(snapshot);
    final type = PaperSnapshot.questionType(snapshot);
    final difficulty =
        PaperSnapshot.difficultyLabel(snapshot['difficulty']?.toString() ?? '');
    final snapSource = snapshot['source']?.toString() ?? item.source;
    final kpName = snapshot['knowledgePointName']?.toString() ?? '';
    final selectionReason = snapshot['selectionReasonLabel']?.toString() ??
        snapshot['selectionReason']?.toString() ??
        '';
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                '$index.',
                style: const TextStyle(
                  fontSize: AppFontSizes.body,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '${PaperSnapshot.typeLabel(type)} · $difficulty · ${item.points?.toStringAsFixed(0) ?? '--'} 分 · ${PaperSnapshot.sourceLabel(snapSource)}',
                  style: const TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          if (kpName.isNotEmpty || selectionReason.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              '知识点：${kpName.isEmpty ? '未标注' : kpName}'
              '${selectionReason.isEmpty ? '' : ' · 入选理由：$selectionReason'}',
              style: const TextStyle(
                fontSize: AppFontSizes.caption,
                color: AppColors.inkSecondary,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.xs),
          Text(
            prompt,
            style: AppTextStyles.questionStem(color: AppColors.ink),
          ),
          if (options.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xxs),
                child: Text(
                  '${option['key']}. ${option['text']}',
                  style: AppTextStyles.option(color: AppColors.ink),
                ),
              ),
          ],
          if (showAnswer) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(AppSpacing.sm),
              decoration: BoxDecoration(
                color: AppColors.paper,
                borderRadius: BorderRadius.circular(AppRadii.sm),
                border: Border.all(
                  color: AppColors.border,
                  width: AppBorderWidths.thin,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(
                    '答案：$answer',
                    style: AppTextStyles.bodyStrong(color: AppColors.success),
                  ),
                  if (explanation.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.xxs),
                    Text(
                      explanation,
                      style: AppTextStyles.secondary(
                          color: AppColors.inkSecondary),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (!locked) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xxs,
              runSpacing: AppSpacing.xxs,
              children: <Widget>[
                OutlinedButton(
                  key: ValueKey<String>('paper-replace-item-${item.id}'),
                  onPressed: busy ? null : onReplace,
                  child: const Text('换题'),
                ),
                OutlinedButton(
                  key: ValueKey<String>('paper-move-up-${item.id}'),
                  onPressed: busy || !canMoveUp ? null : onMoveUp,
                  child: const Text('上移'),
                ),
                OutlinedButton(
                  key: ValueKey<String>('paper-move-down-${item.id}'),
                  onPressed: busy || !canMoveDown ? null : onMoveDown,
                  child: const Text('下移'),
                ),
                OutlinedButton(
                  key: ValueKey<String>('paper-points-${item.id}'),
                  onPressed: busy ? null : onEditPoints,
                  child: const Text('改分'),
                ),
                OutlinedButton(
                  key: ValueKey<String>('paper-remove-item-${item.id}'),
                  onPressed: busy ? null : onDelete,
                  child: const Text('删题'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
