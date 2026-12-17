import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_point_normalizer.dart';

/// 阶段 F：自动建点、去重合并、兜底归属与合并日志。
class KnowledgePointGovernanceService {
  KnowledgePointGovernanceService({
    required AppDatabase db,
    required TaxonomyRepository taxonomy,
  })  : _db = db,
        _taxonomy = taxonomy;

  final AppDatabase _db;
  final TaxonomyRepository _taxonomy;

  static int _stableHash(String value) {
    var hash = 0x811c9dc5;
    for (final code in value.codeUnits) {
      hash ^= code;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }
    return hash;
  }

  static double _dice(String a, String b) {
    if (a == b) return 1;
    if (a.length < 2 || b.length < 2) return 0;
    final ga = <String>{for (var i = 0; i < a.length - 1; i++) a.substring(i, i + 2)};
    final gb = <String>{for (var i = 0; i < b.length - 1; i++) b.substring(i, i + 2)};
    final intersection = ga.intersection(gb).length;
    return intersection == 0 ? 0 : (2 * intersection) / (ga.length + gb.length);
  }

  Future<Map<String, KnowledgePointNormalizationRow>> _normMap() async {
    final rows = await _db.select(_db.knowledgePointNormalizations).get();
    return {for (final row in rows) row.knowledgePointId: row};
  }

  Future<int> _linkCount(String pointId) async {
    final row = await _db.customSelect(
      'SELECT COUNT(*) AS cnt FROM question_knowledge_points WHERE knowledge_point_id = ?',
      variables: [Variable.withString(pointId)],
    ).getSingle();
    return row.read<int>('cnt');
  }

  Future<KnowledgePointRow?> _findMatch({
    required String subjectId,
    required String name,
    required int grade,
    required String domain,
  }) async {
    final key = KnowledgePointNormalizer.matchKey(name);
    if (key.isEmpty) return null;
    final points = await _taxonomy.listPoints(subjectId: subjectId);
    final norms = await _normMap();
    KnowledgePointRow? fuzzyMatch;
    var fuzzyScore = 0.0;
    for (final point in points) {
      if (grade > 0 && point.grade != grade && point.grade != 0) continue;
      final norm = norms[point.id];
      final keys = KnowledgePointNormalizer.keysFor(
        name: point.name,
        normalizedName: norm?.normalizedName,
        aliasesJson: point.aliasesJson,
        normAliasesJson: norm?.aliasesJson,
      );
      if (keys.contains(key)) return point;
      // 同一名称但领域明确不同，不合并。
      if (point.grade == grade &&
          domain.isNotEmpty &&
          point.domain.isNotEmpty &&
          point.domain != domain) {
        continue;
      }
      for (final candidateKey in keys) {
        final score = _dice(key, candidateKey);
        if (score > fuzzyScore) {
          fuzzyScore = score;
          fuzzyMatch = point;
        }
      }
    }
    return fuzzyScore >= 0.85 ? fuzzyMatch : null;
  }

  /// 查找可复用知识点（含别名/规范化名称/种子与自建）。
  Future<KnowledgePointRow?> findExisting({
    required String subjectId,
    required String name,
    int? grade,
    String domain = '',
  }) {
    return _findMatch(
      subjectId: subjectId,
      name: name,
      grade: grade ?? 0,
      domain: domain,
    );
  }

