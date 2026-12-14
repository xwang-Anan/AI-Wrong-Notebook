import 'package:drift/drift.dart' show InsertMode, Value;
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

/// 错题列表批量操作（3.6）：批量改科目、加标签、关联知识点、删除。
class QuestionBatchService {
  QuestionBatchService(this._db, this._repository);

  final AppDatabase _db;
  final QuestionRepository _repository;

  /// 批量修改科目：同步更新旧枚举字段与新学科 ID。
  Future<int> changeSubject(
    List<String> ids, {
    required Subject subject,
    String? subjectId,
  }) async {
    if (ids.isEmpty) return 0;
    final resolvedSubjectId =
        subjectId ?? _subjectIdFor(subject) ?? _subjectIdForRaw(subject.name);
    return (_db.update(_db.questionRecords)
          ..where((t) => t.id.isIn(ids)))
        .write(
      QuestionRecordsCompanion(
        subject: Value(subject.name),
        subjectId: Value(resolvedSubjectId),
        updatedAt: Value(DateTime.now()),
      ),
    );
  }

  /// 批量追加用户标签（去重）。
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
        await _repository.saveDraft(row.copyWith(customTags: merged));
        changed++;
      }
    });
    return changed;
  }

  /// 批量关联知识点（作为次要知识点，手动锁定）。
  Future<int> linkKnowledgePoint(List<String> ids, String pointId) async {
    if (ids.isEmpty) return 0;
    final now = DateTime.now();
    await _db.batch((b) {
      for (final id in ids) {
        b.insert(
          _db.questionKnowledgePoints,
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
      }
    });
    return ids.length;
  }

  /// 批量删除（沿用仓库逻辑）。
  Future<int> deleteAll(List<String> ids) async {
    for (final id in ids) {
      await _repository.delete(id);
    }
    return ids.length;
  }

  String? _subjectIdFor(Subject subject) {
    switch (subject) {
      case Subject.chinese:
        return 'chinese';
      case Subject.math:
        return 'math';
      case Subject.english:
        return 'english';
      case Subject.physics:
        return 'physics';
      case Subject.chemistry:
        return 'chemistry';
      case Subject.biology:
        return 'biology';
      case Subject.history:
        return 'history';
      case Subject.geography:
        return 'geography';
      case Subject.politics:
        return 'politics';
      case Subject.science:
        return 'science';
      case Subject.unknown:
      case Subject.custom:
        return null;
    }
  }

  String? _subjectIdForRaw(String name) => _subjectIdFor(
        Subject.values.firstWhere(
          (s) => s.name == name,
          orElse: () => Subject.unknown,
        ),
      );
}
