import 'dart:convert';
import 'dart:io';

import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// T2：存量图片 EXIF 方向迁移报告。
class ImageOrientationMigrationReport {
  ImageOrientationMigrationReport({
    required this.total,
    required this.processed,
    required this.rotated,
    required this.skipped,
    required this.failed,
    required this.pending,
    required this.completedNow,
    required this.failures,
  });

  /// 当前被数据库引用的图片总数。
  final int total;

  /// 本批实际尝试处理的图片数（含失败与本来就正向的）。
  final int processed;

  /// 本批实际扶正并重写的图片数。
  final int rotated;

  /// 本批本来就正向、无需重写的图片数。
  final int skipped;

  /// 本批失败数（仍保留在待办里，下次启动可重试）。
  final int failed;

  /// 迁移完成后（已成功处理）剩余未完成路径数；失败路径也计入。
  final int pending;

  /// 本批新增成功处理的路径数（含正向跳过），用于判断是否继续下一批。
  final int completedNow;

  /// 持久化的失败记录：路径 -> 错误类型与说明。
  final Map<String, String> failures;
}

class _OrientationMigrationState {
  _OrientationMigrationState({
    Set<String>? completed,
    Map<String, String>? failures,
  })  : completed = completed ?? <String>{},
        failures = failures ?? <String, String>{};

  final Set<String> completed;
  final Map<String, String> failures;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'completed': completed.toList()..sort(),
        'failures': failures,
      };

  factory _OrientationMigrationState.fromJson(Map<String, dynamic> json) {
    return _OrientationMigrationState(
      completed: (json['completed'] as List<dynamic>? ?? const <dynamic>[])
          .map((e) => e.toString())
          .toSet(),
      failures: <String, String>{
        for (final entry
            in (json['failures'] as Map<String, dynamic>? ?? const {}).entries)
          entry.key: entry.value.toString(),
      },
    );
  }
}

/// T2：对数据库中引用的存量原图逐批做 EXIF 方向扶正。
///
/// * 处理是幂等的：扶正后重新编码不携带 Orientation 标记，再次运行会跳过；
/// * 每批完成后持久化进度与失败记录；失败项保留在待办中，下次启动可续跑；
/// * 不静默吞掉失败：错误写入 settingsEntries 并返回在报告里。
class ImageOrientationMigrationService {
  ImageOrientationMigrationService(this._db);

  static const String settingsKey = 'image_orientation_migration_v1';

  final AppDatabase _db;
  static bool _startupMigrationScheduled = false;

  /// U6：后台执行存量迁移，不阻塞首启。返回的 Future 供测试/调用方观察结果。
  Future<ImageOrientationMigrationReport> startBackgroundMigration({
    int batchSize = 20,
  }) {
    return migrateAll(batchSize: batchSize);
  }

  /// U6：首启只调度一次后台迁移，失败写入持久化状态并在启动流程提示。
  Future<ImageOrientationMigrationReport>? scheduleStartupMigration({
    int batchSize = 20,
  }) {
    if (_startupMigrationScheduled) return null;
    _startupMigrationScheduled = true;
    return migrateAll(batchSize: batchSize);
  }

  Future<ImageOrientationMigrationReport> migratePending({
    int batchSize = 20,
  }) async {
    final paths = await _collectImagePaths();
    // U6：先恢复上一次原子替换中断留下的备份，再继续方向迁移。
    await recoverOrientationArtifacts(paths);
    final state = await _readState();
    final pending = paths.where((p) => !state.completed.contains(p)).toList();
    final limit = batchSize <= 0 ? pending.length : batchSize;
    var processed = 0;
    var rotated = 0;
    var skipped = 0;
    var failed = 0;
    var completedNow = 0;
    for (final path in pending.take(limit)) {
      processed++;
      try {
        final didRotate = await bakeExifOrientationIfNeeded(File(path));
        state.completed.add(path);
        state.failures.remove(path);
        completedNow++;
        if (didRotate) {
          rotated++;
        } else {
          skipped++;
        }
      } catch (error) {
        failed++;
        state.failures[path] = '${error.runtimeType}: $error';
      }
      if (processed % 10 == 0) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    await _writeState(state);
    return ImageOrientationMigrationReport(
      total: paths.length,
      processed: processed,
      rotated: rotated,
      skipped: skipped,
      failed: failed,
      pending: paths.where((p) => !state.completed.contains(p)).length,
      completedNow: completedNow,
      failures: Map<String, String>.unmodifiable(state.failures),
    );
  }

  /// 逐批跑到没有新成功项为止；失败项保留记录后停止，等待下次启动续跑。
  Future<ImageOrientationMigrationReport> migrateAll({
    int batchSize = 20,
  }) async {
    var total = 0;
    var processed = 0;
    var rotated = 0;
    var skipped = 0;
    var failed = 0;
    var pending = 0;
    var completedNow = 0;
    var failures = const <String, String>{};
    while (true) {
      final report = await migratePending(batchSize: batchSize);
      if (total == 0) total = report.total;
      processed += report.processed;
      rotated += report.rotated;
      skipped += report.skipped;
      failed += report.failed;
      pending = report.pending;
      completedNow += report.completedNow;
      failures = report.failures;
      if (report.completedNow == 0 || report.pending == 0) break;
    }
    return ImageOrientationMigrationReport(
      total: total,
      processed: processed,
      rotated: rotated,
      skipped: skipped,
      failed: failed,
      pending: pending,
      completedNow: completedNow,
      failures: failures,
    );
  }

  Future<Set<String>> _collectImagePaths() async {
    final paths = <String>{};
    final questions = await _db.select(_db.questionRecords).get();
    for (final row in questions) {
      _addPath(paths, row.originalImagePath);
      _addPath(paths, row.displayImagePath);
    }
    final pages = await _db.select(_db.materialPages).get();
    for (final row in pages) {
      _addPath(paths, row.imagePath);
    }
    final attachments = await _db.select(_db.questionAttachments).get();
    for (final row in attachments) {
      _addPath(paths, row.imagePath);
    }
    return paths;
  }

  void _addPath(Set<String> paths, String? path) {
    final normalized = path?.trim() ?? '';
    if (normalized.isNotEmpty) paths.add(normalized);
  }

  Future<_OrientationMigrationState> _readState() async {
    final row = await (_db.select(_db.settingsEntries)
          ..where((t) => t.key.equals(settingsKey)))
        .getSingleOrNull();
    final raw = row?.value.trim() ?? '';
    if (raw.isEmpty) return _OrientationMigrationState();
    final decoded = jsonDecode(raw);
    if (decoded is! Map<String, dynamic>) {
      throw FormatException('图片方向迁移记录格式无效');
    }
    return _OrientationMigrationState.fromJson(decoded);
  }

  Future<void> _writeState(_OrientationMigrationState state) async {
    await _db.into(_db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: settingsKey,
            value: jsonEncode(state.toJson()),
            updatedAt: DateTime.now(),
          ),
        );
  }
}
