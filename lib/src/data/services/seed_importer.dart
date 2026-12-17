import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:drift/drift.dart';
import 'package:flutter/services.dart' show rootBundle;

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_point_normalizer.dart';

/// 种子数据完整性/导入异常（不再被静默吞掉）。
class SeedImportException implements Exception {
  const SeedImportException(this.message);

  final String message;

  @override
  String toString() => '种子数据异常：$message';
}

/// 种子数据状态（用于启动提示与「关于与数据来源」页面的校验/修复入口）。
class SeedStatus {
  const SeedStatus({
    required this.healthy,
    required this.version,
    required this.importedVersion,
    required this.expectedCounts,
    required this.actualCounts,
    required this.issues,
    this.bundleSha256,
    this.storedSha256,
    this.importedAt,
    this.sourceUrl,
    this.license,
    this.attribution,
    this.upgradeAvailable = false,
  });

  final bool healthy;
  final String? version;
  final String? importedVersion;
  final Map<String, int> expectedCounts;
  final Map<String, int> actualCounts;
  final List<String> issues;
  final String? bundleSha256;
  final String? storedSha256;
  final String? importedAt;
  final String? sourceUrl;
  final String? license;
  final String? attribution;

  /// G1：当前种子包版本高于已导入版本，存在待用户采纳的升级差异。
  final bool upgradeAvailable;
}

class _VerifiedSeed {
  const _VerifiedSeed({
    required this.version,
    required this.sha256,
    required this.subjects,
    required this.units,
    required this.topics,
    required this.deps,
    required this.questions,
    required this.aliases,
    required this.counts,
  });

  final String version;
  final String sha256;
  final List<Map<String, dynamic>> subjects;
  final List<Map<String, dynamic>> units;
  final List<Map<String, dynamic>> topics;
  final List<Map<String, dynamic>> deps;
  final List<Map<String, dynamic>> questions;
  final List<Map<String, dynamic>> aliases;
  final Map<String, int> counts;
}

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
    this.skippedUserNodes = 0,
    this.pendingUpgrade,
  });
  final bool imported;
  final String version;
  final int topics;
  final int dependencies;
  final int questions;
  final bool sha256Checked;
  final int skippedUserNodes;

  /// G1：检测到种子升级但尚未采纳时的差异清单（未写库）。
  final SeedUpgradePlan? pendingUpgrade;
}

/// G1：种子升级差异项。每项带稳定的 key，可整批或逐项采纳。
class SeedUpgradeItem {
  const SeedUpgradeItem({
    required this.key,
    required this.kind,
    required this.title,
    required this.detail,
    this.topicId,
    this.prerequisiteId,
    this.topic,
    this.dependency,
  });

  final String key;

  /// topicAdded / topicUpdated / topicRemoved /
  /// prereqAdded / prereqUpdated / prereqRemoved。
  final String kind;
  final String title;
  final String detail;
  final String? topicId;
  final String? prerequisiteId;
  final Map<String, dynamic>? topic;
  final Map<String, dynamic>? dependency;
}

class SeedUpgradePlan {
  const SeedUpgradePlan({
    required this.fromVersion,
    required this.toVersion,
    required this.items,
  });

  final String? fromVersion;
  final String toVersion;
  final List<SeedUpgradeItem> items;

  bool get isEmpty => items.isEmpty;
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

  static const String shaSettingKey = 'seed_bundle_sha256';
  static const String countsSettingKey = 'seed_counts';
  static const String userConflictSettingKey = 'seed_user_node_conflicts';
  static const List<String> countKeys = <String>[
    'subjects',
    'units',
    'topics',
    'dependencies',
    'questions',
  ];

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

