import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:drift/drift.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/files/image_processing_service.dart';
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart' as db;
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

/// 阶段 6.7：题目图片入库后处理（灰度展示图生成、删除彩色原图、例外保留、审计与存量迁移）。
///
/// 语义：
/// * 入库题（含拆分/材料子题/识别结果/导入）生成灰度展示图 `display_<id>.jpg`；
/// * 默认删除彩色原图并把 `originalImagePath` 指向展示图，避免重新识别/展示访问已删文件；
/// * 例外（阅读材料题、待人工核对、OCR 空文本、低置信度）保留彩色原图至确认完成；
/// * “保留原图”开关打开时任何题都保留彩色原图；
/// * 删除/保留动作写入 settings `image_processing_audit`（最多 200 条，无题图内容/无密钥）；
/// * `migrateExistingQuestions` 对存量未处理题逐批处理，失败保留原图并记录，可中断续跑。
class QuestionImagePostProcessor {
  QuestionImagePostProcessor(
    this._db, {
    ImageStorageService? imageStorage,
    ImageProcessingService? imageProcessing,
    required SettingsRepository settingsRepository,
    DateTime Function()? clock,
  })  : _imageStorage = imageStorage ?? ImageStorageService(),
        _imageProcessing = imageProcessing ?? ImageProcessingService.shared,
        _settings = settingsRepository,
        _clock = clock ?? DateTime.now;

  final db.AppDatabase _db;
  final ImageStorageService _imageStorage;
  final ImageProcessingService _imageProcessing;
  final SettingsRepository _settings;
  final DateTime Function() _clock;

  static const String auditSettingsKey = 'image_processing_audit';
  static const int maxAuditEntries = 200;
  static const String keepOriginalSettingKey = 'display_keep_original_image';
  static const String pendingClassificationPrefix = 'pending_classification_';

