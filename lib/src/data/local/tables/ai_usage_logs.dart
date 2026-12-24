import 'package:drift/drift.dart';

/// V2：每次实际 AI 响应的 token 用量（不保存 prompt 或学生原文）。
class AiUsageLogs extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get createdAt => dateTime()();
  TextColumn get providerId => text().withDefault(const Constant(''))();
  TextColumn get providerName => text().withDefault(const Constant(''))();
  TextColumn get model => text().withDefault(const Constant(''))();
  TextColumn get taskType => text()();
  IntColumn get inputTokens => integer().nullable()();
  IntColumn get outputTokens => integer().nullable()();
  IntColumn get totalTokens => integer().nullable()();
  BoolColumn get isTruncationRetry =>
      boolean().withDefault(const Constant(false))();
}
