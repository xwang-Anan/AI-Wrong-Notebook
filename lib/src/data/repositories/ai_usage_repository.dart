import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/ai_usage_recorder.dart';

/// 将每次 AI 响应的 token 用量写入数据库；写入失败由调用方兜底，不阻塞业务。
class DriftAiUsageRecorder implements AiUsageRecorder {
  DriftAiUsageRecorder(this.db, {this.onRecorded});

  final AppDatabase db;

  /// W2：写入成功后回调（providers 注入 invalidate 汇总）。
  final void Function()? onRecorded;

  @override
  Future<void> record(AiUsageRecord record) async {
    await db.into(db.aiUsageLogs).insert(
          AiUsageLogsCompanion.insert(
            createdAt: record.createdAt,
            providerId: Value(record.providerId),
            providerName: Value(record.providerName),
            model: Value(record.model),
            taskType: record.task.code,
            inputTokens: Value(record.inputTokens),
            outputTokens: Value(record.outputTokens),
            totalTokens: Value(record.totalTokens),
            isTruncationRetry: Value(record.isTruncationRetry),
          ),
        );
    onRecorded?.call();
  }
}

/// 用量记录的读取入口，供数据管理页与统计/测试使用。
class AiUsageRepository {
  AiUsageRepository(this.db);

  final AppDatabase db;

  Future<List<AiUsageLog>> recent({int limit = 500}) {
    final query = db.select(db.aiUsageLogs)
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    if (limit > 0) query.limit(limit);
    return query.get();
  }

  Future<List<AiUsageLog>> between(DateTime start, DateTime end) {
    return (db.select(db.aiUsageLogs)
          ..where(
            (t) =>
                t.createdAt.isBiggerOrEqualValue(start) &
                t.createdAt.isSmallerThanValue(end),
          )
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  /// 读取全部记录的领域模型，供数据管理统计（V3）使用。
  Future<List<AiUsageRecord>> allRecords() async {
    final rows = await recent(limit: 0);
    return rows
        .map(
          (row) => AiUsageRecord(
            createdAt: row.createdAt,
            providerId: row.providerId,
            providerName: row.providerName,
            model: row.model,
            task: AiUsageTask.fromCode(row.taskType),
            inputTokens: row.inputTokens,
            outputTokens: row.outputTokens,
            totalTokens: row.totalTokens,
            isTruncationRetry: row.isTruncationRetry,
          ),
        )
        .toList();
  }
}