  /// 自动建点或复用已有知识点；AI 建议不可信时仍可调用本方法落库。
  Future<({KnowledgePointRow point, bool created})> findOrCreate({
    required String subjectId,
    required String name,
    required int grade,
    String semester = '',
    String domain = '',
    String source = 'ai_created',
    String type = 'conceptual',
  }) async {
    final existing = await _findMatch(
      subjectId: subjectId,
      name: name,
      grade: grade,
      domain: domain,
    );
    if (existing != null) return (point: existing, created: false);

    final display = KnowledgePointNormalizer.displayName(name);
    if (display.isEmpty) {
      throw ArgumentError.value(name, 'name', '知识点名称不能为空');
    }
    final normalizedKey = KnowledgePointNormalizer.matchKey(display);
    var id = '${source}_${subjectId}_${grade}_${_stableHash('$domain|$normalizedKey')}';
    final existsById = await _taxonomy.getPoint(id);
    if (existsById != null) {
      return (point: existsById, created: false);
    }
    final rawAliases = <String>[
      if (name.trim() != display) name.trim(),
      if (domain.isNotEmpty) domain,
    ];
    await _db.into(_db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: id,
            subjectId: subjectId,
            name: display,
            aliasesJson: Value(KnowledgePointNormalizer.encodeAliases(rawAliases)),
            grade: grade,
            semester: semester,
            unitId: const Value(null),
            domain: Value(domain),
            type: Value(type),
            source: Value(source),
            isSeed: const Value(false),
            isActive: const Value(true),
          ),
        );
    final row = await (_db.select(_db.knowledgePoints)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    await KnowledgePointNormalizer.upsertForPoint(
      _db,
      row,
      extraAliases: rawAliases,
    );
    return (point: await _taxonomy.getPoint(id) ?? row, created: true);
  }

  /// 兜底归属点：科目·领域·年级，保证题目永远有归属。
  Future<({KnowledgePointRow point, bool created})> ensureFallbackPoint({
    required String subjectId,
    required String subjectName,
    int? grade,
    String domain = '',
  }) async {
    final safeGrade = (grade != null && grade > 0) ? grade : 0;
    final safeDomain = domain.trim().isEmpty ? '综合' : domain.trim();
    final existingRows = await (_db.select(_db.knowledgePoints)
          ..where((t) =>
              t.subjectId.equals(subjectId) &
              t.source.equals('fallback') &
              t.type.equals('fallback') &
              t.grade.equals(safeGrade) &
              t.domain.equals(safeDomain) &
              t.isActive.equals(true)))
        .get();
    if (existingRows.isNotEmpty) {
      final row = existingRows.first;
      return (point: await _taxonomy.getPoint(row.id) ?? row, created: false);
    }
    final name = grade != null && grade > 0
        ? '$subjectName·$safeDomain·$grade年级'
        : '$subjectName·$safeDomain';
    final id = 'fallback_${subjectId}_${safeGrade}_${_stableHash(safeDomain)}';
    final byId = await _taxonomy.getPoint(id);
    if (byId != null) return (point: byId, created: false);
    await _db.into(_db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: id,
            subjectId: subjectId,
            name: name,
            grade: safeGrade,
            semester: '',
            unitId: const Value(null),
            domain: Value(safeDomain),
            type: const Value('fallback'),
            source: const Value('fallback'),
            isSeed: const Value(false),
            isActive: const Value(true),
          ),
        );
    final row = await (_db.select(_db.knowledgePoints)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    await KnowledgePointNormalizer.upsertForPoint(_db, row);
    return (point: await _taxonomy.getPoint(id) ?? row, created: true);
  }

