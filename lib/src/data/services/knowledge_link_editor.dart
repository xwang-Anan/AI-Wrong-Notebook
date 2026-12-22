import 'dart:async';

import 'package:drift/drift.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';

/// 5.4：手动编辑题目的知识点与错因类型。
///
/// 用户手动设置的知识点带 `locked = true` 与 `source = 'manual'`，
/// 后续 AI 重新分析（[AnalysisVersionService._applyResult]）不会覆盖这些关联。
class KnowledgeLinkEditor {
  KnowledgeLinkEditor(this.db, {DateTime Function()? clock})
      : _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final DateTime Function() _clock;

  /// 用 [primaryId] 与 [secondaryIds] 整体替换题目的知识点关联并锁定。
  /// 传空字符串表示清空全部关联（可在用户手动删除所有标签时使用）。
  Future<void> setManualLinks({
    required String questionId,
    required String primaryId,
    List<String> secondaryIds = const <String>[],
    Map<String, bool> mistakeRelatedById = const <String, bool>{},
    int analysisVersion = 1,
    String? errorType,
  }) async {
    final now = _clock();
    final secondary = <String>{
      for (final id in secondaryIds)
        if (id.isNotEmpty && id != primaryId) id,
    };
    await db.transaction(() async {
      final previousIds = <String>{
        for (final row in await (db.select(db.questionKnowledgePoints)
              ..where((t) => t.questionId.equals(questionId)))
            .get())
          row.knowledgePointId,
      };
      await (db.delete(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId)))
          .go();
      Future<void> insertLink(String pointId, String role) {
        return db.into(db.questionKnowledgePoints).insert(
              QuestionKnowledgePointsCompanion.insert(
                questionId: questionId,
                knowledgePointId: pointId,
                role: Value(role),
                confidence: const Value(1),
                source: const Value('manual'),
                locked: const Value(true),
                mistakeRelated: Value(mistakeRelatedById[pointId] ?? true),
                analysisVersion: Value(analysisVersion),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }

      if (primaryId.isNotEmpty) {
        await insertLink(primaryId, 'primary');
      }
      for (final id in secondary) {
        await insertLink(id, 'secondary');
      }
      final newIds = <String>{
        if (primaryId.isNotEmpty) primaryId,
        ...secondary,
      }.difference(previousIds);
      await MasteryService(db, clock: _clock).reopenForNewLinks(
        questionId: questionId,
        newlyLinkedPointIds: newIds,
        now: now,
      );
      if (errorType != null) {
        await (db.update(db.questionRecords)
              ..where((t) => t.id.equals(questionId)))
            .write(QuestionRecordsCompanion(
          errorType: Value(errorType),
          updatedAt: Value(now),
        ));
      }
    });
  }

  /// 当前题目的知识点关联（按角色排序：primary、secondary、related）。
  Future<List<QuestionKnowledgePointRow>> linksOf(String questionId) async {
    final rows = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(questionId)))
        .get();
    int rank(String role) => role == 'primary'
        ? 0
        : role == 'secondary'
            ? 1
            : 2;
    rows.sort((a, b) {
      final r = rank(a.role).compareTo(rank(b.role));
      return r != 0 ? r : a.knowledgePointId.compareTo(b.knowledgePointId);
    });
    return rows;
  }

  /// 解除锁定并删除自动关联（供「恢复 AI 分类」使用，当前版本保留接口）。
  Future<void> unlockAll(String questionId) async {
    await (db.update(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals(questionId)))
        .write(QuestionKnowledgePointsCompanion(
      locked: const Value(false),
      updatedAt: Value(_clock()),
    ));
  }
}