  /// 阶段 5.1：检查种子数据完整性（哈希、清单数量、数据库实际行数）。
  Future<SeedStatus> inspect() async {
    Map<String, dynamic> manifest = const <String, dynamic>{};
    String? bundleSha;
    Map<String, int> expected = const <String, int>{};
    final issues = <String>[];
    _VerifiedSeed? verified;
    try {
      final data = await _loader();
      manifest = data.manifest;
      bundleSha = _sha256Hex(data.bundleBytes);
      verified = _verifyBundle(data);
      expected = Map<String, int>.from(verified.counts);
    } catch (e) {
      issues.add(e is SeedImportException ? e.message : '无法读取种子数据包：$e');
    }
    final map = await _readSettings();
    final version = manifest['taxonomyVersion'] as String?;
    final importedVersion = map['seed_version'];
    final storedSha = map[shaSettingKey];
    final actual = await _dbCounts();
    var upgradeAvailable = false;
    if (verified != null) {
      if (importedVersion != version) {
        if (importedVersion == null || importedVersion.isEmpty) {
          issues.add('已导入版本（无）与种子清单版本（$version）不一致');
        } else {
          // G1：已有旧版本正常使用时只提示可用升级，不把待采纳差异当损坏。
          upgradeAvailable = true;
        }
      }
      if (!upgradeAvailable) {
        if (storedSha == null || storedSha.isEmpty) {
          issues.add('缺少导入哈希记录，需要重新校验并修复');
        } else if (bundleSha != null &&
            storedSha.toLowerCase() != bundleSha.toLowerCase()) {
          issues.add('已导入数据的哈希与当前种子包不一致');
        }
        for (final key in countKeys) {
          final want = expected[key];
          final have = actual[key];
          if (want != null && have != want) {
            issues.add('$key 数量不一致：期望 $want，实际 ${have ?? 0}');
          }
        }
        final versionRow = await (db.select(db.taxonomyVersions)
              ..where((t) => t.id.equals(version ?? '')))
            .getSingleOrNull();
        if (versionRow == null) {
          issues.add('缺少当前种子版本记录');
        }
        final oldEdges = await _countWhere(
          'SELECT COUNT(*) AS c FROM knowledge_prerequisites '
          'WHERE taxonomy_version <> ? AND source = ?',
          <Object?>[version, 'seed'],
        );
        if (oldEdges > 0) {
          issues.add('存在 $oldEdges 条旧版本先修边，需要清理');
        }
        final oldAliases = await _countWhere(
          'SELECT COUNT(*) AS c FROM taxonomy_aliases '
          'WHERE taxonomy_version <> ?',
          <Object?>[version],
        );
        if (oldAliases > 0) {
          issues.add('存在 $oldAliases 条旧版本别名记录，需要清理');
        }
      }
    }
    return SeedStatus(
      healthy: issues.isEmpty,
      version: version,
      importedVersion: importedVersion,
      expectedCounts: expected,
      actualCounts: actual,
      issues: issues,
      bundleSha256: bundleSha,
      storedSha256: storedSha,
      importedAt: map['seed_imported_at'],
      sourceUrl: map['seed_source'],
      license: map['seed_license'],
      attribution: map['seed_attribution'],
      upgradeAvailable: upgradeAvailable,
    );
  }

  /// 阶段 5.1：重新校验并修复种子数据（强制重新导入，失败时抛出异常）。
  Future<SeedImportResult> repair() async {
    final data = await _loader();
    return importBundle(data, force: true);
  }

  /// 校验种子包：版本号/哈希/解压/清单数量。
  _VerifiedSeed _verifyBundle(SeedBundleData data) {
    final manifest = data.manifest;
    final version = manifest['taxonomyVersion'];
    if (version is! String || version.trim().isEmpty) {
      throw const SeedImportException('种子包缺少 taxonomyVersion');
    }
    final expectedSha = (manifest['bundleSha256'] as String? ?? '').trim();
    if (expectedSha.isEmpty) {
      throw const SeedImportException('种子清单缺少 bundleSha256，无法校验种子包');
    }
    final actualSha = _sha256Hex(data.bundleBytes);
    if (actualSha.toLowerCase() != expectedSha.toLowerCase()) {
      throw SeedImportException(
        '种子包 SHA-256 校验失败（期望 $expectedSha，实际 $actualSha）',
      );
    }
    final Map<String, dynamic> bundle;
    try {
      final raw = utf8.decode(
        gzip.decode(data.bundleBytes),
        allowMalformed: false,
      );
      bundle = jsonDecode(raw) as Map<String, dynamic>;
    } catch (e) {
      throw SeedImportException('种子包解压/解析失败：$e');
    }
    final subjects = _listOf(bundle, 'subjects');
    final units = _listOf(bundle, 'units');
    final topics = _listOf(bundle, 'topics');
    final deps = _listOf(bundle, 'dependencies');
    final questions = _listOf(bundle, 'questions');
    final aliases = ((bundle['aliases'] as List?) ?? const [])
        .cast<Map<String, dynamic>>();
    final actualCounts = <String, int>{
      'subjects': subjects.length,
      'units': units.length,
      'topics': topics.length,
      'dependencies': deps.length,
      'questions': questions.length,
    };
    final manifestCounts =
        (manifest['counts'] as Map?)?.cast<String, dynamic>() ??
            const <String, dynamic>{};
    final mismatches = <String>[];
    for (final key in countKeys) {
      final rawWant = manifestCounts[key];
      if (rawWant is! num) {
        mismatches.add('$key 清单缺少数量');
        continue;
      }
      final want = rawWant.toInt();
      if (want != actualCounts[key]) {
        mismatches.add('$key 清单 $want / 实际 ${actualCounts[key]}');
      }
    }
    if (mismatches.isNotEmpty) {
      throw SeedImportException('种子包数量校验失败：${mismatches.join('；')}');
    }
    return _VerifiedSeed(
      version: version,
      sha256: actualSha,
      subjects: subjects,
      units: units,
      topics: topics,
      deps: deps,
      questions: questions,
      aliases: aliases,
      counts: actualCounts,
    );
  }

