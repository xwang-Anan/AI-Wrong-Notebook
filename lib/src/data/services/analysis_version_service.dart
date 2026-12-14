import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 5.1 / 5.3 / 5.5：解析版本化存储、回滚与举一反三缓存失效。
///
/// - 同一题保存多版本解析（analyses 表，主键 questionId + version）；
/// - 题目 `aiAnalysisJson` 始终指向最新确认版；
/// - `question_knowledge_points` 中 locked=true 的用户分类不会被自动写入/回滚覆盖；
/// - 解析版本或主知识点变化后，旧版举一反三标记为 `stale_analysis`。
class AnalysisVersionService {
  AnalysisVersionService(this.db, {DateTime Function()? clock, Uuid? uuid})
      : _clock = clock ?? DateTime.now,
        _uuid = uuid ?? const Uuid();

  final AppDatabase db;
  final DateTime Function() _clock;
  final Uuid _uuid;

  static const String sourceInitial = 'initial';
  static const String sourceFollowupRevision = 'followup_revision';
  static const String sourceManual = 'manual';
  static const String staleQualityStatus = 'stale_analysis';

  Future<List<AnalysisRow>> versionsOf(String questionId) {
    return (db.select(db.analyses)
          ..where((t) => t.questionId.equals(questionId))
          ..orderBy([(t) => OrderingTerm.desc(t.version)]))
        .get();
  }

  Future<AnalysisRow?> latest(String questionId) async {
    final rows = await (db.select(db.analyses)
          ..where((t) => t.questionId.equals(questionId))
          ..orderBy([(t) => OrderingTerm.desc(t.version)])
          ..limit(1))
        .get();
    return rows.isEmpty ? null : rows.first;
  }

  /// 保存新版本（版本号自增），可选择是否同步到题目当前确认版。
  Future<AnalysisRow> saveVersion({
    required String questionId,
    required Map<String, dynamic> resultJson,
    String model = '',
    String promptVersion = '',
    String source = sourceInitial,
    String status = 'success',
    bool applyToQuestion = true,
  }) async {
    final previous = await latest(questionId);
    final version = (previous?.version ?? 0) + 1;
    final now = _clock();
    final row = AnalysisRow(
      id: _uuid.v4(),
      questionId: questionId,
      version: version,
      model: model,
      promptVersion: promptVersion,
      resultJson: jsonEncode(resultJson),
      source: source,
      status: status,
      createdAt: now,
    );
    await db.into(db.analyses).insert(row);
    if (applyToQuestion) {
      await _applyResult(questionId, resultJson, version: version, source: source);
    }
    return row;
  }

  /// 5.3：回滚到指定版本：题目当前解析与未锁定的知识点关联随版本恢复。
  Future<AnalysisRow?> rollback(String questionId, int version) async {
    final row = await (db.select(db.analyses)
          ..where((t) => t.questionId.equals(questionId) & t.version.equals(version)))
        .getSingleOrNull();
    if (row == null) return null;
    final decoded = jsonDecode(row.resultJson);
    if (decoded is! Map<String, dynamic>) return row;
    await _applyResult(questionId, decoded, version: version, source: 'rollback');
    return row;
  }

