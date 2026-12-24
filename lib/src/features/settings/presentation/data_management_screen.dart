import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_failure_log_service.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import '../../../app/theme/design_tokens.dart';
import 'token_usage_screen.dart';

class DataManagementScreen extends ConsumerWidget {
  const DataManagementScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final questionsAsync = ref.watch(questionListProvider);
    final reviewLogsAsync = ref.watch(reviewLogListProvider);
    final scanTaskCountAsync = ref.watch(scanTaskCountProvider);
    final failedTaskCountAsync = ref.watch(failedAnalysisTaskCountProvider);
    final reviewStatsAsync = ref.watch(analysisReviewStatsProvider);
    final tokenUsageAsync = ref.watch(aiUsageSummaryProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('数据管理'),
        leading: IconButton(
            icon: const Icon(CupertinoIcons.chevron_left),
            onPressed: () => Navigator.of(context).pop()),
      ),
      body: questionsAsync.when(
        data: (questions) => ListView(
          padding: const EdgeInsets.all(16),
          children: <Widget>[
            _DataCard(
              icon: CupertinoIcons.tray,
              title: '题库总量',
              trailing: '${questions.length} 题',
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.clock,
              title: '复习记录总量',
              trailingWidget: reviewLogsAsync.when(
                data: (logs) =>
                    Text('${logs.length} 条', style: _trailingStyle(context)),
                loading: () => const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2)),
                error: (_, __) => Text('加载失败', style: _subtitleStyle(context)),
              ),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.doc_text_search,
              title: '扫题任务总量',
              trailingWidget: scanTaskCountAsync.when(
                data: (count) =>
                    Text('$count 条', style: _trailingStyle(context)),
                // 统计加载慢时不用无限动画，避免墨水屏闪烁与测试无法 settle。
                loading: () => Text('统计中…', style: _subtitleStyle(context)),
                error: (_, __) => Text('加载失败', style: _subtitleStyle(context)),
              ),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.exclamationmark_triangle,
              iconColor: Colors.orange,
              title: 'AI 失败任务',
              subtitle: '导出脱敏日志，便于定位问题',
              trailingWidget: failedTaskCountAsync.when(
                data: (count) => Text(
                  '$count 条',
                  style: _trailingStyle(context),
                ),
                loading: () => const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
                error: (_, __) => Text('加载失败', style: _subtitleStyle(context)),
              ),
              onTap: failedTaskCountAsync.valueOrNull == null ||
                      failedTaskCountAsync.valueOrNull == 0
                  ? null
                  : () => _exportFailureLogs(context, ref),
            ),
            const SizedBox(height: 8),
            _DataCard(
              key: const Key('analysis-review-stats'),
              icon: CupertinoIcons.checkmark_seal,
              title: '解析复核',
              subtitle: 'AI 自动复核触发、修复与需人工占比',
              trailingWidget: reviewStatsAsync.when(
                data: (stats) {
                  final total = stats.total;
                  String pct(int value) =>
                      total == 0 ? '0%' : '${(value * 100 / total).round()}%';
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        '触发 ${stats.autoTriggered} 次',
                        style: _trailingStyle(context),
                      ),
                      Text(
                        '修复 ${stats.repaired}（${pct(stats.repaired)}）',
                        style: _subtitleStyle(context),
                      ),
                      Text(
                        '需人工 ${stats.needsReview}（${pct(stats.needsReview)}）',
                        style: _subtitleStyle(context),
                      ),
                      Text(
                        '手动复核 ${stats.manualApplied} 题',
                        style: _subtitleStyle(context),
                      ),
                    ],
                  );
                },
                // 统计加载慢时不用无限动画，避免墨水屏闪烁与测试无法 settle。
                loading: () => Text('统计中…', style: _subtitleStyle(context)),
                error: (_, __) => Text('加载失败', style: _subtitleStyle(context)),
              ),
            ),
            const SizedBox(height: 8),
            _DataCard(
              key: const Key('token-usage-card'),
              icon: CupertinoIcons.number,
              title: 'Token 消耗',
              subtitle: tokenUsageAsync.valueOrNull?.isEmpty == true
                  ? '从本版本起开始记录，历史无数据'
                  : '今日 / 本月 / 累计，点开查看明细',
              trailingWidget: tokenUsageAsync.when(
                data: (summary) {
                  if (summary.isEmpty) {
                    return Text('暂无记录', style: _subtitleStyle(context));
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(
                        '今日 ${summary.today.totalTokens}',
                        style: _trailingStyle(context),
                      ),
                      Text(
                        '本月 ${summary.month.totalTokens}',
                        style: _subtitleStyle(context),
                      ),
                      Text(
                        '累计 ${summary.all.totalTokens}',
                        style: _subtitleStyle(context),
                      ),
                    ],
                  );
                },
                loading: () => Text('统计中…', style: _subtitleStyle(context)),
                error: (_, __) => Text('加载失败', style: _subtitleStyle(context)),
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => const TokenUsageScreen(),
                ),
              ),
            ),
            const SizedBox(height: 16),
            _DataCard(
              icon: CupertinoIcons.arrow_up,
              title: '导入错题',
              subtitle: '从 JSON 文件导入错题记录',
              onTap: () => _importQuestions(context, ref),
            ),
            const SizedBox(height: 8),
            _DataCard(
              key: const Key('backfill-classification-button'),
              icon: CupertinoIcons.tags,
              title: '补分类未关联错题',
              subtitle: '为尚未关联知识点的错题重新分类；失败项进入待整理并写明原因',
              onTap: () => _backfillClassification(context, ref),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.arrow_down,
              title: '导出当前题库',
              subtitle: '导出所有错题为 JSON 文件，可分享',
              onTap: questions.isEmpty
                  ? null
                  : () => _exportQuestions(context, questions),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.archivebox,
              title: '完整备份',
              subtitle: '导出错题、练习、作答、试卷、图片与非敏感设置（不含 API Key）',
              onTap: () => _exportFullBackup(context, ref),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.arrow_2_circlepath,
              title: '从完整备份恢复',
              subtitle: '校验备份后覆盖当前错题、作答与相关设置（保留 AI 配置与种子知识体系）',
              onTap: () => _restoreFullBackup(context, ref),
            ),
            const SizedBox(height: 8),
            _DataCard(
              icon: CupertinoIcons.trash,
              iconColor: Colors.red,
              title: '清空所有数据',
              titleColor: Colors.red,
              subtitle: '删除错题、复习记录和扫题任务，不可恢复',
              onTap: () => _confirmClearAll(context, ref, questions.length),
            ),
          ],
        ),
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('加载失败: $e')),
      ),
    );
  }

  Future<void> _exportFailureLogs(
    BuildContext context,
    WidgetRef ref,
  ) async {
    try {
      final repository = ref.read(analysisJobRepositoryProvider);
      if (repository == null) {
        throw StateError('任务存储尚未初始化');
      }
      final jobs = await repository.listAll();
      const service = AnalysisFailureLogService();
      final failures = service.failedJobs(jobs);
      if (failures.isEmpty) {
        if (context.mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('当前没有可导出的失败任务')),
          );
        }
        return;
      }

      final dir = await getApplicationDocumentsDirectory();
      final exportDir = Directory('${dir.path}/exports');
      await exportDir.create(recursive: true);
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .replaceFirst('Z', '');
      final file = File('${exportDir.path}/ai-failure-logs-$timestamp.json');
      final payload = service.buildExportPayload(
        jobs,
        exportedAt: DateTime.now(),
      );
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(payload),
      );

      if (!context.mounted) return;
      await Share.shareXFiles(
        [XFile(file.path)],
        text: '导出 ${failures.length} 条 AI 失败日志（已脱敏）',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败日志失败: $e')),
        );
      }
    }
  }

  Future<void> _backfillClassification(
    BuildContext context,
    WidgetRef ref,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('正在为未关联知识点的错题补分类…')),
    );
    try {
      final report = await ref
          .read(questionClassificationServiceProvider)
          .classifyUnlinkedQuestions();
      invalidateQuestionList(ref);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text('补分类完成'),
          content: Text(
            report.failures.isEmpty
                ? report.summary
                : '${report.summary}\n\n${report.failures.join('\n')}',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('知道了'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (!context.mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('补分类失败：$error')),
      );
    }
  }

  Future<void> _exportQuestions(
      BuildContext context, List<QuestionRecord> questions) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final exportDir = Directory('${dir.path}/exports');
      if (!exportDir.existsSync()) {
        await exportDir.create(recursive: true);
      }

      final now = DateTime.now();
      final ms = now.millisecond;
      final filename = 'wrong_notebook_$ms.json';
      final file = File('${exportDir.path}/$filename');

      final list = questions.map(_questionToJson).toList();
      file.writeAsStringSync(const JsonEncoder.withIndent('  ').convert(list));

      if (!context.mounted) return;
      await Share.shareXFiles([XFile(file.path)],
          text: '导出 ${questions.length} 道错题');
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败: $e')),
        );
      }
    }
  }

  Map<String, dynamic> _questionToJson(QuestionRecord q) => q.toJson();

  Future<void> _exportFullBackup(BuildContext context, WidgetRef ref) async {
    try {
      final service = ref.read(backupServiceProvider);
      final result = await service.exportBackup();
      final dir = await getApplicationDocumentsDirectory();
      final exportDir = Directory('${dir.path}/exports');
      await exportDir.create(recursive: true);
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .replaceFirst('Z', '');
      final file =
          File('${exportDir.path}/wrong_notebook_backup_$timestamp.json.gz');
      await file.writeAsBytes(result.bytes, flush: true);
      if (!context.mounted) return;
      if (!result.summary.isComplete) {
        final missing = result.summary.missingImagePaths;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('备份不完整'),
            content: Text(
              '有 ${missing.length} 张图片文件缺失，备份已包含缺失清单，'
              '但仍可在当前设备导出使用（恢复时会被拒绝）：\n'
              '${missing.take(5).join('\n')}'
              '${missing.length > 5 ? '\n… 等 ${missing.length} 个' : ''}',
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('取消导出'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('仍然分享'),
              ),
            ],
          ),
        );
        if (confirmed != true) {
          await file.delete();
          return;
        }
        if (!context.mounted) return;
      }
      await Share.shareXFiles(
        [XFile(file.path)],
        text: '${result.summary.isComplete ? '完整备份' : '不完整备份'}：'
            '${result.summary.questionCount} 道错题，'
            '${result.summary.imageCount} 张图片'
            '${result.summary.isComplete ? '' : '（缺少 ${result.summary.missingImagePaths.length} 张图片）'}',
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('备份失败: $e')),
        );
      }
    }
  }

  Future<void> _restoreFullBackup(BuildContext context, WidgetRef ref) async {
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.custom, allowedExtensions: ['gz']);
      if (result == null || result.files.isEmpty) return;
      final path = result.files.first.path;
      if (path == null) return;
      final bytes = await File(path).readAsBytes();
      if (!context.mounted) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('确认恢复备份'),
          content: const Text(
            '恢复备份会覆盖当前错题、练习、作答记录、试卷与相关设置'
            '（保留 AI 服务商配置与种子知识体系）。此操作不可撤销，是否继续？',
          ),
          actions: <Widget>[
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('恢复'),
            ),
          ],
        ),
      );
      if (confirmed != true) return;
      final summary =
          await ref.read(backupServiceProvider).restoreBackup(bytes);
      invalidateQuestionList(ref);
      ref.invalidate(scanTaskCountProvider);
      ref.invalidate(failedAnalysisTaskCountProvider);
      ref.read(currentQuestionProvider.notifier).state = null;
      ref.read(currentQuestionSplitSessionProvider.notifier).state = null;
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '已恢复：${summary.questionCount} 道错题、'
            '${summary.exerciseCount} 道练习、${summary.attemptCount} 条作答、'
            '${summary.paperCount} 份试卷',
          ),
        ),
      );
    } on BackupException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('恢复失败：${e.message}')),
        );
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('恢复失败: $e')),
        );
      }
    }
  }

  Future<void> _importQuestions(BuildContext context, WidgetRef ref) async {
    try {
      final result = await FilePicker.platform
          .pickFiles(type: FileType.custom, allowedExtensions: ['json']);
      if (result == null || result.files.isEmpty) return;

      final file = File(result.files.first.path!);
      final content = await file.readAsString();
      final list = jsonDecode(content) as List;
      final repo = ref.read(questionRepositoryProvider);
      int imported = 0;
      final importedRecords = <QuestionRecord>[];

      for (final item in list) {
        final map = item as Map<String, dynamic>;
        final record = _jsonToQuestion(map);
        if (record != null) {
          await repo.saveDraft(record);
          importedRecords.add(record);
          imported++;
        }
      }
      if (importedRecords.isNotEmpty) {
        for (final record in importedRecords) {
          try {
            await ref.read(wrongWordsServiceProvider).saveForQuestion(record);
          } catch (e) {
            if (context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('导入题错字记录保存失败：$e')),
              );
            }
          }
        }
        try {
          // 与其它保存入口一致：分类/待整理确定后再做图片后处理。
          await ref.read(questionClassificationRunnerProvider)(importedRecords);
        } catch (e) {
          if (context.mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('导入题知识点分类待处理：$e')),
            );
          }
        }
      }

      invalidateQuestionList(ref);

      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('成功导入 $imported 道错题')),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导入失败: $e')),
        );
      }
    }
  }

  QuestionRecord? _jsonToQuestion(Map<String, dynamic> map) {
    try {
      return QuestionRecord.fromJson(map);
    } catch (_) {
      return null;
    }
  }

  Future<void> _confirmClearAll(
      BuildContext context, WidgetRef ref, int questionCount) async {
    final taskCount =
        await ref.read(scanTaskLifecycleServiceProvider).countTasks();
    if (!context.mounted) return;
    if (questionCount == 0 && taskCount == 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('没有可清空的数据')),
      );
      return;
    }
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认清空'),
        content: Text(
          '确定要删除 $questionCount 道错题和 $taskCount 条扫题记录吗？此操作不可恢复。',
        ),
        actions: <Widget>[
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('取消')),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _clearAllData(ref, context, taskCount: taskCount);
            },
            child: const Text('清空', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _clearAllData(
    WidgetRef ref,
    BuildContext context, {
    required int taskCount,
  }) async {
    final repo = ref.read(questionRepositoryProvider);
    final all = await repo.listAll();
    await ref.read(scanTaskLifecycleServiceProvider).clearAllTasks();
    final failures = <String>[];
    for (final q in all) {
      try {
        // C5：每题独立事务，图片与导入草稿由仓库删除流程清理。
        await repo.delete(q.id);
      } catch (e) {
        failures.add('${q.id}：$e');
      }
    }
    await ref.read(reviewLogRepositoryProvider).clear();
    invalidateQuestionList(ref);
    ref.invalidate(scanTaskCountProvider);
    ref.read(currentQuestionProvider.notifier).state = null;
    ref.read(currentQuestionSplitSessionProvider.notifier).state = null;

    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failures.isEmpty
                ? '已清空 ${all.length} 道错题和 $taskCount 条扫题记录'
                : '已清空 ${all.length - failures.length} 道，'
                    '${failures.length} 道失败：${failures.join('；')}',
          ),
        ),
      );
    }
  }
}

