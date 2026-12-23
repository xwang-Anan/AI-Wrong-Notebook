import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show PaperAttemptItemRow, PaperAttemptRow, PaperItemRow, PaperRow;
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

import 'paper_material_card.dart';

class _ResultData {
  const _ResultData({
    required this.paper,
    required this.attempt,
    required this.items,
    required this.attemptItems,
  });

  final PaperRow paper;
  final PaperAttemptRow attempt;
  final List<PaperItemRow> items;
  final Map<String, PaperAttemptItemRow> attemptItems;
}

/// 7.13：结果页 —— 得分、对错、答案与解析，解答题支持自评补判。
class PaperResultScreen extends ConsumerStatefulWidget {
  const PaperResultScreen({super.key, required this.attemptId});

  final String attemptId;

  @override
  ConsumerState<PaperResultScreen> createState() => _PaperResultScreenState();
}

class _PaperResultScreenState extends ConsumerState<PaperResultScreen> {
  Future<_ResultData>? _future;
  bool _assessing = false;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  Future<_ResultData> _load() async {
    final service = ref.read(paperAttemptServiceProvider);
    final attempt = await service.byId(widget.attemptId);
    if (attempt == null) throw StateError('作答记录不存在');
    final repo = ref.read(paperRepositoryProvider);
    final paper = await repo.byId(attempt.paperId);
    if (paper == null) throw StateError('试卷不存在');
    final items = await repo.itemsOf(attempt.paperId);
    final attemptItems = await service.itemsOf(attempt.id);
    return _ResultData(
      paper: paper,
      attempt: attempt,
      items: items,
      attemptItems: <String, PaperAttemptItemRow>{
        for (final row in attemptItems) row.paperItemId: row,
      },
    );
  }

  void _reload() {
    setState(() {
      _future = _load();
    });
  }

