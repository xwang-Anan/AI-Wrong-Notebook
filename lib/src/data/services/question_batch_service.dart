import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

/// 错题列表批量操作（3.6 / 6.3）：批量改科目、加标签、关联知识点、删除。
class QuestionBatchService {
  QuestionBatchService(
    this._db,
    this._repository, {
    this.onSubjectChanged,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final AppDatabase _db;
  final QuestionRepository _repository;

  /// 6.3：改科目后触发重新分类（由 providers 注入，失败由分类流程进入待整理）。
  final Future<void> Function(List<String> questionIds)? onSubjectChanged;
  final DateTime Function() _clock;

  /// 批量修改科目：校验目标科目存在且启用；同步更新旧枚举字段与新学科 ID；
  /// 6.3 清理该题原有非锁定知识点关联（锁定手动关联保留），变化后触发重新分类。
  /// 返回真实发生变化的题目数。
  Future<int> changeSubject(
    List<String> ids, {
    required Subject subject,
    String? subjectId,
  }) async {
    if (ids.isEmpty) return 0;
    final resolvedSubjectId =
        subjectId ?? taxonomySubjectIdFromName(subject.name);
    if (resolvedSubjectId == null || resolvedSubjectId.isEmpty) {
      throw StateError('目标科目不存在：${subject.name}');
    }
    final target = await (_db.select(_db.subjects)
          ..where((t) =>
              t.id.equals(resolvedSubjectId) & t.isActive.equals(true)))
        .getSingleOrNull();
    if (target == null) {
      throw StateError('目标科目不存在或已停用：$resolvedSubjectId');
    }
    final now = _clock();
    final changedIds = <String>[];
    await _db.transaction(() async {
      for (final id in ids) {
        final row = await _repository.getById(id);
        if (row == null) continue;
        if (row.subject == subject.name && row.subjectId == resolvedSubjectId) {
          continue;
        }
        await (_db.update(_db.questionRecords)
              ..where((t) => t.id.equals(id)))
            .write(
          QuestionRecordsCompanion(
            subject: Value(subject.name),
            subjectId: Value(resolvedSubjectId),
            updatedAt: Value(now),
          ),
        );
        // 清理旧科目的非锁定知识点关联，锁定的手动关联保留。
        await (_db.delete(_db.questionKnowledgePoints)
              ..where((t) => t.questionId.equals(id) & t.locked.equals(false)))
            .go();
        final partIds = (await (_db.select(_db.questionParts)
                  ..where((t) => t.questionId.equals(id)))
                .get())
            .map((r) => r.id)
            .toList();
        if (partIds.isNotEmpty) {
          await (_db.delete(_db.questionPartKnowledgePoints)
                ..where((t) =>
                    t.questionPartId.isIn(partIds) & t.locked.equals(false)))
              .go();
        }
        changedIds.add(id);
      }
    });
    if (changedIds.isNotEmpty && onSubjectChanged != null) {
      try {
        await onSubjectChanged!(changedIds);
      } catch (_) {
        // 重新分类失败由分类流程/待整理负责记录，不阻断改科目本身。
      }
    }
    return changedIds.length;
  }

  /// 批量追加用户标签（去重）。返回真实发生变化的题数。
  Future<int> addTags(List<String> ids, List<String> tags) async {
    final clean = tags
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();
    if (ids.isEmpty || clean.isEmpty) return 0;
    var changed = 0;
    await _db.transaction(() async {
      for (final id in ids) {
        final row = await _repository.getById(id);
        if (row == null) continue;
        final merged = <String>{...row.customTags, ...clean}.toList();
        if (merged.length == row.customTags.length) continue;
        final affected = await _repository.updateCustomTags(id, merged);
        if (affected > 0) changed++;
      }
    });
    return changed;
  }

  /// 6.3：批量关联知识点。先校验知识点存在、启用且未隐藏；逐题校验科目一致，
  /// 科目不一致/不存在/已删除的题跳过。返回真实写入成功数量。
  Future<int> linkKnowledgePoint(List<String> ids, String pointId) async {
    if (ids.isEmpty) return 0;
    final point = await (_db.select(_db.knowledgePoints)
          ..where((t) => t.id.equals(pointId) & t.isActive.equals(true)))
        .getSingleOrNull();
    if (point == null) {
      throw StateError('知识点不存在或已停用：$pointId');
    }
    final hidden = await (_db.select(_db.knowledgePointOverrides)
          ..where((t) =>
              t.knowledgePointId.equals(pointId) & t.hidden.equals(true)))
        .getSingleOrNull();
    if (hidden != null) {
      throw StateError('知识点已隐藏：$pointId');
    }
    final now = _clock();
    var succeeded = 0;
    await _db.transaction(() async {
      for (final id in ids) {
        final row = await _repository.getById(id);
        if (row == null) continue;
        final questionSubjectId = row.subjectId ?? '';
        if (questionSubjectId.isEmpty ||
            questionSubjectId != point.subjectId) {
          continue;
        }
        final existing = await (_db.select(_db.questionKnowledgePoints)
              ..where((t) =>
                  t.questionId.equals(id) &
                  t.knowledgePointId.equals(pointId)))
            .getSingleOrNull();
        if (existing != null) {
          if (!existing.locked) {
            await (_db.update(_db.questionKnowledgePoints)
                  ..where((t) => t.questionId.equals(id) & t.knowledgePointId.equals(pointId)))
                .write(QuestionKnowledgePointsCompanion(
              locked: const Value(true),
              source: const Value('manual'),
              role: const Value('secondary'),
              updatedAt: Value(now),
            ));
            succeeded++;
          }
          continue;
        }
        await _db.into(_db.questionKnowledgePoints).insert(
              QuestionKnowledgePointsCompanion.insert(
                questionId: id,
                knowledgePointId: pointId,
                role: const Value('secondary'),
                confidence: const Value(0.8),
                source: const Value('manual'),
                locked: const Value(true),
                createdAt: now,
                updatedAt: now,
              ),
              mode: InsertMode.insertOrIgnore,
            );
        succeeded++;
      }
    });
    return succeeded;
  }

  /// 批量删除（沿用仓库逻辑）。返回真实被删除的题目数。
  Future<int> deleteAll(List<String> ids) async {
    var deleted = 0;
    final failures = <String>[];
    for (final id in ids) {
      try {
        final existing = await _repository.getById(id);
        if (existing == null) continue;
        // 每题独立事务（仓库 delete 内），单题失败不影响其余题并汇总可见。
        await _repository.delete(id);
        deleted++;
      } catch (error) {
        failures.add('$id：$error');
      }
    }
    if (failures.isNotEmpty) {
      throw QuestionBatchDeleteException(
        '已删除 $deleted 道，${failures.length} 道删除失败：${failures.join('；')}',
        deletedCount: deleted,
        failures: failures,
      );
    }
    return deleted;
  }
}

/// C5：批量删除部分失败时同时报告已删除数量和失败题目。
class QuestionBatchDeleteException implements Exception {
  QuestionBatchDeleteException(
    this.message, {
    required this.deletedCount,
    this.failures = const <String>[],
  });

  final String message;
  final int deletedCount;
  final List<String> failures;

  @override
  String toString() => 'QuestionBatchDeleteException: $message';
}
