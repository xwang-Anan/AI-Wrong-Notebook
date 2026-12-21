import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_field_codec.dart';

/// 3.7：「待整理」收件箱条目的来源。
enum InboxKind {
  /// 分类校验未通过或置信度低于阈值（settingsEntries 中 pending_classification_<id>）。
  pendingClassification,

  /// 老数据迁移产生的中置信度待确认关联（question_knowledge_points.source = migration_pending）。
  migrationPending,

  /// 科目无法确定的历史题目（subjectId 为空）。
  subjectPending,

  /// N3：题干/图片材料缺失或为空，无法正常学习。
  materialIncomplete,

  /// N3：同一学段内规范化题干相同的重复题（保留最早一道，其余待处理）。
  duplicateQuestion,
}

/// 3.7：「待整理」收件箱条目。
class InboxItem {
  const InboxItem({
    required this.questionId,
    required this.kind,
    required this.title,
    this.legacyText = '',
    this.reasons = const <String>[],
    this.suggestedPrimaryId,
    this.suggestedSecondaryIds = const <String>[],
    this.confidence,
    this.newPointSuggestions = const <String>[],
    this.migrationPointIds = const <String>[],
    this.aiSubjectId,
    this.duplicateQuestionIds = const <String>[],
    this.duplicateGroupKey,
  });

  final String questionId;
  final InboxKind kind;
  final String title;
  final String legacyText;
  final List<String> reasons;
  final String? suggestedPrimaryId;
  final List<String> suggestedSecondaryIds;
  final double? confidence;
  final List<String> newPointSuggestions;
  final List<String> migrationPointIds;
  final String? aiSubjectId;

  /// N3：重复题分组内除展示题之外的其余题目 ID。
  final List<String> duplicateQuestionIds;

  /// N3：重复题分组键（normalizedHash），用于忽略整组。
  final String? duplicateGroupKey;
}

