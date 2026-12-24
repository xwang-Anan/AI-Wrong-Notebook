import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'dart:io';

import 'package:smart_wrong_notebook/src/data/local/tables/question_records.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/generated_exercises.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/review_logs.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/ai_usage_logs.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/settings_entries.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/ai_conversation_messages.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/analysis_jobs.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/taxonomy_tables.dart';
import 'package:smart_wrong_notebook/src/data/local/database_open_exception.dart';
import 'package:smart_wrong_notebook/src/domain/services/exercise_options_codec.dart';

part 'app_database.g.dart';

@DriftDatabase(tables: [
  QuestionRecords,
  GeneratedExercises,
  ReviewLogs,
  SettingsEntries,
  AiConversationMessages,
  AnalysisJobs,
  TaxonomyVersions,
  Subjects,
  SubjectOverrides,
  CurriculumUnits,
  KnowledgePoints,
  KnowledgePointOverrides,
  KnowledgePrerequisites,
  SeedQuestions,
  TaxonomyAliases,
  Tags,
  QuestionTags,
  QuestionKnowledgePoints,
  QuestionParts,
  QuestionPartKnowledgePoints,
  StimulusMaterials,
  MaterialPages,
  QuestionAttachments,
  ImportTasks,
  Analyses,
  Attempts,
  AttemptKnowledgePoints,
  KnowledgeMastery,
  KnowledgePointSchedules,
  Papers,
  PaperItems,
  PaperAttempts,
  PaperAttemptItems,
  KnowledgePointNormalizations,
  TaxonomyMergeLogs,
  WrongWords,
  AiUsageLogs,
])
class AppDatabase extends _$AppDatabase {
  AppDatabase._internal(super.e);

  static AppDatabase? _instance;

  factory AppDatabase() {
    _instance ??= AppDatabase._internal(_openConnection());
    return _instance!;
  }

  AppDatabase.memory() : super(NativeDatabase.memory());

  /// 测试用：以指定执行器打开（用于构造旧版本数据库文件验证迁移）。
  AppDatabase.forTesting(super.e);

  /// 数据库文件默认位置（应用文档目录）。
  static Future<String> defaultDatabasePath() async {
    final dbFolder = await getApplicationDocumentsDirectory();
    return p.join(dbFolder.path, 'smart_wrong_notebook.db');
  }

  /// 应用启动/恢复时使用：真实打开数据库并完成一次连通性查询。
  ///
  /// 任何失败都抛出 [DatabaseOpenException]，绝不回退到可写内存数据库，
  /// 避免出现“保存成功、重启消失”。
  static Future<AppDatabase> openConnected({String? path}) async {
    _instance = null;
    final database = AppDatabase._internal(_openConnection(path: path));
    try {
      await database.customSelect('SELECT 1').get();
    } catch (error) {
      try {
        await database.close();
      } catch (closeError) {
        // 关闭也失败不掩盖原始打开错误，但也不静默：通过 cause 暴露类型。
        throw DatabaseOpenException(
          _describeOpenFailure(error),
          cause: 'open=$error close=$closeError',
        );
      }
      throw DatabaseOpenException(_describeOpenFailure(error), cause: error);
    }
    _instance = database;
    return database;
  }

  @override
  int get schemaVersion => 21;

