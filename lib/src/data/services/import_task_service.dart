import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 4.8：导入任务模式。
///
/// - [review]：导入前人工校对（默认），AI 结果先保存为草稿，用户确认后再入库；
/// - [auto]：AI 校对/解析完成后直接入库。
enum ImportTaskMode {
  review,
  auto;

  static ImportTaskMode parse(String? raw) {
    return ImportTaskMode.values.firstWhere(
      (m) => m.name == (raw ?? '').trim(),
      orElse: () => ImportTaskMode.review,
    );
  }
}

/// 4.8：导入任务（`import_tasks`）的幂等受理、解析/保存两阶段状态流转。
///
/// - 同一 `clientRequestId` 重复提交只会返回同一条任务（幂等）；
/// - 任务状态：analyzing（AI 解析中）→ review（草稿待校对）→ saving（落库中）
///   → saved（已入库）/ failed；执行者领取后进入 claimed（带租约心跳）；
/// - `saving` 失败的草稿保留，重试只重新落库、不重新调用 AI；
/// - 心跳 `heartbeatAt` 用于区分长时间无进展的任务（可重置/重试）；
/// - `readAt` 表示用户已查看校对结果。
class ImportTaskService {
  ImportTaskService(this.db, {DateTime Function()? clock, Uuid? uuid})
      : _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  final AppDatabase db;
  final DateTime Function() _clock;
  final Uuid _uuid;

  static const String statusAnalyzing = 'analyzing';
  static const String statusClaimed = 'claimed';
  static const String statusReview = 'review';
  static const String statusSaving = 'saving';
  static const String statusSaved = 'saved';
  static const String statusFailed = 'failed';

  static const String modeReview = 'review';
  static const String modeAuto = 'auto';

  /// 4.8：设置项键名——导入前人工校对（默认开启）。
  static const String reviewBeforeSaveSettingKey = 'import_review_before_save';