  /// 生成展示图并视情况删除原图。返回结果描述。
  Future<QuestionImageProcessingResult> processQuestion(
    String questionId, {
    bool reprocess = false,
  }) async {
    final record = await _loadRecord(questionId);
    if (record == null) {
      return const QuestionImageProcessingResult.skipped('missing_record');
    }
    if (record.deletedAt != null) {
      return const QuestionImageProcessingResult.skipped('deleted');
    }
    final existingDisplay = record.displayImagePath;
    if (!reprocess &&
        existingDisplay != null &&
        existingDisplay.isNotEmpty &&
        await File(existingDisplay).exists()) {
      final originalPath = record.imagePath.trim();
      // C1：待核对/低置信度时曾保留原图；分类确认后再处理时需要继续删除原图。
      // 若当前仍应保留（设置开关/待核对/材料题等）或原图已不在，才真正跳过。
      final originalStillExists =
          originalPath.isNotEmpty && originalPath != existingDisplay.trim();
      if (!originalStillExists || !await File(originalPath).exists()) {
        return const QuestionImageProcessingResult.skipped('already_processed');
      }
      final stillKeep =
          (await _settings.getString(keepOriginalSettingKey)) == '1' ||
              await _exceptionReason(record) != null;
      if (stillKeep) {
        return const QuestionImageProcessingResult.skipped('already_processed');
      }
    }

    final originalPath = record.imagePath.trim();
    final sourcePath = await _firstExistingPath(<String>[
      if (originalPath.isNotEmpty) originalPath,
      if (existingDisplay != null && existingDisplay.trim().isNotEmpty)
        existingDisplay.trim(),
    ]);
    if (sourcePath == null) {
      // 纯文本题（无图片）或文件已丢失：不生成展示图、不删除任何东西，记录失败便于排查。
      final reason = originalPath.isEmpty ? 'no_image' : 'missing_image';
      if (originalPath.isNotEmpty) {
        await _appendAudit(
          QuestionImageAuditEntry(
            action: 'failed',
            questionId: questionId,
            reason: reason,
            at: _clock(),
            originalPath: originalPath,
          ),
        );
      }
      return QuestionImageProcessingResult.skipped(reason);
    }

    String? exception = await _exceptionReason(record);
    final Uint8List bytes;
    try {
      bytes = await _readBytes(sourcePath);
    } catch (e) {
      await _appendAudit(
        QuestionImageAuditEntry(
          action: 'failed',
          questionId: questionId,
          reason: 'read_failed: $e',
          at: _clock(),
          originalPath: sourcePath,
        ),
      );
      return const QuestionImageProcessingResult.failed('read_failed');
    }

    final displayPath = _displayPathFor(record, sourcePath);
    try {
      await Directory(File(displayPath).parent.path).create(recursive: true);
      // 先把参数取到局部变量：闭包若直接读 _imageProcessing 会捕获 this
      // （含数据库等不可发送对象），Isolate.run 会抛错导致展示图生成失败。
      final maxLongEdge = _imageProcessing.maxLongEdge;
      final displayQuality = _imageProcessing.displayJpegQuality;
      final displayBytes = await Isolate.run(
        () => ImageProcessingService.buildDisplayJpeg(
          bytes,
          maxLongEdge: maxLongEdge,
          quality: displayQuality,
        ),
      );
      await File(displayPath).writeAsBytes(displayBytes, flush: true);
    } catch (e) {
      _imageProcessing.compressionFailures += 1;
      if (_imageProcessing.failureReasons.length < 20) {
        _imageProcessing.failureReasons.add('display: $e');
      }
      await _appendAudit(
        QuestionImageAuditEntry(
          action: 'failed',
          questionId: questionId,
          reason: 'display_failed: $e',
          at: _clock(),
          originalPath: sourcePath,
        ),
      );
      return const QuestionImageProcessingResult.failed('display_failed');
    }

    final keepOriginalSetting =
        (await _settings.getString(keepOriginalSettingKey)) == '1';
    final shouldDeleteOriginal =
        exception == null && !keepOriginalSetting && sourcePath != displayPath;

    var nextOriginalPath = record.imagePath;
    if (shouldDeleteOriginal) {
      // C3：先更新数据库指向展示图，再删除原图文件；即使删除文件前崩溃，
      // 题目路径也不会失效，残留原图由 cleanupOrphanImages 回收。
      nextOriginalPath = displayPath;
    } else if (sourcePath != displayPath &&
        (record.imagePath.trim().isEmpty ||
            !await File(record.imagePath.trim()).exists())) {
      // 原图丢失但展示图仍可兜底时，确保路径可读。
      nextOriginalPath = displayPath;
    }

    await (_db.update(_db.questionRecords)
          ..where((t) => t.id.equals(questionId)))
        .write(
      db.QuestionRecordsCompanion(
        displayImagePath: Value(displayPath),
        originalImagePath: Value(nextOriginalPath),
      ),
    );

    var deletedOriginal = false;
    var shared = false;
    var deleteFailed = false;
    if (shouldDeleteOriginal) {
      shared = await _hasOtherImageReferences(sourcePath, questionId);
      if (shared) {
        // C2：拆分题/材料题共享原图，最后一题处理完前不删源文件。
        // 当前题的路径已改为展示图，源文件留给其它引用者继续使用。
      } else {
        deletedOriginal = await _imageStorage.deleteImage(sourcePath);
        if (!deletedOriginal) deleteFailed = true;
      }
    }
    final keptReason = exception ??
        (keepOriginalSetting
            ? 'setting'
            : (shared ? 'shared' : (deleteFailed ? 'delete_failed' : null)));
    final auditAction = deletedOriginal
        ? 'deleted_original'
        : (exception != null
            ? 'kept_original:$exception'
            : (keepOriginalSetting
                ? 'kept_original:setting'
                : (shared
                    ? 'kept_original:shared'
                    : (deleteFailed ? 'delete_failed' : 'kept_original'))));
    await _appendAudit(
      QuestionImageAuditEntry(
        action: auditAction,
        questionId: questionId,
        reason: keptReason,
        at: _clock(),
        originalPath: sourcePath,
        displayPath: displayPath,
        deletedOriginal: deletedOriginal,
      ),
    );

    return QuestionImageProcessingResult.processed(
      displayPath: displayPath,
      deletedOriginal: deletedOriginal,
      keptOriginalReason: keptReason,
    );
  }

