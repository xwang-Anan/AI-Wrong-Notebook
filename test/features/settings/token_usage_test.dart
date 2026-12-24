import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/ai_usage_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_stats.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/token_usage_screen.dart';

AiUsageRecord _record({
  required DateTime at,
  int? input = 10,
  int? output = 5,
  int? total = 15,
  String provider = 'DeepSeek',
  String model = 'deepseek-chat',
  AiUsageTask task = AiUsageTask.analysis,
}) {
  return AiUsageRecord(
    createdAt: at,
    providerId: provider.toLowerCase(),
    providerName: provider,
    model: model,
    task: task,
    inputTokens: input,
    outputTokens: output,
    totalTokens: total,
    isTruncationRetry: false,
  );
}

void main() {
  final now = DateTime(2026, 12, 24, 12);

  test('V3 汇总：今日/本月/累计、入出拆分、按服务商模型与任务、最近30天', () {
    final records = <AiUsageRecord>[
      _record(at: DateTime(2026, 12, 24, 9)),
      _record(
        at: DateTime(2026, 12, 10),
        provider: 'Kimi',
        model: 'k3.2-flash',
        task: AiUsageTask.vision,
        input: 100,
        output: 50,
        total: 150,
      ),
      _record(at: DateTime(2026, 11, 30), input: 7, output: 3, total: 10),
      _record(
        at: DateTime(2026, 11, 20),
        input: null,
        output: null,
        total: null,
        task: AiUsageTask.other,
      ),
    ];

    final summary = buildAiUsageSummary(records, now: now);

    expect(summary.today.calls, 1);
    expect(summary.today.inputTokens, 10);
    expect(summary.today.outputTokens, 5);
    expect(summary.today.totalTokens, 15);
    expect(summary.month.calls, 2);
    expect(summary.month.totalTokens, 165);
    expect(summary.all.calls, 4);
    expect(summary.all.inputTokens, 117);
    expect(summary.all.outputTokens, 58);
    expect(summary.all.totalTokens, 175);
    expect(summary.all.unknownCalls, 1);
    expect(summary.byProviderModel.first.label, 'Kimi/k3.2-flash');
    expect(summary.byProviderModel.first.totals.totalTokens, 150);
    expect(
      summary.byTask.map((e) => e.label),
      containsAll(<String>['分析', '识图', '其他']),
    );
    expect(summary.daily, hasLength(30));
    expect(summary.daily.last.totals.totalTokens, 15);
    expect(summary.daily.last.date, DateTime(2026, 12, 24));
  });

  test('V3 汇总：无 total 时用输入+输出，缺 usage 不确定为 0', () {
    final summary = buildAiUsageSummary(
      <AiUsageRecord>[
        _record(at: now, input: 3, output: 4, total: null),
        _record(at: now, input: null, output: null, total: null),
      ],
      now: now,
    );
    expect(summary.all.totalTokens, 7);
    expect(summary.all.unknownCalls, 1);
  });

  test('V3 落表数据与汇总一致', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final recorder = DriftAiUsageRecorder(db);
    await recorder.record(_record(at: DateTime(2026, 12, 24, 9)));
    await recorder.record(
      _record(
        at: DateTime(2026, 12, 23, 9),
        input: 20,
        output: 10,
        total: 30,
      ),
    );
    final rows = await AiUsageRepository(db).allRecords();
    final summary = buildAiUsageSummary(rows, now: now);
    expect(rows, hasLength(2));
    expect(summary.all.calls, 2);
    expect(summary.all.totalTokens, 45);
    expect(summary.all.inputTokens, 30);
    expect(summary.all.outputTokens, 15);
  });

  testWidgets('V3 空状态文案与明细展示', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: <Override>[
          aiUsageSummaryProvider.overrideWith((ref) async {
            return const AiUsageSummary(
              today: AiUsageTotals(),
              month: AiUsageTotals(),
              all: AiUsageTotals(),
              byProviderModel: <AiUsageBreakdown>[],
              byTask: <AiUsageBreakdown>[],
              daily: <AiUsageDay>[],
            );
          }),
        ],
        child: const MaterialApp(home: TokenUsageScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('从本版本起开始记录，历史无数据'), findsOneWidget);

    final summary = buildAiUsageSummary(
      <AiUsageRecord>[
        _record(at: DateTime(2026, 12, 24, 9)),
        _record(
          at: DateTime(2026, 12, 23, 9),
          provider: 'Kimi',
          model: 'k3.2-flash',
          task: AiUsageTask.vision,
          input: 100,
          output: 50,
          total: 150,
        ),
      ],
      now: now,
    );
    await tester.pumpWidget(
      ProviderScope(
        key: UniqueKey(),
        overrides: <Override>[
          aiUsageSummaryProvider.overrideWith((ref) async => summary),
        ],
        child: const MaterialApp(home: TokenUsageScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Kimi/k3.2-flash'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('Kimi/k3.2-flash'), findsOneWidget);
    expect(find.text('识图'), findsOneWidget);
    expect(find.text('165'), findsWidgets);
    expect(find.byKey(const Key('token-usage-bars')), findsOneWidget);
  });
}
