import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';

QuestionRecordsCompanion _question(
  String id, {
  String? imagePath,
  String text = '题目',
  String subjectId = 'math',
}) {
  return QuestionRecordsCompanion.insert(
    id: id,
    subject: '数学',
    originalText: text,
    correctedText: '',
    masteryLevel: 'new',
    contentStatus: 'ready',
    createdAt: DateTime.utc(2026, 1, 1),
    updatedAt: DateTime.utc(2026, 1, 1),
    subjectId: Value(subjectId),
    originalImagePath: Value(imagePath),
  );
}

Future<void> _putSetting(
  AppDatabase db,
  String key,
  String value,
) async {
  await db.into(db.settingsEntries).insertOnConflictUpdate(
        SettingsEntriesCompanion.insert(
          key: key,
          value: value,
          updatedAt: DateTime.utc(2026, 1, 1),
        ),
      );
}

Future<String?> _readSetting(AppDatabase db, String key) async {
  final rows = await db
      .customSelect('SELECT value FROM settings_entries WHERE key = ?',
          variables: [Variable<String>(key)])
      .get();
  if (rows.isEmpty) return null;
  return rows.first.data['value'] as String?;
}

Uint8List _gzipJson(Map<String, dynamic> map) {
  return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(map))));
}

void main() {
  test('完整备份导出并可恢复到新库：保留种子体系与 AI 配置，恢复用户数据与非敏感设置',
      () async {
    final source = AppDatabase.memory();
    addTearDown(source.close);

    await source.into(source.subjects).insert(
          SubjectsCompanion.insert(
            id: 'math',
            name: '数学',
            isSeed: const Value(true),
          ),
        );
    await source.into(source.subjects).insert(
          SubjectsCompanion.insert(
            id: 'my_subject',
            name: '我的学科',
            isSeed: const Value(false),
          ),
        );
    await source.into(source.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'my_kp',
            subjectId: 'my_subject',
            name: '我的知识点',
            grade: 7,
            semester: '上学期',
            isSeed: const Value(false),
          ),
        );
    await source.into(source.questionRecords)
        .insert(_question('q1', text: '第一题'));
    await source.into(source.questionRecords)
        .insert(_question('q2', text: '第二题'));
    await source.into(source.attempts).insert(
          AttemptsCompanion.insert(
            id: 'att1',
            questionId: const Value('q1'),
            result: const Value('correct'),
            createdAt: DateTime.utc(2026, 1, 2),
          ),
        );
    await source.into(source.papers).insert(
          PapersCompanion.insert(
            id: 'paper1',
            title: '测试卷',
            subjectId: const Value('math'),
            blueprintJson: const Value('{"mode":"diagnostic"}'),
            createdAt: DateTime.utc(2026, 1, 3),
            updatedAt: DateTime.utc(2026, 1, 3),
          ),
        );
    await _putSetting(source, 'ai_provider_config', '{"apiKey":"sk-secret"}');
    await _putSetting(source, 'ai_api_key', 'sk-secret');
    await _putSetting(source, 'display_text_scale', '1.2');
    await _putSetting(source, 'student_profile', '{"enrollmentYear":2024}');
    await _putSetting(source, 'seed_version', '2026.12.14');

    final service = BackupService(
      source,
      clock: () => DateTime.utc(2026, 2, 1),
    );
    final exported = await service.exportBackup();
    expect(exported.bytes, isNotEmpty);
    expect(exported.summary.questionCount, 2);
    expect(exported.summary.attemptCount, 1);
    expect(exported.summary.paperCount, 1);

    final envelope =
        jsonDecode(utf8.decode(gzip.decode(exported.bytes))) as Map<String, dynamic>;
    expect(envelope['format'], BackupService.formatName);
    expect(envelope['formatVersion'], BackupService.formatVersion);
    expect(envelope['checksumAlgorithm'], 'sha256');
    final payload = envelope['payload'] as Map<String, dynamic>;
    final tables = payload['tables'] as Map<String, dynamic>;
    expect((tables['question_records'] as List).length, 2);
    expect(tables.containsKey('seed_questions'), isFalse);
    expect(tables.containsKey('taxonomy_versions'), isFalse);
    final subjectIds = [
      for (final row in tables['subjects'] as List) (row as Map)['id'],
    ];
    expect(subjectIds, ['my_subject']);
    final settings = payload['settings'] as List;
    final settingKeys = [
      for (final row in settings) (row as Map)['key'],
    ];
    expect(settingKeys, isNot(contains('ai_provider_config')));
    expect(settingKeys, isNot(contains('ai_api_key')));
    expect(settingKeys, isNot(contains('seed_version')));
    expect(settingKeys, contains('display_text_scale'));
    expect(settingKeys, contains('student_profile'));

    // 目标库：已有种子体系、自己的 AI 配置、旧的用户数据与旧设置。
    final target = AppDatabase.memory();
    addTearDown(target.close);
    await target.into(target.subjects).insert(
          SubjectsCompanion.insert(
            id: 'math',
            name: '数学种子',
            isSeed: const Value(true),
          ),
        );
    await target.into(target.questionRecords)
        .insert(_question('old_q', text: '将被覆盖'));
    await _putSetting(target, 'ai_provider_config', '{"apiKey":"other-key"}');
    await _putSetting(target, 'display_text_scale', '0.9');

    final restoreService = BackupService(
      target,
      imageDirectoryProvider: () async =>
          Directory.systemTemp.createTempSync('backup_restore_test'),
    );
    final summary = await restoreService.restoreBackup(exported.bytes);
    expect(summary.questionCount, 2);
    expect(summary.attemptCount, 1);
    expect(summary.compressedBytes, exported.bytes.length);

    final questions = await target.select(target.questionRecords).get();
    expect(questions.map((q) => q.id).toSet(), {'q1', 'q2'});
    final attempts = await target.select(target.attempts).get();
    expect(attempts.single.id, 'att1');
    final papers = await target.select(target.papers).get();
    expect(papers.single.blueprintJson, '{"mode":"diagnostic"}');
    final subjects = await target.select(target.subjects).get();
    expect(subjects.map((s) => s.id).toSet(), {'math', 'my_subject'});
    expect(
      subjects.firstWhere((s) => s.id == 'math').name,
      '数学种子',
    );
    expect(await _readSetting(target, 'ai_provider_config'),
        '{"apiKey":"other-key"}');
    expect(await _readSetting(target, 'display_text_scale'), '1.2');
    expect(await _readSetting(target, 'student_profile'),
        '{"enrollmentYear":2024}');
    final kps = await target.select(target.knowledgePoints).get();
    expect(kps.single.id, 'my_kp');
  });

  test('校验失败拒绝导入且不修改现有数据', () async {
    final source = AppDatabase.memory();
    final target = AppDatabase.memory();
    addTearDown(source.close);
    addTearDown(target.close);
    await source.into(source.questionRecords)
        .insert(_question('q1', text: '原始'));
    await target.into(target.questionRecords)
        .insert(_question('keep', text: '保留'));

    final service = BackupService(source);
    final exported = await service.exportBackup();
    final envelope =
        jsonDecode(utf8.decode(gzip.decode(exported.bytes))) as Map<String, dynamic>;
    final payload = envelope['payload'] as Map<String, dynamic>;
    ((payload['tables'] as Map)['question_records'] as List)[0]
        ['original_text'] = '被篡改';
    final tampered = _gzipJson(envelope);

    final restore = BackupService(target);
    await expectLater(
      restore.restoreBackup(tampered),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('校验失败'),
        ),
      ),
    );
    final rows = await target.select(target.questionRecords).get();
    expect(rows.map((q) => q.id).toList(), ['keep']);
  });

  test('拒绝损坏文件、非本应用文件、更新版本备份', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final service = BackupService(db);

    await expectLater(
      service.restoreBackup(Uint8List.fromList(utf8.encode('not gzip'))),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      service.restoreBackup(
        Uint8List.fromList(gzip.encode(utf8.encode('not json'))),
      ),
      throwsA(isA<BackupException>()),
    );
    await expectLater(
      service.restoreBackup(_gzipJson({'format': 'other', 'formatVersion': 1})),
      throwsA(isA<BackupException>()),
    );

    final payload = <String, dynamic>{
      'schemaVersion': 999,
      'tables': <String, dynamic>{},
      'settings': <dynamic>[],
      'images': <dynamic>[],
    };
    final checksum = sha256.convert(utf8.encode(jsonEncode(payload))).toString();
    final newer = _gzipJson({
      'format': BackupService.formatName,
      'formatVersion': 1,
      'checksumAlgorithm': 'sha256',
      'checksum': checksum,
      'payload': payload,
    });
    await expectLater(
      service.restoreBackup(newer),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('更新版本的 App'),
        ),
      ),
    );

    // 高压缩比文件（解压后超过上限）必须被拒绝。
    final smallLimit = BackupService(db, maxUncompressedBytes: 1024 * 1024);
    final bomb = Uint8List.fromList(
      gzip.encode(utf8.encode('a' * (2 * 1024 * 1024))),
    );
    expect(bomb.length, lessThan(64 * 1024));
    await expectLater(
      smallLimit.restoreBackup(bomb),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('上限'),
        ),
      ),
    );
  });

  test('题目图片随备份导出，恢复后图片落盘且路径重写', () async {
    final temp = await Directory.systemTemp.createTemp('backup_image_src');
    addTearDown(() => temp.delete(recursive: true));
    final sourceImage = File(p.join(temp.path, 'q1.jpg'));
    final imageBytes = <int>[1, 2, 3, 4, 5, 6, 7, 8];
    await sourceImage.writeAsBytes(imageBytes);

    final source = AppDatabase.memory();
    final target = AppDatabase.memory();
    addTearDown(source.close);
    addTearDown(target.close);
    await source.into(source.questionRecords).insert(
          _question('q1', imagePath: sourceImage.path, text: '带图题'),
        );
    await source.into(source.questionAttachments).insert(
          QuestionAttachmentsCompanion.insert(
            id: 'att_img_1',
            questionId: 'q1',
            imagePath: Value(sourceImage.path),
          ),
        );

    final service = BackupService(source);
    final exported = await service.exportBackup();
    expect(exported.summary.imageCount, 1);
    final envelope =
        jsonDecode(utf8.decode(gzip.decode(exported.bytes))) as Map<String, dynamic>;
    final payload = envelope['payload'] as Map<String, dynamic>;
    final images = payload['images'] as List;
    final image = images.single as Map<String, dynamic>;
    expect(image['originalPath'], sourceImage.path);
    expect(image['name'], startsWith('image_'));
    expect(image['sha256'], sha256.convert(imageBytes).toString());

    final restoreDir = await Directory.systemTemp.createTemp('backup_image_restore');
    addTearDown(() => restoreDir.delete(recursive: true));
    final summary = await BackupService(target)
        .restoreBackup(exported.bytes, imageDirectory: restoreDir);
    expect(summary.imageCount, 1);
    final restoredQuestion = (await target.select(target.questionRecords).get()).single;
    expect(restoredQuestion.originalImagePath, isNot(sourceImage.path));
    expect(restoredQuestion.originalImagePath, isNotNull);
    expect(restoredQuestion.originalImagePath!, contains(restoreDir.path));
    final restoredFile = File(restoredQuestion.originalImagePath!);
    expect(await restoredFile.exists(), isTrue);
    expect(await restoredFile.readAsBytes(), imageBytes);
    final restoredAttachment =
        (await target.select(target.questionAttachments).get()).single;
    expect(restoredAttachment.imagePath, restoredQuestion.originalImagePath);
  });

  test('G2 自建先修边随备份导出并恢复', () async {
    final source = AppDatabase.memory();
    addTearDown(source.close);
    await source.into(source.subjects).insert(
          SubjectsCompanion.insert(
            id: 'my_subject',
            name: '我的学科',
            isSeed: const Value(false),
          ),
        );
    await source.into(source.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'my_kp1',
            subjectId: 'my_subject',
            name: '点一',
            grade: 7,
            semester: '上学期',
            source: const Value('custom'),
            isSeed: const Value(false),
          ),
        );
    await source.into(source.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'my_kp2',
            subjectId: 'my_subject',
            name: '点二',
            grade: 7,
            semester: '上学期',
            source: const Value('custom'),
            isSeed: const Value(false),
          ),
        );
    await source.into(source.knowledgePrerequisites).insert(
          KnowledgePrerequisitesCompanion.insert(
            knowledgePointId: 'my_kp1',
            prerequisiteId: 'my_kp2',
            taxonomyVersion: const Value(''),
            source: const Value('custom'),
          ),
        );

    final exported = await BackupService(source).exportBackup();
    final envelope =
        jsonDecode(utf8.decode(gzip.decode(exported.bytes))) as Map<String, dynamic>;
    final tables =
        (envelope['payload'] as Map<String, dynamic>)['tables'] as Map<String, dynamic>;
    final exportedEdges = tables['knowledge_prerequisites'] as List;
    expect(exportedEdges, hasLength(1));
    expect((exportedEdges.single as Map)['source'], 'custom');

    final target = AppDatabase.memory();
    addTearDown(target.close);
    await BackupService(
      target,
      imageDirectoryProvider: () async =>
          Directory.systemTemp.createTempSync('backup_g2_restore'),
    ).restoreBackup(exported.bytes);
    final edges = await target.select(target.knowledgePrerequisites).get();
    expect(edges, hasLength(1));
    expect(edges.single.knowledgePointId, 'my_kp1');
    expect(edges.single.prerequisiteId, 'my_kp2');
    expect(edges.single.source, 'custom');
  });
}