  /// C2：判断 [sourcePath] 是否仍被当前题之外的记录/附件/材料页引用。
  Future<bool> _hasOtherImageReferences(
    String sourcePath,
    String questionId,
  ) async {
    final records = await (_db.select(_db.questionRecords)
          ..where((t) =>
              t.id.isNotValue(questionId) &
              (t.originalImagePath.equals(sourcePath) |
                  t.displayImagePath.equals(sourcePath))))
        .get();
    if (records.isNotEmpty) return true;
    final attachments = await (_db.select(_db.questionAttachments)
          ..where((t) => t.imagePath.equals(sourcePath)))
        .get();
    if (attachments.isNotEmpty) return true;
    final pages = await (_db.select(_db.materialPages)
          ..where((t) => t.imagePath.equals(sourcePath)))
        .get();
    return pages.isNotEmpty;
  }

  /// C3：清理数据库中不再被引用的图片文件（崩溃/删除中断后的孤儿）。
  Future<OrphanImageCleanupReport> cleanupOrphanImages({
    Iterable<Directory>? directories,
  }) async {
    String norm(String path) => p.normalize(path.trim());
    final referenced = <String>{};
    for (final row in await _db.select(_db.questionRecords).get()) {
      final original = (row.originalImagePath ?? '').trim();
      final display = (row.displayImagePath ?? '').trim();
      if (original.isNotEmpty) referenced.add(norm(original));
      if (display.isNotEmpty) referenced.add(norm(display));
    }
    for (final row in await _db.select(_db.questionAttachments).get()) {
      final path = row.imagePath.trim();
      if (path.isNotEmpty) referenced.add(norm(path));
    }
    for (final row in await _db.select(_db.materialPages).get()) {
      final path = row.imagePath.trim();
      if (path.isNotEmpty) referenced.add(norm(path));
    }
    for (final task in await _db.select(_db.importTasks).get()) {
      // 待校对导入草稿/输入 JSON 中引用的文件仍属于用户数据，不当作孤儿。
      for (final raw in <String>[task.inputJson, task.draftJson ?? '']) {
        if (raw.trim().isEmpty) continue;
        final patterns = RegExp(
          r'''["']([^"']+\.(?:jpg|jpeg|png|webp|heic))["']''',
          caseSensitive: false,
        );
        for (final match in patterns.allMatches(raw)) {
          final path = match.group(1)?.trim() ?? '';
          if (path.isNotEmpty) referenced.add(norm(path));
        }
      }
    }
    final report = OrphanImageCleanupReport();
    final scanDirs = <String>{
      for (final dir in directories ?? const <Directory>[])
        if (dir.path.trim().isNotEmpty) norm(dir.path),
      for (final path in referenced) norm(File(path).parent.path),
    };
    final seenFiles = <String>{};
    for (final dirPath in scanDirs) {
      final dir = Directory(dirPath);
      if (!await dir.exists()) continue;
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final ext = entity.path.toLowerCase();
        if (!(ext.endsWith('.jpg') ||
            ext.endsWith('.jpeg') ||
            ext.endsWith('.png') ||
            ext.endsWith('.webp') ||
            ext.endsWith('.heic'))) {
          continue;
        }
        final normalized = norm(entity.path);
        if (!seenFiles.add(normalized)) continue;
        report.scanned += 1;
        if (referenced.contains(normalized)) continue;
        final deleted = await _imageStorage.deleteImage(normalized);
        if (deleted) {
          report.removed.add(normalized);
        } else {
          report.failed.add(normalized);
        }
      }
    }
    return report;
  }

  /// 存量未处理题逐批处理；对新建/已处理题幂等，可中断后继续。
  Future<ImageMigrationReport> migrateExistingQuestions({
    int batchSize = 20,
    void Function(int processed, int total)? onProgress,
  }) async {
    final query = _db.select(_db.questionRecords)
      ..where(
        (t) =>
            t.deletedAt.isNull() &
            t.displayImagePath.isNull() &
            t.originalImagePath.isNotNull() &
            t.originalImagePath.isNotIn(const <String>['']),
      )
      ..orderBy([(t) => OrderingTerm(expression: t.createdAt)]);
    final rows = await query.get();
    final report = ImageMigrationReport(total: rows.length);
    var processed = 0;
    for (final row in rows) {
      if (row.deletedAt != null) continue;
      final result = await processQuestion(row.id, reprocess: true);
      processed += 1;
      switch (result.status) {
        case QuestionImageProcessingStatus.processed:
          report.processed += 1;
          if (result.deletedOriginal) report.deletedOriginals += 1;
          if (result.keptOriginalReason != null) {
            report.keptOriginal += 1;
          }
          break;
        case QuestionImageProcessingStatus.skipped:
          report.skipped += 1;
          break;
        case QuestionImageProcessingStatus.failed:
          report.failed += 1;
          report.failedQuestionIds.add(row.id);
          break;
      }
      onProgress?.call(processed, rows.length);
      if (batchSize > 0 && processed % batchSize == 0) {
        // 逐批让出事件循环，便于界面刷新与中断。
        await Future<void>.delayed(Duration.zero);
      }
    }
    // C3：顺带清理旧版本/中途崩溃遗留的孤儿图片；失败数量纳入报告。
    final cleanup = await cleanupOrphanImages();
    report.orphanRemoved = cleanup.removed.length;
    report.orphanFailures = cleanup.failed.length;
    return report;
  }

  Future<List<QuestionImageAuditEntry>> readAudit() async {
    final raw = await _settings.getString(auditSettingsKey);
    if (raw == null || raw.trim().isEmpty) {
      return const <QuestionImageAuditEntry>[];
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <QuestionImageAuditEntry>[];
      return decoded
          .whereType<Map>()
          .map(
            (e) => QuestionImageAuditEntry.fromJson(
              e.cast<String, dynamic>(),
            ),
          )
          .toList(growable: false);
    } catch (_) {
      return const <QuestionImageAuditEntry>[];
    }
  }

  Future<String?> _exceptionReason(QuestionRecord record) async {
    if ((record.materialId ?? '').trim().isNotEmpty) {
      return 'material';
    }
    final pending = await _settings.getString(
      '$pendingClassificationPrefix${record.id}',
    );
    if (pending != null && pending.trim().isNotEmpty) {
      return 'pending_review';
    }
    final migrationPending = await (_db.select(_db.questionKnowledgePoints)
          ..where((t) =>
              t.questionId.equals(record.id) &
              t.source.equals('migration_pending'))
          ..limit(1))
        .get();
    if (migrationPending.isNotEmpty) {
      return 'migration_pending';
    }
    if (record.analysisResult?.visualAssumptions?.needsManualReview == true) {
      return 'low_confidence';
    }
    if (record.extractedQuestionText.trim().isEmpty &&
        record.normalizedQuestionText.trim().isEmpty) {
      return 'ocr_empty';
    }
    return null;
  }

  Future<QuestionRecord?> _loadRecord(String questionId) async {
    final row = await (_db.select(_db.questionRecords)
          ..where((t) => t.id.equals(questionId)))
        .getSingleOrNull();
    if (row == null) return null;
    return QuestionRecord(
      id: row.id,
      imagePath: row.originalImagePath ?? '',
      displayImagePath: row.displayImagePath,
      subject: Subject.values.firstWhere(
        (s) => s.name == row.subject,
        orElse: () => Subject.unknown,
      ),
      subjectId: row.subjectId,
      extractedQuestionText: row.originalText,
      normalizedQuestionText: row.correctedText,
      contentFormat: QuestionContentFormat.plain,
      tags: const <String>[],
      grade: row.grade,
      semester: row.semester,
      schoolYear: row.schoolYear,
      materialId: row.materialId,
      createdAt: row.createdAt,
      updatedAt: row.updatedAt,
      lastReviewedAt: row.nextReviewAt,
      reviewCount: row.reviewCount,
      analysisResult: _decodeAnalysis(row.aiAnalysisJson),
      isFavorite: false,
      contentStatus: ContentStatus.ready,
      masteryLevel: MasteryLevel.newQuestion,
      deletedAt: row.deletedAt,
    );
  }

  AnalysisResult? _decodeAnalysis(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AnalysisResult.fromJson(decoded);
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _firstExistingPath(List<String> candidates) async {
    for (final path in candidates) {
      if (path.isEmpty) continue;
      if (await File(path).exists()) return path;
    }
    return null;
  }

  Future<Uint8List> _readBytes(String path) => File(path).readAsBytes();

  String _displayPathFor(QuestionRecord record, String sourcePath) {
    final parent = File(sourcePath).parent.path;
    final safeId = record.id.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return '$parent/display_$safeId.jpg';
  }

  Future<void> _appendAudit(QuestionImageAuditEntry entry) async {
    final existing = await readAudit();
    final next = <QuestionImageAuditEntry>[...existing, entry];
    if (next.length > maxAuditEntries) {
      next.removeRange(0, next.length - maxAuditEntries);
    }
    await _settings.setString(
      auditSettingsKey,
      jsonEncode(next.map((e) => e.toJson()).toList()),
    );
  }
}

