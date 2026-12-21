import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/import_task_service.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';

/// 3.7：「待整理」收件箱：未分类、低置信度分类、科目待确认、老数据迁移待确认项。
class InboxScreen extends ConsumerStatefulWidget {
  const InboxScreen({super.key});

  @override
  ConsumerState<InboxScreen> createState() => _InboxScreenState();
}

class _InboxScreenState extends ConsumerState<InboxScreen> {
  List<InboxItem>? _items;
  Map<String, String> _pointNames = const <String, String>{};
  List<SubjectView> _subjects = const <SubjectView>[];
  List<ImportTaskRow> _importTasks = const <ImportTaskRow>[];
  bool _busy = false;
  final Set<String> _selectedKeys = <String>{};

  String _keyOf(InboxItem item) =>
      '${item.kind.name}:${item.questionId}:${item.duplicateGroupKey ?? ''}';

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final service = ref.read(inboxServiceProvider);
    final taxonomy = ref.read(taxonomyRepositoryProvider);
    final items = await service.list();
    final pointIds = <String>{
      for (final item in items) ...<String>[
        if (item.suggestedPrimaryId != null) item.suggestedPrimaryId!,
        ...item.suggestedSecondaryIds,
        ...item.migrationPointIds,
      ],
    };
    final points = pointIds.isEmpty
        ? const <KnowledgePointRow>[]
        : await taxonomy.pointsByIds(pointIds.toList());
    final subjects = await taxonomy.listSubjects();
    final importTasks = await ref.read(importTaskServiceProvider).listPending();
    if (!mounted) return;
    setState(() {
      _items = items;
      final existing = <String>{for (final item in items) _keyOf(item)};
      _selectedKeys.removeWhere((key) => !existing.contains(key));
      _pointNames = <String, String>{for (final p in points) p.id: p.name};
      _subjects = subjects;
      _importTasks = importTasks;
    });
  }

  /// 4.8：导入任务状态中文说明。
  String _importStatusLabel(String status) {
    return switch (status) {
      ImportTaskService.statusAnalyzing => '解析中',
      ImportTaskService.statusClaimed => '解析中（已领取）',
      ImportTaskService.statusReview => '待校对',
      ImportTaskService.statusSaving => '落库中',
      ImportTaskService.statusFailed => '失败',
      ImportTaskService.statusSaved => '已保存',
      _ => status,
    };
  }

  /// 4.8：重试导入任务。
  ///
  /// 保存阶段失败（errorCode 以 save_ 开头）且已有草稿时只重试落库，
  /// 不重新调用 AI；其余情况回到解析队列。
  Future<void> _retryImportTask(ImportTaskRow task) async {
    final service = ref.read(importTaskServiceProvider);
    final errorCode = task.errorCode ?? '';
    final draft = (task.draftJson ?? '').trim();
    if (errorCode.startsWith('save_') && draft.isNotEmpty) {
      final started = await service.retrySave(task.id);
      if (!started) return;
      try {
        final record = QuestionRecord.fromJson(
          jsonDecode(draft) as Map<String, dynamic>,
        );
        await ref.read(questionRepositoryProvider).saveDraft(record);
        // K8：重试落库后同样进入后台复核队列。
        try {
          ref.read(analysisReviewServiceProvider).enqueueAutomatic(record);
        } catch (_) {
          // 复核队列不可用时不影响已保存的错题。
        }
        try {
          await ref.read(wrongWordsServiceProvider).saveForQuestion(record);
        } catch (error) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('错字记录保存失败：$error')),
            );
          }
        }
        await service.complete(task.id);
        // 后台解析任务重试落库后与其它保存入口一致触发知识点分类，
        // 图片后处理由分类流程在分类结果确定后执行。
        unawaited(ref.read(questionClassificationRunnerProvider)([record]));
      } catch (e) {
        await service.fail(task.id, errorCode: 'save_$e');
        rethrow;
      }
      invalidateQuestionList(ref);
    } else {
      await service.retry(task.id);
    }
  }

  /// 4.8：打开待校对草稿（解析结果页继续保存流程）。
  Future<void> _openImportTask(ImportTaskRow task) async {
    final draft = (task.draftJson ?? '').trim();
    if (draft.isEmpty) return;
    final record = QuestionRecord.fromJson(
      jsonDecode(draft) as Map<String, dynamic>,
    );
    await ref.read(importTaskServiceProvider).markRead(task.id);
    ref.read(currentQuestionProvider.notifier).state = record;
    if (!mounted) return;
    context.push('/analysis/result');
  }

  Widget _buildImportTaskCard(BuildContext context, ImportTaskRow task) {
    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final errorCode = task.errorCode ?? '';
    final isSaveFailure = errorCode.startsWith('save_');
    return Container(
      key: Key('inbox-import-task-${task.id}'),
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(
          color: colors.outlineVariant,
          width: AppBorderWidths.thin,
        ),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: colors.outlineVariant,
                    width: AppBorderWidths.thin,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Text(
                  '导入任务 · ${_importStatusLabel(task.status)}',
                  style: textTheme.labelMedium,
                ),
              ),
              const Spacer(),
              Text(
                task.mode == ImportTaskService.modeAuto ? '自动入库' : '人工校对',
                style: textTheme.bodySmall,
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            task.status == ImportTaskService.statusReview
                ? '解析完成，等待确认保存。'
                : isSaveFailure
                    ? '保存失败，草稿已保留，可仅重试落库。'
                    : task.status == ImportTaskService.statusAnalyzing
                        ? '正在解析，若长时间无进展可重试。'
                        : task.status == ImportTaskService.statusClaimed
                            ? '正在解析，请稍候；长时间无进展会自动标记失败并可重试。'
                            : '任务尚未完成：$errorCode',
            style: textTheme.bodyMedium,
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              if (task.status == ImportTaskService.statusReview &&
                  (task.draftJson ?? '').trim().isNotEmpty)
                FilledButton(
                  key: Key('inbox-import-open-${task.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () => _openImportTask(task),
                            '已打开校对草稿',
                          ),
                  child: const Text('查看校对'),
                ),
              if (task.status == ImportTaskService.statusFailed)
                OutlinedButton(
                  key: Key('inbox-import-retry-${task.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () => _retryImportTask(task),
                            isSaveFailure ? '已重试落库' : '已重新加入解析',
                          ),
                  child: Text(isSaveFailure ? '重试落库' : '重试解析'),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _run(Future<void> Function() action, String doneText) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(doneText)),
      );
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final items = _items;
    return Scaffold(
      appBar: AppBar(
        title: const Text('待整理收件箱'),
        actions: <Widget>[
          if ((_items ?? const <InboxItem>[])
              .any((item) => _selectedKeys.contains(_keyOf(item)))) ...[
            TextButton(
              key: const Key('inbox-batch-dismiss'),
              onPressed: _busy ? null : _batchDismissSelected,
              child: Text('批量忽略 (${_selectedKeys.length})'),
            ),
          ],
          IconButton(
            tooltip: '刷新',
            icon: const Icon(Icons.refresh),
            onPressed: _reload,
          ),
        ],
      ),
      body: items == null
          ? const Center(child: Text('正在载入…'))
          : items.isEmpty && _importTasks.isEmpty
              ? const Center(child: Text('没有待整理的内容。'))
              : RefreshIndicator(
                  onRefresh: _reload,
                  child: ListView(
                    padding: const EdgeInsets.all(AppSpacing.xl),
                    children: <Widget>[
                      if (_importTasks.isNotEmpty) ...<Widget>[
                        Text('导入任务',
                            style: Theme.of(context).textTheme.titleMedium),
                        const SizedBox(height: AppSpacing.sm),
                        for (final task in _importTasks) ...<Widget>[
                          _buildImportTaskCard(context, task),
                          const SizedBox(height: AppSpacing.md),
                        ],
                        const SizedBox(height: AppSpacing.sm),
                      ],
                      for (final item in items) ...<Widget>[
                        _buildItem(context, item),
                        const SizedBox(height: AppSpacing.md),
                      ],
                    ],
                  ),
                ),
    );
  }

  String _nameOf(String id) => _pointNames[id] ?? id;

  Widget _buildItem(BuildContext context, InboxItem item) {
    final textTheme = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final label = switch (item.kind) {
      InboxKind.pendingClassification => '分类待确认',
      InboxKind.migrationPending => '迁移待确认',
      InboxKind.subjectPending => '科目待确认',
      InboxKind.materialIncomplete => '材料不全',
      InboxKind.duplicateQuestion => '重复题',
    };
    final itemKey = _keyOf(item);
    final selectable = item.kind != InboxKind.subjectPending;
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.surface,
        border: Border.all(
          color: colors.outlineVariant,
          width: AppBorderWidths.thin,
        ),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              if (selectable)
                Checkbox(
                  key: Key('inbox-select-$itemKey'),
                  value: _selectedKeys.contains(itemKey),
                  onChanged: _busy
                      ? null
                      : (checked) {
                          setState(() {
                            if (checked == true) {
                              _selectedKeys.add(itemKey);
                            } else {
                              _selectedKeys.remove(itemKey);
                            }
                          });
                        },
                ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  border: Border.all(
                    color: colors.outlineVariant,
                    width: AppBorderWidths.thin,
                  ),
                  borderRadius: BorderRadius.circular(AppRadii.sm),
                ),
                child: Text(label, style: textTheme.labelMedium),
              ),
              const Spacer(),
              TextButton(
                onPressed: () =>
                    context.push('/notebook/question/${item.questionId}'),
                child: const Text('查看题目'),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(item.title, style: textTheme.titleMedium),
          if (item.reasons.isNotEmpty) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Text(item.reasons.join('；'), style: textTheme.bodySmall),
          ],
          if (item.legacyText.trim().isNotEmpty &&
              item.kind != InboxKind.pendingClassification) ...<Widget>[
            const SizedBox(height: AppSpacing.sm),
            Text('旧知识点文本：${item.legacyText}', style: textTheme.bodySmall),
          ],
          const SizedBox(height: AppSpacing.sm),
          ..._buildActions(context, item),
        ],
      ),
    );
  }

  List<Widget> _buildActions(BuildContext context, InboxItem item) {
    final textTheme = Theme.of(context).textTheme;
    switch (item.kind) {
      case InboxKind.pendingClassification:
        final primary = item.suggestedPrimaryId;
        final secondary = item.suggestedSecondaryIds;
        final hasSuggestion =
            (primary != null && primary.isNotEmpty) || secondary.isNotEmpty;
        return <Widget>[
          if (primary != null && primary.isNotEmpty)
            Text('建议主知识点：${_nameOf(primary)}', style: textTheme.bodyMedium),
          if (secondary.isNotEmpty)
            Text(
              '建议次知识点：${secondary.map(_nameOf).join('、')}',
              style: textTheme.bodyMedium,
            ),
          if (item.confidence != null)
            Text(
              '置信度：${(item.confidence! * 100).toStringAsFixed(0)}%',
              style: textTheme.bodySmall,
            ),
          if (item.newPointSuggestions.isNotEmpty)
            Text(
              '建议新建知识点：${item.newPointSuggestions.join('、')}',
              style: textTheme.bodySmall,
            ),
          if (!hasSuggestion)
            Text('AI 未给出可用的候选建议，请进入题目详情手动选择知识点。', style: textTheme.bodySmall),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              FilledButton(
                key: Key('inbox-accept-${item.questionId}'),
                onPressed: _busy
                    ? null
                    : () => _run(
                          () async {
                            final accepted = await ref
                                .read(inboxServiceProvider)
                                .acceptPending(item);
                            if (!accepted && context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text('没有可采纳的候选知识点，已保留原分类'),
                                ),
                              );
                            }
                          },
                          '已采纳并锁定分类',
                        ),
                child: const Text('采纳建议'),
              ),
              OutlinedButton(
                key: Key('inbox-dismiss-${item.questionId}'),
                onPressed: _busy
                    ? null
                    : () => _run(
                          () => ref
                              .read(inboxServiceProvider)
                              .dismissPending(item.questionId),
                          '已忽略',
                        ),
                child: const Text('忽略'),
              ),
            ],
          ),
        ];
      case InboxKind.migrationPending:
        return <Widget>[
          for (final pointId in item.migrationPointIds)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpacing.sm),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      '候选知识点：${_nameOf(pointId)}',
                      style: textTheme.bodyMedium,
                    ),
                  ),
                  TextButton(
                    key: Key('inbox-confirm-${item.questionId}-$pointId'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              () => ref
                                  .read(inboxServiceProvider)
                                  .confirmMigration(
                                    questionId: item.questionId,
                                    keepPointId: pointId,
                                  ),
                              '已确认关联',
                            ),
                    child: const Text('确认'),
                  ),
                  TextButton(
                    key: Key('inbox-remove-${item.questionId}-$pointId'),
                    onPressed: _busy
                        ? null
                        : () => _run(
                              () => ref
                                  .read(inboxServiceProvider)
                                  .removeMigrationLink(
                                    questionId: item.questionId,
                                    pointId: pointId,
                                  ),
                              '已移除',
                            ),
                    child: const Text('移除'),
                  ),
                ],
              ),
            ),
        ];
      case InboxKind.subjectPending:
        return <Widget>[
          Text('选择所属科目：', style: textTheme.bodySmall),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              for (final subject in _subjects)
                OutlinedButton(
                  key: Key('inbox-subject-${item.questionId}-${subject.id}'),
                  onPressed: _busy
                      ? null
                      : () => _run(
                            () => ref.read(inboxServiceProvider).assignSubject(
                                  questionId: item.questionId,
                                  subjectId: subject.id,
                                ),
                            '已设置科目：${subject.name}',
                          ),
                  child: Text(subject.name),
                ),
            ],
          ),
        ];
      case InboxKind.materialIncomplete:
        return <Widget>[
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              FilledButton(
                key: Key('inbox-dismiss-material-${item.questionId}'),
                onPressed: _busy
                    ? null
                    : () => _run(
                          () => ref
                              .read(inboxServiceProvider)
                              .dismissMaterialIncomplete(item.questionId),
                          '已忽略',
                        ),
                child: const Text('忽略'),
              ),
              OutlinedButton(
                onPressed: () =>
                    context.push('/notebook/question/${item.questionId}'),
                child: const Text('去补题图/题干'),
              ),
            ],
          ),
        ];
      case InboxKind.duplicateQuestion:
        return <Widget>[
          Text(
            '重复题：保留最早一道，其余 ${item.duplicateQuestionIds.length} 道',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacing.sm),
          Wrap(
            spacing: AppSpacing.sm,
            runSpacing: AppSpacing.sm,
            children: <Widget>[
              FilledButton(
                key: Key(
                    'inbox-dismiss-duplicate-${item.duplicateGroupKey ?? item.questionId}'),
                onPressed: _busy
                    ? null
                    : () => _run(
                          () => ref
                              .read(inboxServiceProvider)
                              .dismissDuplicateGroup(item),
                          '已忽略重复题提示',
                        ),
                child: const Text('忽略整组'),
              ),
              for (final duplicateId in item.duplicateQuestionIds)
                OutlinedButton(
                  key: Key('inbox-duplicate-open-$duplicateId'),
                  onPressed: () =>
                      context.push('/notebook/question/$duplicateId'),
                  child: Text('查看 $duplicateId'),
                ),
            ],
          ),
        ];
    }
  }

  Future<void> _batchDismissSelected() async {
    if (_busy) return;
    final items = (_items ?? const <InboxItem>[])
        .where((item) => _selectedKeys.contains(_keyOf(item)))
        .toList();
    if (items.isEmpty) return;
    setState(() => _busy = true);
    try {
      final handled = await ref.read(inboxServiceProvider).batchDismiss(items);
      if (!mounted) return;
      setState(() => _selectedKeys.clear());
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已批量处理 $handled 项')),
      );
      await _reload();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}
