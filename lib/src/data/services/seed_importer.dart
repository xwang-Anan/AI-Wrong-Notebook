import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 种子包来源（manifest + gzip json bytes）。测试中可直接从文件读取。
class SeedBundleData {
  const SeedBundleData({required this.manifest, required this.bundleBytes});
  final Map<String, dynamic> manifest;
  final Uint8List bundleBytes;
}

typedef SeedBundleLoader = Future<SeedBundleData> Function();

class SeedImportResult {
  const SeedImportResult({
    required this.imported,
    required this.version,
    required this.topics,
    required this.dependencies,
    required this.questions,
    required this.sha256Checked,
  });
  final bool imported;
  final String version;
  final int topics;
  final int dependencies;
  final int questions;
  final bool sha256Checked;
}

/// 从资源包导入 CN 知识点体系：
/// - 首次启动导入；版本未变时跳过；
/// - 旧版本升级时 upsert，并把消失的知识点标为 isActive=false（不物理删除，保留用户关联）；
/// - 全部在单个事务中完成，失败整体回滚；
/// - 记录许可与来源信息到 settings（seed_version / seed_source / seed_license / seed_attribution）。
class SeedImporter {
  SeedImporter(this.db, {SeedBundleLoader? loader})
      : _loader = loader ?? _defaultLoader;

  final AppDatabase db;
  final SeedBundleLoader _loader;

  static Future<SeedBundleData> _defaultLoader() async {
    final manifestString =
        await rootBundle.loadString('assets/seed/seed_manifest.json');
    final manifest = jsonDecode(manifestString) as Map<String, dynamic>;
    final file = manifest['bundleFile'] as String;
    final bytes = (await rootBundle.load('assets/seed/$file'))
        .buffer
        .asUint8List();
    return SeedBundleData(manifest: manifest, bundleBytes: bytes);
  }

  Future<bool> isUpToDate(String version) async {
    final row = await (db.select(db.taxonomyVersions)
          ..where((t) => t.id.equals(version)))
        .getSingleOrNull();
    return row != null;
  }

  /// 确保种子已导入到最新版本。
  Future<SeedImportResult> ensureImported() async {
    final data = await _loader();
    return importBundle(data);
  }