enum QuestionImageProcessingStatus { processed, skipped, failed }

class QuestionImageProcessingResult {
  const QuestionImageProcessingResult._({
    required this.status,
    this.reason,
    this.displayPath,
    this.deletedOriginal = false,
    this.keptOriginalReason,
  });

  const QuestionImageProcessingResult.skipped(String reason)
      : this._(status: QuestionImageProcessingStatus.skipped, reason: reason);

  const QuestionImageProcessingResult.failed(String reason)
      : this._(status: QuestionImageProcessingStatus.failed, reason: reason);

  const QuestionImageProcessingResult.processed({
    required String displayPath,
    required bool deletedOriginal,
    String? keptOriginalReason,
  }) : this._(
          status: QuestionImageProcessingStatus.processed,
          displayPath: displayPath,
          deletedOriginal: deletedOriginal,
          keptOriginalReason: keptOriginalReason,
        );

  final QuestionImageProcessingStatus status;
  final String? reason;
  final String? displayPath;
  final bool deletedOriginal;
  final String? keptOriginalReason;
}

class ImageMigrationReport {
  ImageMigrationReport({required this.total});

  final int total;
  int processed = 0;
  int skipped = 0;
  int failed = 0;
  int deletedOriginals = 0;
  int keptOriginal = 0;
  int orphanRemoved = 0;
  int orphanFailures = 0;
  final List<String> failedQuestionIds = <String>[];

