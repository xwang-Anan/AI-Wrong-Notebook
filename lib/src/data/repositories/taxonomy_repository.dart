import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_point_normalizer.dart';

/// 应用用户覆盖后的学科视图。
class SubjectView {
  const SubjectView({
    required this.id,
    required this.name,
    required this.colorHex,
    required this.icon,
    required this.sortOrder,
    required this.isSeed,
    required this.hidden,
    required this.archived,
    required this.stageRange,
  });

  final String id;
  final String name;
  final String colorHex;
  final String icon;
  final int sortOrder;
  final bool isSeed;
  final bool hidden;
  final bool archived;
  final String stageRange;
}

/// 知识点体系查询仓库（只读查询 + 少量用户编辑接口）。
/// 层级：学科 → 教材单元（年级/学期/章节）→ 知识点（带先修关系）。
class TaxonomyRepository {
  TaxonomyRepository(this.db);

  final AppDatabase db;

  Future<Map<String, KnowledgePointNormalizationRow>> _normMap() async {
    final rows = await db.select(db.knowledgePointNormalizations).get();
    return {for (final row in rows) row.knowledgePointId: row};
  }

  Future<Map<String, KnowledgePointOverrideRow>> _overrideMap() async {
    final rows = await db.select(db.knowledgePointOverrides).get();
    return {for (final row in rows) row.knowledgePointId: row};
  }

  KnowledgePointRow _withDisplayName(
    KnowledgePointRow row,
    KnowledgePointNormalizationRow? norm,
    KnowledgePointOverrideRow? override,
  ) {
    final custom = override?.customName?.trim() ?? '';
    final normalized = norm?.normalizedName.trim() ?? '';
    final display = custom.isNotEmpty
        ? KnowledgePointNormalizer.displayName(custom)
        : (normalized.isNotEmpty
            ? normalized
            : KnowledgePointNormalizer.displayName(row.name));
    final aliases = <String>[
      row.name,
      ...KnowledgePointNormalizer.parseAliases(row.aliasesJson),
      ...KnowledgePointNormalizer.parseAliases(norm?.aliasesJson),
      if (norm != null) norm.originalName,
      if (custom.isNotEmpty) custom,
    ];
    return row.copyWith(
      name: display.isEmpty ? row.name : display,
      aliasesJson: KnowledgePointNormalizer.encodeAliases(aliases),
    );
  }