  static List<Map<String, dynamic>> _listOf(
      Map<String, dynamic> bundle, String key) {
    final raw = bundle[key];
    if (raw is! List) {
      throw SeedImportException('种子包缺少 $key 列表');
    }
    return raw.cast<Map<String, dynamic>>();
  }

  static String _sha256Hex(List<int> bytes) =>
      crypto.sha256.convert(bytes).toString();

  Future<Map<String, int>> _dbCounts() async {
    final map = await _readSettings();
    final conflicts =
        int.tryParse((map[userConflictSettingKey] ?? '').trim()) ?? 0;
    return <String, int>{
      'subjects': await _countWhere(
        'SELECT COUNT(*) AS c FROM subjects WHERE is_seed = 1',
      ),
      'units': await _countWhere(
        'SELECT COUNT(*) AS c FROM curriculum_units WHERE is_seed = 1',
      ),
      'topics': await _countWhere(
        'SELECT COUNT(*) AS c FROM knowledge_points '
        'WHERE is_seed = 1 AND is_active = 1',
      ) +
          conflicts,
      'dependencies':
          await _countWhere(
        "SELECT COUNT(*) AS c FROM knowledge_prerequisites WHERE source = 'seed'",
      ),
      'questions': await _countWhere(
        'SELECT COUNT(*) AS c FROM seed_questions WHERE is_active = 1',
      ),
    };
  }

  Future<int> _countWhere(String sql, [List<Object?> vars = const []]) async {
    final row = await db.customSelect(sql, variables: [
      for (final v in vars) Variable<Object>(v),
    ]).getSingle();
    return row.read<int>('c');
  }

  Future<Map<String, String?>> _readSettings() async {
    final rows = await db.select(db.settingsEntries).get();
    return {for (final r in rows) r.key: r.value};
  }

