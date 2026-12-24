import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/data/files/image_storage_service.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/image_orientation_migration_service.dart';

Uint8List _exifJpg(int orientation) {
  final image = img.Image(width: 120, height: 60, numChannels: 3);
  img.fillRect(image,
      x1: 0, y1: 0, x2: 59, y2: 59, color: img.ColorRgb8(220, 20, 20));
  img.fillRect(image,
      x1: 60, y1: 0, x2: 119, y2: 59, color: img.ColorRgb8(20, 20, 220));
  image.exif.imageIfd.orientation = orientation;
  final encoded = Uint8List.fromList(img.encodeJpg(image, quality: 95));
  return img.injectJpgExif(encoded, image.exif)!;
}

Future<File> _writeImage(Directory dir, String name, Uint8List bytes) async {
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  return file;
}

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('t2_image_');
  });

  tearDown(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  group('T2 EXIF 方向入库扶正', () {
    for (final orientation in <int>[3, 6, 8]) {
      test('bakeExifOrientationIfNeeded 处理 Orientation=$orientation 并清除标记',
          () async {
        final file = await _writeImage(
          tempDir,
          'o$orientation.jpg',
          _exifJpg(orientation),
        );
        final rotated = await bakeExifOrientationIfNeeded(file);
        expect(rotated, isTrue);
        final raw = await file.readAsBytes();
        final decoded = img.decodeImage(raw)!;
        // 必须检查原始字节的 EXIF 标记；decodeImage 会预扶正并清空标记，
        // 用它断言会把“原文件仍带 Orientation”误判为已修复。
        expect(img.decodeJpgExif(raw)?.imageIfd.orientation ?? 1, 1);
        if (orientation == 6 || orientation == 8) {
          expect(decoded.width, 60);
          expect(decoded.height, 120);
        } else {
          expect(decoded.width, 120);
          expect(decoded.height, 60);
        }
        // 二次运行幂等跳过，不再重写。
        expect(await bakeExifOrientationIfNeeded(file), isFalse);
      });
    }

    test('ImageStorageService.saveImage 入库即扶正，落盘原图无方向标记', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      const channel = MethodChannel('plugins.flutter.io/path_provider');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'getApplicationDocumentsDirectory') {
          return tempDir.path;
        }
        return tempDir.path;
      });
      addTearDown(() {
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null);
      });
      final source = await _writeImage(
        tempDir,
        'source.jpg',
        _exifJpg(6),
      );
      final savedPath = await ImageStorageService().saveImage(source);
      final rawSaved = await File(savedPath).readAsBytes();
      final saved = img.decodeImage(rawSaved)!;
      expect(saved.width, 60);
      expect(saved.height, 120);
      expect(img.decodeJpgExif(rawSaved)?.imageIfd.orientation ?? 1, 1);
      // 原左半红旋转后在上半。
      expect(saved.getPixel(30, 20).r, greaterThan(160));
      expect(saved.getPixel(30, 100).b, greaterThan(160));
    });
  });

  group('T2 存量迁移', () {
    test('逐批迁移、失败留待办、修复后可续跑且幂等', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final rotatedFile = await _writeImage(
        tempDir,
        'rotated.jpg',
        _exifJpg(6),
      );
      final normalFile = await _writeImage(
        tempDir,
        'normal.jpg',
        Uint8List.fromList(img.encodeJpg(img.Image(width: 20, height: 10))),
      );
      final pageFile = await _writeImage(
        tempDir,
        'page.jpg',
        _exifJpg(8),
      );
      final missingPath = '${tempDir.path}/missing.jpg';

      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: 'q1',
              subject: 'math',
              originalText: '题',
              correctedText: '题',
              masteryLevel: 'new',
              contentStatus: 'ready',
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
              originalImagePath: Value(rotatedFile.path),
              displayImagePath: Value(normalFile.path),
            ),
          );
      await db.into(db.materialPages).insert(
            MaterialPagesCompanion.insert(
              id: 'p1',
              materialId: 'm1',
              pageOrder: 0,
              imagePath: Value(pageFile.path),
            ),
          );
      await db.into(db.questionAttachments).insert(
            QuestionAttachmentsCompanion.insert(
              id: 'a1',
              questionId: 'q1',
              imagePath: Value(missingPath),
            ),
          );

      final service = ImageOrientationMigrationService(db);
      final first = await service.migrateAll(batchSize: 1);
      expect(first.total, 4);
      expect(first.processed, 4);
      expect(first.rotated, 2);
      expect(first.skipped, 1);
      expect(first.failed, 1);
      expect(first.pending, 1);
      expect(first.failures.keys, contains(missingPath));
      expect(first.failures[missingPath], contains('FileSystemException'));

      final savedState = await (db.select(db.settingsEntries)
            ..where(
              (t) => t.key.equals(ImageOrientationMigrationService.settingsKey),
            ))
          .getSingle();
      expect(savedState.value, contains('missing.jpg'));

      expect(
        img.decodeImage(await rotatedFile.readAsBytes())!.width,
        60,
      );
      expect(
        img.decodeImage(await pageFile.readAsBytes())!.width,
        60,
      );
      final normalBytes = await normalFile.readAsBytes();
      expect(img.decodeJpgExif(normalBytes)?.imageIfd.orientation ?? 1, 1);

      // 再次运行：只重试失败项，不重复处理已完成项。
      final second = await service.migrateAll(batchSize: 1);
      expect(second.processed, 1);
      expect(second.rotated, 0);
      expect(second.failed, 1);
      expect(second.pending, 1);

      // 修复文件后下次启动可续跑完成，失败记录被清除。
      await _writeImage(
        tempDir,
        'missing.jpg',
        Uint8List.fromList(img.encodeJpg(img.Image(width: 16, height: 8))),
      );
      final third = await service.migrateAll(batchSize: 1);
      expect(third.processed, 1);
      expect(third.skipped, 1);
      expect(third.failed, 0);
      expect(third.pending, 0);
      expect(third.failures, isEmpty);
    });

    test('迁移记录损坏时显式报错，不静默跳过', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final file = await _writeImage(
        tempDir,
        'x.jpg',
        Uint8List.fromList(img.encodeJpg(img.Image(width: 20, height: 10))),
      );
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: 'q1',
              subject: 'math',
              originalText: '题',
              correctedText: '题',
              masteryLevel: 'new',
              contentStatus: 'ready',
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
              originalImagePath: Value(file.path),
            ),
          );
      await db.into(db.settingsEntries).insert(
            SettingsEntriesCompanion.insert(
              key: ImageOrientationMigrationService.settingsKey,
              value: 'not-json',
              updatedAt: DateTime(2026, 1, 1),
            ),
          );
      await expectLater(
        ImageOrientationMigrationService(db).migrateAll(),
        throwsFormatException,
      );
    });

    test('U6 后台迁移返回结果、只调度一次且不遗留临时/备份文件', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final rotatedFile = await _writeImage(
        tempDir,
        'bg.jpg',
        _exifJpg(6),
      );
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: 'q-bg',
              subject: 'math',
              originalText: '题',
              correctedText: '题',
              masteryLevel: 'new',
              contentStatus: 'ready',
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
              originalImagePath: Value(rotatedFile.path),
            ),
          );
      final service = ImageOrientationMigrationService(db);
      final scheduled = service.scheduleStartupMigration(batchSize: 1);
      expect(scheduled, isNotNull);
      expect(service.scheduleStartupMigration(batchSize: 1), isNull);
      final report = await scheduled!;
      expect(report.rotated, 1);
      expect(report.pending, 0);
      final leftovers = tempDir
          .listSync()
          .map((entity) => entity.path)
          .where((path) => path.contains('.orientation-'))
          .toList();
      expect(leftovers, isEmpty);
      expect(img.decodeImage(await rotatedFile.readAsBytes())!.width, 60);
    });

    test('U6 启动恢复原子替换遗留的备份并清理临时文件', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final target = File('${tempDir.path}/restore.jpg');
      final backup = File('${target.path}.orientation-123.bak');
      final temp = File('${target.path}.orientation-456.tmp');
      await backup.writeAsBytes(_exifJpg(6), flush: true);
      await temp.writeAsBytes(<int>[1, 2, 3], flush: true);
      expect(await target.exists(), isFalse);
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: 'q-restore',
              subject: 'math',
              originalText: '题',
              correctedText: '题',
              masteryLevel: 'new',
              contentStatus: 'ready',
              createdAt: DateTime(2026, 1, 1),
              updatedAt: DateTime(2026, 1, 1),
              originalImagePath: Value(target.path),
            ),
          );

      final report =
          await ImageOrientationMigrationService(db).migratePending();

      expect(report.failed, 0);
      expect(await target.exists(), isTrue);
      expect(await temp.exists(), isFalse);
      expect(await backup.exists(), isFalse);
      final decoded = img.decodeImage(await target.readAsBytes())!;
      expect(decoded.width, 60);
      expect(decoded.height, 120);
    });
  });
}
