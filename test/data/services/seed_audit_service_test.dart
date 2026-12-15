import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_audit_service.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_importer.dart';

Uint8List _gzipJson(Map<String, dynamic> bundle) {
  final bytes = utf8.encode(jsonEncode(bundle));
  return Uint8List.fromList(gzip.encode(bytes));
}

Map<String, dynamic> _topic(
  String id,
  String subjectId, {
  required int grade,
  Map<String, dynamic>? diagnostic,
}) =>
    {
      'id': id,
      'subjectId': subjectId,
      'name': '知识点 $id',
      'grade': grade,
      'semester': '上学期',
      'domain': '代数',
      'description': '描述 $id',
      'diagnosticQuestion': diagnostic,
    };

Map<String, dynamic> _question(String id, String topicId) => {
      'id': id,
      'topicId': topicId,
      'difficulty': 'basic',
      'type': 'choice',
      'prompt': '题目 $id',
      'answer': 'A',
      'explanation': '解析 $id',
      'choices': <Map<String, dynamic>>[
        {'label': 'A', 'text': '选项 A'},
        {'label': 'B', 'text': '选项 B'},
      ],
    };

Future<AppDatabase> _importFixture() async {
  final db = AppDatabase.memory();
  addTearDown(db.close);
  final bundle = <String, dynamic>{
    'schemaVersion': 1,
    'subjects': [
      {'id': 'math', 'name': '数学'},
      {'id': 'chinese', 'name': '语文'},
      {'id': 'english', 'name': '英语'},
    ],
    'units': const [],
    'topics': [
      _topic('m7a', 'math',
          grade: 7,
          diagnostic: {
            'prompt': '诊断 m7a',
            'answer': 'A',
            'choices': [
              {'label': 'A', 'text': '对'},
              {'label': 'B', 'text': '错'},
            ],
          }),
      _topic('m7b', 'math', grade: 7),
      _topic('m7c', 'math', grade: 7),
      _topic('m8a', 'math', grade: 8),
      _topic('c7a', 'chinese', grade: 7),
      _topic('e8a', 'english', grade: 8),
    ],
    'dependencies': const [],
    'questions': [
      _question('qm7a', 'm7a'),
      _question('qm7b', 'm7b'),
      _question('qm7c', 'm7c'),
      _question('qc7a', 'c7a'),
    ],
    'aliases': const [],
  };
  final bytes = _gzipJson(bundle);
  final manifest = <String, dynamic>{
    'schemaVersion': 1,
    'taxonomyVersion': 'v1',
    'sourceCommit': 'test',
    'license': 'CC BY-NC 4.0',
    'sourceUrl': 'https://github.com/test/repo',
    'attribution': 'test attribution',
    'bundleFile': 'v1.json.gz',
    'bundleSha256': crypto.sha256.convert(bytes).toString(),
    'counts': const {
      'subjects': 3,
      'units': 0,
      'topics': 6,
      'dependencies': 0,
      'questions': 4,
    },
  };
  final importer = SeedImporter(db);
  await importer.importBundle(SeedBundleData(
    manifest: manifest,
    bundleBytes: bytes,
  ));
  return db;
}