  Future<void> _applyResult(
    String questionId,
    Map<String, dynamic> result, {
    required int version,
    required String source,
  }) async {
    final now = _clock();
    await db.transaction(() async {
      await (db.update(db.questionRecords)..where((t) => t.id.equals(questionId)))
          .write(QuestionRecordsCompanion(
        aiAnalysisJson: Value(jsonEncode(result)),
        updatedAt: Value(now),
      ));
      final primary = _readId(result, 'primaryKnowledgePointId', 'primary_knowledge_point_id');
      final secondaries = _readIds(result, 'secondaryKnowledgePointIds', 'secondary_knowledge_point_ids');
      final lockedRows = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.locked.equals(true)))
          .get();
      final lockedIds = lockedRows.map((r) => r.knowledgePointId).toSet();
      // 只替换非锁定关联；用户锁定过的分类保持不变。
      await (db.delete(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.locked.equals(false)))
          .go();
      final links = <String, String>{};
      if (primary != null && !lockedIds.contains(primary)) {
        links[primary] = 'primary';
      }
      for (final id in secondaries) {
        if (id == primary || lockedIds.contains(id)) continue;
        links[id] = 'secondary';
      }
      for (final entry in links.entries) {
        await db.into(db.questionKnowledgePoints).insert(
              QuestionKnowledgePointsCompanion.insert(
                questionId: questionId,
                knowledgePointId: entry.key,
                role: Value(entry.value),
                source: Value(source),
                analysisVersion: Value(version),
                createdAt: now,
                updatedAt: now,
              ),
            );
      }
    });
    await markExercisesStale(questionId);
  }

  /// 5.5：把基于旧解析/旧知识点生成的举一反三标记为过期（不删除，界面提示重新生成）。
  /// 返回被标记的数量。
  Future<int> markExercisesStale(String questionId) async {
    final versionRow = await latest(questionId);
    if (versionRow == null) return 0;
    final decoded = jsonDecode(versionRow.resultJson);
    final currentVersion = versionRow.version.toString();
    String? currentKp;
    if (decoded is Map<String, dynamic>) {
      currentKp = _readId(decoded, 'primaryKnowledgePointId', 'primary_knowledge_point_id');
    }
    if (currentKp == null) {
      final primary = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.role.equals('primary'))
            ..limit(1))
          .getSingleOrNull();
      currentKp = primary?.knowledgePointId;
    }
    final exercises = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(questionId)))
        .get();
    var changed = 0;
    for (final exercise in exercises) {
      final versionMismatch =
          exercise.analysisVersion != null && exercise.analysisVersion != currentVersion;
      final kpMismatch = currentKp != null &&
          exercise.knowledgePointId != null &&
          exercise.knowledgePointId != currentKp;
      if (versionMismatch || kpMismatch) {
        if (exercise.qualityStatus != staleQualityStatus) {
          await (db.update(db.generatedExercises)
                ..where((t) => t.id.equals(exercise.id)))
              .write(const GeneratedExercisesCompanion(
            qualityStatus: Value(staleQualityStatus),
          ));
          changed++;
        }
      }
    }
    return changed;
  }

  /// 5.5：题目下是否已有被标记为“基于旧解析”的练习题。
  Future<bool> hasStaleExercises(String questionId) async {
    final rows = await (db.select(db.generatedExercises)
          ..where((t) => t.questionId.equals(questionId)))
        .get();
    return rows.any((row) => row.qualityStatus == staleQualityStatus);
  }

  /// 判断某练习题是否与题目当前确认版解析/知识点一致（5.5 缓存感知）。
  Future<bool> isExerciseFresh({
    required String questionId,
    required String? exerciseAnalysisVersion,
    required String? exerciseKnowledgePointId,
  }) async {
    final versionRow = await latest(questionId);
    if (versionRow == null) return exerciseAnalysisVersion == null;
    if (exerciseAnalysisVersion != null &&
        exerciseAnalysisVersion != versionRow.version.toString()) {
      return false;
    }
    final decoded = jsonDecode(versionRow.resultJson);
    String? currentKp;
    if (decoded is Map<String, dynamic>) {
      currentKp = _readId(decoded, 'primaryKnowledgePointId', 'primary_knowledge_point_id');
    }
    if (currentKp == null) {
      final primary = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.role.equals('primary'))
            ..limit(1))
          .getSingleOrNull();
      currentKp = primary?.knowledgePointId;
    }
    if (currentKp != null &&
        exerciseKnowledgePointId != null &&
        exerciseKnowledgePointId != currentKp) {
      return false;
    }
    return true;
  }

  static String? _readId(Map<String, dynamic> map, String camel, String snake) {
    final value = map[camel] ?? map[snake];
    if (value is String && value.trim().isNotEmpty) return value.trim();
    return null;
  }

  static List<String> _readIds(Map<String, dynamic> map, String camel, String snake) {
    final value = map[camel] ?? map[snake];
    if (value is List) {
      return value.whereType<String>().where((e) => e.trim().isNotEmpty).map((e) => e.trim()).toList();
    }
    if (value is String && value.trim().isNotEmpty) {
      return value.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    }
    return const <String>[];
  }
}