  @override
  MigrationStrategy get migration => MigrationStrategy(
        beforeOpen: (details) async {
          // 旧版本的 user_version 可能已等于当前版本，但表结构缺少后来补的列
          // （例如历史库在 v12 之前没有 display_image_path，升级分支未触发）。
          // 打开连接时按真实表结构再做一次幂等补齐，避免 INSERT 时报 no column。
          await _ensureRuntimeSchemaColumns();
        },
        onUpgrade: (migrator, from, to) async {
          if (from < 2) {
            await migrator.deleteTable('generated_exercises');
            await migrator.createTable(generatedExercises);
          }
          if (from < 3) {
            await migrator.addColumn(
                questionRecords, questionRecords.parentQuestionId);
            await migrator.addColumn(
                questionRecords, questionRecords.rootQuestionId);
            await migrator.addColumn(
                questionRecords, questionRecords.splitOrder);
          }
          if (from < 4) {
            await migrator.addColumn(
                generatedExercises, generatedExercises.roundIndex);
            await migrator.addColumn(
                generatedExercises, generatedExercises.roundTotal);
            await migrator.addColumn(
                generatedExercises, generatedExercises.roundGroupId);
            await migrator.addColumn(
                generatedExercises, generatedExercises.sourceExerciseId);
          }
          if (from < 5) {
            await migrator.addColumn(
                generatedExercises, generatedExercises.diagramDataJson);
          }
          if (from < 6) {
            await migrator.createTable(aiConversationMessages);
          }
          if (from < 7) {
            await migrator.createTable(analysisJobs);
          }
          if (from >= 7 && from < 8) {
            await migrator.addColumn(analysisJobs, analysisJobs.progressJson);
          }
          if (from < 9) {
            await _migrateToV9(migrator);
          }
          if (from < 10) {
            await _migrateToV10(migrator);
          }
          if (from < 11) {
            await _migrateToV11(migrator);
          }
          if (from < 12) {
            await _migrateToV12(migrator);
          }
          if (from < 13) {
            await _migrateToV13();
          }
          if (from < 14) {
            await migrator.createTable(knowledgePointNormalizations);
            await migrator.createTable(taxonomyMergeLogs);
            await migrator.createTable(wrongWords);
          }
          if (from < 15) {
            final existingTables = await migrator.database
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type = 'table' "
                  "AND name = 'knowledge_prerequisites'",
                )
                .get();
            if (existingTables.isEmpty) {
              await migrator.createTable(knowledgePrerequisites);
            } else {
              await _addColumnIfMissing(
                migrator,
                knowledgePrerequisites,
                knowledgePrerequisites.source,
              );
            }
          }
          if (from < 16) {
            await _addColumnIfMissing(
              migrator,
              questionKnowledgePoints,
              questionKnowledgePoints.mistakeRelated,
            );
          }
          if (from < 17) {
            await _addColumnIfMissing(
              migrator,
              questionRecords,
              questionRecords.questionTypeDecisionJson,
            );
            await _addColumnIfMissing(
              migrator,
              questionRecords,
              questionRecords.questionTypeLocked,
            );
            await _addColumnIfMissing(
              migrator,
              generatedExercises,
              generatedExercises.questionType,
            );
            await _addColumnIfMissing(
              migrator,
              generatedExercises,
              generatedExercises.generationLevel,
            );
            await _addColumnIfMissing(
              migrator,
              generatedExercises,
              generatedExercises.planJson,
            );
            await _addColumnIfMissing(
              migrator,
              generatedExercises,
              generatedExercises.verificationJson,
            );
          }
          if (from < 18) {
            await _addColumnIfMissing(
              migrator,
              questionRecords,
              questionRecords.printedQuestionText,
            );
            await _addColumnIfMissing(
              migrator,
              questionRecords,
              questionRecords.studentHandwriting,
            );
            await _addColumnIfMissing(
              migrator,
              questionRecords,
              questionRecords.teacherMarks,
            );
          }
          if (from < 19) {
            await _addColumnIfMissing(
              migrator,
              knowledgeMastery,
              knowledgeMastery.masteredAt,
            );
            await _addColumnIfMissing(
              migrator,
              knowledgeMastery,
              knowledgeMastery.reopenedAt,
            );
            final masteryTable = await migrator.database
                .customSelect(
                  "SELECT name FROM sqlite_master WHERE type = 'table' "
                  "AND name = 'knowledge_mastery'",
                )
                .get();
            if (masteryTable.isNotEmpty) {
              await migrator.database.customStatement(
                'UPDATE knowledge_mastery SET mastered_at = evaluated_at '
                'WHERE mastered_at IS NULL AND reopened_at IS NULL '
                'AND score >= 0.85 AND evidence_count > 0',
              );
            }
          }
          if (from < 20) {
            await _migrateToV20();
          }
          if (from < 21) {
            await migrator.createTable(aiUsageLogs);
          }
        },
      );

  /// V4：把历史变式练习中对象数组形式的 options_json 统一为字符串数组。
  Future<void> _migrateToV20() async {
    final table = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name = 'generated_exercises'",
    ).get();
    if (table.isEmpty) return;
    final rows = await customSelect(
      "SELECT id, options_json FROM generated_exercises "
      "WHERE options_json IS NOT NULL AND options_json <> ''",
    ).get();
    for (final row in rows) {
      final id = row.read<String>('id');
      final raw = row.read<String>('options_json');
      final normalized = ExerciseOptionsCodec.normalizeJson(raw);
      if (normalized != raw) {
        await customStatement(
          'UPDATE generated_exercises SET options_json = ? WHERE id = ?',
          [normalized, id],
        );
      }
    }
  }

  Future<void> _migrateToV9(Migrator m) async {
    // 新增表
    await m.createTable(taxonomyVersions);
    await m.createTable(subjects);
    await m.createTable(subjectOverrides);
    await m.createTable(curriculumUnits);
    await m.createTable(knowledgePoints);
    await m.createTable(knowledgePointOverrides);
    await m.createTable(knowledgePrerequisites);
    await m.createTable(seedQuestions);
    await m.createTable(taxonomyAliases);
    await m.createTable(tags);
    await m.createTable(questionTags);
    await m.createTable(questionKnowledgePoints);
    await m.createTable(questionParts);
    await m.createTable(questionPartKnowledgePoints);
    await m.createTable(stimulusMaterials);
    await m.createTable(materialPages);
    await m.createTable(questionAttachments);
    await m.createTable(importTasks);
    await m.createTable(analyses);
    await m.createTable(attempts);
    await m.createTable(attemptKnowledgePoints);
    await m.createTable(knowledgeMastery);
    await m.createTable(knowledgePointSchedules);
    await m.createTable(papers);
    await m.createTable(paperItems);
    await m.createTable(paperAttempts);
    await m.createTable(paperAttemptItems);

    // 既有表新增列
    for (final column in [
      questionRecords.subjectId,
      questionRecords.materialId,
      questionRecords.shortId,
      questionRecords.seqNo,
      questionRecords.questionType,
      questionRecords.difficulty,
      questionRecords.errorType,
      questionRecords.source,
      questionRecords.sourceType,
      questionRecords.normalizedHash,
      questionRecords.normalizedLength,
      questionRecords.stage,
      questionRecords.grade,
      questionRecords.semester,
      questionRecords.schoolYear,
      questionRecords.deletedAt,
    ]) {
      await _addColumnIfMissing(m, questionRecords, column);
    }
    for (final column in [
      generatedExercises.knowledgePointId,
      generatedExercises.source,
      generatedExercises.seedQuestionId,
      generatedExercises.analysisVersion,
      generatedExercises.qualityStatus,
    ]) {
      await _addColumnIfMissing(m, generatedExercises, column);
    }
    await _migrateLegacyQuestionData();
  }

  /// 7.7：组卷表补充蓝图与快照列（v10）。
  Future<void> _migrateToV10(Migrator m) async {
    for (final column in [
      papers.subjectId,
      papers.blueprintJson,
      papers.totalScore,
      papers.durationMin,
    ]) {
      await _addColumnIfMissing(m, papers, column);
    }
    for (final column in [
      paperItems.source,
      paperItems.questionSnapshotJson,
      paperItems.answerSnapshot,
      paperItems.knowledgePointId,
      paperItems.unitId,
    ]) {
      await _addColumnIfMissing(m, paperItems, column);
    }
  }

  /// 阶段 6：作答持久化与部分得分语义（v11）。
  Future<void> _migrateToV11(Migrator m) async {
    for (final column in [
      attempts.points,
      attempts.scoreRate,
    ]) {
      await _addColumnIfMissing(m, attempts, column);
    }
    for (final column in [
      paperAttempts.answersJson,
      paperAttempts.currentIndex,
      paperAttempts.lastActivityAt,
    ]) {
      await _addColumnIfMissing(m, paperAttempts, column);
    }
  }

  /// 阶段 6.7：题目展示图路径（灰度展示图）。
  Future<void> _migrateToV12(Migrator m) async {
    await _addColumnIfMissing(
        m, questionRecords, questionRecords.displayImagePath);
  }

  /// 阶段 D5：导入任务 client_request_id 唯一约束兜底（先清理历史重复再建唯一索引）。
  Future<void> _migrateToV13() async {
    final table = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = 'import_tasks'",
    ).getSingleOrNull();
    if (table == null) return;
    await customStatement(
      'DELETE FROM import_tasks WHERE rowid NOT IN '
      '(SELECT MIN(rowid) FROM import_tasks GROUP BY client_request_id)',
    );
    await customStatement(
      'CREATE UNIQUE INDEX IF NOT EXISTS import_tasks_client_request_id_unique '
      'ON import_tasks (client_request_id)',
    );
  }

  /// 累进迁移时 `createTable` 会按当前 schema 建出较新的列，
  /// 或旧库本来就是从中间版本升上来的；加列前必须检查避免重复列。
  Future<void> _addColumnIfMissing(
    Migrator m,
    TableInfo<Table, Object?> table,
    GeneratedColumn<Object> column,
  ) async {
    final rows = await m.database
        .customSelect('PRAGMA table_info(${table.actualTableName})')
        .get();
    if (rows.isEmpty) return;
    final existing = rows.map((row) => row.read<String>('name')).toSet();
    if (!existing.contains(column.name)) {
      await m.addColumn(table, column);
    }
  }

  Future<void> _ensureRuntimeSchemaColumns() async {
    await _ensureRuntimeColumn(
      'question_records',
      'display_image_path',
      'TEXT',
    );
    await _ensureRuntimeColumn(
      'knowledge_prerequisites',
      'source',
      "TEXT NOT NULL DEFAULT 'seed'",
    );
    await _ensureRuntimeColumn(
      'question_knowledge_points',
      'mistake_related',
      'INTEGER NOT NULL DEFAULT 1',
    );
    await _ensureRuntimeColumn(
      'question_records',
      'question_type_decision_json',
      'TEXT',
    );
    await _ensureRuntimeColumn(
      'question_records',
      'question_type_locked',
      'INTEGER NOT NULL DEFAULT 0',
    );
    for (final column in [
      'question_type',
      'generation_level',
      'plan_json',
      'verification_json',
    ]) {
      await _ensureRuntimeColumn('generated_exercises', column, 'TEXT');
    }
    for (final column in [
      'printed_question_text',
      'student_handwriting',
      'teacher_marks',
    ]) {
      await _ensureRuntimeColumn('question_records', column, 'TEXT');
    }
    await _ensureRuntimeColumn(
      'knowledge_mastery',
      'mastered_at',
      'INTEGER',
    );
    await _ensureRuntimeColumn(
      'knowledge_mastery',
      'reopened_at',
      'INTEGER',
    );
    final masteryTable = await customSelect(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name = 'knowledge_mastery'",
    ).get();
    if (masteryTable.isNotEmpty) {
      await customStatement(
        'UPDATE knowledge_mastery SET mastered_at = evaluated_at '
        'WHERE mastered_at IS NULL AND reopened_at IS NULL '
        'AND score >= 0.85 AND evidence_count > 0',
      );
    }
  }

  Future<void> _ensureRuntimeColumn(
    String tableName,
    String columnName,
    String definition,
  ) async {
    final columns = await customSelect('PRAGMA table_info("$tableName")').get();
    if (columns.isEmpty) return;
    final exists = columns.any((row) => row.read<String>('name') == columnName);
    if (exists) return;
    await customStatement(
      'ALTER TABLE "$tableName" ADD COLUMN "$columnName" $definition',
    );
  }

  /// 2.13 / 2.15：文本科目映射到 subjects，逗号拼接标签拆行。
  /// 旧的 tags / aiTags / customTags / aiKnowledgePoints 字段保留为只读备份。
  Future<void> _migrateLegacyQuestionData() async {
    const subjectNameToId = <String, String>{
      '语文': 'chinese',
      'chinese': 'chinese',
      '数学': 'math',
      'math': 'math',
      '英语': 'english',
      'english': 'english',
      '物理': 'physics',
      'physics': 'physics',
      '化学': 'chemistry',
      'chemistry': 'chemistry',
      '生物': 'biology',
      'biology': 'biology',
      '历史': 'history',
      'history': 'history',
      '地理': 'geography',
      'geography': 'geography',
      '科学': 'science',
      'science': 'science',
      '道德与法治': 'morality',
      'morality': 'morality',
      '思想政治': 'politics',
      '政治': 'politics',
    };
    const subjectDisplayNames = <String, String>{
      'chinese': '语文',
      'math': '数学',
      'english': '英语',
      'physics': '物理',
      'chemistry': '化学',
      'biology': '生物',
      'history': '历史',
      'geography': '地理',
      'science': '科学',
      'morality': '道德与法治',
      'politics': '思想政治',
    };
    final rows = await customSelect(
      'SELECT id, subject, grade FROM question_records WHERE subject_id IS NULL',
    ).get();
    for (final row in rows) {
      final subject = row.read<String>('subject').trim();
      final grade = row.readNullable<int>('grade');
      String? subjectId = subjectNameToId[subject];
      if (subject == '政治' || subject == 'politics') {
        // 2.13：旧“政治”按题目年级区分道德与法治 / 思想政治；无年级的进待整理（subjectId 留空）。
        if (grade == null) {
          subjectId = null;
        } else {
          subjectId = grade >= 10 ? 'politics' : 'morality';
        }
      }
      if (subjectId == null) continue;
      await customStatement(
        'INSERT OR IGNORE INTO subjects (id, name, is_seed, is_active) '
        'VALUES (?, ?, 0, 1)',
        [subjectId, subjectDisplayNames[subjectId] ?? subject],
      );
      await customStatement(
        'UPDATE question_records SET subject_id = ? WHERE id = ?',
        [subjectId, row.read<String>('id')],
      );
    }

    final tagRows = await customSelect(
      'SELECT id, tags, ai_tags, custom_tags FROM question_records',
    ).get();
    final nowSeconds = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final tagIds = <String, String>{};
    for (final row in tagRows) {
      final questionId = row.read<String>('id');
      final names = <String>{};
      for (final col in const ['tags', 'ai_tags', 'custom_tags']) {
        final raw = row.readNullable<String>(col) ?? '';
        for (final part in raw.split(',')) {
          final name = part.trim();
          if (name.isNotEmpty) names.add(name);
        }
      }
      for (final name in names) {
        var tagId = tagIds[name];
        if (tagId == null) {
          var hash = 0x811c9dc5;
          for (final unit in name.codeUnits) {
            hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
          }
          tagId = 'tag_${hash.toRadixString(16).padLeft(8, '0')}';
          tagIds[name] = tagId;
          await customStatement(
            'INSERT OR IGNORE INTO tags (id, name, created_at) VALUES (?, ?, ?)',
            [tagId, name, nowSeconds],
          );
        }
        await customStatement(
          'INSERT OR IGNORE INTO question_tags (question_id, tag_id, created_at) '
          'VALUES (?, ?, ?)',
          [questionId, tagId, nowSeconds],
        );
      }
    }
  }
}

/// 打开失败原因脱敏：不把原始 message（可能含路径/输入内容）展示给用户。
String _describeOpenFailure(Object error) {
  if (error is DatabaseOpenException) return error.userMessage;
  if (error is FileSystemException) {
    return '无法访问数据库存储目录（存储空间不足或无读写权限）';
  }
  final text = error.toString();
  if (text.contains('SqliteException') ||
      text.contains('malformed') ||
      text.contains('not a database')) {
    return '数据库文件损坏或无法读取';
  }
  return '数据库文件损坏或存储不可用';
}

LazyDatabase _openConnection({String? path}) {
  return LazyDatabase(() async {
    try {
      final filePath = path ?? await AppDatabase.defaultDatabasePath();
      return NativeDatabase(File(filePath));
    } catch (error) {
      throw DatabaseOpenException(_describeOpenFailure(error), cause: error);
    }
  });
}
