import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';

void main() {
  late AppDatabase db;
  late InboxService service;
  final now = DateTime(2026, 3, 1, 10);

  setUp(() async {
    db = AppDatabase.memory();
    service = InboxService(
      db,
      links: KnowledgeLinkEditor(db, clock: () => now),
      taxonomy: TaxonomyRepository(db),
      clock: () => now,
    );
    await db.into(db.subjects).insert(SubjectsCompanion.insert(
          id: 'math',
          name: '数学',
          colorHex: const Value('#1A4F8B'),
          icon: const Value('calculate'),
        ));
    await db.into(db.knowledgePoints).insert(KnowledgePointsCompanion.insert(
          id: 'kp1',
          subjectId: 'math',
          name: '一元一次方程',
          grade: 7,
          semester: '上学期',
        ));
    await db.into(db.knowledgePoints).insert(KnowledgePointsCompanion.insert(
          id: 'kp2',
          subjectId: 'math',
          name: '整式的加减',
          grade: 7,
          semester: '上学期',
        ));
    await db.into(db.questionRecords).insert(QuestionRecordsCompanion.insert(
          id: 'q1',
          subject: 'math',
          originalText: '解方程 2x=4',
          correctedText: '解方程 2x=4',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
          subjectId: const Value('math'),
        ));
    await db.into(db.questionRecords).insert(QuestionRecordsCompanion.insert(
          id: 'q2',
          subject: 'math',
          originalText: '求代数式的值',
          correctedText: '求代数式的值',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
          subjectId: const Value('math'),
          aiKnowledgePoints: const Value('整式的加减'),
        ));
    await db.into(db.questionRecords).insert(QuestionRecordsCompanion.insert(
          id: 'q3',
          subject: 'unknown',
          originalText: '无科目题',
          correctedText: '无科目题',
          masteryLevel: 'newQuestion',
          contentStatus: 'ready',
          createdAt: now,
          updatedAt: now,
        ));
    final pending = <String, dynamic>{
      'questionId': 'q1',
      'reasons': <String>['置信度 0.5 低于阈值'],
      'ai': <String, dynamic>{
        'subjectId': 'math',
        'primaryKnowledgePointId': 'kp1',
        'secondaryKnowledgePointIds': <String>['kp2', 'kp-missing'],
        'confidence': 0.5,
        'newKnowledgePointSuggestions': <Map<String, String>>[
          <String, String>{'name': '新知识点', 'reason': '候选缺失'},
        ],
      },
    };
    await db.into(db.settingsEntries).insert(SettingsEntriesCompanion.insert(
          key: 'pending_classification_q1',
          value: jsonEncode(pending),
          updatedAt: now,
        ));
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q2',
            knowledgePointId: 'kp1',
            role: const Value('primary'),
            source: const Value('migration_pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q2',
            knowledgePointId: 'kp2',
            role: const Value('secondary'),
            source: const Value('migration_pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  test('list 汇总待分类、迁移待确认和科目待确认条目', () async {
    final items = await service.list();
    expect(items.length, 3);
    expect(items.map((e) => e.kind).toList(), <InboxKind>[
      InboxKind.pendingClassification,
      InboxKind.migrationPending,
      InboxKind.subjectPending,
    ]);
    final pending = items.first;
    expect(pending.questionId, 'q1');
    expect(pending.title, contains('2x=4'));
    expect(pending.suggestedPrimaryId, 'kp1');
    expect(pending.suggestedSecondaryIds, <String>['kp2', 'kp-missing']);
    expect(pending.confidence, 0.5);
    expect(pending.newPointSuggestions, <String>['新知识点']);
    final migration = items[1];
    expect(migration.migrationPointIds.toSet(), <String>{'kp1', 'kp2'});
    final subject = items[2];
    expect(subject.questionId, 'q3');
  });

  test('acceptPending 只采纳存在的候选并锁定分类、写入科目、清除待整理', () async {
    final items = await service.list();
    final accepted = await service.acceptPending(items.first);
    expect(accepted, isTrue);

    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.length, 2);
    final primary = links.firstWhere((l) => l.role == 'primary');
    expect(primary.knowledgePointId, 'kp1');
    expect(primary.locked, isTrue);
    expect(primary.source, 'manual');
    final secondary = links.firstWhere((l) => l.role == 'secondary');
    expect(secondary.knowledgePointId, 'kp2');

    final pendingRow = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q1')))
        .getSingleOrNull();
    expect(pendingRow, isNull);

    final remaining = await service.list();
    expect(remaining.any((e) => e.questionId == 'q1'), isFalse);
  });

  test('dismissPending 只移除待整理记录', () async {
    await service.dismissPending('q1');
    final remaining = await service.list();
    expect(remaining.any((e) => e.kind == InboxKind.pendingClassification), isFalse);
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links, isEmpty);
  });

  test('confirmMigration 保留一条并锁定，其余迁移待确认删除', () async {
    await service.confirmMigration(questionId: 'q2', keepPointId: 'kp1');
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q2')))
        .get();
    expect(links.length, 1);
    expect(links.first.knowledgePointId, 'kp1');
    expect(links.first.locked, isTrue);
    expect(links.first.source, 'manual');

    final remaining = await service.list();
    expect(remaining.any((e) => e.kind == InboxKind.migrationPending), isFalse);
  });

  test('assignSubject 为科目待确认题目设置科目', () async {
    await service.assignSubject(questionId: 'q3', subjectId: 'math');
    final row = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q3')))
        .getSingle();
    expect(row.subjectId, 'math');
    final remaining = await service.list();
    expect(remaining.any((e) => e.kind == InboxKind.subjectPending), isFalse);
  });
}