/// 3.7：「待整理」收件箱服务：集中列出待确认项并支持逐条确认。
class InboxService {
  InboxService(
    this.db, {
    required this.links,
    required this.taxonomy,
    DateTime Function()? clock,
    this.onSubjectAssigned,
    this.onClassificationConfirmed,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final KnowledgeLinkEditor links;
  final TaxonomyRepository taxonomy;

  /// 手动指定科目后触发的重新分类回调（由 App 注入 AI 分类队列）。
  final Future<void> Function(String questionId)? onSubjectAssigned;

  /// C1：用户确认/忽略待整理或迁移关联后触发图片后处理（原图保留策略复核）。
  final Future<void> Function(String questionId)? onClassificationConfirmed;
  final DateTime Function() _clock;

  Future<List<InboxItem>> list({int limit = 200}) async {
    final items = <InboxItem>[];
    final questions = await (db.select(db.questionRecords)
          ..where((t) => t.deletedAt.isNull()))
        .get();
    final questionById = <String, QuestionRecord>{
      for (final q in questions) q.id: q,
    };

    // 1) pending_classification_<questionId>
    final settingsRows = await (db.select(db.settingsEntries)).get();
    final dismissedMaterialIds = <String>{
      for (final row in settingsRows)
        if (row.key.startsWith('inbox_dismissed_material_'))
          row.key.substring('inbox_dismissed_material_'.length),
    };
    final dismissedDuplicateKeys = <String>{
      for (final row in settingsRows)
        if (row.key.startsWith('inbox_dismissed_duplicate_'))
          row.key.substring('inbox_dismissed_duplicate_'.length),
    };
    final orphanPendingKeys = <String>[];
    for (final row in settingsRows) {
      if (!row.key.startsWith('pending_classification_')) continue;
      if (row.value.trim().isEmpty) continue;
      final questionId = row.key.substring('pending_classification_'.length);
      final question = questionById[questionId];
      // 已删除/不存在的题目不进入待整理，并在列表刷新时清理孤儿 pending 记录。
      if (question == null) {
        orphanPendingKeys.add(row.key);
        continue;
      }
      String title = _titleOf(question);
      final legacyText =
          decodeStoredStringList(question.aiKnowledgePoints).join('、');
      List<String> reasons = const <String>[];
      String? primary;
      List<String> secondary = const <String>[];
      double? confidence;
      List<String> newSuggestions = const <String>[];
      String? aiSubjectId;
      try {
        final raw = jsonDecode(row.value) as Map<String, dynamic>;
        reasons = (raw['reasons'] as List<dynamic>? ?? const <dynamic>[])
            .map((e) => e.toString())
            .toList();
        final ai =
            raw['ai'] as Map<String, dynamic>? ?? const <String, dynamic>{};
        final p = (ai['primaryKnowledgePointId'] ?? '').toString();
        if (p.isNotEmpty) primary = p;
        secondary = (ai['secondaryKnowledgePointIds'] as List<dynamic>? ??
                const <dynamic>[])
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList();
        final c = ai['confidence'];
        if (c is num) confidence = c.toDouble();
        final aiSubj = (ai['subjectId'] ?? '').toString();
        if (aiSubj.isNotEmpty) aiSubjectId = aiSubj;
        final suggestionList =
            ai['newKnowledgePointSuggestions'] as List<dynamic>? ??
                const <dynamic>[];
        newSuggestions = <String>[
          for (final s in suggestionList)
            if (s is Map) (s['name'] ?? '').toString(),
        ].where((e) => e.isNotEmpty).toList();
      } catch (_) {
        reasons = const <String>['待整理记录格式无法解析'];
      }
      items.add(InboxItem(
        questionId: questionId,
        kind: InboxKind.pendingClassification,
        title: title,
        legacyText: legacyText,
        reasons: reasons,
        suggestedPrimaryId: primary,
        suggestedSecondaryIds: secondary,
        confidence: confidence,
        newPointSuggestions: newSuggestions,
        aiSubjectId: aiSubjectId,
      ));
    }

    // 2) migration_pending 关联
    final orphanMigrationRows = <QuestionKnowledgePointRow>[];
    final migrationRows = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.source.equals('migration_pending')))
        .get();
    if (migrationRows.isNotEmpty) {
      final byQuestion = <String, List<String>>{};
      for (final row in migrationRows) {
        if (questionById[row.questionId] == null) {
          orphanMigrationRows.add(row);
          continue;
        }
        byQuestion
            .putIfAbsent(row.questionId, () => <String>[])
            .add(row.knowledgePointId);
      }
      for (final entry in byQuestion.entries) {
        final question = questionById[entry.key];
        // 已软删/不存在的题目不再进入待整理，避免孤儿条目。
        if (question == null) continue;
        items.add(InboxItem(
          questionId: entry.key,
          kind: InboxKind.migrationPending,
          title: _titleOf(question),
          legacyText:
              decodeStoredStringList(question.aiKnowledgePoints).join('、'),
          reasons: const <String>['老数据迁移：中置信度知识点关联待确认'],
          migrationPointIds: entry.value,
        ));
      }
    }

    // 3) 科目待确认
    for (final q in questions) {
      final subjectId = q.subjectId ?? '';
      if (subjectId.isNotEmpty && subjectId != 'unknown') continue;
      items.add(InboxItem(
        questionId: q.id,
        kind: InboxKind.subjectPending,
        title: _titleOf(q),
        legacyText: decodeStoredStringList(q.aiKnowledgePoints).join('、'),
        reasons: const <String>['科目无法确定，请指定所属科目'],
      ));
    }

    // 4) N3：材料不全（没有任何可读题干/图片）。
    for (final q in questions) {
      if (dismissedMaterialIds.contains(q.id)) continue;
      final text = q.correctedText.trim().isNotEmpty
          ? q.correctedText.trim()
          : q.originalText.trim();
      if (text.isNotEmpty) continue;
      final hasImage = (q.originalImagePath ?? '').trim().isNotEmpty ||
          (q.displayImagePath ?? '').trim().isNotEmpty;
      if (hasImage) continue;
      items.add(InboxItem(
        questionId: q.id,
        kind: InboxKind.materialIncomplete,
        title: _titleOf(q),
        legacyText: decodeStoredStringList(q.aiKnowledgePoints).join('、'),
        reasons: const <String>['材料不全：缺少可读题干或题图，请补拍或删除'],
      ));
    }

    // 5) N3：重复题（同一学段内 normalizedHash 相同，保留最早一道）。
    final byHash = <String, List<QuestionRecord>>{};
    for (final q in questions) {
      final hash = (q.normalizedHash ?? '').trim();
      if (hash.isEmpty) continue;
      byHash.putIfAbsent(hash, () => <QuestionRecord>[]).add(q);
    }
    for (final entry in byHash.entries) {
      if (entry.value.length < 2) continue;
      if (dismissedDuplicateKeys.contains(entry.key)) continue;
      final sorted = [...entry.value]
        ..sort((a, b) => a.createdAt.compareTo(b.createdAt));
      final canonical = sorted.first;
      final duplicates = sorted.skip(1).map((q) => q.id).toList();
      items.add(InboxItem(
        questionId: canonical.id,
        kind: InboxKind.duplicateQuestion,
        title: _titleOf(canonical),
        legacyText:
            decodeStoredStringList(canonical.aiKnowledgePoints).join('、'),
        reasons: <String>['重复题：与另外 ${duplicates.length} 道题内容相同，建议保留最早一道'],
        duplicateQuestionIds: duplicates,
        duplicateGroupKey: entry.key,
      ));
    }

    // 排序：分类待确认 → 迁移待确认 → 科目待确认 → 材料不全 → 重复题；同类按题干。
    int rank(InboxKind kind) => switch (kind) {
          InboxKind.pendingClassification => 0,
          InboxKind.migrationPending => 1,
          InboxKind.subjectPending => 2,
          InboxKind.materialIncomplete => 3,
          InboxKind.duplicateQuestion => 4,
        };
    items.sort((a, b) {
      final r = rank(a.kind).compareTo(rank(b.kind));
      return r != 0 ? r : a.title.compareTo(b.title);
    });
    // 同一题在 pending/migration/subject 中只显示优先级最高的一条，避免重复待整理。
    final seenQuestionIds = <String>{};
    final deduped = <InboxItem>[];
    for (final item in items) {
      if (item.kind != InboxKind.materialIncomplete &&
          item.kind != InboxKind.duplicateQuestion &&
          !seenQuestionIds.add(item.questionId)) {
        continue;
      }
      deduped.add(item);
    }
    if (orphanPendingKeys.isNotEmpty || orphanMigrationRows.isNotEmpty) {
      await db.transaction(() async {
        for (final key in orphanPendingKeys) {
          await (db.delete(db.settingsEntries)..where((t) => t.key.equals(key)))
              .go();
        }
        for (final row in orphanMigrationRows) {
          await (db.delete(db.questionKnowledgePoints)
                ..where((t) =>
                    t.questionId.equals(row.questionId) &
                    t.knowledgePointId.equals(row.knowledgePointId) &
                    t.source.equals('migration_pending')))
              .go();
        }
      });
    }
    return deduped.take(limit).toList();
  }