void main() {
  group('SeedAuditService', () {
    test('按当前年级与指定科目抽样且可复现，不含非种子/其他年级', () async {
      final db = await _importFixture();
      final service =
          SeedAuditService(db, clock: () => DateTime.utc(2026, 12, 14));

      // 用户自建知识点（非种子）不进入抽样。
      await db.into(db.knowledgePoints).insert(
            KnowledgePointsCompanion.insert(
              id: 'user-7',
              subjectId: 'math',
              name: '用户自建',
              grade: 7,
              semester: '上学期',
              isSeed: const Value(false),
            ),
          );

      expect(await service.seedVersion(), 'v1');

      final items = await service.sampleCurrentGrade(grade: 7, perSubject: 2);
      expect(items, isNotEmpty);
      // 仅语文/数学，且全部为 7 年级；英语只有 8 年级 → 不出现。
      expect(items.every((i) => i.grade == 7), isTrue);
      expect(items.map((i) => i.subjectId).toSet(), {'math', 'chinese'});
      expect(items.any((i) => i.subjectId == 'english'), isFalse);
      expect(items.any((i) => i.targetId == 'm8a' || i.targetId == 'user-7'),
          isFalse);

      final mathKps = items
          .where((i) =>
              i.targetType == 'knowledgePoint' && i.subjectId == 'math')
          .toList();
      expect(mathKps.length, 2);
      // 语文只有 1 个 7 年级知识点 → 取 1 个。
      expect(
        items
            .where((i) =>
                i.targetType == 'knowledgePoint' && i.subjectId == 'chinese')
            .length,
        1,
      );

      // m7a 被抽中时附带诊断题；种子题只归属被抽中的知识点。
      final pickedIds = mathKps.map((i) => i.targetId).toSet();
      final diag = items.where((i) => i.targetType == 'diagnosticQuestion');
      if (pickedIds.contains('m7a')) {
        expect(diag.length, 1);
        expect(diag.first.detail['prompt'], '诊断 m7a');
      }
      final seedQuestions =
          items.where((i) => i.targetType == 'seedQuestion').toList();
      expect(seedQuestions.length, pickedIds.length + 1);
      for (final q in seedQuestions) {
        expect(pickedIds.contains(q.parentKnowledgePointId) ||
            q.parentKnowledgePointId == 'c7a', isTrue);
      }

      // 同版本同年级同科目可复现。
      final again = await service.sampleCurrentGrade(grade: 7, perSubject: 2);
      expect(again.map((i) => i.stableKey).toList(),
          items.map((i) => i.stableKey).toList());
    });

    test('审核结论写入纠错记录、覆盖层，并可导出 JSON/CSV', () async {
      final db = await _importFixture();
      final now = DateTime.utc(2026, 12, 14, 12);
      final service = SeedAuditService(db, clock: () => now);

      await service.saveCorrection(
        SeedAuditCorrection(
          targetType: 'knowledgePoint',
          targetId: 'm7a',
          subjectId: 'math',
          status: 'issue',
          issueType: '知识点名称/描述错误',
          note: '含,逗号和"引号"',
          correctionText: '一次函数（修订）',
          createdAt: '2026-12-14T12:00:00.000Z',
        ),
        applyOverride: true,
      );

      final list = await service.listCorrections();
      expect(list.length, 1);
      expect(list.first.correctionText, '一次函数（修订）');

      // 用户覆盖层同步写入。
      final override = await (db.select(db.knowledgePointOverrides)
            ..where((t) => t.knowledgePointId.equals('m7a')))
          .getSingle();
      expect(override.customName, '一次函数（修订）');
      expect(override.note, '含,逗号和"引号"');
      expect(override.updatedAt.toUtc(), now);

      // 通过审核时覆盖同一目标的旧记录。
      await service.saveCorrection(
        SeedAuditCorrection(
          targetType: 'knowledgePoint',
          targetId: 'm7a',
          subjectId: 'math',
          status: 'ok',
          issueType: '格式检查',
          note: '含,逗号和"引号"',
          createdAt: '2026-12-14T12:05:00.000Z',
        ),
      );
      final after = await service.listCorrections();
      expect(after.length, 1);
      expect(after.first.status, 'ok');

      // 追加题目纠错并导出。
      await service.saveCorrection(
        SeedAuditCorrection(
          targetType: 'seedQuestion',
          targetId: 'qm7b',
          subjectId: 'math',
          status: 'issue',
          issueType: '答案或解析错误',
          note: '答案应为 B',
          createdAt: '2026-12-14T12:06:00.000Z',
        ),
      );

      final json = await service.exportJson();
      expect(json['format'], 'aiwn_seed_audit');
      expect(json['seedVersion'], 'v1');
      expect((json['corrections'] as List).length, 2);

      final csv = await service.exportCsv();
      final lines = csv.split('\n');
      expect(lines.first, startsWith('target_type,target_id,subject_id,status'));
      expect(lines.length, 3);
      expect(
        lines.any((l) => l.contains('"含,逗号和""引号"""')),
        isTrue,
      );

      // 删除记录。
      await service.removeCorrection('seedQuestion', 'qm7b');
      expect((await service.listCorrections()).length, 1);
      await service.removeCorrection('knowledgePoint', 'm7a');
      expect(await service.listCorrections(), isEmpty);
      expect((await service.exportJson())['corrections'], isEmpty);
    });

    test('显示异常数据损坏时回退为空列表', () async {
      final db = await _importFixture();
      final service = SeedAuditService(db);
      await db.into(db.settingsEntries).insertOnConflictUpdate(
            SettingsEntriesCompanion.insert(
              key: SeedAuditService.settingsKey,
              value: '{not-json',
              updatedAt: DateTime.utc(2026, 12, 14),
            ),
          );
      expect(await service.listCorrections(), isEmpty);
      expect((await service.exportJson())['corrections'], isEmpty);
    });
  });
}
