import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/services/wrong_words_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/wrong_word_record.dart';

/// 阶段 5.2：解析版本写入/回滚失败时抛出的明确错误。
class AnalysisVersionException implements Exception {
  AnalysisVersionException(this.message);

  final String message;

  @override
  String toString() => '解析版本操作失败：$message';
}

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
  static const String sourceRollback = 'rollback';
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
  ///
  /// 阶段 5.2：版本行写入、题目当前解析、分类关联与过期练习题标记在同一事务内
  /// 完成，任一步失败整体回滚，不会留下“版本已写入但题目未更新”的半状态。
  Future<AnalysisRow> saveVersion({
    required String questionId,
    required Map<String, dynamic> resultJson,
    String model = '',
    String promptVersion = '',
    String source = sourceInitial,
    String status = 'success',
    bool applyToQuestion = true,
  }) async {
    return db.transaction(() async {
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
        await _applyResult(
          questionId,
          resultJson,
          version: version,
          source: source,
        );
      }
      return row;
    });
  }

  /// 5.3：回滚到指定版本：题目当前解析与未锁定的知识点关联随版本恢复。
  ///
  /// 阶段 5.2：回滚不再改写历史版本，而是以 `source='rollback'` 追加一个新版本
  /// （内容取自目标版本），因此回滚本身也可再回滚；目标版本不存在返回 null，
  /// 数据无法解析时抛出 [AnalysisVersionException]。
  Future<AnalysisRow?> rollback(String questionId, int version) async {
    final source = await (db.select(db.analyses)
          ..where((t) =>
              t.questionId.equals(questionId) & t.version.equals(version)))
        .getSingleOrNull();
    if (source == null) return null;
    final Map<String, dynamic> decoded;
    try {
      final json = jsonDecode(source.resultJson);
      if (json is! Map<String, dynamic>) {
        throw const FormatException('解析结果不是 JSON 对象');
      }
      decoded = json;
    } catch (error) {
      throw AnalysisVersionException('解析版本 v$version 无法解码（$error）');
    }
    return db.transaction(() async {
      final previous = await latest(questionId);
      final newVersion = (previous?.version ?? 0) + 1;
      final now = _clock();
      final row = AnalysisRow(
        id: _uuid.v4(),
        questionId: questionId,
        version: newVersion,
        model: source.model,
        promptVersion: source.promptVersion,
        resultJson: jsonEncode(decoded),
        source: sourceRollback,
        status: 'success',
        createdAt: now,
      );
      await db.into(db.analyses).insert(row);
      await _applyResult(
        questionId,
        decoded,
        version: newVersion,
        source: sourceRollback,
      );
      return row;
    });
  }

  /// 在调用方事务内应用解析结果、更新知识点关联并标记旧版练习题过期。
  Future<void> _applyResult(
    String questionId,
    Map<String, dynamic> result, {
    required int version,
    required String source,
  }) async {
    final now = _clock();
    await (db.update(db.questionRecords)..where((t) => t.id.equals(questionId)))
        .write(QuestionRecordsCompanion(
      aiAnalysisJson: Value(jsonEncode(result)),
      updatedAt: Value(now),
    ));
    final questionRow = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals(questionId)))
        .getSingleOrNull();
    if (questionRow != null) {
      await WrongWordsService(db).replaceForQuestion(
        questionId,
        WrongWordRecord.listFromJson(result['wrongWords']),
        subjectId: questionRow.subjectId ?? '',
        grade: questionRow.grade ?? 0,
      );
    }
    final hasClassification = result.containsKey('primaryKnowledgePointId') ||
        result.containsKey('primary_knowledge_point_id') ||
        result.containsKey('secondaryKnowledgePointIds') ||
        result.containsKey('secondary_knowledge_point_ids');
    if (hasClassification) {
      final primary =
          _readId(result, 'primaryKnowledgePointId', 'primary_knowledge_point_id');
      final secondaries = _readIds(
          result, 'secondaryKnowledgePointIds', 'secondary_knowledge_point_ids');
      final lockedRows = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.locked.equals(true)))
          .get();
      final lockedIds = lockedRows.map((r) => r.knowledgePointId).toSet();
      final lockedPrimaryRows =
          lockedRows.where((r) => r.role == 'primary').toList();
      final lockedPrimary = lockedPrimaryRows.isEmpty
          ? null
          : lockedPrimaryRows.first.knowledgePointId;
      // 只替换非锁定关联；用户锁定过的分类保持不变。
      await (db.delete(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals(questionId) & t.locked.equals(false)))
          .go();
      final links = <String, String>{};
      if (primary != null &&
          !lockedIds.contains(primary) &&
          lockedPrimary == null) {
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
      // 阶段 5.2：用户锁定分类与新解析冲突时不悄悄覆盖，也不产生第二个 primary，
      // 而是写入 pending_classification_<id> 交人工确认。
      if (primary != null &&
          lockedPrimary != null &&
          primary != lockedPrimary) {
        await _writePendingClassification(
          questionId,
          result: result,
          primary: primary,
          secondaries: secondaries,
          lockedPrimary: lockedPrimary,
          now: now,
        );
      }
    }
    await markExercisesStale(questionId);
  }

  Future<void> _writePendingClassification(
    String questionId, {
    required Map<String, dynamic> result,
    required String primary,
    required List<String> secondaries,
    required String lockedPrimary,
    required DateTime now,
  }) async {
    final key = 'pending_classification_$questionId';
    final payload = <String, dynamic>{
      'reasons': const <String>['AI 建议的主知识点与已锁定分类冲突，未自动覆盖，请人工确认'],
      'ai': <String, dynamic>{
        'primaryKnowledgePointId': primary,
        'secondaryKnowledgePointIds': secondaries,
        if (result['confidence'] != null) 'confidence': result['confidence'],
        if (result['subjectId'] != null) 'subjectId': result['subjectId'],
        if (result['newKnowledgePointSuggestions'] != null)
          'newKnowledgePointSuggestions':
              result['newKnowledgePointSuggestions'],
      },
      'conflictLockedPrimaryId': lockedPrimary,
      'createdAt': now.toIso8601String(),
    };
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: key,
            value: jsonEncode(payload),
            updatedAt: now,
          ),
        );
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