  /// G2：把 F1 自动建点时 AI 建议的先修点校验后落为 custom 先修边。
  ///
  /// 规则：
  /// - 每条建议必须有可信置信度（>=0.7），且能匹配到同科目已有知识点；
  /// - 不覆盖种子边（insertOrIgnore），不阻断设点（单条不可信跳过）；
  /// - 拒绝自指与形成环的边；
  /// - 返回实际写入的 custom 边数量。
  Future<int> addCustomPrerequisites({
    required String knowledgePointId,
    required String subjectId,
    required List<Map<String, dynamic>> suggestions,
    int? grade,
    String? semester,
  }) async {
    if (suggestions.isEmpty) return 0;
    final target = await _taxonomy.getPoint(knowledgePointId);
    if (target == null) return 0;
    // 边表全量载入用于环检测（先修边规模有限）。
    final edges = await _db.select(_db.knowledgePrerequisites).get();
    final prereqByPoint = <String, Set<String>>{};
    for (final edge in edges) {
      prereqByPoint
          .putIfAbsent(edge.knowledgePointId, () => <String>{})
          .add(edge.prerequisiteId);
    }
    bool reaches(String from, String to) {
      final visited = <String>{};
      final stack = <String>[from];
      while (stack.isNotEmpty) {
        final current = stack.removeLast();
        if (current == to) return true;
        if (!visited.add(current)) continue;
        stack.addAll(prereqByPoint[current] ?? const <String>{});
      }
      return false;
    }

    var added = 0;
    for (final raw in suggestions) {
      // 建议不可信不落。
      final rawConfidence = raw['confidence'];
      final confidence = rawConfidence is num
          ? rawConfidence.toDouble()
          : double.tryParse(rawConfidence?.toString() ?? '');
      if (confidence == null || confidence < 0.7) continue;
      final rawId = (raw['id'] ?? raw['knowledgePointId'] ?? '').toString().trim();
      final rawName = (raw['name'] ?? raw['knowledgePointName'] ?? '').toString().trim();
      KnowledgePointRow? match;
      if (rawId.isNotEmpty) {
        final byId = await _taxonomy.getPoint(rawId);
        if (byId != null &&
            byId.subjectId == subjectId &&
            byId.isActive &&
            byId.type != 'fallback') {
          match = byId;
        }
      }
      if (match == null && rawName.isNotEmpty) {
        match = await findExisting(
          subjectId: subjectId,
          name: rawName,
          grade: grade,
          domain: (raw['domain'] ?? '').toString(),
        );
      }
      if (match == null) continue;
      if (match.id == knowledgePointId) continue;
      if (match.type == 'fallback') continue;
      // 若已有边（种子/自建）已存在，保留原边。
      if (prereqByPoint[knowledgePointId]?.contains(match.id) == true) {
        continue;
      }
      // target 依赖 match：若 match 已直接/间接依赖 target，则成环。
      if (reaches(match.id, knowledgePointId)) continue;
      await _db.into(_db.knowledgePrerequisites).insert(
            KnowledgePrerequisitesCompanion.insert(
              knowledgePointId: knowledgePointId,
              prerequisiteId: match.id,
              strength: const Value('hard'),
              reason: Value(
                (raw['reason'] ?? '').toString().trim().isEmpty
                    ? 'AI 建议先修点'
                    : (raw['reason'] as Object).toString(),
              ),
              taxonomyVersion: const Value(''),
              depth: const Value(1),
              source: const Value('custom'),
            ),
            mode: InsertMode.insertOrIgnore,
          );
      prereqByPoint
          .putIfAbsent(knowledgePointId, () => <String>{})
          .add(match.id);
      added++;
    }
    return added;
  }

  /// 合并自建/自动建点中的同名或近义重复项，写合并日志。
  Future<int> consolidateSimilarCustomPoints({String? subjectId}) async {
    final query = _db.select(_db.knowledgePoints);
    if (subjectId != null && subjectId.isNotEmpty) {
      query.where((t) => t.subjectId.equals(subjectId));
    }
    final points = await query.get();
    final norms = await _normMap();
    final bySubject = <String, List<KnowledgePointRow>>{};
    for (final point in points) {
      if (point.isSeed || point.type == 'fallback') continue;
      bySubject.putIfAbsent(point.subjectId, () => []).add(point);
    }
    var merged = 0;
    for (final list in bySubject.values) {
      final sorted = [...list]..sort((a, b) => a.id.compareTo(b.id));
      final removed = <String>{};
      for (var i = 0; i < sorted.length; i++) {
        final a = sorted[i];
        if (removed.contains(a.id)) continue;
        for (var j = i + 1; j < sorted.length; j++) {
          final b = sorted[j];
          if (removed.contains(b.id)) continue;
          if (a.grade != b.grade &&
              a.grade != 0 &&
              b.grade != 0) {
            continue;
          }
          final na = norms[a.id]?.normalizedName ??
              KnowledgePointNormalizer.displayName(a.name);
          final nb = norms[b.id]?.normalizedName ??
              KnowledgePointNormalizer.displayName(b.name);
          final ka = KnowledgePointNormalizer.matchKey(na);
          final kb = KnowledgePointNormalizer.matchKey(nb);
          final same = ka == kb ||
              (ka.length >= 2 && _dice(ka, kb) >= 0.85);
          if (!same) continue;
          final countA = await _linkCount(a.id);
          final countB = await _linkCount(b.id);
          final target = countB > countA ? b : a;
          final source = identical(target, a) ? b : a;
          await _taxonomy.mergePoints(
            sourceId: source.id,
            targetId: target.id,
            reason: 'similar_auto',
            operatorType: 'auto',
          );
          removed.add(source.id);
          merged++;
          if (source.id == a.id) break;
        }
      }
    }
    return merged;
  }

