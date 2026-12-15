import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/backup_service.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/data/services/subject_analysis_service.dart';

DateTime get _now => DateTime.utc(2026, 1, 1);

Future<void> _insertQuestion(
  AppDatabase db,
  String id, {
  String? materialId,
  String subject = 'math',
  String? deletedAt,
}) async {
  await db.into(db.questionRecords).insert(
        QuestionRecordsCompanion.insert(
          id: id,
          subject: subject,
          subjectId: const Value('math'),
          materialId: Value(materialId),
          originalImagePath: Value('img/$id.jpg'),
          originalText: '题目$id',
          correctedText: '题目$id',
          masteryLevel: 'new',
          contentStatus: 'ready',
          createdAt: _now,
          updatedAt: _now,
          deletedAt: Value(deletedAt == null ? null : DateTime.parse(deletedAt)),
        ),
      );
}

Future<void> _seedMaterial(AppDatabase db) async {
  await db.into(db.subjects).insert(
        SubjectsCompanion.insert(id: 'math', name: '数学'),
      );
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: 'kp1',
          subjectId: 'math',
          name: '知识点一',
          grade: 9,
          semester: '上学期',
        ),
      );
  await db.into(db.stimulusMaterials).insert(
        StimulusMaterialsCompanion.insert(
          id: 'mat1',
          subjectId: 'math',
          title: const Value('阅读材料'),
          ocrText: const Value('材料正文'),
          fingerprint: 'fp-mat1',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.materialPages).insert(
        MaterialPagesCompanion.insert(
          id: 'page1',
          materialId: 'mat1',
          pageOrder: 1,
          imagePath: const Value('img/page1.jpg'),
        ),
      );
}

