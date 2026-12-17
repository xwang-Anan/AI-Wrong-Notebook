import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart' as db;
import 'package:smart_wrong_notebook/src/data/repositories/drift_settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/security/secret_store.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/data/services/question_image_post_processor.dart';

Uint8List _jpegBytes() {
  final image = img.Image(width: 120, height: 80, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(255, 255, 255));
  img.fillRect(
    image,
    x1: 10,
    y1: 10,
    x2: 90,
    y2: 60,
    color: img.ColorRgb8(0, 0, 0),
  );
  return Uint8List.fromList(img.encodeJpg(image));
}

Future<void> _insertQuestion(
  db.AppDatabase database,
  String id, {
  required String imagePath,
  String? displayImagePath,
}) async {
  await database.into(database.questionRecords).insert(
        db.QuestionRecordsCompanion.insert(
          id: id,
          subject: 'math',
          subjectId: const Value('math'),
          originalImagePath: Value(imagePath),
          displayImagePath: Value(displayImagePath),
          originalText: '题目$id',
          correctedText: '题目$id',
          masteryLevel: 'new',
          contentStatus: 'ready',
          createdAt: DateTime.utc(2026, 1, 1),
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      );
}

Map<String, dynamic> _decodeEnvelope(Uint8List bytes) {
  return jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;
}

String _pubspecVersion() {
  final line = File('pubspec.yaml')
      .readAsLinesSync()
      .firstWhere((l) => l.trimLeft().startsWith('version:'));
  return line.split(':').last.trim();
}

void main() {
  late Directory tempDir;
  late db.AppDatabase database;
  late DriftSettingsRepository settings;
  late QuestionImagePostProcessor processor;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('stage_c_');
    database = db.AppDatabase.memory();
    settings = DriftSettingsRepository(database, secretStore: InMemorySecretStore());
    processor = QuestionImagePostProcessor(
      database,
      settingsRepository: settings,
      clock: () => DateTime.utc(2026, 1, 2),
    );
  });

  tearDown(() async {
    await database.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('C1 待核对题确认完成后再次处理才删除原图', () async {
    final original = File('${tempDir.path}/pending.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'pending_q', imagePath: original.path);
    await settings.setString('pending_classification_pending_q', '待核对');

    final first = await processor.processQuestion('pending_q');
    expect(first.deletedOriginal, isFalse);
    expect(first.keptOriginalReason, 'pending_review');
    expect(await original.exists(), isTrue);

    await (database.delete(database.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_pending_q')))
        .go();
    final second = await processor.processQuestion('pending_q');
    expect(second.deletedOriginal, isTrue);
    expect(await original.exists(), isFalse);
    final row = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('pending_q')))
        .getSingle();
    expect(row.originalImagePath, row.displayImagePath);
    expect(await File(row.displayImagePath!).exists(), isTrue);
  });

  test('C2 拆分题共享原图时最后一题处理完才删除源图', () async {
    final original = File('${tempDir.path}/shared.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'split_1', imagePath: original.path);
    await _insertQuestion(database, 'split_2', imagePath: original.path);

    final first = await processor.processQuestion('split_1');
    expect(first.deletedOriginal, isFalse);
    expect(await original.exists(), isTrue);
    final row1 = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('split_1')))
        .getSingle();
    expect(await File(row1.displayImagePath!).exists(), isTrue);

    final second = await processor.processQuestion('split_2');
    expect(second.deletedOriginal, isTrue);
    expect(await original.exists(), isFalse);
    final row2 = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('split_2')))
        .getSingle();
    expect(await File(row2.displayImagePath!).exists(), isTrue);
  });

  test('C1 迁移待确认关联未确认时保留原图，移除后可删除', () async {
    final original = File('${tempDir.path}/migration_pending.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'migration_q', imagePath: original.path);
    await database.into(database.knowledgePoints).insert(
          db.KnowledgePointsCompanion.insert(
            id: 'kp1',
            subjectId: 'math',
            name: '测试知识点',
            grade: 7,
            semester: '上',
          ),
        );
    await database.into(database.questionKnowledgePoints).insert(
          db.QuestionKnowledgePointsCompanion.insert(
            questionId: 'migration_q',
            knowledgePointId: 'kp1',
            source: const Value('migration_pending'),
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );
    final first = await processor.processQuestion('migration_q');
    expect(first.deletedOriginal, isFalse);
    expect(first.keptOriginalReason, 'migration_pending');
    expect(await original.exists(), isTrue);

    await (database.delete(database.questionKnowledgePoints)
          ..where((t) =>
              t.questionId.equals('migration_q') &
              t.source.equals('migration_pending')))
        .go();
    final second = await processor.processQuestion('migration_q');
    expect(second.deletedOriginal, isTrue);
    expect(await original.exists(), isFalse);
  });

  test('C3 孤儿图片清理删除未引用文件并保留已引用文件', () async {
    final original = File('${tempDir.path}/c3_original.jpg');
    await original.writeAsBytes(_jpegBytes());
    await _insertQuestion(database, 'c3_q', imagePath: original.path);
    final result = await processor.processQuestion('c3_q');
    expect(result.deletedOriginal, isTrue);
    final row = await (database.select(database.questionRecords)
          ..where((t) => t.id.equals('c3_q')))
        .getSingle();
    final orphan = File('${tempDir.path}/orphan.jpg');
    await orphan.writeAsBytes(_jpegBytes());

    final report = await processor.cleanupOrphanImages();
    expect(
      report.removed.any((path) => path.endsWith('orphan.jpg')),
      isTrue,
      reason: 'scanned=${report.scanned} removed=${report.removed} '
          'failed=${report.failed} display=${row.displayImagePath}',
    );
    expect(
      report.removed.any((path) => path == row.displayImagePath),
      isFalse,
    );
    expect(await orphan.exists(), isFalse);
    expect(await File(row.displayImagePath!).exists(), isTrue);
  });

  test('C5 删除题目清理图片与导入草稿，共享原图最后引用才删除', () async {
    final repository = DriftQuestionRepository(database);
    final original = File('${tempDir.path}/delete_shared.jpg');
    await original.writeAsBytes(_jpegBytes());
    final displayA = File('${tempDir.path}/display_a.jpg');
    final displayB = File('${tempDir.path}/display_b.jpg');
    await displayA.writeAsBytes(_jpegBytes());
    await displayB.writeAsBytes(_jpegBytes());
    await _insertQuestion(
      database,
      'del_a',
      imagePath: original.path,
      displayImagePath: displayA.path,
    );
    await _insertQuestion(
      database,
      'del_b',
      imagePath: original.path,
      displayImagePath: displayB.path,
    );
    await database.into(database.importTasks).insert(
          db.ImportTasksCompanion.insert(
            id: 'task_a',
            clientRequestId: 'del_a',
            draftJson: const Value('{"id":"del_a"}'),
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );

    await repository.delete('del_a');
    expect(
      await (database.select(database.importTasks)
            ..where((t) => t.clientRequestId.equals('del_a')))
          .get(),
      isEmpty,
    );
    expect(await displayA.exists(), isFalse);
    expect(await original.exists(), isTrue);

    await repository.delete('del_b');
    expect(await displayB.exists(), isFalse);
    expect(await original.exists(), isFalse);
  });

  test('C4 备份包含展示图、自定义先修边、种子审核设置与真实版本号', () async {
    final original = File('${tempDir.path}/original.jpg');
    final display = File('${tempDir.path}/display.jpg');
    await original.writeAsBytes(_jpegBytes());
    await display.writeAsBytes(_jpegBytes());
    await _insertQuestion(
      database,
      'backup_q',
      imagePath: original.path,
      displayImagePath: display.path,
    );

    await database.into(database.subjects).insert(
          db.SubjectsCompanion.insert(
            id: 'custom_subject',
            name: '自定义学科',
            isSeed: const Value(false),
          ),
        );
    await database.into(database.knowledgePoints).insert(
          db.KnowledgePointsCompanion.insert(
            id: 'custom_kp_a',
            subjectId: 'custom_subject',
            name: '自定义知识点A',
            grade: 9,
            semester: '上学期',
            isSeed: const Value(false),
          ),
        );
    await database.into(database.knowledgePoints).insert(
          db.KnowledgePointsCompanion.insert(
            id: 'custom_kp_b',
            subjectId: 'custom_subject',
            name: '自定义知识点B',
            grade: 9,
            semester: '上学期',
            isSeed: const Value(false),
          ),
        );
    await database.into(database.knowledgePrerequisites).insert(
          db.KnowledgePrerequisitesCompanion.insert(
            knowledgePointId: 'custom_kp_b',
            prerequisiteId: 'custom_kp_a',
            taxonomyVersion: const Value('custom'),
          ),
        );
    await settings.setString('seed_audit_corrections', '{"adjusted":1}');

    final exported = await BackupService(database).exportBackup();
    expect(exported.summary.missingImagePaths, isEmpty);
    expect(exported.summary.imageCount, 2);
    final envelope = _decodeEnvelope(exported.bytes);
    expect(envelope['appVersion'], _pubspecVersion());
    final payload = envelope['payload'] as Map<String, dynamic>;
    final tables = payload['tables'] as Map<String, dynamic>;
    final edges = tables['knowledge_prerequisites'] as List<dynamic>;
    expect(edges, hasLength(1));
    expect((edges.single as Map)['knowledge_point_id'], 'custom_kp_b');
    final settingsRows = payload['settings'] as List<dynamic>;
    expect(
      settingsRows.any((row) => (row as Map)['key'] == 'seed_audit_corrections'),
      isTrue,
    );

    final target = db.AppDatabase.memory();
    addTearDown(target.close);
    final outDir = Directory('${tempDir.path}/restored');
    await BackupService(target).restoreBackup(
      exported.bytes,
      imageDirectory: outDir,
    );
    final restoredQuestion = await (target.select(target.questionRecords)
          ..where((t) => t.id.equals('backup_q')))
        .getSingle();
    expect(restoredQuestion.displayImagePath, isNotNull);
    expect(await File(restoredQuestion.displayImagePath!).exists(), isTrue);
    expect(
      (await target.select(target.knowledgePrerequisites).get()).length,
      1,
    );
    final restoredSetting = await (target.select(target.settingsEntries)
          ..where((t) => t.key.equals('seed_audit_corrections')))
        .getSingleOrNull();
    expect(restoredSetting, isNotNull);
    expect(restoredSetting!.value, '{"adjusted":1}');
  });
}