  /// 读取“导入前人工校对”设置：默认 true（review），关闭时为 auto。
  Future<ImportTaskMode> defaultMode() async {
    final row = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals(reviewBeforeSaveSettingKey)))
        .getSingleOrNull();
    final raw = (row?.value ?? '').trim().toLowerCase();
    if (raw == 'false' || raw == '0' || raw == 'off') {
      return ImportTaskMode.auto;
    }
    return ImportTaskMode.review;
  }

  /// 幂等受理：若已存在相同 clientRequestId 的任务则直接返回该任务。
  ///
  /// [mode] 默认 `review`（导入前人工校对）。
  Future<ImportTaskRow> enqueue({
    required String clientRequestId,
    ImportTaskMode mode = ImportTaskMode.review,
    String? inputJson,
  }) async {
    return db.transaction(() async {
      final existing = await (db.select(db.importTasks)
            ..where((t) => t.clientRequestId.equals(clientRequestId)))
          .getSingleOrNull();
      if (existing != null) return existing;
      final now = _clock();
      final id = _uuid.v4();
      await db.into(db.importTasks).insert(
            ImportTasksCompanion.insert(
              id: id,
              clientRequestId: clientRequestId,
              mode: Value(mode.name),
              status: const Value(statusAnalyzing),
              inputJson: Value(inputJson ?? '{}'),
              createdAt: now,
              updatedAt: now,
            ),
            mode: InsertMode.insertOrIgnore,
          );
      // 唯一约束兜底：并发事务下若另一条先写入，insertOrIgnore 后直接取回已有任务。
      return (await (db.select(db.importTasks)
            ..where((t) => t.clientRequestId.equals(clientRequestId)))
          .getSingle());
    });
  }

  /// 原子领取最早入队的 analyzing 任务：状态置为 claimed、写入心跳并增加尝试次数。
  /// 同一任务不会被多个执行者同时领取（条件更新 WHERE status='analyzing'）。
  Future<ImportTaskRow?> claimNext() async {
    return db.transaction(() async {
      while (true) {
        final next = await (db.select(db.importTasks)
              ..where((t) => t.status.equals(statusAnalyzing))
              ..orderBy([(t) => OrderingTerm.asc(t.createdAt)])
              ..limit(1))
            .getSingleOrNull();
        if (next == null) return null;
        final now = _clock();
        final updated = await (db.update(db.importTasks)
              ..where((t) =>
                  t.id.equals(next.id) & t.status.equals(statusAnalyzing)))
            .write(
          ImportTasksCompanion(
            status: const Value(statusClaimed),
            attempts: Value(next.attempts + 1),
            heartbeatAt: Value(now),
            updatedAt: Value(now),
          ),
        );
        if (updated == 1) {
          return (await (db.select(db.importTasks)
                ..where((t) => t.id.equals(next.id)))
              .getSingle());
        }
        // 被其他执行者抢先领取则继续找下一个。
      }
    });
  }

  /// 刷新心跳，避免长任务被当作陈旧任务。
  Future<void> heartbeat(String taskId) async {
    final row = await byId(taskId);
    if (row == null) {
      throw StateError('任务不存在：$taskId');
    }
    if (row.status != statusAnalyzing &&
        row.status != statusClaimed &&
        row.status != statusSaving) {
      throw StateError('任务状态不允许刷新心跳：${row.status}');
    }
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) &
              t.status.isIn(const <String>[
                statusAnalyzing,
                statusClaimed,
                statusSaving,
              ])))
        .write(
      ImportTasksCompanion(
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法刷新心跳：$taskId');
    }
  }

  /// 写入待校对草稿并进入 review 状态。
  Future<void> saveDraft(String taskId, String draftJson) async {
    final row = await byId(taskId);
    if (row == null) {
      throw StateError('任务不存在：$taskId');
    }
    if (row.status != statusAnalyzing && row.status != statusClaimed) {
      throw StateError('任务当前状态不允许写入草稿：${row.status}');
    }
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) &
              t.status.isIn(const <String>[statusAnalyzing, statusClaimed])))
        .write(
      ImportTasksCompanion(
        draftJson: Value(draftJson),
        status: const Value(statusReview),
        errorCode: const Value(null),
        finishedAt: const Value(null),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法写入草稿：$taskId');
    }
  }

  /// 用户确认校对，开始落库（saving）。
  Future<void> beginSaving(String taskId) async {
    final row = await byId(taskId);
    if (row == null) {
      throw StateError('任务不存在：$taskId');
    }
    if (row.status != statusReview && row.status != statusSaving) {
      throw StateError('任务当前状态不允许开始落库：${row.status}');
    }
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) &
              t.status.isIn(const <String>[statusReview, statusSaving])))
        .write(
      ImportTasksCompanion(
        status: const Value(statusSaving),
        errorCode: const Value(null),
        finishedAt: const Value(null),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法开始落库：$taskId');
    }
  }

  /// 落库成功，任务完成（saved）。保存草稿内容不会被清空，便于追溯。
  Future<void> complete(String taskId) async {
    final row = await byId(taskId);
    if (row == null) {
      throw StateError('任务不存在：$taskId');
    }
    if (row.status != statusSaving) {
      throw StateError('任务当前状态不允许完成：${row.status}');
    }
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) & t.status.equals(statusSaving)))
        .write(
      ImportTasksCompanion(
        status: const Value(statusSaved),
        errorCode: const Value(null),
        finishedAt: Value(now),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法完成：$taskId');
    }
  }

  /// 失败回写（保留 errorCode 便于排查；可由 [retry] 重新处理）。
  Future<void> fail(String taskId, {required String errorCode}) async {
    final row = await byId(taskId);
    if (row == null) {
      throw StateError('任务不存在：$taskId');
    }
    if (row.status == statusSaved) {
      throw StateError('已保存的任务不能标记失败');
    }
    if (row.status != statusAnalyzing &&
        row.status != statusClaimed &&
        row.status != statusReview &&
        row.status != statusSaving) {
      throw StateError('任务当前状态不允许标记失败：${row.status}');
    }
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) &
              t.status.isIn(const <String>[
                statusAnalyzing,
                statusClaimed,
                statusReview,
                statusSaving,
              ])))
        .write(
      ImportTasksCompanion(
        status: const Value(statusFailed),
        errorCode: Value(errorCode),
        finishedAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法标记失败：$taskId');
    }
  }

  /// 失败/陈旧任务重试。
  ///
  /// 若失败发生在落库阶段（errorCode 以 `save_` 开头）且已有草稿，只重试落库
  /// （回到 saving），不重新调用 AI；否则回到 analyzing 重新解析。
  Future<void> retry(String taskId) async {
    final row = await byId(taskId);
    if (row == null) return;
    if (row.status == statusSaved) {
      throw StateError('已保存的任务不能重试，避免重复入库');
    }
    if (row.status != statusFailed) {
      throw StateError('只有失败的任务才能重试：${row.status}');
    }
    final now = _clock();
    final draft = (row.draftJson ?? '').trim();
    final savePhase = (row.errorCode ?? '').startsWith('save_') && draft.isNotEmpty;
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) & t.status.equals(statusFailed)))
        .write(
      ImportTasksCompanion(
        status: Value(savePhase ? statusSaving : statusAnalyzing),
        errorCode: const Value(null),
        finishedAt: const Value(null),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    if (updated != 1) {
      throw StateError('任务状态已变化，无法重试：$taskId');
    }
  }

  /// 仅重试落库：要求草稿已存在，不重新调用 AI。
  Future<bool> retrySave(String taskId) async {
    final row = await byId(taskId);
    if (row == null || row.status != statusFailed) return false;
    if ((row.draftJson ?? '').trim().isEmpty) return false;
    if (!(row.errorCode ?? '').startsWith('save_')) return false;
    final now = _clock();
    final updated = await (db.update(db.importTasks)
          ..where((t) =>
              t.id.equals(taskId) & t.status.equals(statusFailed)))
        .write(
      ImportTasksCompanion(
        status: const Value(statusSaving),
        errorCode: const Value(null),
        finishedAt: const Value(null),
        heartbeatAt: Value(now),
        updatedAt: Value(now),
      ),
    );
    return updated == 1;
  }

  /// 标记用户已读校对结果。
  Future<void> markRead(String taskId) async {
    final now = _clock();
    await (db.update(db.importTasks)..where((t) => t.id.equals(taskId))).write(
      ImportTasksCompanion(
        readAt: Value(now),
        updatedAt: Value(now),
      ),
    );
  }

  Future<ImportTaskRow?> byId(String taskId) {
    return (db.select(db.importTasks)..where((t) => t.id.equals(taskId)))
        .getSingleOrNull();
  }

  Future<ImportTaskRow?> byClientRequestId(String clientRequestId) {
    return (db.select(db.importTasks)
          ..where((t) => t.clientRequestId.equals(clientRequestId)))
        .getSingleOrNull();
  }

  Future<List<ImportTaskRow>> listByStatus(String status) {
    return (db.select(db.importTasks)
          ..where((t) => t.status.equals(status))
          ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]))
        .get();
  }

  Future<List<ImportTaskRow>> listReviewQueue() => listByStatus(statusReview);

  Future<List<ImportTaskRow>> listFailed() => listByStatus(statusFailed);

  Future<List<ImportTaskRow>> listPending() {
    return (db.select(db.importTasks)
          ..where((t) => t.status.isIn(const <String>[
                statusAnalyzing,
                statusClaimed,
                statusReview,
                statusSaving,
                statusFailed,
              ]))
          ..orderBy([(t) => OrderingTerm.desc(t.updatedAt)]))
        .get();
  }

  /// 清理长时间无心跳的 analyzing / claimed / saving 任务：
  /// 明确转为 failed（analyzing/claimed → analyze_stale；saving → save_stale 或
  /// save_missing_draft），用户可在收件箱看到失败原因并重试/仅重试落库。
  Future<int> resetStale(int staleMinutes) async {
    return db.transaction(() async {
      final now = _clock();
      final threshold = now.subtract(Duration(minutes: staleMinutes));
      final rows = await (db.select(db.importTasks)
            ..where((t) =>
                t.status.isIn(const <String>[
                  statusAnalyzing,
                  statusClaimed,
                  statusSaving,
                ]) &
                (t.heartbeatAt.isNull() |
                    t.heartbeatAt.isSmallerThanValue(threshold))))
          .get();
      var changed = 0;
      for (final row in rows) {
        final String errorCode;
        if (row.status == statusSaving) {
          errorCode = (row.draftJson ?? '').trim().isEmpty
              ? 'save_missing_draft'
              : 'save_stale';
        } else {
          errorCode = 'analyze_stale';
        }
        final updated = await (db.update(db.importTasks)
              ..where((t) =>
                  t.id.equals(row.id) & t.status.equals(row.status)))
            .write(
          ImportTasksCompanion(
            status: const Value(statusFailed),
            errorCode: Value(errorCode),
            finishedAt: Value(now),
            updatedAt: Value(now),
          ),
        );
        changed += updated;
      }
      return changed;
    });
  }
}