  /// 删除自建知识点：题目关联迁移到兜底/指定知识点，保留合并日志。
  Future<int> deleteCustomPoint({
    required String pointId,
    String? fallbackPointId,
  }) async {
    final source = await _taxonomy.getPoint(pointId);
    if (source == null) return 0;
    if (source.isSeed) {
      throw StateError('种子知识点不能直接删除，只能隐藏');
    }
    KnowledgePointRow? fallback;
    if (fallbackPointId != null) {
      fallback = await _taxonomy.getPoint(fallbackPointId);
    }
    if (fallback == null || fallback.id == source.id) {
      final subjectRow = await (_db.select(_db.subjects)
            ..where((t) => t.id.equals(source.subjectId)))
          .getSingleOrNull();
      final subjectName = subjectRow?.name ?? source.subjectId;
      fallback = (await ensureFallbackPoint(
        subjectId: source.subjectId,
        subjectName: subjectName,
        grade: source.grade,
        domain: source.domain,
      ))
          .point;
    }
    if (fallback.id == source.id) {
      throw StateError('找不到可用的兜底知识点');
    }
    final migrated = await _taxonomy.deleteCustomPoint(
      sourceId: source.id,
      fallbackId: fallback.id,
      reason: 'delete_custom',
    );
    return migrated;
  }

  Future<List<TaxonomyMergeLogRow>> listMergeLogs({String? subjectId}) {
    final query = _db.select(_db.taxonomyMergeLogs)
      ..orderBy([(t) => OrderingTerm.desc(t.createdAt)]);
    if (subjectId != null && subjectId.isNotEmpty) {
      query.where((t) => t.subjectId.equals(subjectId));
    }
    return query.get();
  }

  Future<void> recordMerge({
    required String subjectId,
    required String sourcePointId,
    required String targetPointId,
    required String reason,
    required String operatorType,
    required int migratedLinkCount,
  }) async {
    await _db.into(_db.taxonomyMergeLogs).insert(
          TaxonomyMergeLogsCompanion.insert(
            id: '${sourcePointId}_${DateTime.now().microsecondsSinceEpoch}',
            subjectId: subjectId,
            sourcePointId: sourcePointId,
            targetPointId: targetPointId,
            reason: Value(reason),
            operatorType: Value(operatorType),
            migratedLinkCount: Value(migratedLinkCount),
            createdAt: DateTime.now(),
          ),
        );
  }
}

/// 供调试/导出查看的单行 JSON 描述（避免将完整对象泄露到日志）。
String mergeLogToJson(TaxonomyMergeLogRow row) => jsonEncode({
      'id': row.id,
      'subjectId': row.subjectId,
      'sourcePointId': row.sourcePointId,
      'targetPointId': row.targetPointId,
      'reason': row.reason,
      'operatorType': row.operatorType,
      'migratedLinkCount': row.migratedLinkCount,
      'createdAt': row.createdAt.toIso8601String(),
    });
