import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'dart:io';

import 'package:smart_wrong_notebook/src/data/local/tables/question_records.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/generated_exercises.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/review_logs.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/settings_entries.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/ai_conversation_messages.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/analysis_jobs.dart';
import 'package:smart_wrong_notebook/src/data/local/tables/taxonomy_tables.dart';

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

  @override
  int get schemaVersion => 10;

  @override
  MigrationStrategy get migration => MigrationStrategy(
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
          if (from >= 9 && from < 10) {
            await _migrateToV10(migrator);
          }
        },
      );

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
      await m.addColumn(questionRecords, column);
    }
    for (final column in [
      generatedExercises.knowledgePointId,
      generatedExercises.source,
      generatedExercises.seedQuestionId,
      generatedExercises.analysisVersion,
      generatedExercises.qualityStatus,
    ]) {
      await m.addColumn(generatedExercises, column);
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
      await m.addColumn(papers, column);
    }
    for (final column in [
      paperItems.source,
      paperItems.questionSnapshotJson,
      paperItems.answerSnapshot,
      paperItems.knowledgePointId,
      paperItems.unitId,
    ]) {
      await m.addColumn(paperItems, column);
    }
  }

  /// 2.13 / 2.15：文本科目映射到 subjects，逗号拼接标签拆行。
  /// 旧的 tags / aiTags / customTags / aiKnowledgePoints 字段保留为只读备份。
  Future<void> _migrateLegacyQuestionData() async {
    const subjectNameToId = <String, String>{
      '语文': 'chinese',
      '数学': 'math',
      '英语': 'english',
      '物理': 'physics',
      '化学': 'chemistry',
      '生物': 'biology',
      '历史': 'history',
      '地理': 'geography',
      '科学': 'science',
      '道德与法治': 'morality',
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

LazyDatabase _openConnection() {
  return LazyDatabase(() async {
    try {
      final dbFolder = await getApplicationDocumentsDirectory();
      final file = File(p.join(dbFolder.path, 'smart_wrong_notebook.db'));
      return NativeDatabase.createInBackground(file);
    } catch (e) {
      return NativeDatabase.memory();
    }
  });
}
