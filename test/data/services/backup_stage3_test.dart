import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';

const int _ts = 1735689600;

Map<String, dynamic> _questionRow(
  String id, {
  String? imagePath,
  bool omitOriginalText = false,
}) {
  return <String, dynamic>{
    'id': id,
    'subject': '数学',
    if (!omitOriginalText) 'original_text': '题目$id',
    'corrected_text': '',
    'mastery_level': 'new',
    'content_status': 'ready',
    'created_at': _ts,
    'updated_at': _ts,
    if (imagePath != null) 'original_image_path': imagePath,
  };
}

Map<String, dynamic> _settingRow(String key, String value) {
  return <String, dynamic>{'key': key, 'value': value, 'updated_at': _ts};
}

Map<String, dynamic> _imageItem(
  String name,
  String originalPath,
  List<int> bytes,
) {
  return <String, dynamic>{
    'name': name,
    'originalPath': originalPath,
    'data': base64Encode(bytes),
    'sha256': sha256.convert(bytes).toString(),
  };
}

Map<String, dynamic> _jobRow(String id, String questionId, String status) {
  return <String, dynamic>{
    'id': id,
    'idempotency_key': 'key-$id',
    'parent_question_id': questionId,
    'task_type': 'analysis',
    'workload_profile': 'default',
    'required_capabilities_json': '[]',
    'quality_policy': 'default',
    'queue_priority': 'normal',
    'dependency_job_ids_json': '[]',
    'model_role': 'default',
    'requested_model_class': 'default',
    'requested_model_role': 'default',
    'resolved_route_id': 'route',
    'provider_config_id': 'provider',
    'model_name': 'model',
    'prompt_version': 'v1',
    'payload_json': '{}',
    'status': status,
    'created_at': _ts,
    'updated_at': _ts,
  };
}

Map<String, dynamic> _importTaskRow(
  String id,
  String status, {
  String? draftJson,
}) {
  return <String, dynamic>{
    'id': id,
    'client_request_id': 'req-$id',
    'status': status,
    'draft_json': draftJson,
    'created_at': _ts,
    'updated_at': _ts,
  };
}

Uint8List _backupBytes({
  required Map<String, List<Map<String, dynamic>>> tables,
  List<Map<String, dynamic>> settings = const [],
  List<Map<String, dynamic>> images = const [],
}) {
  final payload = <String, dynamic>{
    'schemaVersion': 10,
    'tables': tables,
    'settings': settings,
    'images': images,
  };
  final checksum = sha256.convert(utf8.encode(jsonEncode(payload))).toString();
  var recordCount = 0;
  for (final rows in tables.values) {
    recordCount += rows.length;
  }
  final envelope = <String, dynamic>{
    'format': BackupService.formatName,
    'formatVersion': BackupService.formatVersion,
    'exportedAt': '2026-12-15T00:00:00.000Z',
    'checksumAlgorithm': 'sha256',
    'checksum': checksum,
    'manifest': <String, dynamic>{
      'formatVersion': BackupService.formatVersion,
      'schemaVersion': 10,
      'tableCount': tables.length,
      'recordCount': recordCount,
      'imageCount': images.length,
      'missingImageCount': 0,
      'missingImages': <String>[],
      'checksumAlgorithm': 'sha256',
      'checksum': checksum,
    },
    'payload': payload,
  };
  return Uint8List.fromList(gzip.encode(utf8.encode(jsonEncode(envelope))));
}

Map<String, dynamic> _decodeEnvelope(Uint8List bytes) {
  return jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;
}

Future<String?> _readSetting(AppDatabase db, String key) async {
  final row = await (db.select(db.settingsEntries)
        ..where((t) => t.key.equals(key)))
      .getSingleOrNull();
  return row?.value;
}

Future<List<String>> _questionIds(AppDatabase db) async {
  final rows = await db.select(db.questionRecords).get();
  return [for (final row in rows) row.id];
}

