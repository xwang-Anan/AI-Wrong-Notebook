import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import '../../app/theme/design_tokens.dart';

class StatsBarChart extends StatelessWidget {
  const StatsBarChart({
    super.key,
    required this.total,
    required this.mastered,
    required this.reviewing,
    required this.newQ,
  });

  final int total;
  final int mastered;
  final int reviewing;
  final int newQ;

  static const _colors = {
    MasteryLevel.mastered: Color(0xFF0B6B2E),
    MasteryLevel.reviewing: Color(0xFF8A4B00),
    MasteryLevel.newQuestion: Color(0xFF444444),
  };

  static const _labels = {
    MasteryLevel.mastered: '已掌握',
    MasteryLevel.reviewing: '复习中',
    MasteryLevel.newQuestion: '新增',
  };

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    // 墨水屏不用 fl_chart：没有柱体动画、没有抗锯齿圆角，
    // 纯 Container 画的柱子边缘锐利，也不会每次重绘都闪一下。
    if (isEinkMode(context)) {
      return _EinkStatsBars(
        mastered: mastered,
        reviewing: reviewing,
        newQ: newQ,
      );
    }
    final maxY =
        [mastered, reviewing, newQ].reduce((a, b) => a > b ? a : b).toDouble();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          height: 160,
          child: BarChart(
            BarChartData(
              alignment: BarChartAlignment.spaceAround,
              maxY: maxY < 1 ? 5 : maxY * 1.3,
              barTouchData: BarTouchData(
                enabled: total > 0,
                touchTooltipData: BarTouchTooltipData(
                  getTooltipColor: (_) => const Color(0xFF1E293B),
                  tooltipRoundedRadius: 6,
                  getTooltipItem: (group, groupIndex, rod, rodIndex) {
                    final level = MasteryLevel.values[group.x.toInt()];
                    return BarTooltipItem(
                      '${_labels[level]}\n${rod.toY.toInt()} 题',
                      const TextStyle(color: Colors.white, fontSize: AppFontSizes.caption),
                    );
                  },
                ),
              ),
              titlesData: FlTitlesData(
                show: true,
                bottomTitles: AxisTitles(
                  sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (value, meta) {
                      final level = MasteryLevel.values[value.toInt()];
                      return Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          _labels[level]!,
                          style: TextStyle(
                            fontSize: AppFontSizes.caption,
                            color: colorScheme.onSurface,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      );
                    },
                    reservedSize: 32,
                  ),
                ),
                leftTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                topTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles:
                    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
              gridData: const FlGridData(show: false),
              borderData: FlBorderData(show: false),
              barGroups: <BarChartGroupData>[
                BarChartGroupData(
                  x: MasteryLevel.newQuestion.index,
                  barRods: [
                    BarChartRodData(
                      toY: newQ.toDouble(),
                      color: _colors[MasteryLevel.newQuestion],
                      width: 28,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ],
                ),
                BarChartGroupData(
                  x: MasteryLevel.reviewing.index,
                  barRods: [
                    BarChartRodData(
                      toY: reviewing.toDouble(),
                      color: _colors[MasteryLevel.reviewing],
                      width: 28,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ],
                ),
                BarChartGroupData(
                  x: MasteryLevel.mastered.index,
                  barRods: [
                    BarChartRodData(
                      toY: mastered.toDouble(),
                      color: _colors[MasteryLevel.mastered],
                      width: 28,
                      borderRadius:
                          const BorderRadius.vertical(top: Radius.circular(6)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: <Widget>[
            _LegendDot(
                color: _colors[MasteryLevel.newQuestion]!, label: '新增 ($newQ)'),
            const SizedBox(width: 16),
            _LegendDot(
                color: _colors[MasteryLevel.reviewing]!,
                label: '复习中 ($reviewing)'),
            const SizedBox(width: 16),
            _LegendDot(
                color: _colors[MasteryLevel.mastered]!,
                label: '已掌握 ($mastered)'),
          ],
        ),
      ],
    );
  }
}

class _EinkStatsBars extends StatelessWidget {
  const _EinkStatsBars({
    required this.mastered,
    required this.reviewing,
    required this.newQ,
  });

  final int mastered;
  final int reviewing;
  final int newQ;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final maxValue = [mastered, reviewing, newQ]
        .reduce((a, b) => a > b ? a : b)
        .clamp(1, 1 << 30);

    Widget bar(String label, int value, Color color) {
      final ratio = value / maxValue;
      return Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: <Widget>[
            Text(
              '$value',
              style: TextStyle(
                fontSize: AppFontSizes.body,
                fontWeight: FontWeight.w700,
                color: colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Container(
              height: 12 + 96 * ratio,
              width: 40,
              decoration: BoxDecoration(
                color: color,
                border: Border.all(color: colorScheme.outline, width: 1.5),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              label,
              style: TextStyle(
                fontSize: AppFontSizes.caption,
                fontWeight: FontWeight.w500,
                color: colorScheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: SizedBox(
        height: 190,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            bar('新增', newQ, StatsBarChart._colors[MasteryLevel.newQuestion]!),
            bar('复习中', reviewing,
                StatsBarChart._colors[MasteryLevel.reviewing]!),
            bar('已掌握', mastered,
                StatsBarChart._colors[MasteryLevel.mastered]!),
          ],
        ),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(
          width: 10,
          height: 10,
          decoration: BoxDecoration(
              color: color, borderRadius: BorderRadius.circular(5)),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(fontSize: AppFontSizes.caption, color: colorScheme.onSurface),
        ),
      ],
    );
  }
}

class StatsGrid extends StatelessWidget {
  const StatsGrid({
    super.key,
    required this.total,
    required this.todayNew,
    required this.pending,
    required this.mastered,
    this.onTotalTap,
    this.onTodayNewTap,
    this.onPendingTap,
    this.onMasteredTap,
  });

  final int total;
  final int todayNew;
  final int pending;
  final int mastered;
  final VoidCallback? onTotalTap;
  final VoidCallback? onTodayNewTap;
  final VoidCallback? onPendingTap;
  final VoidCallback? onMasteredTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      children: <Widget>[
        Row(
          children: <Widget>[
            Expanded(
              child: _StatCard(
                label: '题库总量',
                value: '$total',
                bg: const Color(0xFFEFF6FF),
                darkBg: const Color(0xFF2563EB).withValues(alpha: 0.14),
                border: const Color(0xFFBFDBFE),
                darkBorder: const Color(0xFF2563EB).withValues(alpha: 0.35),
                text: const Color(0xFF2563EB),
                onTap: onTotalTap,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                label: '今日新增',
                value: '$todayNew',
                bg: const Color(0xFFF9FAFB),
                darkBg: colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
                border: const Color(0xFFE5E7EB),
                darkBorder:
                    colorScheme.onSurfaceVariant.withValues(alpha: 0.28),
                text: isDark
                    ? colorScheme.onSurfaceVariant
                    : const Color(0xFF6B7280),
                onTap: onTodayNewTap,
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: <Widget>[
            Expanded(
              child: _StatCard(
                label: '已掌握',
                value: '$mastered',
                bg: const Color(0xFFF0FDF4),
                darkBg: const Color(0xFF16A34A).withValues(alpha: 0.14),
                border: const Color(0xFFBBF7D0),
                darkBorder: const Color(0xFF16A34A).withValues(alpha: 0.35),
                text: const Color(0xFF16A34A),
                onTap: onMasteredTap,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: _StatCard(
                label: '待复习',
                value: '$pending',
                bg: const Color(0xFFFFF7ED),
                darkBg: const Color(0xFFEA580C).withValues(alpha: 0.14),
                border: const Color(0xFFFED7AA),
                darkBorder: const Color(0xFFEA580C).withValues(alpha: 0.35),
                text: const Color(0xFFEA580C),
                onTap: onPendingTap,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.bg,
    required this.darkBg,
    required this.border,
    required this.darkBorder,
    required this.text,
    this.onTap,
  });

  final String label;
  final String value;
  final Color bg;
  final Color darkBg;
  final Color border;
  final Color darkBorder;
  final Color text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final eink = isEinkMode(context);

    return Material(
      color: eink ? colorScheme.surface : (isDark ? darkBg : bg),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: eink
              ? colorScheme.outline
              : (isDark ? darkBorder : border),
          width: eink ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            children: <Widget>[
              Text(
                value,
                style: TextStyle(
                  fontSize: AppFontSizes.sectionTitle,
                  fontWeight: FontWeight.bold,
                  color: eink ? colorScheme.onSurface : text,
                ),
              ),
              const SizedBox(height: 2),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(label,
                      style: TextStyle(
                          fontSize: AppFontSizes.caption,
                          fontWeight: FontWeight.w500,
                          color: eink ? colorScheme.onSurface : text,
                          // 墨水屏保留语义色的 4px 色条即可，文字用纯黑。
                          )),
                  if (onTap != null) ...<Widget>[
                    const SizedBox(width: 2),
                    Icon(Icons.chevron_right,
                        size: 14,
                        color: eink ? colorScheme.onSurface : text),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
