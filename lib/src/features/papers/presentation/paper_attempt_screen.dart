import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show PaperAttemptRow, PaperItemRow, PaperRow;
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

import 'package:smart_wrong_notebook/src/data/services/paper_attempt_service.dart';

import 'paper_material_card.dart';
import 'paper_result_screen.dart';

class _AttemptData {
  const _AttemptData({
    required this.paper,
    required this.items,
    required this.attempt,
  });

  final PaperRow paper;
  final List<PaperItemRow> items;
  final PaperAttemptRow attempt;
}

/// 7.13：做卷作答页 —— 选择题点选、填空/解答输入，交卷后本地判分并给出结果。
///
/// 墨水屏友好：白底、深色描边、选项选中以「■ 已选」文字 + 边框标识，
/// 不依赖浅色高亮或动画。
class PaperAttemptScreen extends ConsumerStatefulWidget {
  const PaperAttemptScreen({super.key, required this.paperId});

  final String paperId;

  @override
  ConsumerState<PaperAttemptScreen> createState() => _PaperAttemptScreenState();
}

class _PaperAttemptScreenState extends ConsumerState<PaperAttemptScreen> {
  Future<_AttemptData>? _future;
  final Map<String, TextEditingController> _controllers =
      <String, TextEditingController>{};
  final Map<String, String> _choiceAnswers = <String, String>{};
  bool _submitting = false;
  int _currentIndex = 0;
  String? _attemptId;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void dispose() {
    for (final controller in _controllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  Future<_AttemptData> _load() async {
    final repo = ref.read(paperRepositoryProvider);
    final paper = await repo.byId(widget.paperId);
    if (paper == null) throw StateError('试卷不存在');
    final items = await repo.itemsOf(widget.paperId);
    final attemptService = ref.read(paperAttemptServiceProvider);
    final attempt = await attemptService.startAttempt(widget.paperId);
    _attemptId = attempt.id;
    _currentIndex = attempt.currentIndex;
    final draft = PaperAttemptService.draftAnswersOf(attempt);
    for (final item in items) {
      final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
      final type = PaperSnapshot.questionType(snapshot);
      if (type != 'choice') {
        _controllers.putIfAbsent(
          item.id,
          () => TextEditingController(text: draft[item.id] ?? ''),
        );
      } else {
        final value = draft[item.id]?.trim() ?? '';
        if (value.isNotEmpty) _choiceAnswers[item.id] = value;
      }
    }
    return _AttemptData(paper: paper, items: items, attempt: attempt);
  }

  /// 6.2：每次作答变化都持久化草稿，退出/崩溃/旋转后可恢复。
  void _onAnswerChanged(int index) {
    setState(() {
      _currentIndex = index;
    });
    final attemptId = _attemptId;
    if (attemptId == null) return;
    unawaited(
      ref.read(paperAttemptServiceProvider).saveProgress(
            attemptId: attemptId,
            answers: _collectAnswers(),
            currentIndex: _currentIndex,
          ),
    );
  }

  Map<String, String> _collectAnswers() {
    final answers = <String, String>{};
    for (final entry in _choiceAnswers.entries) {
      if (entry.value.trim().isNotEmpty) answers[entry.key] = entry.value.trim();
    }
    for (final entry in _controllers.entries) {
      final text = entry.value.text.trim();
      if (text.isNotEmpty) answers[entry.key] = text;
    }
    return answers;
  }

  Future<void> _submit() async {
    final data = await _future;
    if (!mounted) return;
    if (data == null || _submitting) return;
    final answers = _collectAnswers();
    final total = data.items.length;
    final unanswered = total - answers.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) => AlertDialog(
        title: const Text('确认交卷？'),
        content: Text(
          unanswered > 0
              ? '还有 $unanswered 题未作答，交卷后将按未作答判分。'
              : '交卷后将立即判分并更新知识点掌握度。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('继续作答'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('交卷'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _submitting = true);
    try {
      await ref.read(paperAttemptServiceProvider).submitAttempt(
            attemptId: data.attempt.id,
            answers: answers,
          );
      if (!mounted) return;
      await Navigator.of(context).pushReplacement<void, void>(
        MaterialPageRoute<void>(
          builder: (_) => PaperResultScreen(attemptId: data.attempt.id),
        ),
      );
    } catch (e) {
      if (mounted) {
        setState(() => _submitting = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('交卷失败：$e')),
        );
      }
    }
  }

  /// 7.15：材料题按材料聚合展示原文，小问紧随其后，不重复粘贴材料。
  List<Widget> _itemWidgets(_AttemptData data) {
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
        widgets.add(PaperMaterialCard(
          snapshot: snapshot,
          count: count,
        ));
      }
      widgets.add(_AttemptItemCard(
        index: i + 1,
        item: item,
        choiceAnswers: _choiceAnswers,
        controllers: _controllers,
        onChanged: () => _onAnswerChanged(i),
      ));
    }
    return widgets;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('做卷')),
      body: FutureBuilder<_AttemptData>(
        future: _future,
        builder: (BuildContext context, AsyncSnapshot<_AttemptData> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: Text('加载中…'));
          }
          if (snapshot.hasError) {
            return Center(child: Text('加载失败：${snapshot.error}'));
          }
          final data = snapshot.data!;
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayoutTokens.maxReadingWidth,
              ),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.md,
                  AppSpacing.xxl,
                ),
                children: <Widget>[
                  Text(
                    data.paper.title,
                    style: AppTextStyles.pageTitle(color: AppColors.ink),
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    '${data.items.length} 题 · 总分 ${data.paper.totalScore?.toStringAsFixed(0) ?? '--'}'
                    '${data.paper.durationMin != null ? ' · 建议 ${data.paper.durationMin} 分钟' : ''}',
                    style:
                        AppTextStyles.secondary(color: AppColors.inkSecondary),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  ..._itemWidgets(data),
                  const SizedBox(height: AppSpacing.md),
                  FilledButton(
                    key: const Key('paper-submit-button'),
                    onPressed: _submitting ? null : _submit,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(
                        AppLayoutTokens.primaryButtonHeight,
                      ),
                    ),
                    child: Text(_submitting ? '交卷中…' : '交卷'),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AttemptItemCard extends StatelessWidget {
  const _AttemptItemCard({
    required this.index,
    required this.item,
    required this.choiceAnswers,
    required this.controllers,
    required this.onChanged,
  });

  final int index;
  final PaperItemRow item;
  final Map<String, String> choiceAnswers;
  final Map<String, TextEditingController> controllers;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final snapshot = PaperSnapshot.decode(item.questionSnapshotJson);
    final prompt = PaperSnapshot.prompt(snapshot);
    final options = PaperSnapshot.options(snapshot);
    final type = PaperSnapshot.questionType(snapshot);
    final difficulty =
        PaperSnapshot.difficultyLabel(snapshot['difficulty']?.toString() ?? '');
    final isChoice = type == 'choice' && options.isNotEmpty;
    final selected = choiceAnswers[item.id];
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
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                '$index.',
                style: const TextStyle(
                  fontSize: AppFontSizes.questionStem,
                  fontWeight: FontWeight.w700,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(width: AppSpacing.xs),
              Expanded(
                child: Text(
                  '${PaperSnapshot.typeLabel(type)} · $difficulty · ${item.points?.toStringAsFixed(0) ?? '--'} 分',
                  style: const TextStyle(
                    fontSize: AppFontSizes.caption,
                    color: AppColors.inkSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            prompt,
            style: AppTextStyles.questionStem(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.sm),
          if (isChoice)
            for (final option in options)
              Padding(
                padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                child: InkWell(
                  key: Key('attempt-option-${item.id}-${option['key']}'),
                  borderRadius: BorderRadius.circular(AppRadii.md),
                  onTap: () {
                    choiceAnswers[item.id] = option['key'] ?? '';
                    onChanged();
                  },
                  child: Container(
                    constraints: const BoxConstraints(
                      minHeight: AppLayoutTokens.optionRowHeight,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppSpacing.sm,
                      vertical: AppSpacing.xs,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.paper,
                      borderRadius: BorderRadius.circular(AppRadii.md),
                      border: Border.all(
                        color: selected == option['key']
                            ? AppColors.primary
                            : AppColors.border,
                        width: selected == option['key']
                            ? AppBorderWidths.standard
                            : AppBorderWidths.thin,
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        Text(
                          selected == option['key'] ? '■' : '□',
                          style: TextStyle(
                            fontSize: AppFontSizes.body,
                            color: selected == option['key']
                                ? AppColors.primary
                                : AppColors.inkSecondary,
                          ),
                        ),
                        const SizedBox(width: AppSpacing.xs),
                        Expanded(
                          child: Text(
                            '${option['key']}. ${option['text']}',
                            style: AppTextStyles.option(
                              color: AppColors.ink,
                            ),
                          ),
                        ),
                        if (selected == option['key'])
                          const Text(
                            '已选',
                            style: TextStyle(
                              fontSize: AppFontSizes.caption,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              )
          else
            TextField(
              key: Key('attempt-input-${item.id}'),
              controller: controllers[item.id],
              minLines: type == 'solution' ? 4 : 1,
              maxLines: type == 'solution' ? 8 : 3,
              style: AppTextStyles.body(color: AppColors.ink),
              decoration: InputDecoration(
                hintText: type == 'solution' ? '请写出解答过程…' : '请输入答案…',
              ),
              onChanged: (_) => onChanged(),
              onTap: onChanged,
            ),
        ],
      ),
    );
  }
}
