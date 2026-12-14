import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_importer.dart';

SeedBundleData _loadBundled() {
  final manifestString =
      File('assets/seed/seed_manifest.json').readAsStringSync();
  final manifest = jsonDecode(manifestString) as Map<String, dynamic>;
  final bytes =
      File('assets/seed/${manifest['bundleFile']}').readAsBytesSync();
  return SeedBundleData(manifest: manifest, bundleBytes: bytes);
}

Uint8List _gzipJson(Map<String, dynamic> bundle) {
  final bytes = utf8.encode(jsonEncode(bundle));
  return Uint8List.fromList(gzip.encode(bytes));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SeedImporter', () {
    test('导入正式种子包并可通过 TaxonomyRepository 查询', () async {
      final data = _loadBundled();
      final counts = data.manifest['counts'] as Map<String, dynamic>;
      expect(counts['subjects'], 12);
      expect(counts['topics'], 4412);
      expect(counts['dependencies'], 7068);
      expect(counts['questions'], 17816);

      final db = AppDatabase.memory();
      addTearDown(db.close);
      final importer = SeedImporter(db);
      final result = await importer.importBundle(data);
      expect(result.imported, isTrue);
      expect(result.version, data.manifest['taxonomyVersion']);
      expect(result.topics, 4412);
      expect(result.dependencies, 7068);
      expect(result.questions, 17816);

      // 重复调用不重复导入。
      final again = await importer.importBundle(data);
      expect(again.imported, isFalse);

      final repo = TaxonomyRepository(db);
      final subjects = await repo.listSubjects();
      expect(subjects.length, 12);
      expect(subjects.map((s) => s.id), containsAll(['math', 'chinese', 'english']));

      final mathPoints = await repo.listPoints(subjectId: 'math');
      expect(mathPoints.length, 883);

      final sample = mathPoints.firstWhere((p) => p.name.contains('函数'));
      expect(sample.description, isNotEmpty);
      expect(sample.taxonomyVersion, data.manifest['taxonomyVersion']);

      // 搜索与先修关系可用。
      final search = await repo.search(subjectId: 'math', query: '一次函数');
      expect(search, isNotEmpty);
      KnowledgePointRow? withPrereq;
      for (final p in mathPoints) {
        if ((await repo.prerequisiteClosure(p.id)).isNotEmpty) {
          withPrereq = p;
          break;
        }
      }
      expect(withPrereq, isNotNull);
      final closure = await repo.prerequisiteClosure(withPrereq!.id);
      expect(closure, isNotEmpty);

      // 许可与来源信息写入 settings。
      final info = await importer.licenseInfo();
      expect(info['version'], data.manifest['taxonomyVersion']);
      expect(info['license'], 'CC BY-NC 4.0');
      expect(info['source'], contains('github.com'));
      expect(info['importedAt'], isNotNull);

      // 种子题：找到一道带配套题的知识点。
      KnowledgePointRow? withQuestions;
      for (final p in mathPoints) {
        if ((await repo.seedQuestionsFor(p.id)).isNotEmpty) {
          withQuestions = p;
          break;
        }
      }
      expect(withQuestions, isNotNull);
      final questions = await repo.seedQuestionsFor(withQuestions!.id);
      expect(questions, isNotEmpty);
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('升级：删除的知识点被停用，新增知识点可用', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final importer = SeedImporter(db);

      Map<String, dynamic> bundle(String version, List<String> ids) => {
            'schemaVersion': 1,
            'subjects': [
              {'id': 'math', 'name': '数学'}
            ],
            'units': const [],
            'topics': [
              for (final id in ids)
                {
                  'id': id,
                  'subjectId': 'math',
                  'name': '知识点 $id',
                  'grade': 7,
                  'semester': '上学期',
                  'domain': '代数',
                }
            ],
            'dependencies': const [],
            'questions': const [],
            'aliases': const [],
          };
      Map<String, dynamic> manifest(String version) => {
            'schemaVersion': 1,
            'taxonomyVersion': version,
            'sourceCommit': 'test',
            'license': 'CC BY-NC 4.0',
            'sourceUrl': 'https://github.com/test/repo',
            'attribution': 'test attribution',
            'bundleFile': '$version.json.gz',
            'counts': const {'topics': 0, 'dependencies': 0, 'questions': 0},
          };

      await importer.importBundle(SeedBundleData(
        manifest: manifest('v1'),
        bundleBytes: _gzipJson(bundle('v1', ['keep', 'gone'])),
      ));
      expect((await importer.licenseInfo())['version'], 'v1');

      final result = await importer.importBundle(SeedBundleData(
        manifest: manifest('v2'),
        bundleBytes: _gzipJson(bundle('v2', ['keep', 'new'])),
      ));
      expect(result.imported, isTrue);

      final rows = await db.select(db.knowledgePoints).get();
      final byId = {for (final r in rows) r.id: r};
      expect(byId['keep']!.isActive, isTrue);
      expect(byId['new']!.isActive, isTrue);
      expect(byId['gone']!.isActive, isFalse);

      final repo = TaxonomyRepository(db);
      final active = await repo.listPoints(subjectId: 'math');
      expect(active.map((p) => p.id).toSet(), {'keep', 'new'});

      // 旧版本记录仍保留。
      final versions = await db.select(db.taxonomyVersions).get();
      expect(versions.map((v) => v.id).toSet(), {'v1', 'v2'});

      // 用户自定义学科不会被升级停用。
      await repo.addCustomSubject(id: 'custom', name: '信息学', colorHex: '155E75');
      final subjects = await repo.listSubjects(includeHidden: true);
      expect(subjects.any((s) => s.id == 'custom'), isTrue);
    });

    test('升级：旧 id 别名迁移保留用户数据并清理先修边', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final importer = SeedImporter(db);
      final now = DateTime.now();

      Map<String, dynamic> bundle(
        String version,
        List<String> ids, {
        List<Map<String, dynamic>> aliases = const [],
      }) =>
          {
            'schemaVersion': 1,
            'subjects': [
              {'id': 'math', 'name': '数学'}
            ],
            'units': const [],
            'topics': [
              for (final id in ids)
                {
                  'id': id,
                  'subjectId': 'math',
                  'name': '知识点 $id',
                  'grade': 7,
                  'semester': '上学期',
                  'domain': '代数',
                }
            ],
            'dependencies': [
              {'topicId': 'keep', 'prerequisiteId': ids.last}
            ],
            'questions': const [],
            'aliases': aliases,
          };
      Map<String, dynamic> manifest(String version) => {
            'schemaVersion': 1,
            'taxonomyVersion': version,
            'sourceCommit': 'test',
            'license': 'CC BY-NC 4.0',
            'sourceUrl': 'https://github.com/test/repo',
            'attribution': 'test attribution',
            'bundleFile': '$version.json.gz',
            'counts': const {'topics': 0, 'dependencies': 0, 'questions': 0},
          };

      await importer.importBundle(SeedBundleData(
        manifest: manifest('v1'),
        bundleBytes: _gzipJson(bundle('v1', ['keep', 'old'])),
      ));

      // 用户自建知识点（种子升级不得停用）。
      await db.into(db.knowledgePoints).insert(
            KnowledgePointsCompanion.insert(
              id: 'user-point',
              subjectId: 'math',
              name: '用户自建',
              grade: 7,
              semester: '上学期',
              isSeed: const Value(false),
            ),
          );

      // 旧 id 上挂用户数据：手动锁定关联（与已有未锁定新 id 行冲突）、作答权重、
      // 掌握度、复习计划、覆盖设置、举一反三、试卷条目。
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: 'old',
              role: const Value('primary'),
              confidence: const Value(1),
              source: const Value('manual'),
              locked: const Value(true),
              analysisVersion: const Value(1),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db.into(db.questionKnowledgePoints).insert(
            QuestionKnowledgePointsCompanion.insert(
              questionId: 'q1',
              knowledgePointId: 'new-id',
              role: const Value('primary'),
              confidence: const Value(0.6),
              source: const Value('ai'),
              locked: const Value(false),
              analysisVersion: const Value(1),
              createdAt: now,
              updatedAt: now,
            ),
          );
      await db.into(db.attemptKnowledgePoints).insert(
            AttemptKnowledgePointsCompanion.insert(
              attemptId: 'a1',
              knowledgePointId: 'old',
              weight: const Value(0.8),
            ),
          );
      await db.into(db.knowledgeMastery).insert(
            KnowledgeMasteryCompanion.insert(
              knowledgePointId: 'old',
              score: const Value(0.7),
              evidenceCount: const Value(2),
              cause: const Value('旧错因'),
              source: const Value('auto'),
              evaluatedAt: now,
            ),
          );
      await db.into(db.knowledgePointSchedules).insert(
            KnowledgePointSchedulesCompanion.insert(
              knowledgePointId: 'old',
              nextReviewAt: Value(now.add(const Duration(days: 2))),
              lastReviewedAt: Value(now),
              intervalDays: const Value(3),
              reviewCount: const Value(1),
              updatedAt: now,
            ),
          );
      await db.into(db.knowledgePointOverrides).insert(
            KnowledgePointOverridesCompanion.insert(
              knowledgePointId: 'old',
              customName: const Value('旧名'),
              note: const Value('n'),
              sortOrder: const Value(1),
              updatedAt: now,
            ),
          );
      await db.customStatement(
        "INSERT INTO generated_exercises (id, question_id, difficulty, question, answer, knowledge_point_id, created_at) "
        "VALUES ('ex1', 'q-missing', 'basic', 'q', 'a', 'old', 0)",
      );
      await db.customStatement(
        "INSERT INTO paper_items (id, paper_id, knowledge_point_id) VALUES ('pi1', 'p1', 'old')",
      );

      final result = await importer.importBundle(SeedBundleData(
        manifest: manifest('v2'),
        bundleBytes: _gzipJson(bundle(
          'v2',
          ['keep', 'new-id'],
          aliases: [
            {'oldId': 'old', 'newId': 'new-id'}
          ],
        )),
      ));
      expect(result.imported, isTrue);

      // 用户节点保留且仍可用。
      final userPoint =
          await (db.select(db.knowledgePoints)..where((t) => t.id.equals('user-point')))
              .getSingle();
      expect(userPoint.isActive, isTrue);

      // 题目-知识点关联迁到新 id，手动锁定与来源保留（冲突的未锁定行被替换）。
      final links = await db.select(db.questionKnowledgePoints).get();
      expect(links.where((l) => l.knowledgePointId == 'old'), isEmpty);
      final migrated = links.singleWhere((l) => l.questionId == 'q1');
      expect(migrated.knowledgePointId, 'new-id');
      expect(migrated.locked, isTrue);
      expect(migrated.source, 'manual');

      // 其余用户数据完整迁移。
      final attempts = await db.select(db.attemptKnowledgePoints).get();
      expect(attempts.single.knowledgePointId, 'new-id');
      final mastery = await db.select(db.knowledgeMastery).get();
      expect(mastery.single.knowledgePointId, 'new-id');
      expect(mastery.single.score, 0.7);
      final schedule = await db.select(db.knowledgePointSchedules).get();
      expect(schedule.single.knowledgePointId, 'new-id');
      expect(schedule.single.reviewCount, 1);
      final override = await db.select(db.knowledgePointOverrides).get();
      expect(override.single.knowledgePointId, 'new-id');
      expect(override.single.customName, '旧名');
      final exercises = await db.select(db.generatedExercises).get();
      expect(exercises.single.knowledgePointId, 'new-id');
      final items = await db.select(db.paperItems).get();
      expect(items.single.knowledgePointId, 'new-id');

      // 旧 id 先修边清理，新 id 边保留。
      final edges = await db.select(db.knowledgePrerequisites).get();
      expect(
        edges.any((e) => e.knowledgePointId == 'old' || e.prerequisiteId == 'old'),
        isFalse,
      );
      expect(edges.any((e) => e.prerequisiteId == 'new-id'), isTrue);

      final aliases = await db.select(db.taxonomyAliases).get();
      expect(aliases.single.oldId, 'old');
      expect(aliases.single.newId, 'new-id');
    });

    test('种子包缺少版本号时抛出 FormatException', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final importer = SeedImporter(db);
      expect(
        () => importer.importBundle(SeedBundleData(
          manifest: const {},
          bundleBytes: _gzipJson(const {}),
        )),
        throwsA(anything),
      );
    });
  });

  group('TaxonomyRepository 与内置种子联动', () {
    test('学科数量与 seed 版本一致', () async {
      final data = _loadBundled();
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await SeedImporter(db).importBundle(data);
      final repo = TaxonomyRepository(db);
      final counts = await repo.countPointsBySubject();
      expect(counts.values.fold<int>(0, (a, b) => a + b), 4412);
      expect(counts['english'], 791);
      expect(counts['chinese'], 827);
      expect(counts['math'], 883);
      final version = await (db.select(db.taxonomyVersions)).get();
      expect(version.single.id, data.manifest['taxonomyVersion']);
      expect(version.single.license, 'CC BY-NC 4.0');
    }, timeout: const Timeout(Duration(minutes: 2)));
  });
}