  String _titleOf(QuestionRecord q) {
    final text = q.correctedText.trim().isNotEmpty
        ? q.correctedText.trim()
        : q.originalText.trim();
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ');
    if (oneLine.isEmpty) return '（空题干） ${q.id}';
    return oneLine.length > 40 ? '${oneLine.substring(0, 40)}…' : oneLine;
  }

  Future<int> _latestAnalysisVersion(String questionId) async {
    final rows = await (db.select(db.analyses)
          ..where((t) => t.questionId.equals(questionId))
          ..orderBy(<OrderClauseGenerator<$AnalysesTable>>[
            (t) => OrderingTerm.desc(t.version),
          ])
          ..limit(1))
        .get();
    return rows.isEmpty ? 1 : rows.first.version;
  }

  /// 采纳 AI 建议的候选知识点（只接受仍存在于分类库中的 ID），并锁定为手动分类。
  /// 返回是否实际写入了分类。
  Future<bool> acceptPending(InboxItem item) async {
    final question = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals(item.questionId) & t.deletedAt.isNull()))
        .getSingleOrNull();
    if (question == null) {
      // 题目已删除：不写入任何关联合并清理遗留 pending。
      await _clearPendingSetting(item.questionId);
      return false;
    }
    final primaryId = item.suggestedPrimaryId ?? '';
    final candidates = <String>[
      if (primaryId.isNotEmpty) primaryId,
      ...item.suggestedSecondaryIds,
    ];
    // AI 建议科目不得覆盖已有正确科目（仅空/unknown 时写入）。
    final currentSubject = (question.subjectId ?? '').trim();
    final hasValidSubject =
        currentSubject.isNotEmpty && currentSubject != 'unknown';
    String? subjectToWrite;
    final subjectId = item.aiSubjectId;
    if (!hasValidSubject && subjectId != null && subjectId.isNotEmpty) {
      final subjectExists = await (db.select(db.subjects)
            ..where((t) => t.id.equals(subjectId)))
          .getSingleOrNull();
      if (subjectExists != null) subjectToWrite = subjectId;
    }
    // 采纳知识点必须与目标科目匹配：优先使用题目已有科目；题目科目未知时
    // 只能使用通过存在性校验的 AI 建议科目。不能把其他科目的知识点写进来。
    final targetSubjectId = hasValidSubject ? currentSubject : subjectToWrite;
    final existing = candidates.isEmpty
        ? const <KnowledgePointRow>[]
        : await taxonomy.pointsByIds(candidates);
    final matchedPoints = targetSubjectId == null
        ? const <KnowledgePointRow>[]
        : existing.where((p) => p.subjectId == targetSubjectId).toList();
    final matchedIds = matchedPoints.map((e) => e.id).toSet();
    final acceptedPrimary = matchedIds.contains(primaryId) ? primaryId : '';
    final acceptedSecondary = item.suggestedSecondaryIds
        .where((id) => matchedIds.contains(id) && id != primaryId)
        .toList();
    final wroteLinks =
        acceptedPrimary.isNotEmpty || acceptedSecondary.isNotEmpty;
    final wroteAnything = wroteLinks || subjectToWrite != null;
    if (!wroteAnything) {
      // 所有建议 ID 均无效：保留 pending，并补充原因供用户看到。
      final hasSubjectMismatch = existing.any(
        (p) => targetSubjectId != null && p.subjectId != targetSubjectId,
      );
      await _appendPendingReason(
        item.questionId,
        hasSubjectMismatch
            ? '建议的知识点与题目科目不匹配，未能采纳，请手动选择科目或知识点'
            : '建议的知识点/科目均无效或已被删除，未能采纳，请手动选择',
      );
      return false;
    }
    final db_ = db;
    await db_.transaction(() async {
      if (wroteLinks) {
        await links.setManualLinks(
          questionId: item.questionId,
          primaryId: acceptedPrimary,
          secondaryIds: acceptedSecondary,
          analysisVersion: await _latestAnalysisVersion(item.questionId),
        );
      }
      if (subjectToWrite != null) {
        await (db_.update(db_.questionRecords)
              ..where((t) => t.id.equals(item.questionId)))
            .write(QuestionRecordsCompanion(
          subjectId: Value(subjectToWrite),
          updatedAt: Value(_clock()),
        ));
      }
      await _clearPendingSetting(item.questionId);
    });
    await _notifyConfirmed(item.questionId);
    return wroteAnything;
  }

  Future<void> _notifyConfirmed(String questionId) async {
    final trigger = onClassificationConfirmed;
    if (trigger != null) await trigger(questionId);
  }

  /// 在 pending 记录中追加失败/无效建议原因（保留原 AI 建议）。
  Future<void> _appendPendingReason(String questionId, String reason) async {
    final key = 'pending_classification_$questionId';
    final row = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals(key)))
        .getSingleOrNull();
    if (row == null) return;
    Map<String, dynamic> decoded;
    try {
      final raw = jsonDecode(row.value);
      decoded = raw is Map<String, dynamic>
          ? Map<String, dynamic>.from(raw)
          : <String, dynamic>{};
    } catch (_) {
      decoded = <String, dynamic>{};
    }
    final reasons = <String>[
      for (final r in (decoded['reasons'] as List<dynamic>? ?? const []))
        r.toString(),
    ];
    if (!reasons.contains(reason)) reasons.add(reason);
    decoded['reasons'] = reasons;
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: key,
            value: jsonEncode(decoded),
            updatedAt: _clock(),
          ),
        );
  }

  /// 忽略一条待分类记录（仅删除待整理标记，不改题目分类）。
  Future<void> dismissPending(String questionId) async {
    await _clearPendingSetting(questionId);
    await _notifyConfirmed(questionId);
  }

  Future<void> _clearPendingSetting(String questionId) async {
    final key = 'pending_classification_$questionId';
    await (db.delete(db.settingsEntries)..where((t) => t.key.equals(key))).go();
  }

  /// 确认一条迁移待确认关联：保留的条目变为手动锁定，其余迁移待确认条目删除。
  Future<void> confirmMigration({
    required String questionId,
    required String keepPointId,
  }) async {
    final now = _clock();
    await db.transaction(() async {
      await (db.update(db.questionKnowledgePoints)
            ..where((t) =>
                t.questionId.equals(questionId) &
                t.knowledgePointId.equals(keepPointId) &
                t.source.equals('migration_pending')))
          .write(QuestionKnowledgePointsCompanion(
        source: const Value('manual'),
        locked: const Value(true),
        updatedAt: Value(now),
      ));
      await (db.delete(db.questionKnowledgePoints)
            ..where((t) =>
                t.questionId.equals(questionId) &
                t.source.equals('migration_pending')))
          .go();
    });
    await _notifyConfirmed(questionId);
  }

  /// 移除一条迁移待确认关联。
  Future<void> removeMigrationLink({
    required String questionId,
    required String pointId,
  }) async {
    await (db.delete(db.questionKnowledgePoints)
          ..where((t) =>
              t.questionId.equals(questionId) &
              t.knowledgePointId.equals(pointId) &
              t.source.equals('migration_pending')))
        .go();
    await _notifyConfirmed(questionId);
  }

  /// 为科目待确认的题目指定科目。
  Future<void> assignSubject({
    required String questionId,
    required String subjectId,
  }) async {
    await (db.update(db.questionRecords)..where((t) => t.id.equals(questionId)))
        .write(QuestionRecordsCompanion(
      subjectId: Value(subjectId),
      updatedAt: Value(_clock()),
    ));
    final trigger = onSubjectAssigned;
    if (trigger != null) {
      await trigger(questionId);
    }
  }

  /// N3：忽略材料不全条目（只隐藏，不删除题目）。
  Future<void> dismissMaterialIncomplete(String questionId) async {
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: 'inbox_dismissed_material_$questionId',
            value: '1',
            updatedAt: _clock(),
          ),
        );
  }

  /// N3：忽略整组重复题提示（只隐藏，不删除任何题目）。
  Future<void> dismissDuplicateGroup(InboxItem item) async {
    final key = item.duplicateGroupKey;
    if (key == null || key.trim().isEmpty) return;
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: 'inbox_dismissed_duplicate_${key.trim()}',
            value: '1',
            updatedAt: _clock(),
          ),
        );
  }

  /// N3：批量忽略（低置信分类/迁移关联/材料不全/重复题）。
  /// 科目待确认不能忽略（不能伪造科目结论），跳过并返回 0 贡献。
  Future<int> batchDismiss(Iterable<InboxItem> items) async {
    var handled = 0;
    for (final item in items) {
      switch (item.kind) {
        case InboxKind.pendingClassification:
          await dismissPending(item.questionId);
          handled++;
          break;
        case InboxKind.migrationPending:
          for (final pointId in item.migrationPointIds) {
            await removeMigrationLink(
              questionId: item.questionId,
              pointId: pointId,
            );
          }
          handled++;
          break;
        case InboxKind.materialIncomplete:
          await dismissMaterialIncomplete(item.questionId);
          handled++;
          break;
        case InboxKind.duplicateQuestion:
          await dismissDuplicateGroup(item);
          handled++;
          break;
        case InboxKind.subjectPending:
          break;
      }
    }
    return handled;
  }
}
