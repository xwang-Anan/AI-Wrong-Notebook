import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';

/// 用量汇总（V3）。
class AiUsageTotals {
  const AiUsageTotals({
    this.inputTokens = 0,
    this.outputTokens = 0,
    this.totalTokens = 0,
    this.calls = 0,
    this.unknownCalls = 0,
  });

  final int inputTokens;
  final int outputTokens;
  final int totalTokens;
  final int calls;
  final int unknownCalls;

  bool get isEmpty => calls == 0;
}

/// 按服务商/模型或任务类型拆分的用量。
class AiUsageBreakdown {
  const AiUsageBreakdown({
    required this.label,
    required this.totals,
  });

  final String label;
  final AiUsageTotals totals;
}

/// 最近 30 天中的某一天用量。
class AiUsageDay {
  const AiUsageDay({
    required this.date,
    required this.totals,
  });

  final DateTime date;
  final AiUsageTotals totals;
}

class AiUsageSummary {
  const AiUsageSummary({
    required this.today,
    required this.month,
    required this.all,
    required this.byProviderModel,
    required this.byTask,
    required this.daily,
  });

  final AiUsageTotals today;
  final AiUsageTotals month;
  final AiUsageTotals all;
  final List<AiUsageBreakdown> byProviderModel;
  final List<AiUsageBreakdown> byTask;
  final List<AiUsageDay> daily;

  bool get isEmpty => all.calls == 0;
}

class _MutableTotals {
  int input = 0;
  int output = 0;
  int total = 0;
  int calls = 0;
  int unknown = 0;

  void add(AiUsageRecord record) {
    calls++;
    final input = record.inputTokens;
    final output = record.outputTokens;
    var totalValue = record.totalTokens;
    if (totalValue == null && input != null && output != null) {
      totalValue = input + output;
    }
    if (input == null && output == null && totalValue == null) {
      unknown++;
    }
    inputTokens += input ?? 0;
    outputTokens += output ?? 0;
    totalTokens += totalValue ?? 0;
  }

  int inputTokens = 0;
  int outputTokens = 0;
  int totalTokens = 0;

  AiUsageTotals freeze() => AiUsageTotals(
        inputTokens: inputTokens,
        outputTokens: outputTokens,
        totalTokens: totalTokens,
        calls: calls,
        unknownCalls: unknown,
      );
}

/// 把用量记录汇总为数据管理页所需的今日/本月/累计、按服务商与模型、
/// 按任务类型、最近 30 天趋势。未知用量不伪造为 0，但会单独计数。
AiUsageSummary buildAiUsageSummary(
  Iterable<AiUsageRecord> records, {
  DateTime? now,
}) {
  final localNow = (now ?? DateTime.now()).toLocal();
  final todayStart = DateTime(localNow.year, localNow.month, localNow.day);
  final monthStart = DateTime(localNow.year, localNow.month);
  final firstDay = todayStart.subtract(const Duration(days: 29));

  final all = _MutableTotals();
  final today = _MutableTotals();
  final month = _MutableTotals();
  final providerModel = <String, _MutableTotals>{};
  final tasks = <String, _MutableTotals>{};
  final days = <DateTime, _MutableTotals>{
    for (var i = 0; i < 30; i++)
      DateTime(
        firstDay.year,
        firstDay.month,
        firstDay.day + i,
      ): _MutableTotals(),
  };

  for (final record in records) {
    final at = record.createdAt.toLocal();
    all.add(record);
    if (!at.isBefore(todayStart)) {
      today.add(record);
    }
    if (!at.isBefore(monthStart)) {
      month.add(record);
    }
    final provider = record.providerName.trim().isNotEmpty
        ? record.providerName.trim()
        : (record.providerId.trim().isNotEmpty
            ? record.providerId.trim()
            : '未知服务商');
    final model = record.model.trim().isNotEmpty ? record.model.trim() : '未知模型';
    providerModel
        .putIfAbsent('$provider/$model', _MutableTotals.new)
        .add(record);
    tasks.putIfAbsent(record.task.label, _MutableTotals.new).add(record);
    final day = DateTime(at.year, at.month, at.day);
    days[day]?.add(record);
  }

  List<AiUsageBreakdown> toBreakdown(Map<String, _MutableTotals> source) {
    final list = source.entries
        .map((entry) => AiUsageBreakdown(
              label: entry.key,
              totals: entry.value.freeze(),
            ))
        .toList();
    list.sort((a, b) {
      final byTotal = b.totals.totalTokens.compareTo(a.totals.totalTokens);
      if (byTotal != 0) return byTotal;
      return a.label.compareTo(b.label);
    });
    return list;
  }

  return AiUsageSummary(
    today: today.freeze(),
    month: month.freeze(),
    all: all.freeze(),
    byProviderModel: toBreakdown(providerModel),
    byTask: toBreakdown(tasks),
    daily: days.entries
        .map((entry) => AiUsageDay(
              date: entry.key,
              totals: entry.value.freeze(),
            ))
        .toList(),
  );
}