class _DataCard extends StatelessWidget {
  const _DataCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
    this.trailingWidget,
    this.iconColor,
    this.titleColor,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? trailing;
  final Widget? trailingWidget;
  final Color? iconColor;
  final Color? titleColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final effectiveIconColor = iconColor ?? colorScheme.onSurfaceVariant;

    return Material(
      color: colorScheme.surface,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: colorScheme.outlineVariant),
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 24, color: effectiveIconColor),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(title, style: _titleStyle(context, color: titleColor)),
                    if (subtitle != null) ...<Widget>[
                      const SizedBox(height: 4),
                      Text(subtitle!, style: _subtitleStyle(context)),
                    ],
                  ],
                ),
              ),
              if (trailingWidget != null)
                trailingWidget!
              else if (trailing != null)
                Text(trailing!, style: _trailingStyle(context))
              else if (onTap != null)
                Icon(
                  CupertinoIcons.chevron_right,
                  size: 22,
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

TextStyle _titleStyle(BuildContext context, {Color? color}) {
  final colorScheme = Theme.of(context).colorScheme;
  return TextStyle(
      fontSize: AppFontSizes.caption,
      fontWeight: FontWeight.w500,
      color: color ?? colorScheme.onSurface);
}

TextStyle _subtitleStyle(BuildContext context) {
  final colorScheme = Theme.of(context).colorScheme;
  return TextStyle(
      fontSize: AppFontSizes.caption,
      color: colorScheme.onSurfaceVariant,
      height: 1.35);
}

TextStyle _trailingStyle(BuildContext context) {
  final colorScheme = Theme.of(context).colorScheme;
  return TextStyle(
      fontSize: AppFontSizes.secondary,
      fontWeight: FontWeight.w600,
      color: colorScheme.onSurface);
}
