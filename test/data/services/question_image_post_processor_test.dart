import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/data/files/image_processing_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart' as db;
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/data/services/question_image_post_processor.dart';

Uint8List _jpegBytes() {
  final image = img.Image(width: 160, height: 90, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  img.fillRect(image, x1: 20, y1: 20, x2: 120, y2: 60, color: img.ColorRgb8(0, 0, 0));
  return Uint8List.fromList(img.encodeJpg(image));
}

Future<void> _insertQuestion(
  db.AppDatabase database,
  String id, {
  required String imagePath,
  String? materialId,
  String ocrText = '题目内容',
  String? displayImagePath,
}) async {
  await database.into(database.questionRecords).insert(
        db.QuestionRecordsCompanion.insert(
          id: id,
          subject: 'math',
          subjectId: const Value('math'),
          materialId: Value(materialId),
          originalImagePath: Value(imagePath),
          displayImagePath: Value(displayImagePath),
          originalText: ocrText,
          correctedText: ocrText,
          masteryLevel: 'new',
          contentStatus: 'ready',
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      );
}

void main() {
  late Directory tempDir;
  late db.AppDatabase database;
  late DriftSettingsRepository settings;
  late QuestionImagePostProcessor processor;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('image_post_processor_');
    database = db.AppDatabase.memory();
    settings = DriftSettingsRepository(database, secretStore: InMemorySecretStore());
    final imageService = ImageProcessingService(
      cacheDirectoryProvider: () async => Directory('${tempDir.path}/cache'),
    );
    processor = QuestionImagePostProcessor(
      database,
      settingsRepository: settings,
      imageProcessing: imageService,
      clock: () => DateTime.utc(2026, 1, 2),
    );
  });

  tearDown(() async {
    await database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('入库题生成灰度展示图、删除彩色原图并写审计', () async {
    final original = File('${tempDir.path}/q1.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q1', imagePath: original.path);

    final result = await processor.processQuestion('q1');
    expect(result.status, QuestionImageProcessingStatus.processed);
    expect(result.deletedOriginal, isTrue);
    final displayPath = result.displayPath!;
    expect(displayPath, endsWith('display_q1.jpg'));
    expect(await File(displayPath).exists(), isTrue);
    expect(await original.exists(), isFalse);
    final shown = img.decodeImage(await File(displayPath).readAsBytes())!;
    final pixel = shown.getPixel(80, 40);
    expect((pixel.r - pixel.g).abs(), lessThanOrEqualTo(3));
    expect((pixel.g - pixel.b).abs(), lessThanOrEqualTo(3));

    final row = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('q1')))
        .getSingle();
    expect(row.displayImagePath, displayPath);
    expect(row.originalImagePath, displayPath);

    final audit = await processor.readAudit();
    expect(audit, hasLength(1));
    expect(audit.single.action, 'deleted_original');
    expect(audit.single.deletedOriginal, isTrue);
    expect(audit.single.displayPath, displayPath);

    final again = await processor.processQuestion('q1');
    expect(again.status, QuestionImageProcessingStatus.skipped);
    expect(again.reason, 'already_processed');
  });

  test('材料题保留彩色原图', () async {
    final original = File('${tempDir.path}/q2.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q2', imagePath: original.path, materialId: 'mat1');

    final result = await processor.processQuestion('q2');
    expect(result.status, QuestionImageProcessingStatus.processed);
    expect(result.deletedOriginal, isFalse);
    expect(result.keptOriginalReason, 'material');
    expect(await original.exists(), isTrue);
    expect(await File(result.displayPath!).exists(), isTrue);
    final row = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('q2')))
        .getSingle();
    expect(row.originalImagePath, original.path);
    expect(row.displayImagePath, result.displayPath);
    final audit = await processor.readAudit();
    expect(audit.single.action, 'kept_original:material');
  });

  test('待人工核对与空 OCR 题保留原图', () async {
    final pending = File('${tempDir.path}/q3.jpg');
    await pending.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q3', imagePath: pending.path);
    await settings.setString('pending_classification_q3', '待核对');

    final pendingResult = await processor.processQuestion('q3');
    expect(pendingResult.deletedOriginal, isFalse);
    expect(pendingResult.keptOriginalReason, 'pending_review');
    expect(await pending.exists(), isTrue);

    final empty = File('${tempDir.path}/q4.jpg');
    await empty.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q4', imagePath: empty.path, ocrText: '');
    final emptyResult = await processor.processQuestion('q4');
    expect(emptyResult.deletedOriginal, isFalse);
    expect(emptyResult.keptOriginalReason, 'ocr_empty');
    expect(await empty.exists(), isTrue);
  });

  test('保留原图开关打开时不删除彩色原图', () async {
    await settings.setString('display_keep_original_image', '1');
    final original = File('${tempDir.path}/q5.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q5', imagePath: original.path);
    final result = await processor.processQuestion('q5');
    expect(result.deletedOriginal, isFalse);
    expect(result.keptOriginalReason, 'setting');
    expect(await original.exists(), isTrue);
    expect(await File(result.displayPath!).exists(), isTrue);
    final audit = await processor.readAudit();
    expect(audit.single.action, 'kept_original:setting');
  });

  test('无图/缺图题不生成展示图也不删文件', () async {
    await _insertQuestion(database, 'q6', imagePath: '');
    final textResult = await processor.processQuestion('q6');
    expect(textResult.status, QuestionImageProcessingStatus.skipped);
    expect(textResult.reason, 'no_image');

    await _insertQuestion(database, 'q7', imagePath: '${tempDir.path}/missing.jpg');
    final missingResult = await processor.processQuestion('q7');
    expect(missingResult.status, QuestionImageProcessingStatus.skipped);
    expect(missingResult.reason, 'missing_image');
    final audit = await processor.readAudit();
    expect(audit.single.action, 'failed');
    expect(audit.single.reason, 'missing_image');
  });

  test('存量迁移只处理未处理题且可重复执行', () async {
    final a = File('${tempDir.path}/a.jpg');
    final b = File('${tempDir.path}/b.jpg');
    await a.writeAsBytes(_jpegBytes());
    await b.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'a', imagePath: a.path);
    await _insertQuestion(database, 'b', imagePath: b.path);

    final progress = <int>[];
    final report = await processor.migrateExistingQuestions(
      batchSize: 1,
      onProgress: (processed, total) => progress.add(processed),
    );
    expect(report.total, 2);
    expect(report.processed, 2);
    expect(report.deletedOriginals, 2);
    expect(progress, <int>[1, 2]);

    final second = await processor.migrateExistingQuestions();
    expect(second.total, 0);
  });

  test('审计最多保留 200 条', () async {
    final existing = List<Map<String, dynamic>>.generate(
      205,
      (i) => <String, dynamic>{
        'action': 'kept_original',
        'questionId': 'old$i',
        'at': '2026-01-01T00:00:00.000Z',
        'originalPath': 'a.jpg',
        'displayPath': 'b.jpg',
        'deletedOriginal': false,
      },
    );
    await settings.setString(
      QuestionImagePostProcessor.auditSettingsKey,
      jsonEncode(existing),
    );
    final original = File('${tempDir.path}/q8.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'q8', imagePath: original.path);
    await processor.processQuestion('q8');
    final audit = await processor.readAudit();
    expect(audit.length, QuestionImagePostProcessor.maxAuditEntries);
    expect(audit.last.questionId, 'q8');
  });
}
