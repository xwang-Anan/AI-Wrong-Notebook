import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show PaperAttemptRow, PaperItemRow, PaperRow;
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
  const PaperPreviewScreen({super.key, required this.paperId, this.autoStart = false});

  final String paperId;
  final bool autoStart;

  @override
  ConsumerState<PaperPreviewScreen> createState() => _PaperPreviewScreenState();
}

class _PaperPreviewScreenState extends ConsumerState<PaperPreviewScreen> {
  Future<_PreviewData>? _future;
  bool _showAnswers = false;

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

  /// 7.15：材料题按材料聚合展示原文，小问紧随其后。
  List<Widget> _itemWidgets(_PreviewData data) {
    final widgets = <Widget>[];
    final shownMaterials = <String>{};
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
                    style: AppTextStyles.secondary(color: AppColors.inkSecondary),
                  ),
                  if (paper.note.isNotEmpty) ...<Widget>[
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      '提示：${paper.note}',
                      style: AppTextStyles.label(color: AppColors.warning),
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
  });

  final int index;
  final PaperItemRow item;
  final bool showAnswer;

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
    final difficulty = PaperSnapshot.difficultyLabel(
        snapshot['difficulty']?.toString() ?? '');
    final snapSource =
        snapshot['source']?.toString() ?? item.source;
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
        ],
      ),
    );
  }
}