void main() {
  test('导出缺失图片时摘要标记不完整并在清单记录，恢复被拒绝', () async {
    final source = AppDatabase.memory();
    addTearDown(source.close);
    await source.into(source.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '题',
            correctedText: '',
            masteryLevel: 'new',
            contentStatus: 'ready',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
            originalImagePath: const Value('/nonexistent/missing.jpg'),
          ),
        );

    final exported = await BackupService(source).exportBackup();
    expect(exported.summary.isComplete, isFalse);
    expect(exported.summary.missingImagePaths, ['/nonexistent/missing.jpg']);

    final envelope = _decodeEnvelope(exported.bytes);
    final manifest = envelope['manifest'] as Map<String, dynamic>;
    expect(manifest['missingImageCount'], 1);
    expect(manifest['missingImages'], ['/nonexistent/missing.jpg']);
    expect(manifest['imageCount'], 0);
    expect(manifest['tableCount'], exported.summary.tableCount);
    expect(manifest['recordCount'], exported.summary.recordCount);
    expect(manifest['checksumAlgorithm'], 'sha256');
    expect(manifest['checksum'], envelope['checksum']);

    final target = AppDatabase.memory();
    addTearDown(target.close);
    await expectLater(
      BackupService(target).restoreBackup(
        exported.bytes,
        imageDirectory: Directory(
          p.join(Directory.systemTemp.path, 'wn_restore_should_not_exist'),
        ),
      ),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('备份不完整'),
        ),
      ),
    );
    expect(await _questionIds(target), isEmpty);
  });

  test('导出清单记录格式版本、表数量、记录数量、图片数量和校验信息', () async {
    final temp = await Directory.systemTemp.createTemp('wn_backup_manifest_');
    addTearDown(() => temp.delete(recursive: true));
    final imagePath = p.join(temp.path, 'q1.jpg');
    await File(imagePath).writeAsBytes([1, 2, 3, 4]);

    final source = AppDatabase.memory();
    addTearDown(source.close);
    await source.into(source.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '题',
            correctedText: '',
            masteryLevel: 'new',
            contentStatus: 'ready',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
            originalImagePath: Value(imagePath),
          ),
        );

    final exported = await BackupService(source).exportBackup();
    expect(exported.summary.isComplete, isTrue);
    expect(exported.summary.missingImagePaths, isEmpty);
    expect(exported.summary.questionCount, 1);
    expect(exported.summary.imageCount, 1);
    expect(exported.summary.tableCount, 31);
    expect(exported.summary.recordCount, 1);

    final envelope = _decodeEnvelope(exported.bytes);
    final manifest = envelope['manifest'] as Map<String, dynamic>;
    expect(manifest['formatVersion'], BackupService.formatVersion);
    expect(manifest['schemaVersion'], 21);
    expect(
      manifest['tableCount'],
      BackupService.userTables.length +
          BackupService.customTaxonomyTables.length,
    );
    expect(manifest['recordCount'], exported.summary.recordCount);
    expect(manifest['imageCount'], 1);
    expect(manifest['missingImageCount'], 0);
    expect(manifest['missingImages'], isEmpty);
    expect(manifest['checksumAlgorithm'], 'sha256');
    expect(manifest['checksum'], envelope['checksum']);
  });

  test('高压缩比备份在流式解压超限时被拒绝，不分配超限内存', () async {
    final target = AppDatabase.memory();
    addTearDown(target.close);
    final huge = Uint8List.fromList(
      gzip.encode(utf8.encode('a' * (2 * 1024 * 1024))),
    );
    expect(huge.length, lessThan(64 * 1024));
    final temp = await Directory.systemTemp.createTemp('wn_backup_bomb_');
    addTearDown(() => temp.delete(recursive: true));
    await expectLater(
      BackupService(
        target,
        maxUncompressedBytes: 1024 * 1024,
      ).restoreBackup(
        huge,
        imageDirectory: Directory(p.join(temp.path, 'out')),
      ),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('上限'),
        ),
      ),
    );
    expect(await _questionIds(target), isEmpty);
  });

  test('未知表、未知字段、无效引用、未知设置与缺失图片引用在写入前被拒绝', () async {
    final target = AppDatabase.memory();
    addTearDown(target.close);
    await target.into(target.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'keep',
            subject: '数学',
            originalText: '保留题目',
            correctedText: '',
            masteryLevel: 'new',
            contentStatus: 'ready',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );
    await target.into(target.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: 'display_text_scale',
            value: '0.9',
            updatedAt: DateTime.utc(2026, 1, 1),
          ),
        );
    final temp = await Directory.systemTemp.createTemp('wn_backup_invalid_');
    addTearDown(() => temp.delete(recursive: true));
    final outDir = Directory(p.join(temp.path, 'out'));

    Future<void> expectRejected(Uint8List bytes, String messagePart) async {
      await expectLater(
        BackupService(target).restoreBackup(bytes, imageDirectory: outDir),
        throwsA(
          isA<BackupException>().having(
            (e) => e.message,
            'message',
            contains(messagePart),
          ),
        ),
      );
      expect(await _questionIds(target), ['keep']);
      expect(await _readSetting(target, 'display_text_scale'), '0.9');
      expect(outDir.existsSync(), isFalse);
    }

    await expectRejected(
      _backupBytes(
        tables: {
          'question_records': [_questionRow('q1')],
          'evil_table': <Map<String, dynamic>>[],
        },
      ),
      '未知数据表',
    );

    await expectRejected(
      _backupBytes(
        tables: {
          'question_records': [
            <String, dynamic>{..._questionRow('q1'), 'evil_column': 1},
          ],
        },
      ),
      '未知字段',
    );

    await expectRejected(
      _backupBytes(
        tables: {
          'question_records': [_questionRow('q1')],
          'question_knowledge_points': [
            <String, dynamic>{
              'question_id': 'missing_q',
              'knowledge_point_id': 'missing_kp',
              'created_at': _ts,
              'updated_at': _ts,
            },
          ],
        },
      ),
      '引用关系无效',
    );

    await expectRejected(
      _backupBytes(
        tables: {
          'question_records': [_questionRow('q1')],
        },
        settings: [_settingRow('evil_setting', '1')],
      ),
      '不支持的设置项',
    );

    await expectRejected(
      _backupBytes(
        tables: {
          'question_records': [_questionRow('q1', imagePath: '/src/m.jpg')],
        },
      ),
      '备份不完整',
    );
  });

  test('恢复中途数据库写入失败时原库、原图片不变，临时目录被清理', () async {
    final target = AppDatabase.memory();
    addTearDown(target.close);
    final temp = await Directory.systemTemp.createTemp('wn_backup_atomic_');
    addTearDown(() => temp.delete(recursive: true));
    final targetDir = Directory(p.join(temp.path, 'restored'));
    await targetDir.create();
    final keepImage = File(p.join(targetDir.path, 'keep.jpg'));
    await keepImage.writeAsBytes([9, 9, 9]);

    await target.into(target.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'keep',
            subject: '数学',
            originalText: '保留题目',
            correctedText: '',
            masteryLevel: 'new',
            contentStatus: 'ready',
            createdAt: DateTime.utc(2026, 1, 1),
            updatedAt: DateTime.utc(2026, 1, 1),
            originalImagePath: Value(keepImage.path),
          ),
        );

    final bytes = _backupBytes(
      tables: {
        'question_records': [
          _questionRow(
            'qnew',
            imagePath: '/src/new.jpg',
            omitOriginalText: true,
          ),
        ],
      },
      images: [
        _imageItem('image_00001.jpg', '/src/new.jpg', [1, 2, 3])
      ],
    );

    await expectLater(
      BackupService(target).restoreBackup(bytes, imageDirectory: targetDir),
      throwsA(anything),
    );

    expect(await _questionIds(target), ['keep']);
    expect(await keepImage.readAsBytes(), [9, 9, 9]);
    final entries = targetDir.listSync().map((e) => p.basename(e.path)).toList()
      ..sort();
    expect(entries, ['keep.jpg']);
    final staging = temp
        .listSync()
        .whereType<Directory>()
        .where((d) => p.basename(d.path).startsWith('.restore_staging_'))
        .toList();
    expect(staging, isEmpty);
  });

  test('设置按白名单整体替换并保留 AI 配置与种子元数据，拒绝未知设置项', () async {
    final target = AppDatabase.memory();
    addTearDown(target.close);
    Future<void> put(String key, String value) async {
      await target.into(target.settingsEntries).insertOnConflictUpdate(
            SettingsEntriesCompanion.insert(
              key: key,
              value: value,
              updatedAt: DateTime.utc(2026, 1, 1),
            ),
          );
    }

    await put('display_text_scale', '0.9');
    await put('display_eink_mode', 'false');
    await put('student_profile', '{"old":1}');
    await put('pending_classification_qold', '{}');
    await put('theme_mode', 'dark');
    await put('ai_api_key', 'secret-key');
    await put('seed_version', 'seed-1');

    final bytes = _backupBytes(
      tables: {
        'question_records': [_questionRow('q1')],
      },
      settings: [
        _settingRow('display_text_scale', '1.5'),
        _settingRow('display_new', 'true'),
        _settingRow('student_profile', '{"enrollmentYear":2026}'),
        _settingRow('pending_classification_q1', '{"reasons":["x"]}'),
        _settingRow('pending_classification_qmissing', '{}'),
      ],
    );
    await BackupService(target).restoreBackup(
      bytes,
      imageDirectory: Directory(
        p.join(Directory.systemTemp.path, 'wn_restore_settings_unused'),
      ),
    );

    expect(await _readSetting(target, 'display_text_scale'), '1.5');
    expect(await _readSetting(target, 'display_new'), 'true');
    expect(
      await _readSetting(target, 'student_profile'),
      '{"enrollmentYear":2026}',
    );
    expect(
      await _readSetting(target, 'pending_classification_q1'),
      '{"reasons":["x"]}',
    );
    expect(await _readSetting(target, 'pending_classification_qold'), isNull);
    expect(
      await _readSetting(target, 'pending_classification_qmissing'),
      isNull,
    );
    expect(await _readSetting(target, 'display_eink_mode'), isNull);
    expect(await _readSetting(target, 'theme_mode'), isNull);
    expect(await _readSetting(target, 'ai_api_key'), 'secret-key');
    expect(await _readSetting(target, 'seed_version'), 'seed-1');

    await expectLater(
      BackupService(target).restoreBackup(
        _backupBytes(
          tables: {
            'question_records': [_questionRow('q1')],
          },
          settings: [_settingRow('evil_setting', '1')],
        ),
        imageDirectory: Directory(
          p.join(Directory.systemTemp.path, 'wn_restore_settings_unused2'),
        ),
      ),
      throwsA(
        isA<BackupException>().having(
          (e) => e.message,
          'message',
          contains('不支持的设置项'),
        ),
      ),
    );
    expect(await _readSetting(target, 'display_text_scale'), '1.5');
  });

  test('恢复后运行中任务被规范化，自定义 taxonomy 与关联数据可恢复', () async {
    final target = AppDatabase.memory();
    addTearDown(target.close);

    final bytes = _backupBytes(
      tables: {
        'subjects': [
          <String, dynamic>{
            'id': 'my_subject',
            'name': '学科甲',
            'is_seed': 0,
          },
        ],
        'curriculum_units': [
          <String, dynamic>{
            'id': 'my_unit',
            'subject_id': 'my_subject',
            'grade': 7,
            'semester': '上学期',
            'name': '单元一',
            'is_seed': 0,
          },
        ],
        'knowledge_points': [
          <String, dynamic>{
            'id': 'my_kp',
            'subject_id': 'my_subject',
            'unit_id': 'my_unit',
            'name': '知识点甲',
            'grade': 7,
            'semester': '上学期',
            'is_seed': 0,
          },
        ],
        'question_records': [_questionRow('q1')],
        'question_knowledge_points': [
          <String, dynamic>{
            'question_id': 'q1',
            'knowledge_point_id': 'my_kp',
            'created_at': _ts,
            'updated_at': _ts,
          },
        ],
        'analysis_jobs': [
          _jobRow('job_running', 'q1', 'running'),
          _jobRow('job_queued', 'q1', 'queued'),
          _jobRow('job_done', 'q1', 'completed'),
        ],
        'import_tasks': [
          _importTaskRow('t_analyzing', 'analyzing'),
          _importTaskRow('t_saving_no_draft', 'saving'),
          _importTaskRow('t_saving_draft', 'saving', draftJson: '{}'),
          _importTaskRow('t_saved', 'saved', draftJson: '{}'),
        ],
      },
    );

    await BackupService(target).restoreBackup(
      bytes,
      imageDirectory: Directory(
        p.join(Directory.systemTemp.path, 'wn_restore_taxonomy_unused'),
      ),
    );

    final kp = await (target.select(target.knowledgePoints)
          ..where((t) => t.id.equals('my_kp')))
        .getSingle();
    expect(kp.name, '知识点甲');
    expect(kp.isSeed, isFalse);
    final links = await (target.select(target.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.single.knowledgePointId, 'my_kp');

    final jobs = await target.select(target.analysisJobs).get();
    final statusById = {for (final job in jobs) job.id: job};
    expect(statusById['job_running']!.status, 'failed');
    expect(statusById['job_running']!.errorMessage, contains('任务中断'));
    expect(statusById['job_queued']!.status, 'failed');
    expect(statusById['job_done']!.status, 'completed');

    final tasks = await target.select(target.importTasks).get();
    final taskById = {for (final task in tasks) task.id: task};
    expect(taskById['t_analyzing']!.status, 'failed');
    expect(taskById['t_analyzing']!.errorCode, 'restore_interrupted');
    expect(taskById['t_saving_no_draft']!.status, 'failed');
    expect(taskById['t_saving_no_draft']!.errorCode, 'restore_interrupted');
    expect(taskById['t_saving_draft']!.status, 'review');
    expect(taskById['t_saving_draft']!.errorCode, isNull);
    expect(taskById['t_saved']!.status, 'saved');
  });
}