  /// 校验后导入种子包；当前版本数据完整时跳过，完整性问题会触发修复式重导。
  Future<SeedImportResult> importBundle(SeedBundleData data,
      {bool force = false, bool adoptUpgrade = false}) async {
    final verified = _verifyBundle(data);
    final manifest = data.manifest;
    final version = verified.version;
    final subjects = verified.subjects;
    final units = verified.units;
    final topics = verified.topics;
    final deps = verified.deps;
    final questions = verified.questions;
    final aliases = verified.aliases;
    final installedVersion = (await _readSettings())['seed_version'];
    if (!adoptUpgrade &&
        installedVersion != null &&
        installedVersion.isNotEmpty &&
        installedVersion != version) {
      // G1：旧版本正式升级不再自动覆盖；先给差异清单，由用户整批/逐项采纳。
      final plan = await _computeUpgradePlan(verified);
      return SeedImportResult(
        imported: false,
        version: version,
        topics: topics.length,
        dependencies: deps.length,
        questions: questions.length,
        sha256Checked: true,
        pendingUpgrade: plan,
      );
    }
    if (!force && await _isSeedIntact(verified)) {
      await KnowledgePointNormalizer.syncAll(db);
      return SeedImportResult(
        imported: false,
        version: version,
        topics: topics.length,
        dependencies: deps.length,
        questions: questions.length,
        sha256Checked: true,
      );
    }
    final now = DateTime.now();
    var skippedUserNodes = 0;

    await db.transaction(() async {
      final topicIds = topics.map((t) => t['id'] as String).toList();
      final userOwned = topicIds.isEmpty
          ? const <String>[]
          : (await (db.select(db.knowledgePoints)
                    ..where((t) => t.id.isIn(topicIds) & t.isSeed.equals(false)))
                  .get())
              .map((e) => e.id)
              .toSet()
              .toList();
      skippedUserNodes = userOwned.length;
      final userOwnedSet = userOwned.toSet();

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

      // 阶段 5.1：升级清理旧版本先修边与别名（按版本保留当前版本数据）。
      await (db.delete(db.knowledgePrerequisites)
            ..where((t) =>
                t.taxonomyVersion.equals(version).not() &
                t.source.equals('seed')))
          .go();
      await (db.delete(db.taxonomyAliases)
            ..where((t) =>
                t.taxonomyVersion.equals(version).not() &
                t.aliasType.equals('legacy')))
          .go();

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
              if (!userOwnedSet.contains(t['id'] as String))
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

      // G1：种子别名只补充/更新 legacy 行；用户合并产生的 merge 别名必须保留。
      for (final a in aliases) {
        final oldId = a['oldId'] as String? ?? '';
        final newId = a['newId'] as String? ?? '';
        if (oldId.isEmpty || newId.isEmpty) continue;
        final existing = await (db.select(db.taxonomyAliases)
              ..where((t) => t.oldId.equals(oldId)))
            .getSingleOrNull();
        if (existing != null && existing.aliasType != 'legacy') continue;
        await db.into(db.taxonomyAliases).insertOnConflictUpdate(
              TaxonomyAliasRow(
                oldId: oldId,
                newId: newId,
                aliasType: 'legacy',
                textbookVersion: '',
                taxonomyVersion: version,
              ),
            );
      }

      // 先修边逐条只更新/插入 source='seed'，同主键的自建边保持不动。
      for (final d in deps) {
        final topicId = d['topicId'] as String;
        final prerequisiteId = d['prerequisiteId'] as String;
        final strength = d['strength'] as String? ?? 'hard';
        final reason = d['reason'] as String? ?? '';
        final existing = await (db.select(db.knowledgePrerequisites)
              ..where((t) =>
                  t.knowledgePointId.equals(topicId) &
                  t.prerequisiteId.equals(prerequisiteId)))
            .getSingleOrNull();
        if (existing == null) {
          await db.into(db.knowledgePrerequisites).insert(
                KnowledgePrerequisiteRow(
                  knowledgePointId: topicId,
                  prerequisiteId: prerequisiteId,
                  strength: strength,
                  reason: reason,
                  taxonomyVersion: version,
                  depth: 1,
                  source: 'seed',
                ),
              );
        } else if (existing.source == 'seed') {
          await (db.update(db.knowledgePrerequisites)
                ..where((t) =>
                    t.knowledgePointId.equals(topicId) &
                    t.prerequisiteId.equals(prerequisiteId)))
              .write(
            KnowledgePrerequisitesCompanion(
              strength: Value(strength),
              reason: Value(reason),
              taxonomyVersion: Value(version),
              depth: const Value(1),
            ),
          );
        }
      }

      // 8.2 种子升级：别名迁移。把旧知识点 id 上的用户数据（锁定关联、掌握度、
      // 复习计划、覆盖设置、作答权重、举一反三、试卷条目）迁移到新 id，
      // 并清理旧 id 的先修边；历史版本记录不物理删除。
      for (final a in aliases) {
        final oldId = a['oldId'] as String? ?? '';
        final newId = a['newId'] as String? ?? '';
        if (oldId.isEmpty || newId.isEmpty || oldId == newId) continue;
        final existingAlias = await (db.select(db.taxonomyAliases)
              ..where((t) => t.oldId.equals(oldId)))
            .getSingleOrNull();
        if (existingAlias != null && existingAlias.aliasType != 'legacy') {
          continue; // 用户已手动合并到其它点，种子升级不能改道。
        }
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
      await putSetting(shaSettingKey, verified.sha256);
      await putSetting(countsSettingKey, jsonEncode(verified.counts));
      await putSetting(userConflictSettingKey, '$skippedUserNodes');
      await putSetting('seed_source', manifest['sourceUrl'] as String? ?? '');
      await putSetting('seed_license', manifest['license'] as String? ?? '');
      await putSetting(
          'seed_attribution', manifest['attribution'] as String? ?? '');
      await putSetting(
          'seed_imported_at', now.toIso8601String());
    });
    await KnowledgePointNormalizer.syncAll(db);

    return SeedImportResult(
      imported: true,
      version: version,
      topics: topics.length,
      dependencies: deps.length,
      questions: questions.length,
      sha256Checked: true,
      skippedUserNodes: skippedUserNodes,
    );
  }

  /// G1：只计算升级差异，不写库。返回 null 表示没有可用升级。
  Future<SeedUpgradePlan?> upgradeDiff() async {
    final data = await _loader();
    final verified = _verifyBundle(data);
    return _computeUpgradePlan(verified);
  }

  Future<SeedUpgradePlan?> _computeUpgradePlan(_VerifiedSeed verified) async {
    final map = await _readSettings();
    final installed = (map['seed_version'] ?? '').trim();
    if (installed.isEmpty || installed == verified.version) return null;
    final currentRows = await (db.select(db.knowledgePoints)
          ..where((t) => t.isSeed.equals(true) & t.isActive.equals(true)))
        .get();
    final currentById = {for (final row in currentRows) row.id: row};
    final items = <SeedUpgradeItem>[];
    final newById = <String, Map<String, dynamic>>{};
    for (final t in verified.topics) {
      final id = t['id'] as String;
      newById[id] = t;
      final row = currentById[id];
      final name = t['name'] as String;
      if (row == null) {
        final grade = (t['grade'] as num?)?.toInt() ?? 0;
        final semester = t['semester'] as String? ?? '全';
        final domain = (t['domain'] as String? ?? '').trim();
        items.add(SeedUpgradeItem(
          key: 'topic:add:$id',
          kind: 'topicAdded',
          title: '新增知识点：$name',
          detail: '年级 $grade · 学期 $semester'
              '${domain.isEmpty ? '' : ' · $domain'}',
          topicId: id,
          topic: t,
        ));
        continue;
      }
      final diffs = <String>[];
      if (row.name != name) diffs.add('名称：${row.name} → $name');
      final newUnit = t['unitId'] as String?;
      if (row.unitId != newUnit) {
        diffs.add('单元：${row.unitId ?? '无'} → ${newUnit ?? '无'}');
      }
      final newGrade = (t['grade'] as num?)?.toInt() ?? 0;
      if (row.grade != newGrade) diffs.add('年级：${row.grade} → $newGrade');
      final newSemester = t['semester'] as String? ?? '全';
      if (row.semester != newSemester) {
        diffs.add('学期：${row.semester} → $newSemester');
      }
      final newDomain = t['domain'] as String? ?? '';
      if (row.domain != newDomain) {
        diffs.add('领域：${row.domain} → $newDomain');
      }
      final newType = t['type'] as String? ?? 'conceptual';
      if (row.type != newType) diffs.add('类型：${row.type} → $newType');
      final newDescription = t['description'] as String? ?? '';
      if (row.description != newDescription) diffs.add('描述已更新');
      final newLesson = t['lesson'] as String? ?? '';
      if (row.lesson != newLesson) diffs.add('讲解已更新');
      if (diffs.isNotEmpty) {
        items.add(SeedUpgradeItem(
          key: 'topic:update:$id',
          kind: 'topicUpdated',
          title: '修改知识点：${row.name} → $name',
          detail: diffs.join('；'),
          topicId: id,
          topic: t,
        ));
      }
    }
    for (final row in currentRows) {
      if (newById.containsKey(row.id)) continue;
      items.add(SeedUpgradeItem(
        key: 'topic:remove:${row.id}',
        kind: 'topicRemoved',
        title: '删除知识点：${row.name}',
        detail: '新版本不再包含该种子知识点（仅停用种子数据，用户题目/自建知识点保留）',
        topicId: row.id,
      ));
    }

    final currentDeps = await (db.select(db.knowledgePrerequisites)
          ..where((t) => t.source.equals('seed')))
        .get();
    final currentDepByKey = {
      for (final d in currentDeps) '${d.knowledgePointId}|${d.prerequisiteId}': d,
    };
    final newDepKeys = <String>{};
    String topicName(String id, [String? fallback]) =>
        newById[id]?['name'] as String? ??
        currentById[id]?.name ??
        fallback ??
        id;
    for (final d in verified.deps) {
      final topicId = d['topicId'] as String;
      final prereqId = d['prerequisiteId'] as String;
      final key = '$topicId|$prereqId';
      newDepKeys.add(key);
      final strength = d['strength'] as String? ?? 'hard';
      final reason = d['reason'] as String? ?? '';
      final existing = currentDepByKey[key];
      final label = '${topicName(topicId)} ← ${topicName(prereqId)}';
      if (existing == null) {
        items.add(SeedUpgradeItem(
          key: 'prereq:add:$key',
          kind: 'prereqAdded',
          title: '新增先修关系：$label',
          detail: '强度 $strength${reason.isEmpty ? '' : ' · $reason'}',
          topicId: topicId,
          prerequisiteId: prereqId,
          dependency: d,
        ));
      } else if (existing.strength != strength ||
          existing.reason != reason) {
        final diffs = <String>[];
        if (existing.strength != strength) {
          diffs.add('强度：${existing.strength} → $strength');
        }
        if (existing.reason != reason) diffs.add('原因：${existing.reason} → $reason');
        items.add(SeedUpgradeItem(
          key: 'prereq:update:$key',
          kind: 'prereqUpdated',
          title: '修改先修关系：$label',
          detail: diffs.join('；'),
          topicId: topicId,
          prerequisiteId: prereqId,
          dependency: d,
        ));
      }
    }
    for (final d in currentDeps) {
      final key = '${d.knowledgePointId}|${d.prerequisiteId}';
      if (newDepKeys.contains(key)) continue;
      items.add(SeedUpgradeItem(
        key: 'prereq:remove:$key',
        kind: 'prereqRemoved',
        title:
            '删除先修关系：${topicName(d.knowledgePointId)} ← ${topicName(d.prerequisiteId)}',
        detail: '新版本不再包含该先修关系',
        topicId: d.knowledgePointId,
        prerequisiteId: d.prerequisiteId,
      ));
    }
    return SeedUpgradePlan(
      fromVersion: installed,
      toVersion: verified.version,
      items: items,
    );
  }

  /// G1：采纳种子升级（selectedKeys 为 null 时整批采纳；否则逐项）。
  Future<SeedImportResult> applyUpgrade({Set<String>? selectedKeys}) async {
    final data = await _loader();
    final verified = _verifyBundle(data);
    final plan = await _computeUpgradePlan(verified);
    if (plan == null || plan.isEmpty) {
      return SeedImportResult(
        imported: false,
        version: verified.version,
        topics: verified.topics.length,
        dependencies: verified.deps.length,
        questions: verified.questions.length,
        sha256Checked: true,
      );
    }
    final selected = selectedKeys == null
        ? plan.items
        : plan.items.where((i) => selectedKeys.contains(i.key)).toList();
    if (selectedKeys != null) {
      final known = plan.items.map((i) => i.key).toSet();
      final unknown = selectedKeys.difference(known);
      if (unknown.isNotEmpty) {
        throw SeedImportException('升级差异已变化，请刷新后重试：${unknown.join('、')}');
      }
    }
    if (selected.isEmpty) {
      throw const SeedImportException('未选择任何升级项');
    }
    if (selected.length == plan.items.length) {
      // 整批采纳等价于完整导入当前种子包；先修边/别名迁移已保护自定义数据。
      return importBundle(data, force: true, adoptUpgrade: true);
    }
    final userOwned = (await (db.select(db.knowledgePoints)
              ..where((t) => t.isSeed.equals(false)))
            .get())
        .map((e) => e.id)
        .toSet();
    final touchedTopicIds = <String>{};
    final version = verified.version;
    await db.transaction(() async {
      for (final item in selected) {
        final topicId = item.topicId;
        switch (item.kind) {
          case 'topicAdded':
          case 'topicUpdated':
            if (topicId == null || userOwned.contains(topicId)) break;
            final t = item.topic!;
            await db.into(db.knowledgePoints).insertOnConflictUpdate(
                  _topicCompanion(t, version),
                );
            touchedTopicIds.add(topicId);
          case 'topicRemoved':
            if (topicId == null) break;
            await (db.update(db.knowledgePoints)
                  ..where((t) =>
                      t.id.equals(topicId) & t.isSeed.equals(true)))
                .write(const KnowledgePointsCompanion(isActive: Value(false)));
            await (db.update(db.seedQuestions)
                  ..where((t) => t.topicId.equals(topicId)))
                .write(const SeedQuestionsCompanion(isActive: Value(false)));
          case 'prereqAdded':
          case 'prereqUpdated':
            final d = item.dependency!;
            await _upsertSeedDependency(
              d['topicId'] as String,
              d['prerequisiteId'] as String,
              d['strength'] as String? ?? 'hard',
              d['reason'] as String? ?? '',
              version,
            );
          case 'prereqRemoved':
            if (topicId == null || item.prerequisiteId == null) break;
            await (db.delete(db.knowledgePrerequisites)
                  ..where((t) =>
                      t.knowledgePointId.equals(topicId) &
                      t.prerequisiteId.equals(item.prerequisiteId!) &
                      t.source.equals('seed')))
                .go();
        }
      }
      for (final q in verified.questions) {
        final topicId = q['topicId'] as String;
        if (!touchedTopicIds.contains(topicId) || userOwned.contains(topicId)) {
          continue;
        }
        await db
            .into(db.seedQuestions)
            .insertOnConflictUpdate(_seedQuestionRow(q, version));
      }
      // 仅对已采纳的新点做别名迁移，避免把旧数据迁向尚未采纳的点。
      for (final a in verified.aliases) {
        final oldId = a['oldId'] as String? ?? '';
        final newId = a['newId'] as String? ?? '';
        if (oldId.isEmpty ||
            newId.isEmpty ||
            oldId == newId ||
            !touchedTopicIds.contains(newId)) {
          continue;
        }
        final existingAlias = await (db.select(db.taxonomyAliases)
              ..where((t) => t.oldId.equals(oldId)))
            .getSingleOrNull();
        if (existingAlias != null && existingAlias.aliasType != 'legacy') {
          continue;
        }
        await _migrateAliasLinks(oldId, newId);
      }
    });
    await KnowledgePointNormalizer.syncAll(db);
    return SeedImportResult(
      imported: true,
      version: version,
      topics: verified.topics.length,
      dependencies: verified.deps.length,
      questions: verified.questions.length,
      sha256Checked: true,
    );
  }

  KnowledgePointsCompanion _topicCompanion(
      Map<String, dynamic> t, String version) {
    return KnowledgePointsCompanion.insert(
      id: t['id'] as String,
      subjectId: t['subjectId'] as String,
      unitId: Value(t['unitId'] as String?),
      name: t['name'] as String,
      grade: (t['grade'] as num?)?.toInt() ?? 0,
      semester: t['semester'] as String? ?? '全',
      domain: Value(t['domain'] as String? ?? ''),
      type: Value(t['type'] as String? ?? 'conceptual'),
      description: Value(t['description'] as String? ?? ''),
      masteryCriteriaJson: Value(jsonEncode(t['masteryCriteria'] ?? const [])),
      diagnosticQuestionJson: Value(t['diagnosticQuestion'] == null
          ? null
          : jsonEncode(t['diagnosticQuestion'])),
      standardsJson: Value(jsonEncode(t['standards'] ?? const [])),
      lesson: Value(t['lesson'] as String? ?? ''),
      source: const Value('seed'),
      taxonomyVersion: Value(version),
      isActive: const Value(true),
      isSeed: const Value(true),
    );
  }

  SeedQuestionRow _seedQuestionRow(Map<String, dynamic> q, String version) {
    return SeedQuestionRow(
      id: q['id'] as String,
      topicId: q['topicId'] as String,
      difficulty: q['difficulty'] as String? ?? 'basic',
      type: q['type'] as String? ?? 'choice',
      prompt: q['prompt'] as String? ?? '',
      answer: q['answer'] == null ? null : '${q['answer']}',
      explanation: q['explanation'] as String? ?? '',
      verify: q['verify'] == null ? null : '${q['verify']}',
      choicesJson: q['choices'] == null ? null : jsonEncode(q['choices']),
      acceptJson: q['accept'] == null ? null : jsonEncode(q['accept']),
      percent: q['percent'] is num ? (q['percent'] as num).toDouble() : null,
      hideChoiceText: q['hideChoiceText'] == true,
      fixedFromSource: q['fixedFromSource'] == true,
      unordered: q['unordered'] == true,
      taxonomyVersion: version,
      isActive: true,
    );
  }

  Future<void> _upsertSeedDependency(
    String topicId,
    String prerequisiteId,
    String strength,
    String reason,
    String version,
  ) async {
    final existing = await (db.select(db.knowledgePrerequisites)
          ..where((t) =>
              t.knowledgePointId.equals(topicId) &
              t.prerequisiteId.equals(prerequisiteId)))
        .getSingleOrNull();
    if (existing == null) {
      await db.into(db.knowledgePrerequisites).insert(
            KnowledgePrerequisiteRow(
              knowledgePointId: topicId,
              prerequisiteId: prerequisiteId,
              strength: strength,
              reason: reason,
              taxonomyVersion: version,
              depth: 1,
              source: 'seed',
            ),
          );
    } else if (existing.source == 'seed') {
      await (db.update(db.knowledgePrerequisites)
            ..where((t) =>
                t.knowledgePointId.equals(topicId) &
                t.prerequisiteId.equals(prerequisiteId)))
          .write(
        KnowledgePrerequisitesCompanion(
          strength: Value(strength),
          reason: Value(reason),
          taxonomyVersion: Value(version),
          depth: const Value(1),
        ),
      );
    }
  }

  Future<bool> _isSeedIntact(_VerifiedSeed verified) async {
    final map = await _readSettings();
    if (map['seed_version'] != verified.version) return false;
    final storedSha = (map[shaSettingKey] ?? '').trim();
    if (storedSha.isEmpty ||
        storedSha.toLowerCase() != verified.sha256.toLowerCase()) {
      return false;
    }
    final row = await (db.select(db.taxonomyVersions)
          ..where((t) => t.id.equals(verified.version)))
        .getSingleOrNull();
    if (row == null) return false;
    final actual = await _dbCounts();
    for (final key in countKeys) {
      if (actual[key] != verified.counts[key]) return false;
    }
    final oldEdges = await _countWhere(
      'SELECT COUNT(*) AS c FROM knowledge_prerequisites '
      'WHERE taxonomy_version <> ? AND source = ?',
      <Object?>[verified.version, 'seed'],
    );
    if (oldEdges > 0) return false;
    final oldAliases = await _countWhere(
      'SELECT COUNT(*) AS c FROM taxonomy_aliases '
      'WHERE taxonomy_version <> ?',
      <Object?>[verified.version],
    );
    return oldAliases == 0;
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

    // G2：自定义先修边随别名迁移端点，不能被种子升级删除。
    await run('''
      INSERT OR IGNORE INTO knowledge_prerequisites
        (knowledge_point_id, prerequisite_id, strength, reason,
         taxonomy_version, depth, source)
      SELECT ?, prerequisite_id, strength, reason, taxonomy_version, depth,
             'custom'
      FROM knowledge_prerequisites
      WHERE knowledge_point_id = ? AND source = 'custom'
        AND prerequisite_id NOT IN (?, ?)
    ''', [newId, oldId, oldId, newId]);
    await run('''
      INSERT OR IGNORE INTO knowledge_prerequisites
        (knowledge_point_id, prerequisite_id, strength, reason,
         taxonomy_version, depth, source)
      SELECT knowledge_point_id, ?, strength, reason, taxonomy_version, depth,
             'custom'
      FROM knowledge_prerequisites
      WHERE prerequisite_id = ? AND source = 'custom'
        AND knowledge_point_id NOT IN (?, ?)
    ''', [newId, oldId, oldId, newId]);
    await run('''
      DELETE FROM knowledge_prerequisites
      WHERE (knowledge_point_id = ? OR prerequisite_id = ?) AND source = 'custom'
    ''', [oldId, oldId]);

    // 旧 id 的种子先修边清理（新版本边已按新 id 写入）。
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