  Future<SeedImportResult> importBundle(SeedBundleData data) async {
    final manifest = data.manifest;
    final version = manifest['taxonomyVersion'] as String;
    final topicsCount = (manifest['counts']?['topics'] as num?)?.toInt() ?? 0;
    final depsCount =
        (manifest['counts']?['dependencies'] as num?)?.toInt() ?? 0;
    final questionsCount =
        (manifest['counts']?['questions'] as num?)?.toInt() ?? 0;

    if (await isUpToDate(version)) {
      return SeedImportResult(
        imported: false,
        version: version,
        topics: topicsCount,
        dependencies: depsCount,
        questions: questionsCount,
        sha256Checked: false,
      );
    }

    final raw = utf8.decode(
      gzip.decode(data.bundleBytes),
      allowMalformed: false,
    );
    final bundle = jsonDecode(raw) as Map<String, dynamic>;
    final now = DateTime.now();

    final subjects = (bundle['subjects'] as List).cast<Map<String, dynamic>>();
    final units = (bundle['units'] as List).cast<Map<String, dynamic>>();
    final topics = (bundle['topics'] as List).cast<Map<String, dynamic>>();
    final deps = (bundle['dependencies'] as List).cast<Map<String, dynamic>>();
    final questions =
        (bundle['questions'] as List).cast<Map<String, dynamic>>();
    final aliases = ((bundle['aliases'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();

    await db.transaction(() async {
      // 先只把种子条目置为不可用（用户自建节点 isSeed=false 不受影响），
      // 再 upsert 当前版本条目，实现"新增 + 更新 + 停用删除项"。
      await (db.update(db.knowledgePoints)
            ..where((t) => t.isSeed.equals(true)))
          .write(const KnowledgePointsCompanion(isActive: Value(false)));
      await (db.update(db.seedQuestions))
          .write(const SeedQuestionsCompanion(isActive: Value(false)));
      await (db.update(db.curriculumUnits)
            ..where((t) => t.isSeed.equals(true)))
          .write(const CurriculumUnitsCompanion(isActive: Value(false)));

      await db.batch((batch) {
        batch.insertAllOnConflictUpdate(
          db.subjects,
          [
            for (var i = 0; i < subjects.length; i++)
              SubjectsCompanion.insert(
                id: subjects[i]['id'] as String,
                name: subjects[i]['name'] as String,
                sortOrder: Value(i),
                stageRange: const Value('1-12'),
                colorHex: Value(_subjectColor(subjects[i]['id'] as String)),
                icon: Value(subjects[i]['id'] as String),
                isSeed: const Value(true),
                isActive: const Value(true),
              ),
          ],
        );

        batch.insertAllOnConflictUpdate(
          db.curriculumUnits,
          [
            for (final u in units)
              CurriculumUnitsCompanion.insert(
                id: u['id'] as String,
                subjectId: u['subjectId'] as String,
                grade: (u['grade'] as num).toInt(),
                semester: u['semester'] as String? ?? '全',
                volume: Value(u['volume'] as String? ?? ''),
                name: u['name'] as String,
                textbookVersion: Value(u['textbookVersion'] as String? ?? '通用'),
                sortOrder: Value((u['sortOrder'] as num?)?.toInt() ?? 0),
                isSeed: const Value(true),
                isActive: const Value(true),
              ),
          ],
        );

        batch.insertAllOnConflictUpdate(
          db.knowledgePoints,
          [
            for (final t in topics)
              KnowledgePointsCompanion.insert(
                id: t['id'] as String,
                subjectId: t['subjectId'] as String,
                unitId: Value(t['unitId'] as String?),
                name: t['name'] as String,
                grade: (t['grade'] as num?)?.toInt() ?? 0,
                semester: t['semester'] as String? ?? '全',
                domain: Value(t['domain'] as String? ?? ''),
                type: Value(t['type'] as String? ?? 'conceptual'),
                description: Value(t['description'] as String? ?? ''),
                masteryCriteriaJson: Value(
                    jsonEncode(t['masteryCriteria'] ?? const [])),
                diagnosticQuestionJson: Value(t['diagnosticQuestion'] == null
                    ? null
                    : jsonEncode(t['diagnosticQuestion'])),
                standardsJson:
                    Value(jsonEncode(t['standards'] ?? const [])),
                lesson: Value(t['lesson'] as String? ?? ''),
                source: const Value('seed'),
                taxonomyVersion: Value(version),
                isActive: const Value(true),
                isSeed: const Value(true),
              ),
          ],
        );

        batch.insertAllOnConflictUpdate(
          db.knowledgePrerequisites,
          [
            for (final d in deps)
              KnowledgePrerequisiteRow(
                knowledgePointId: d['topicId'] as String,
                prerequisiteId: d['prerequisiteId'] as String,
                strength: d['strength'] as String? ?? 'hard',
                reason: d['reason'] as String? ?? '',
                taxonomyVersion: version,
                depth: 1,
              ),
          ],
        );

        batch.insertAllOnConflictUpdate(
          db.seedQuestions,
          [
            for (final q in questions)
              SeedQuestionRow(
                id: q['id'] as String,
                topicId: q['topicId'] as String,
                difficulty: q['difficulty'] as String? ?? 'basic',
                type: q['type'] as String? ?? 'choice',
                prompt: q['prompt'] as String? ?? '',
                answer: q['answer'] == null ? null : '${q['answer']}',
                explanation: q['explanation'] as String? ?? '',
                verify: q['verify'] == null ? null : '${q['verify']}',
                choicesJson: q['choices'] == null
                    ? null
                    : jsonEncode(q['choices']),
                acceptJson: q['accept'] == null
                    ? null
                    : jsonEncode(q['accept']),
                // 上游部分题目的 percent 是布尔标记而非数值，无法解析时留空。
                percent: q['percent'] is num
                    ? (q['percent'] as num).toDouble()
                    : null,
                hideChoiceText: q['hideChoiceText'] == true,
                fixedFromSource: q['fixedFromSource'] == true,
                unordered: q['unordered'] == true,
                taxonomyVersion: version,
                isActive: true,
              ),
          ],
        );

        batch.insertAllOnConflictUpdate(
          db.taxonomyAliases,
          [
            for (final a in aliases)
              if ((a['oldId'] as String? ?? '').isNotEmpty &&
                  (a['newId'] as String? ?? '').isNotEmpty)
                TaxonomyAliasRow(
                  oldId: a['oldId'] as String,
                  newId: a['newId'] as String,
                  aliasType: 'legacy',
                  textbookVersion: '',
                  taxonomyVersion: version,
                ),
          ],
        );

        batch.insert(
          db.taxonomyVersions,
          TaxonomyVersionsCompanion.insert(
            id: version,
            sourceCommit:
                Value(manifest['sourceCommit'] as String? ?? ''),
            license: Value(manifest['license'] as String? ?? ''),
            bundleSha256: Value(manifest['bundleSha256'] as String? ?? ''),
            importedAt: now,
          ),
          mode: InsertMode.insertOrReplace,
        );
      });

      // 8.2 种子升级：别名迁移。把旧知识点 id 上的用户数据（锁定关联、掌握度、
      // 复习计划、覆盖设置、作答权重、举一反三、试卷条目）迁移到新 id，
      // 并清理旧 id 的先修边；历史版本记录不物理删除。
      for (final a in aliases) {
        final oldId = a['oldId'] as String? ?? '';
        final newId = a['newId'] as String? ?? '';
        if (oldId.isEmpty || newId.isEmpty || oldId == newId) continue;
        await _migrateAliasLinks(oldId, newId);
      }

      // 记录到 settings 表（种子来源与许可展示）。
      Future<void> putSetting(String key, String value) async {
        await db.into(db.settingsEntries).insertOnConflictUpdate(
              SettingsEntriesCompanion.insert(
                key: key,
                value: value,
                updatedAt: now,
              ),
            );
      }

      await putSetting('seed_version', version);
      await putSetting('seed_source', manifest['sourceUrl'] as String? ?? '');
      await putSetting('seed_license', manifest['license'] as String? ?? '');
      await putSetting(
          'seed_attribution', manifest['attribution'] as String? ?? '');
      await putSetting(
          'seed_imported_at', now.toIso8601String());
    });

    return SeedImportResult(
      imported: true,
      version: version,
      topics: topics.length,
      dependencies: deps.length,
      questions: questions.length,
      sha256Checked: false,
    );
  }

  /// 8.2：把旧知识点 id 上的用户数据迁移到新 id。
  Future<void> _migrateAliasLinks(String oldId, String newId) async {
    Future<void> run(String sql, List<Object?> vars) =>
        db.customStatement(sql, vars);

    // 题目-知识点关联：新 id 上若已有未锁定行而被旧行替换，手动锁定不丢失。
    await run('''
      DELETE FROM question_knowledge_points
      WHERE knowledge_point_id = ?
        AND locked = 0
        AND EXISTS (
          SELECT 1 FROM question_knowledge_points o
          WHERE o.question_id = question_knowledge_points.question_id
            AND o.knowledge_point_id = ?
            AND o.role = question_knowledge_points.role)
    ''', [newId, oldId]);
    await run('''
      INSERT OR IGNORE INTO question_knowledge_points
        (question_id, knowledge_point_id, role, confidence, source, locked,
         analysis_version, created_at, updated_at)
      SELECT question_id, ?, role, confidence, source, locked,
             analysis_version, created_at, updated_at
      FROM question_knowledge_points WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM question_knowledge_points WHERE knowledge_point_id = ?',
      [oldId],
    );

    // 小题-知识点关联。
    await run('''
      DELETE FROM question_part_knowledge_points
      WHERE knowledge_point_id = ?
        AND locked = 0
        AND EXISTS (
          SELECT 1 FROM question_part_knowledge_points o
          WHERE o.question_part_id =
                question_part_knowledge_points.question_part_id
            AND o.knowledge_point_id = ?
            AND o.role = question_part_knowledge_points.role)
    ''', [newId, oldId]);
    await run('''
      INSERT OR IGNORE INTO question_part_knowledge_points
        (question_part_id, knowledge_point_id, role, confidence, source, locked,
         created_at, updated_at)
      SELECT question_part_id, ?, role, confidence, source, locked,
             created_at, updated_at
      FROM question_part_knowledge_points WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM question_part_knowledge_points WHERE knowledge_point_id = ?',
      [oldId],
    );

    // 作答-知识点权重关联。
    await run('''
      INSERT OR IGNORE INTO attempt_knowledge_points
        (attempt_id, knowledge_point_id, weight, role)
      SELECT attempt_id, ?, weight, role
      FROM attempt_knowledge_points WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM attempt_knowledge_points WHERE knowledge_point_id = ?',
      [oldId],
    );

    // 掌握度、复习计划、覆盖设置：新 id 已有记录时保留新记录，否则迁移旧记录。
    await run('''
      INSERT OR IGNORE INTO knowledge_mastery
        (knowledge_point_id, score, evidence_count, cause, source, evaluated_at)
      SELECT ?, score, evidence_count, cause, source, evaluated_at
      FROM knowledge_mastery WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM knowledge_mastery WHERE knowledge_point_id = ?',
      [oldId],
    );

    await run('''
      INSERT OR IGNORE INTO knowledge_point_schedules
        (knowledge_point_id, next_review_at, last_reviewed_at, interval_days,
         review_count, updated_at)
      SELECT ?, next_review_at, last_reviewed_at, interval_days,
             review_count, updated_at
      FROM knowledge_point_schedules WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM knowledge_point_schedules WHERE knowledge_point_id = ?',
      [oldId],
    );

    await run('''
      INSERT OR IGNORE INTO knowledge_point_overrides
        (knowledge_point_id, custom_name, note, sort_order, hidden, updated_at)
      SELECT ?, custom_name, note, sort_order, hidden, updated_at
      FROM knowledge_point_overrides WHERE knowledge_point_id = ?
    ''', [newId, oldId]);
    await run(
      'DELETE FROM knowledge_point_overrides WHERE knowledge_point_id = ?',
      [oldId],
    );

    // 举一反三与试卷条目引用更新。
    await run(
      'UPDATE generated_exercises SET knowledge_point_id = ? '
      'WHERE knowledge_point_id = ?',
      [newId, oldId],
    );
    await run(
      'UPDATE paper_items SET knowledge_point_id = ? '
      'WHERE knowledge_point_id = ?',
      [newId, oldId],
    );

    // 旧 id 的先修边清理（新版本边已按新 id 写入）。
    await run(
      'DELETE FROM knowledge_prerequisites '
      'WHERE knowledge_point_id = ? OR prerequisite_id = ?',
      [oldId, oldId],
    );
  }

  /// 种子版本与许可信息（用于"关于/数据来源"页面展示）。
  Future<Map<String, String?>> licenseInfo() async {
    final rows = await db.select(db.settingsEntries).get();
    final map = {for (final r in rows) r.key: r.value};
    return {
      'version': map['seed_version'],
      'source': map['seed_source'],
      'license': map['seed_license'],
      'attribution': map['seed_attribution'],
      'importedAt': map['seed_imported_at'],
    };
  }

  static String _subjectColor(String id) {
    switch (id) {
      case 'math':
        return '1A4F8B';
      case 'chinese':
        return '1A6B3C';
      case 'english':
        return '8A4B00';
      case 'physics':
        return 'B45309';
      case 'chemistry':
        return '5B3A8C';
      case 'biology':
        return '166534';
      case 'history':
        return '7C4A1E';
      case 'geography':
        return '155E75';
      case 'politics':
        return '6B21A8';
      case 'science':
        return '9A3412';
      case 'morality':
        return '7C4A1E';
      case 'ai_literacy':
        return '155E75';
      default:
        return '555555';
    }
  }
}