  bool get isComplete => failed == 0 && orphanFailures == 0;
}

/// C3：孤儿图片清理结果。
class OrphanImageCleanupReport {
  int scanned = 0;
  final List<String> removed = <String>[];
  final List<String> failed = <String>[];

  bool get isComplete => failed.isEmpty;
}

class QuestionImageAuditEntry {
  const QuestionImageAuditEntry({
    required this.action,
    required this.questionId,
    required this.at,
    this.reason,
    this.originalPath,
    this.displayPath,
    this.deletedOriginal = false,
  });

  final String action;
  final String questionId;
  final String? reason;
  final DateTime at;
  final String? originalPath;
  final String? displayPath;
  final bool deletedOriginal;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'action': action,
        'questionId': questionId,
        if (reason != null) 'reason': reason,
        'at': at.toIso8601String(),
        if (originalPath != null) 'originalPath': originalPath,
        if (displayPath != null) 'displayPath': displayPath,
        'deletedOriginal': deletedOriginal,
      };

  factory QuestionImageAuditEntry.fromJson(Map<String, dynamic> json) {
    return QuestionImageAuditEntry(
      action: json['action'] as String? ?? '',
      questionId: json['questionId'] as String? ?? '',
      reason: json['reason'] as String?,
      at: DateTime.tryParse(json['at'] as String? ?? '') ?? DateTime(1970),
      originalPath: json['originalPath'] as String?,
      displayPath: json['displayPath'] as String?,
      deletedOriginal: json['deletedOriginal'] as bool? ?? false,
    );
  }
}