Future<void> _seedQuestionRelations(
  AppDatabase db,
  String id, {
  required String materialId,
  int version = 1,
}) async {
  await db.into(db.questionKnowledgePoints).insertOnConflictUpdate(
        QuestionKnowledgePointsCompanion.insert(
          questionId: id,
          knowledgePointId: 'kp1',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.questionParts).insert(
        QuestionPartsCompanion.insert(
          id: 'part-$id',
          questionId: id,
          partNo: 1,
          stem: '小问',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.questionPartKnowledgePoints).insert(
        QuestionPartKnowledgePointsCompanion.insert(
          questionPartId: 'part-$id',
          knowledgePointId: 'kp1',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.tags).insertOnConflictUpdate(
        TagsCompanion.insert(id: 'tag1', name: '标签', createdAt: _now),
      );
  await db.into(db.questionTags).insert(
        QuestionTagsCompanion.insert(
          questionId: id,
          tagId: 'tag1',
          createdAt: _now,
        ),
      );
  await db.into(db.questionAttachments).insert(
        QuestionAttachmentsCompanion.insert(
          id: 'att-$id',
          questionId: id,
          materialId: Value(materialId),
          pageId: const Value('page1'),
          imagePath: const Value('img/att.jpg'),
        ),
      );
  await db.into(db.analyses).insert(
        AnalysesCompanion.insert(
          id: 'ana-$id',
          questionId: id,
          version: Value(version),
          createdAt: _now,
        ),
      );
  await db.into(db.generatedExercises).insert(
        GeneratedExercisesCompanion.insert(
          id: 'ex-$id',
          questionId: id,
          difficulty: '标准',
          question: '变式题',
          answer: 'A',
          createdAt: _now,
          knowledgePointId: const Value('kp1'),
          analysisVersion: const Value('1'),
          qualityStatus: const Value('fresh_analysis'),
        ),
      );
  await db.into(db.reviewLogs).insert(
        ReviewLogsCompanion.insert(
          questionId: id,
          reviewedAt: _now,
          wasCorrect: true,
        ),
      );
  await db.into(db.aiConversationMessages).insert(
        AiConversationMessagesCompanion.insert(
          id: 'msg-$id',
          questionId: id,
          role: 'user',
          content: '追问',
          createdAt: _now,
        ),
      );
  await db.into(db.attempts).insert(
        AttemptsCompanion.insert(
          id: 'attempt-$id',
          questionId: Value(id),
          materialId: Value(materialId),
          createdAt: _now,
          result: const Value('graded'),
        ),
      );
  await db.into(db.attemptKnowledgePoints).insert(
        AttemptKnowledgePointsCompanion.insert(
          attemptId: 'attempt-$id',
          knowledgePointId: 'kp1',
        ),
      );
  await db.into(db.analysisJobs).insert(
        AnalysisJobsCompanion.insert(
          id: 'job-$id',
          idempotencyKey: 'key-$id',
          parentQuestionId: id,
          taskType: 'analysis',
          workloadProfile: 'default',
          requiredCapabilitiesJson: '[]',
          qualityPolicy: 'default',
          queuePriority: 'normal',
          dependencyJobIdsJson: '[]',
          modelRole: 'default',
          requestedModelClass: 'default',
          requestedModelRole: 'default',
          resolvedRouteId: 'route',
          providerConfigId: 'provider',
          modelName: 'model',
          promptVersion: 'v1',
          payloadJson: '{}',
          status: 'queued',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.settingsEntries).insertOnConflictUpdate(
        SettingsEntriesCompanion.insert(
          key: 'pending_classification_$id',
          value: '{"reasons":["待确认"]}',
          updatedAt: _now,
        ),
      );
}

Future<void> _seedPaper(AppDatabase db, String questionId) async {
  await db.into(db.papers).insert(
        PapersCompanion.insert(
          id: 'paper1',
          title: '试卷',
          createdAt: _now,
          updatedAt: _now,
        ),
      );
  await db.into(db.paperItems).insert(
        PaperItemsCompanion.insert(
          id: 'item1',
          paperId: 'paper1',
          questionId: Value(questionId),
          questionSnapshotJson: const Value('{"prompt":"试卷里的题目快照"}'),
          answerSnapshot: const Value('A'),
        ),
      );
  await db.into(db.paperAttempts).insert(
        PaperAttemptsCompanion.insert(
          id: 'pa1',
          paperId: 'paper1',
          startedAt: _now,
        ),
      );
  await db.into(db.paperAttemptItems).insert(
        PaperAttemptItemsCompanion.insert(
          id: 'pai1',
          paperAttemptId: 'pa1',
          paperItemId: 'item1',
          attemptId: Value('attempt-$questionId'),
        ),
      );
}

Map<String, List<Map<String, dynamic>>> _backupTables(Uint8List bytes) {
  final envelope =
      jsonDecode(utf8.decode(gzip.decode(bytes))) as Map<String, dynamic>;
  final payload = envelope['payload'] as Map<String, dynamic>;
  final tables = payload['tables'] as Map<String, dynamic>;
  return {
    for (final entry in tables.entries)
      entry.key: [
        for (final row in entry.value as List<dynamic>)
          (row as Map).cast<String, dynamic>(),
      ],
  };
}

void main() {
  test('硬删除题目事务化清理全部关联，保留试卷快照并更新材料引用', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await _seedMaterial(db);
    await _insertQuestion(db, 'q1', materialId: 'mat1');
    await _insertQuestion(db, 'q2', materialId: 'mat1');
    await _seedQuestionRelations(db, 'q1', materialId: 'mat1');
    await _seedQuestionRelations(db, 'q2', materialId: 'mat1');
    await _seedPaper(db, 'q1');
    final repository = DriftQuestionRepository(db);

    expect((await repository.listAll()).map((e) => e.id).toSet(), {'q1', 'q2'});
    await repository.delete('q1');

    expect(await repository.getById('q1'), isNull);
    expect((await repository.listAll()).map((e) => e.id), ['q2']);
    final checks = <({String table, String column, String value})>[
      (table: 'generated_exercises', column: 'question_id', value: 'q1'),
      (table: 'review_logs', column: 'question_id', value: 'q1'),
      (table: 'ai_conversation_messages', column: 'question_id', value: 'q1'),
      (table: 'question_knowledge_points', column: 'question_id', value: 'q1'),
      (table: 'question_tags', column: 'question_id', value: 'q1'),
      (table: 'question_parts', column: 'question_id', value: 'q1'),
      (
        table: 'question_part_knowledge_points',
        column: 'question_part_id',
        value: 'part-q1',
      ),
      (table: 'question_attachments', column: 'question_id', value: 'q1'),
      (table: 'analyses', column: 'question_id', value: 'q1'),
      (table: 'attempts', column: 'question_id', value: 'q1'),
      (table: 'attempt_knowledge_points', column: 'attempt_id', value: 'attempt-q1'),
      (table: 'analysis_jobs', column: 'parent_question_id', value: 'q1'),
    ];
    for (final check in checks) {
      final rows = await db
          .customSelect(
            'SELECT COUNT(*) AS c FROM ${check.table} '
            'WHERE ${check.column} = ?',
            variables: [Variable.withString(check.value)],
          )
          .getSingle();
      expect(rows.read<int>('c'), 0, reason: '${check.table} 残留了 q1 记录');
    }
    final remainingQuestions = await db
        .customSelect("SELECT COUNT(*) AS c FROM question_records WHERE id = 'q1'")
        .getSingle();
    expect(remainingQuestions.read<int>('c'), 0);
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q1')))
        .get();
    expect(pending, isEmpty);
    final pendingQ2 = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q2')))
        .get();
    expect(pendingQ2, hasLength(1));

    final item = await (db.select(db.paperItems)
          ..where((t) => t.id.equals('item1')))
        .getSingle();
    expect(item.questionId, isNull);
    expect(item.questionSnapshotJson, '{"prompt":"试卷里的题目快照"}');
    final attemptItem = await (db.select(db.paperAttemptItems)
          ..where((t) => t.id.equals('pai1')))
        .getSingle();
    expect(attemptItem.attemptId, isNull);
    final paper = await (db.select(db.papers)
          ..where((t) => t.id.equals('paper1')))
        .getSingle();
    expect(paper.title, '试卷');

    final material = MaterialService(db);
    expect(await material.byId('mat1'), isNotNull);
    expect(await material.linkedQuestionCount('mat1'), 1);
    final inbox = InboxService(
      db,
      links: KnowledgeLinkEditor(db),
      taxonomy: TaxonomyRepository(db),
    ).list();
    expect((await inbox).map((e) => e.questionId), isNot(contains('q1')));
    expect((await inbox).map((e) => e.questionId), contains('q2'));
    final report = await SubjectAnalysisService(
      db,
      TaxonomyRepository(db),
      MasteryService(db),
    ).build(subjectId: 'math');
    expect(report.questionCount, 1);

    final backup = _backupTables(await BackupService(db).exportBackup().then((r) => r.bytes));
    expect(
      backup['question_records']!.map((row) => row['id']),
      ['q2'],
    );
    expect(backup['generated_exercises']!.map((row) => row['id']), ['ex-q2']);
    expect(backup['attempts']!.map((row) => row['id']), ['attempt-q2']);
    expect(
      backup['question_knowledge_points']!.map((row) => row['question_id']),
      ['q2'],
    );
    expect(
      backup['question_parts']!.map((row) => row['id']),
      ['part-q2'],
    );
    expect(
      backup['paper_items']!.single['question_id'],
      isNull,
    );

    await repository.delete('q2');
    expect(await material.byId('mat1'), isNull);
    expect(await material.pagesOf('mat1'), isEmpty);
    expect(await material.linkedQuestionCount('mat1'), 0);
    final pagesLeft = await db
        .customSelect('SELECT COUNT(*) AS c FROM material_pages')
        .getSingle();
    expect(pagesLeft.read<int>('c'), 0);
    final attachmentsLeft = await db
        .customSelect('SELECT COUNT(*) AS c FROM question_attachments')
        .getSingle();
    expect(attachmentsLeft.read<int>('c'), 0);
    final backupAfter = _backupTables(
      await BackupService(db).exportBackup().then((r) => r.bytes),
    );
    expect(backupAfter['question_records'], isEmpty);
    expect(backupAfter['generated_exercises'], isEmpty);
    expect(backupAfter['attempts'], isEmpty);
    expect(backupAfter['stimulus_materials'], isEmpty);
    expect(backupAfter['material_pages'], isEmpty);
    expect(backupAfter['question_knowledge_points'], isEmpty);
    expect(
      backupAfter['paper_items']!.single['question_snapshot_json'],
      '{"prompt":"试卷里的题目快照"}',
    );
  });

  test('软删除题目被列表、详情、待整理、统计与学习地图过滤', () async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    await _seedMaterial(db);
    await _insertQuestion(db, 'q1', materialId: 'mat1');
    await _insertQuestion(
      db,
      'q2',
      materialId: 'mat1',
      deletedAt: '2026-01-02T00:00:00.000Z',
    );
    await _seedQuestionRelations(db, 'q1', materialId: 'mat1');
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q2',
            knowledgePointId: 'kp1',
            source: const Value('migration_pending'),
            createdAt: _now,
            updatedAt: _now,
          ),
        );
    await db.into(db.settingsEntries).insertOnConflictUpdate(
          SettingsEntriesCompanion.insert(
            key: 'pending_classification_q2',
            value: '{"reasons":["x"]}',
            updatedAt: _now,
          ),
        );
    final repository = DriftQuestionRepository(db);

    expect((await repository.listAll()).map((e) => e.id), ['q1']);
    expect(await repository.getById('q2'), isNull);
    expect(await repository.getById('q1'), isNotNull);
    final material = MaterialService(db);
    expect(await material.linkedQuestionCount('mat1'), 1);
    final inbox = await InboxService(
      db,
      links: KnowledgeLinkEditor(db),
      taxonomy: TaxonomyRepository(db),
    ).list();
    expect(inbox.map((e) => e.questionId), isNot(contains('q2')));
    expect(inbox.map((e) => e.questionId), ['q1']);
    final report = await SubjectAnalysisService(
      db,
      TaxonomyRepository(db),
      MasteryService(db),
    ).build(subjectId: 'math');
    expect(report.questionCount, 1);
  });
}