  Future<void> _markNormManual(
    String id,
    KnowledgePointRow row,
    String display,
  ) async {
    final existing = await (db.select(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(id)))
        .getSingleOrNull();
    await db.into(db.knowledgePointNormalizations).insertOnConflictUpdate(
          KnowledgePointNormalizationsCompanion(
            knowledgePointId: Value(id),
            originalName: Value(existing?.originalName ?? row.name),
            normalizedName: Value(display),
            aliasesJson: Value(existing?.aliasesJson ??
                KnowledgePointNormalizer.encodeAliases([row.name])),
            granularity: Value(KnowledgePointNormalizer.granularityOf(row.name)),
            source: Value(row.source),
            updateStatus: const Value('manual'),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  Future<List<SubjectView>> listSubjects({
    bool includeArchived = false,
    bool includeHidden = false,
  }) async {
    final rows = await (db.select(db.subjects)
          ..where((t) => t.isActive.equals(true))
          ..orderBy([(t) => OrderingTerm.asc(t.sortOrder)]))
        .get();
    final overrides = await db.select(db.subjectOverrides).get();
    final bySubject = {for (final o in overrides) o.subjectId: o};
    final list = <SubjectView>[];
    for (final row in rows) {
      final o = bySubject[row.id];
      final view = SubjectView(
        id: row.id,
        name: o?.customName ?? row.name,
        colorHex: o?.colorHex ?? row.colorHex,
        icon: o?.icon ?? row.icon,
        sortOrder: o?.sortOrder ?? row.sortOrder,
        isSeed: row.isSeed,
        hidden: o?.hidden ?? false,
        archived: o?.archived ?? false,
        stageRange: row.stageRange,
      );
      if (!includeArchived && view.archived) continue;
      if (!includeHidden && view.hidden) continue;
      list.add(view);
    }
    list.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  Future<List<CurriculumUnitRow>> listUnits({
    required String subjectId,
    int? grade,
    String? semester,
    String? textbookVersion,
    bool activeOnly = true,
  }) async {
    final query = db.select(db.curriculumUnits)
      ..where((t) => t.subjectId.equals(subjectId));
    if (activeOnly) {
      query.where((t) => t.isActive.equals(true));
    }
    if (grade != null) query.where((t) => t.grade.equals(grade));
    if (semester != null && semester.isNotEmpty) {
      query.where((t) => t.semester.equals(semester));
    }
    if (textbookVersion != null && textbookVersion.isNotEmpty) {
      query.where((t) => t.textbookVersion.equals(textbookVersion));
    }
    query.orderBy([
      (t) => OrderingTerm.asc(t.grade),
      (t) => OrderingTerm.asc(t.sortOrder),
      (t) => OrderingTerm.asc(t.name),
    ]);
    return query.get();
  }

  Future<List<String>> listTextbookVersions({String? subjectId}) async {
    final query = db.select(db.curriculumUnits)
      ..where((t) => t.isActive.equals(true));
    if (subjectId != null) {
      query.where((t) => t.subjectId.equals(subjectId));
    }
    final rows = await query.get();
    final set = <String>{for (final r in rows) r.textbookVersion};
    final list = set.toList()..sort();
    return list;
  }

  Future<List<KnowledgePointRow>> listPoints({
    required String subjectId,
    int? grade,
    String? semester,
    String? unitId,
    String? domain,
    String? type,
    bool activeOnly = true,
  }) async {
    final query = db.select(db.knowledgePoints)
      ..where((t) => t.subjectId.equals(subjectId));
    if (activeOnly) query.where((t) => t.isActive.equals(true));
    if (grade != null) query.where((t) => t.grade.equals(grade));
    if (semester != null && semester.isNotEmpty) {
      query.where((t) => t.semester.equals(semester));
    }
    if (unitId != null && unitId.isNotEmpty) {
      query.where((t) => t.unitId.equals(unitId));
    }
    if (domain != null && domain.isNotEmpty) {
      query.where((t) => t.domain.equals(domain));
    }
    if (type != null && type.isNotEmpty) {
      query.where((t) => t.type.equals(type));
    }
    query.orderBy([
      (t) => OrderingTerm.asc(t.grade),
      (t) => OrderingTerm.asc(t.name),
    ]);
    final rows = await query.get();
    final norms = await _normMap();
    final overrides = await _overrideMap();
    final result = [
      for (final row in rows)
        _withDisplayName(row, norms[row.id], overrides[row.id]),
    ];
    result.sort((a, b) {
      final grade = a.grade.compareTo(b.grade);
      return grade != 0 ? grade : a.name.compareTo(b.name);
    });
    return result;
  }

  Future<KnowledgePointRow?> getPoint(String id) async {
    final row = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (row == null) return null;
    final norms = await _normMap();
    final overrides = await _overrideMap();
    return _withDisplayName(row, norms[row.id], overrides[row.id]);
  }

  /// 名称/描述/领域关键词搜索（个人化"添加或搜索知识点"入口）。
  Future<List<KnowledgePointRow>> search({
    String? subjectId,
    required String query,
    int limit = 30,
    bool activeOnly = true,
  }) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return const [];
    final lower = keyword.toLowerCase();
    final select = db.select(db.knowledgePoints);
    if (activeOnly) select.where((t) => t.isActive.equals(true));
    if (subjectId != null && subjectId.isNotEmpty) {
      select.where((t) => t.subjectId.equals(subjectId));
    }
    select.orderBy([(t) => OrderingTerm.asc(t.name)]);
    final rows = await select.get();
    final norms = await _normMap();
    final overrides = await _overrideMap();
    final keywordKey = KnowledgePointNormalizer.matchKey(keyword);
    final matches = <(int, KnowledgePointRow)>[];
    for (final raw in rows) {
      final r = _withDisplayName(raw, norms[raw.id], overrides[raw.id]);
      final name = r.name.toLowerCase();
      final desc = r.description.toLowerCase();
      final domain = r.domain.toLowerCase();
      final nameKey = KnowledgePointNormalizer.matchKey(r.name);
      final originalName = raw.name.toLowerCase();
      final originalKey = KnowledgePointNormalizer.matchKey(raw.name);
      final aliasKeys = <String>{
        ...KnowledgePointNormalizer.parseAliases(r.aliasesJson)
            .map(KnowledgePointNormalizer.matchKey),
        ...KnowledgePointNormalizer.parseAliases(raw.aliasesJson)
            .map(KnowledgePointNormalizer.matchKey),
      };
      int score;
      if (nameKey == keywordKey && keywordKey.isNotEmpty) {
        score = 110;
      } else if (aliasKeys.contains(keywordKey) && keywordKey.isNotEmpty) {
        score = 100;
      } else if (name == lower || originalName == lower) {
        score = 90;
      } else if (name.startsWith(lower)) {
        score = 80;
      } else if (nameKey.contains(keywordKey) &&
          keywordKey.isNotEmpty) {
        score = 76;
      } else if (originalKey.contains(keywordKey) &&
          keywordKey.isNotEmpty) {
        score = 74;
      } else if (aliasKeys.any((key) => key.contains(keywordKey)) &&
          keywordKey.isNotEmpty) {
        score = 70;
      } else if (name.contains(lower)) {
        score = 60;
      } else if (domain.contains(lower)) {
        score = 40;
      } else if (desc.contains(lower)) {
        score = 20;
      } else {
        continue;
      }
      matches.add((score, r));
    }
    matches.sort((a, b) {
      final c = b.$1.compareTo(a.$1);
      return c != 0 ? c : a.$2.name.compareTo(b.$2.name);
    });
    return [for (final m in matches.take(limit)) m.$2];
  }

  /// 某个知识点的直接先修知识点（默认只要 hard 关系）。
  Future<List<KnowledgePointRow>> directPrerequisites(
    String pointId, {
    bool hardOnly = true,
  }) async {
    final deps = await (db.select(db.knowledgePrerequisites)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .get();
    final ids = [
      for (final d in deps)
        if (!hardOnly || d.strength == 'hard') d.prerequisiteId,
    ];
    if (ids.isEmpty) return const [];
    return (db.select(db.knowledgePoints)
          ..where((t) => t.id.isIn(ids))
          ..orderBy([(t) => OrderingTerm.asc(t.grade)]))
        .get();
  }

  Future<List<KnowledgePrerequisiteRow>> prerequisiteEdges(
    String pointId,
  ) async {
    return (db.select(db.knowledgePrerequisites)
          ..where((t) => t.knowledgePointId.equals(pointId)))
        .get();
  }

  /// BFS 求全部先修闭包（用于"前置薄弱知识点"提示）。
  Future<List<KnowledgePointRow>> prerequisiteClosure(
    String pointId, {
    int maxDepth = 4,
    bool hardOnly = true,
  }) async {
    final visited = <String>{pointId};
    var frontier = <String>[pointId];
    for (var depth = 0; depth < maxDepth && frontier.isNotEmpty; depth++) {
      final edges = await (db.select(db.knowledgePrerequisites)
            ..where((t) => t.knowledgePointId.isIn(frontier)))
          .get();
      final next = <String>[];
      for (final e in edges) {
        if (hardOnly && e.strength != 'hard') continue;
        if (visited.add(e.prerequisiteId)) next.add(e.prerequisiteId);
      }
      frontier = next;
    }
    visited.remove(pointId);
    if (visited.isEmpty) return const [];
    final rows = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.isIn(visited.toList())))
        .get();
    rows.sort((a, b) => a.grade.compareTo(b.grade));
    return rows;
  }

  Future<List<KnowledgePointRow>> pointsByIds(List<String> ids) async {
    if (ids.isEmpty) return const [];
    return (db.select(db.knowledgePoints)
          ..where((t) => t.id.isIn(ids)))
        .get();
  }

  Future<List<SeedQuestionRow>> seedQuestionsFor(String pointId) async {
    return (db.select(db.seedQuestions)
          ..where((t) => t.topicId.equals(pointId) & t.isActive.equals(true))
          ..orderBy([(t) => OrderingTerm.asc(t.difficulty), (t) => OrderingTerm.asc(t.id)]))
        .get();
  }

  /// 学科下知识点数量（统计页/知识点浏览页用）。
  Future<Map<String, int>> countPointsBySubject() async {
    final rows = await (db.select(db.knowledgePoints)
          ..where((t) => t.isActive.equals(true)))
        .get();
    final map = <String, int>{};
    for (final r in rows) {
      map[r.subjectId] = (map[r.subjectId] ?? 0) + 1;
    }
    return map;
  }

  /// 设置学科显示偏好（隐藏/改名/颜色/排序/归档）。
  Future<void> upsertSubjectOverride(
    String subjectId, {
    String? customName,
    String? colorHex,
    String? icon,
    int? sortOrder,
    bool? hidden,
    bool? archived,
  }) async {
    await db.into(db.subjectOverrides).insertOnConflictUpdate(
          SubjectOverridesCompanion(
            subjectId: Value(subjectId),
            customName: customName == null ? const Value.absent() : Value(customName),
            colorHex: colorHex == null ? const Value.absent() : Value(colorHex),
            icon: icon == null ? const Value.absent() : Value(icon),
            sortOrder: sortOrder == null ? const Value.absent() : Value(sortOrder),
            hidden: hidden == null ? const Value.absent() : Value(hidden),
            archived: archived == null ? const Value.absent() : Value(archived),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  /// 用户新增自定义学科。
  /// 读取应用用户覆盖层后的知识点列表（改名生效、隐藏的种子节点不返回）。
  Future<List<KnowledgePointRow>> listVisiblePoints({
    required String subjectId,
    int? grade,
    String? semester,
  }) async {
    final rows = await listPoints(
      subjectId: subjectId,
      grade: grade,
      semester: semester,
    );
    final byId = await _overrideMap();
    final result = <KnowledgePointRow>[];
    for (final row in rows) {
      final o = byId[row.id];
      if (o?.hidden ?? false) continue;
      result.add(row);
    }
    return result;
  }

  /// 新增用户自建知识点（不写入种子包，重导入种子不会删除它）。
  Future<KnowledgePointRow> addCustomPoint({
    required String id,
    required String subjectId,
    required String name,
    required int grade,
    required String semester,
    String? unitId,
    String domain = '',
    String type = 'conceptual',
  }) async {
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: id,
            subjectId: subjectId,
            name: name,
            grade: grade,
            semester: semester,
            unitId: Value(unitId),
            domain: Value(domain),
            type: Value(type),
            isActive: const Value(true),
            isSeed: const Value(false),
            source: const Value('custom'),
          ),
        );
    final inserted = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(id)))
        .getSingle();
    await KnowledgePointNormalizer.upsertForPoint(db, inserted);
    return (await getPoint(id))!;
  }

  /// 知识点改名：种子节点写入覆盖层，自建节点直接更新。
  Future<void> renamePoint(String id, String name) async {
    final row = await getPoint(id);
    if (row == null) return;
    final raw = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(id)))
        .getSingleOrNull();
    if (raw == null) return;
    final display = KnowledgePointNormalizer.displayName(name.trim());
    if (display.isEmpty) return;
    if (row.isSeed) {
      final existing = await (db.select(db.knowledgePointOverrides)
            ..where((t) => t.knowledgePointId.equals(id)))
          .getSingleOrNull();
      await db.into(db.knowledgePointOverrides).insertOnConflictUpdate(
            KnowledgePointOverridesCompanion(
              knowledgePointId: Value(id),
              customName: Value(display),
              note: Value(existing?.note),
              sortOrder: Value(existing?.sortOrder),
              hidden: Value(existing?.hidden ?? false),
              updatedAt: Value(DateTime.now()),
            ),
          );
    } else {
      await (db.update(db.knowledgePoints)
            ..where((t) => t.id.equals(id)))
          .write(KnowledgePointsCompanion(name: Value(display)));
    }
    await _markNormManual(id, raw, display);
  }

  /// 隐藏/恢复知识点（写入覆盖层，种子数据保持只读）。
  Future<void> setPointHidden(String id, bool hidden) async {
    final existing = await (db.select(db.knowledgePointOverrides)
          ..where((t) => t.knowledgePointId.equals(id)))
        .getSingleOrNull();
    await db.into(db.knowledgePointOverrides).insertOnConflictUpdate(
          KnowledgePointOverridesCompanion(
            knowledgePointId: Value(id),
            customName: Value(existing?.customName),
            note: Value(existing?.note),
            sortOrder: Value(existing?.sortOrder),
            hidden: Value(hidden),
            updatedAt: Value(DateTime.now()),
          ),
        );
  }

  /// 合并知识点：把 source 的所有关联（题目/小问/作答/掌握度/排程/种子题）
  /// 迁移到 target，清理陈旧记录。自建节点删除，种子节点写入隐藏覆盖。
  /// 合并后来源 ID 记入别名表，便于历史题解析数据回溯。
  Future<void> mergePoints({
    required String sourceId,
    required String targetId,
    String reason = 'manual',
    String operatorType = 'manual',
  }) async {
    if (sourceId == targetId) return;
    final source = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(sourceId)))
        .getSingleOrNull();
    final target = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(targetId)))
        .getSingleOrNull();
    if (source == null ||
        target == null ||
        source.subjectId != target.subjectId) {
      return;
    }
    await db.transaction(() async {
      await _migratePointRelations(
        sourceId: sourceId,
        targetId: targetId,
        reason: reason,
        operatorType: operatorType,
      );
      if (!source.isSeed) {
        await (db.delete(db.knowledgePoints)
              ..where((t) => t.id.equals(sourceId)))
            .go();
      }
    });
    if (source.isSeed) {
      await setPointHidden(sourceId, true);
    }
  }

  /// 自建知识点删除：所有关联迁移到 fallback 知识点，并保留别名/合并日志。
  Future<int> deleteCustomPoint({
    required String sourceId,
    required String fallbackId,
    String reason = 'delete_custom',
  }) async {
    if (sourceId == fallbackId) return 0;
    final source = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(sourceId)))
        .getSingleOrNull();
    final fallback = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(fallbackId)))
        .getSingleOrNull();
    if (source == null || fallback == null) return 0;
    if (source.isSeed) {
      throw StateError('种子知识点不能直接删除');
    }
    if (source.subjectId != fallback.subjectId) {
      throw StateError('兜底知识点必须与来源题同一科目');
    }
    late int migrated;
    await db.transaction(() async {
      migrated = await _migratePointRelations(
        sourceId: sourceId,
        targetId: fallbackId,
        reason: reason,
        operatorType: 'manual',
      );
      await (db.delete(db.knowledgePoints)
            ..where((t) => t.id.equals(sourceId)))
          .go();
    });
    return migrated;
  }

  Future<int> _migratePointRelations({
    required String sourceId,
    required String targetId,
    required String reason,
    required String operatorType,
  }) async {
    final countRow = await db.customSelect(
      'SELECT COUNT(*) AS cnt FROM question_knowledge_points WHERE knowledge_point_id = ?',
      variables: [Variable.withString(sourceId)],
    ).getSingle();
    final migrated = countRow.read<int>('cnt');

    Future<void> copyThenDelete(String table, List<String> columns) async {
      final columnList = columns.join(', ');
      await db.customStatement(
        'INSERT OR IGNORE INTO $table ($columnList) '
        'SELECT ${columns.map((c) => c == 'knowledge_point_id' ? '?' : c).join(', ')} '
        'FROM $table WHERE knowledge_point_id = ?',
        <Object?>[targetId, sourceId],
      );
      await db.customStatement(
        'DELETE FROM $table WHERE knowledge_point_id = ?',
        <Object?>[sourceId],
      );
    }

    await copyThenDelete('question_knowledge_points', [
      'question_id',
      'knowledge_point_id',
      'role',
      'confidence',
      'source',
      'locked',
      'analysis_version',
      'created_at',
      'updated_at',
    ]);
    await copyThenDelete('question_part_knowledge_points', [
      'question_part_id',
      'knowledge_point_id',
      'role',
      'confidence',
      'source',
      'locked',
      'created_at',
      'updated_at',
    ]);
    await copyThenDelete('attempt_knowledge_points', [
      'attempt_id',
      'knowledge_point_id',
      'role',
      'weight',
    ]);
    await copyThenDelete('knowledge_mastery', [
      'knowledge_point_id',
      'score',
      'evidence_count',
      'cause',
      'source',
      'evaluated_at',
    ]);
    await copyThenDelete('knowledge_point_schedules', [
      'knowledge_point_id',
      'next_review_at',
      'last_reviewed_at',
      'interval_days',
      'review_count',
      'updated_at',
    ]);
    await db.customStatement(
      'UPDATE generated_exercises SET knowledge_point_id = ? WHERE knowledge_point_id = ?',
      <Object?>[targetId, sourceId],
    );
    await db.customStatement(
      'UPDATE paper_items SET knowledge_point_id = ? WHERE knowledge_point_id = ?',
      <Object?>[targetId, sourceId],
    );
    await db.customStatement(
      'UPDATE seed_questions SET topic_id = ? WHERE topic_id = ?',
      <Object?>[targetId, sourceId],
    );
    // 依赖边迁移并去重，避免直接把边的两端删掉。
    await db.customStatement(
      'INSERT OR IGNORE INTO knowledge_prerequisites '
      '(knowledge_point_id, prerequisite_id, strength, reason, taxonomy_version, depth) '
      'SELECT ?, prerequisite_id, strength, reason, taxonomy_version, depth '
      'FROM knowledge_prerequisites WHERE knowledge_point_id = ? AND prerequisite_id <> ?',
      <Object?>[targetId, sourceId, targetId],
    );
    await db.customStatement(
      'INSERT OR IGNORE INTO knowledge_prerequisites '
      '(knowledge_point_id, prerequisite_id, strength, reason, taxonomy_version, depth) '
      'SELECT knowledge_point_id, ?, strength, reason, taxonomy_version, depth '
      'FROM knowledge_prerequisites WHERE prerequisite_id = ? AND knowledge_point_id <> ?',
      <Object?>[targetId, sourceId, targetId],
    );
    await db.customStatement(
      'DELETE FROM knowledge_prerequisites WHERE knowledge_point_id = ? OR prerequisite_id = ?',
      <Object?>[sourceId, sourceId],
    );

    // 合并别名到目标规范化映射。
    final sourceNorm = await (db.select(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(sourceId)))
        .getSingleOrNull();
    final targetNorm = await (db.select(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(targetId)))
        .getSingleOrNull();
    final sourceRaw = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(sourceId)))
        .getSingleOrNull();
    final targetRaw = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(targetId)))
        .getSingleOrNull();
    final sourceOverride = await (db.select(db.knowledgePointOverrides)
          ..where((t) => t.knowledgePointId.equals(sourceId)))
        .getSingleOrNull();
    final aliases = <String>[
      if (targetRaw != null) targetRaw.name,
      if (targetRaw != null)
        ...KnowledgePointNormalizer.parseAliases(targetRaw.aliasesJson),
      if (targetNorm != null) ...KnowledgePointNormalizer.parseAliases(targetNorm.aliasesJson),
      if (targetNorm != null) targetNorm.originalName,
      if (sourceRaw != null) sourceRaw.name,
      if (sourceRaw != null)
        ...KnowledgePointNormalizer.parseAliases(sourceRaw.aliasesJson),
      if (sourceNorm != null) ...KnowledgePointNormalizer.parseAliases(sourceNorm.aliasesJson),
      if (sourceNorm != null) sourceNorm.normalizedName,
      if (sourceNorm != null) sourceNorm.originalName,
      if (sourceOverride?.customName != null) sourceOverride!.customName!,
    ];
    if (targetRaw != null) {
      await db.into(db.knowledgePointNormalizations).insertOnConflictUpdate(
            KnowledgePointNormalizationsCompanion(
              knowledgePointId: Value(targetId),
              originalName: Value(targetNorm?.originalName ?? targetRaw.name),
              normalizedName: Value(
                targetNorm?.normalizedName ??
                    KnowledgePointNormalizer.displayName(targetRaw.name),
              ),
              aliasesJson: Value(KnowledgePointNormalizer.encodeAliases(aliases)),
              granularity: Value(targetNorm?.granularity ??
                  KnowledgePointNormalizer.granularityOf(targetRaw.name)),
              source: Value(targetNorm?.source ?? targetRaw.source),
              updateStatus: Value(targetNorm?.updateStatus ?? 'auto'),
              updatedAt: Value(DateTime.now()),
            ),
          );
    }
    await (db.delete(db.knowledgePointNormalizations)
          ..where((t) => t.knowledgePointId.equals(sourceId)))
        .go();
    await (db.delete(db.knowledgePointOverrides)
          ..where((t) => t.knowledgePointId.equals(sourceId)))
        .go();
    await db.customStatement(
      'INSERT OR REPLACE INTO taxonomy_aliases '
      '(old_id, new_id, alias_type, textbook_version, mapping_json, taxonomy_version) '
      'VALUES (?, ?, ?, ?, ?, ?)',
      <Object?>[sourceId, targetId, 'merge', '通用', '{}', ''],
    );
    await db.customStatement(
      'DELETE FROM taxonomy_aliases WHERE new_id = ? AND old_id <> ?',
      <Object?>[sourceId, sourceId],
    );
    final subjectId = sourceRaw?.subjectId ?? targetRaw?.subjectId ?? '';
    await db.into(db.taxonomyMergeLogs).insert(
          TaxonomyMergeLogsCompanion.insert(
            id: '${sourceId}_${targetId}_${DateTime.now().microsecondsSinceEpoch}',
            subjectId: subjectId,
            sourcePointId: sourceId,
            targetPointId: targetId,
            reason: Value(reason),
            operatorType: Value(operatorType),
            migratedLinkCount: Value(migrated),
            createdAt: DateTime.now(),
          ),
        );
    return migrated;
  }

  /// 把题目在某个知识点上的关联移动到另一个知识点（同步迁移自动关联记录）。
  Future<bool> moveQuestionLinks({
    required String questionId,
    required String fromPointId,
    required String toPointId,
  }) async {
    if (fromPointId == toPointId) return false;
    final source = await (db.select(db.questionKnowledgePoints)
          ..where((t) =>
              t.questionId.equals(questionId) &
              t.knowledgePointId.equals(fromPointId)))
        .getSingleOrNull();
    if (source == null) return false;
    final target = await getPoint(toPointId);
    if (target == null) return false;
    await db.transaction(() async {
      final existing = await (db.select(db.questionKnowledgePoints)
            ..where((t) =>
                t.questionId.equals(questionId) &
                t.knowledgePointId.equals(toPointId)))
          .getSingleOrNull();
      if (existing == null) {
        await db.into(db.questionKnowledgePoints).insert(
              QuestionKnowledgePointsCompanion.insert(
                questionId: questionId,
                knowledgePointId: toPointId,
                role: Value(source.role),
                confidence: Value(source.confidence),
                source: Value('manual'),
                locked: const Value(true),
                createdAt: source.createdAt,
                updatedAt: DateTime.now(),
              ),
            );
      } else {
        await (db.update(db.questionKnowledgePoints)
              ..where((t) =>
                  t.questionId.equals(questionId) &
                  t.knowledgePointId.equals(toPointId)))
            .write(QuestionKnowledgePointsCompanion(
          source: const Value('manual'),
          locked: const Value(true),
          updatedAt: Value(DateTime.now()),
        ));
      }
      await (db.delete(db.questionKnowledgePoints)
            ..where((t) =>
                t.questionId.equals(questionId) &
                t.knowledgePointId.equals(fromPointId)))
          .go();
    });
    return true;
  }

  Future<void> addCustomSubject({
    required String id,
    required String name,
    required String colorHex,
    String stageRange = '1-12',
    String icon = '',
  }) async {
    await db.into(db.subjects).insertOnConflictUpdate(
          SubjectsCompanion.insert(
            id: id,
            name: name,
            colorHex: Value(colorHex),
            stageRange: Value(stageRange),
            icon: Value(icon),
            isSeed: const Value(false),
            isActive: const Value(true),
          ),
        );
  }
}
