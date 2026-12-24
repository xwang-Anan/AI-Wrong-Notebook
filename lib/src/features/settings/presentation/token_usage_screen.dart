import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_stats.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';

/// V3：Token 消耗详情。墨水屏友好：无动画、静态条形图。
class TokenUsageScreen extends ConsumerWidget {
  const TokenUsageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final summaryAsync = ref.watch(aiUsageSummaryProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Token 消耗'),
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: summaryAsync.when(
        data: (summary) {
          if (summary.isEmpty) {
            return const Center(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text(
                  '暂无 Token 记录\n从本版本起开始记录，历史无数据。',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.all(16),
            children: <Widget>[
              _TotalsRow(summary: summary),
              const SizedBox(height: 16),
              const _SectionTitle('按服务商 / 模型'),
              ...summary.byProviderModel.map(
                (item) => _BreakdownRow(item: item),
              ),
              const SizedBox(height: 16),
              const _SectionTitle('按任务类型'),
              ...summary.byTask.map(
                (item) => _BreakdownRow(item: item),
              ),
              const SizedBox(height: 16),
              const _SectionTitle('最近 30 天'),
              _DailyBars(days: summary.daily),
            ],
          );
        },
        loading: () => const Center(child: Text('统计中…')),
        error: (error, _) => Center(child: Text('加载失败：$error')),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: const TextStyle(
          fontSize: AppFontSizes.secondary,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class _TotalsRow extends StatelessWidget {
  const _TotalsRow({required this.summary});

  final AiUsageSummary summary;

  @override
  Widget build(BuildContext context) {
    final items = <(String, AiUsageTotals)>[
      ('今日', summary.today),
      ('本月', summary.month),
      ('累计', summary.all),
    ];
    return Column(
      children: <Widget>[
        Row(
          children: items
              .map(
                (item) => Expanded(
                  child: _TotalCard(title: item.$1, totals: item.$2),
                ),
              )
              .toList(),
        ),
        if (summary.all.unknownCalls > 0)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '另有 ${summary.all.unknownCalls} 次请求服务商未返回用量，已单独计数。',
                style: TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _TotalCard extends StatelessWidget {
  const _TotalCard({required this.title, required this.totals});

  final String title;
  final AiUsageTotals totals;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 3),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${totals.totalTokens}',
            style: const TextStyle(
              fontSize: AppFontSizes.secondary,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '输入 ${totals.inputTokens} · 输出 ${totals.outputTokens}',
            style: TextStyle(
              fontSize: 10,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _BreakdownRow extends StatelessWidget {
  const _BreakdownRow({required this.item});

  final AiUsageBreakdown item;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Text(
              item.label,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${item.totals.totalTokens}',
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 8),
          Text(
            '入 ${item.totals.inputTokens} / 出 ${item.totals.outputTokens}',
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _DailyBars extends StatelessWidget {
  const _DailyBars({required this.days});

  final List<AiUsageDay> days;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final maxTotal = days.fold<int>(
      0,
      (max, day) => day.totals.totalTokens > max ? day.totals.totalTokens : max,
    );
    return Column(
      key: const Key('token-usage-bars'),
      children: <Widget>[
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: <Widget>[
              for (var i = 0; i < days.length; i++)
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 1),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: <Widget>[
                        Container(
                          height: maxTotal == 0
                              ? 2
                              : 4 +
                                  (days[i].totals.totalTokens / maxTotal) * 88,
                          decoration: BoxDecoration(
                            color: days[i].totals.totalTokens == 0
                                ? colorScheme.outlineVariant
                                : colorScheme.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 4),
        Row(
          children: <Widget>[
            for (var i = 0; i < days.length; i++)
              Expanded(
                child: i % 5 == 0 || i == days.length - 1
                    ? Text(
                        '${days[i].date.month}/${days[i].date.day}',
                        style: TextStyle(
                          fontSize: 8,
                          color: colorScheme.onSurfaceVariant,
                        ),
                        textAlign: TextAlign.center,
                        maxLines: 1,
                      )
                    : const SizedBox.shrink(),
              ),
          ],
        ),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerRight,
          child: Text(
            '峰值 $maxTotal token',
            style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}