  Future<void> _selfAssess(String paperItemId, bool correct) async {
    if (_assessing) return;
    setState(() => _assessing = true);
    try {
      await ref.read(paperAttemptServiceProvider).selfAssessItem(
            attemptId: widget.attemptId,
            paperItemId: paperItemId,
            correct: correct,
          );
      if (mounted) _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('自评失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _assessing = false);
    }
  }

  Future<void> _regrade(String paperItemId, bool correct) async {
    if (_assessing) return;
    setState(() => _assessing = true);
    try {
      await ref.read(paperAttemptServiceProvider).regradeItem(
            attemptId: widget.attemptId,
            paperItemId: paperItemId,
            correct: correct,
          );
      if (mounted) _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('改判失败：$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _assessing = false);
    }
  }

  /// 7.15：材料题按材料聚合展示原文，小问紧随其后。
  List<Widget> _itemWidgets(_ResultData data) {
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
      widgets.add(_ResultItemCard(
        index: i + 1,
        item: item,
        result: data.attemptItems[item.id],
        assessing: _assessing,
        onSelfAssess: _selfAssess,
        onRegrade: _regrade,
      ));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('作答结果')),
      body: FutureBuilder<_ResultData>(
        future: _future,
        builder: (BuildContext context, AsyncSnapshot<_ResultData> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: Text('加载中…'));
          }
          if (snapshot.hasError) {
            return Center(child: Text('加载失败：${snapshot.error}'));
          }
          final data = snapshot.data!;
          final attempt = data.attempt;
          final pendingCount =
              data.attemptItems.values.where((r) => r.isCorrect == null).length;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayoutTokens.maxReadingWidth,
              ),
              child: ListView(
                padding: const EdgeInsets.all(AppSpacing.md),
                children: <Widget>[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpacing.md),
                    decoration: BoxDecoration(
                      color: AppColors.paper,
                      borderRadius: BorderRadius.circular(AppRadii.lg),
                      border: Border.all(
                        color: AppColors.border,
                        width: AppBorderWidths.standard,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Text(
                          data.paper.title,
                          style: AppTextStyles.sectionTitle(
                            color: AppColors.ink,
                          ),
                        ),
                        const SizedBox(height: AppSpacing.sm),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: <Widget>[
                            Text(
                              _fmt(attempt.totalScore),
                              style: AppTextStyles.pageTitle(
                                color: AppColors.primary,
                              ),
                            ),
                            const SizedBox(width: AppSpacing.xxs),
                            Padding(
                              padding: const EdgeInsets.only(
                                bottom: AppSpacing.xxs,
                              ),
                              child: Text(
                                '/ ${_fmt(data.paper.totalScore)} 分',
                                style: AppTextStyles.secondary(
                                  color: AppColors.inkSecondary,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: AppSpacing.xs),
                        Text(
                          '答对 ${attempt.correctCount}/${attempt.totalCount} 题'
                          '${attempt.durationSeconds != null ? ' · 用时 ${_duration(attempt.durationSeconds!)}' : ''}',
                          style: AppTextStyles.body(color: AppColors.ink),
                        ),
                        if (pendingCount > 0) ...<Widget>[
                          const SizedBox(height: AppSpacing.xs),
                          Text(
                            '有 $pendingCount 道解答题待自评：请对照参考答案，在下方选择「我答对了 / 我答错了」。',
                            style: AppTextStyles.label(
                              color: AppColors.warning,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  ..._itemWidgets(data),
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

  static String _duration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m分${s.toString().padLeft(2, '0')}秒';
  }
}

class _ResultItemCard extends StatelessWidget {
  const _ResultItemCard({
    required this.index,
    required this.item,
    required this.result,
    required this.assessing,
    required this.onSelfAssess,
    required this.onRegrade,
  });

  final int index;
  final PaperItemRow item;
  final PaperAttemptItemRow? result;
  final bool assessing;
  final Future<void> Function(String paperItemId, bool correct) onSelfAssess;
  final Future<void> Function(String paperItemId, bool correct) onRegrade;

  @override
  Widget build(BuildContext context) {
    final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
    final prompt = PaperSnapshot.prompt(snapshot);
    final options = PaperSnapshot.options(snapshot);
    final answer = item.answerSnapshot.trim().isNotEmpty
        ? item.answerSnapshot.trim()
        : PaperSnapshot.answer(snapshot);
    final explanation = PaperSnapshot.explanation(snapshot);
    final isCorrect = result?.isCorrect;
    final String statusLabel;
    final Color statusColor;
    if (isCorrect == true) {
      statusLabel = '答对';
      statusColor = AppColors.success;
    } else if (isCorrect == false) {
      statusLabel = '答错';
      statusColor = AppColors.error;
    } else {
      statusLabel = '待自评';
      statusColor = AppColors.warning;
    }
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.md),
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
                  '${item.points?.toStringAsFixed(0) ?? '--'} 分',
                  style: const TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xs,
                  vertical: AppSpacing.xxs,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                  border: Border.all(
                    color: statusColor,
                    width: AppBorderWidths.thin,
                  ),
                ),
                child: Text(
                  statusLabel,
                  style: TextStyle(
                    fontSize: AppFontSizes.caption,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(prompt, style: AppTextStyles.questionStem(color: AppColors.ink)),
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
          const SizedBox(height: AppSpacing.sm),
          Text(
            '你的答案：${(result?.userAnswer ?? '').trim().isEmpty ? '（未作答）' : result!.userAnswer!.trim()}',
            style: AppTextStyles.body(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '参考答案：$answer',
            style: AppTextStyles.bodyStrong(color: AppColors.success),
          ),
          if (explanation.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.xxs),
            Text(
              explanation,
              style: AppTextStyles.secondary(color: AppColors.inkSecondary),
            ),
          ],
          if (result != null && isCorrect == null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: <Widget>[
                FilledButton(
                  key: Key('self-assess-correct-${item.id}'),
                  onPressed:
                      assessing ? null : () => onSelfAssess(item.id, true),
                  child: const Text('我答对了'),
                ),
                OutlinedButton(
                  key: Key('self-assess-wrong-${item.id}'),
                  onPressed:
                      assessing ? null : () => onSelfAssess(item.id, false),
                  child: const Text('我答错了'),
                ),
              ],
            ),
          ],
          if (result != null && isCorrect != null) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: Key(
                    'regrade-${isCorrect ? 'wrong' : 'correct'}-${item.id}'),
                onPressed:
                    assessing ? null : () => onRegrade(item.id, !isCorrect),
                child: Text(isCorrect ? '改判为错' : '改判为对'),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
