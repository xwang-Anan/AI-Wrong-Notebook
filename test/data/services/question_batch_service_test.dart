import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/question_batch_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

void main() {
  late AppDatabase db;
  late DriftQuestionRepository repo;
  late QuestionBatchService service;
  final now = DateTime.utc(2026, 9, 1);

  Future<void> seedQuestion(String id, {String subject = 'math'}) async {
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: id,
            subject: subject,
            originalText: '题目$id',
            correctedText: '题目$id',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            subjectId: Value(subject),
          ),
        );
  }

  setUp(() async {
    db = AppDatabase.memory();
    repo = DriftQuestionRepository(db);
    service = QuestionBatchService(db, repo);
    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(
            id: 'math',
            name: '数学',
            sortOrder: const Value(0),
          ),
        );
    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(
            id: 'physics',
            name: '物理',
            sortOrder: const Value(1),
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'p1',
            subjectId: 'math',
            name: '等式性质',
            grade: 7,
            semester: '上学期',
          ),
        );
    await seedQuestion('q1');
    await seedQuestion('q2');
    await seedQuestion('q3');
  });

  tearDown(() async {
    await db.close();
  });

  test('批量改科目同步 subject 与 subject_id', () async {
    final changed = await service.changeSubject(
      ['q1', 'q2'],
      subject: Subject.physics,
    );
    expect(changed, 2);
    final rows = await db.select(db.questionRecords).get();
    final byId = {for (final r in rows) r.id: r};
    expect(byId['q1']!.subject, 'physics');
    expect(byId['q1']!.subjectId, 'physics');
    expect(byId['q2']!.subjectId, 'physics');
    expect(byId['q3']!.subject, 'math');
  });

  test('批量加标签去重并追加', () async {
    await repo.saveDraft((await repo.getById('q1'))!.copyWith(
      customTags: const ['函数'],
    ));
    final changed = await service.addTags(['q1', 'q2'], ['函数', '代数']);
    expect(changed, 2);
    expect((await repo.getById('q1'))!.customTags, containsAll(['函数', '代数']));
    expect((await repo.getById('q1'))!.customTags.length, 2);
    expect((await repo.getById('q2'))!.customTags, ['函数', '代数']);
    expect((await repo.getById('q3'))!.customTags, isEmpty);
  });

  test('批量关联知识点写入手动锁定关联并忽略重复', () async {
    await service.linkKnowledgePoint(['q1', 'q2'], 'p1');
    await service.linkKnowledgePoint(['q1'], 'p1');
    final links = await db.select(db.questionKnowledgePoints).get();
    expect(links, hasLength(2));
    expect(links.every((l) => l.source == 'manual' && l.locked), isTrue);
    expect(links.every((l) => l.role == 'secondary'), isTrue);
  });

  test('批量删除移除所选题目', () async {
    await service.deleteAll(['q1', 'q3']);
    final ids = (await repo.listAll()).map((q) => q.id).toList();
    expect(ids, ['q2']);
  });
}
