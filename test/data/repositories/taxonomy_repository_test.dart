import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';

void main() {
  late AppDatabase db;
  late TaxonomyRepository repo;

  setUp(() async {
    db = AppDatabase.memory();
    repo = TaxonomyRepository(db);
    await db.batch((b) {
      b.insertAll(db.subjects, [
        SubjectsCompanion.insert(id: 'math', name: '数学', sortOrder: const Value(0)),
        SubjectsCompanion.insert(id: 'physics', name: '物理', sortOrder: const Value(1)),
        SubjectsCompanion.insert(id: 'hidden_sub', name: '隐藏学科'),
      ]);
      b.insertAll(db.curriculumUnits, [
        CurriculumUnitsCompanion.insert(
          id: 'u1',
          subjectId: 'math',
          grade: 7,
          semester: '上学期',
          name: '第一章 有理数',
          textbookVersion: const Value('人教版'),
          sortOrder: const Value(1),
        ),
        CurriculumUnitsCompanion.insert(
          id: 'u2',
          subjectId: 'math',
          grade: 7,
          semester: '下学期',
          name: '第二章 一元一次方程',
          textbookVersion: const Value('人教版'),
          sortOrder: const Value(2),
        ),
      ]);
      b.insertAll(db.knowledgePoints, [
        KnowledgePointsCompanion.insert(
          id: 'p1',
          subjectId: 'math',
          unitId: const Value('u1'),
          name: '等式性质',
          grade: 7,
          semester: '上学期',
          domain: const Value('代数'),
        ),
        KnowledgePointsCompanion.insert(
          id: 'p2',
          subjectId: 'math',
          unitId: const Value('u2'),
          name: '一元一次方程',
          grade: 7,
          semester: '下学期',
          domain: const Value('代数'),
          description: const Value('含一个未知数且次数为1的方程'),
        ),
        KnowledgePointsCompanion.insert(
          id: 'p3',
          subjectId: 'math',
          unitId: const Value('u2'),
          name: '解一元一次方程',
          grade: 7,
          semester: '下学期',
          domain: const Value('代数'),
        ),
        KnowledgePointsCompanion.insert(
          id: 'p4',
          subjectId: 'math',
          unitId: const Value('u1'),
          name: '整式的加减',
          grade: 7,
          semester: '上学期',
          domain: const Value('代数'),
        ),
        KnowledgePointsCompanion.insert(
          id: 'p5',
          subjectId: 'physics',
          unitId: const Value('u1'),
          name: '力',
          grade: 8,
          semester: '上学期',
          domain: const Value('力学'),
        ),
      ]);
      b.insertAll(db.knowledgePrerequisites, [
        KnowledgePrerequisiteRow(
          knowledgePointId: 'p3',
          prerequisiteId: 'p2',
          strength: 'hard',
          reason: '',
          taxonomyVersion: 'v1',
          depth: 1,
          source: 'seed',
        ),
        KnowledgePrerequisiteRow(
          knowledgePointId: 'p2',
          prerequisiteId: 'p1',
          strength: 'hard',
          reason: '',
          taxonomyVersion: 'v1',
          depth: 1,
          source: 'seed',
        ),
        KnowledgePrerequisiteRow(
          knowledgePointId: 'p1',
          prerequisiteId: 'p4',
          strength: 'soft',
          reason: '',
          taxonomyVersion: 'v1',
          depth: 1,
          source: 'seed',
        ),
      ]);
    });
  });

  tearDown(() async {
    await db.close();
  });

  test('listSubjects 应用覆盖、隐藏与排序', () async {
    await repo.upsertSubjectOverride(
      'physics',
      customName: '物理学',
      sortOrder: -1,
    );
    await repo.upsertSubjectOverride('hidden_sub', hidden: true);
    final subjects = await repo.listSubjects();
    expect(subjects.map((s) => s.name).toList(), ['物理学', '数学']);
    expect(subjects.first.id, 'physics');

    final all = await repo.listSubjects(includeHidden: true);
    expect(all.length, 3);
  });

  test('listUnits 按学科/年级/学期过滤', () async {
    final units = await repo.listUnits(subjectId: 'math', grade: 7);
    expect(units.map((u) => u.id).toList(), ['u1', 'u2']);
    final sem = await repo.listUnits(subjectId: 'math', semester: '上学期');
    expect(sem.map((u) => u.id).toList(), ['u1']);
    expect(await repo.listTextbookVersions(subjectId: 'math'), ['人教版']);
  });

  test('listPoints 按学科/单元/领域过滤，搜索按匹配度排序', () async {
    final math = await repo.listPoints(subjectId: 'math');
    expect(math.length, 4);
    expect((await repo.listPoints(subjectId: 'math', unitId: 'u2')).length, 2);
    expect(await repo.listPoints(subjectId: 'physics', domain: '力学'),
        hasLength(1));

    final exact = await repo.search(subjectId: 'math', query: '一元一次方程');
    expect(exact.first.id, 'p2');

    final partial = await repo.search(subjectId: 'math', query: '方程');
    expect(partial.map((p) => p.id).toList(), ['p2', 'p3']);

    expect(await repo.search(subjectId: 'math', query: ' '), isEmpty);
    expect(await repo.search(subjectId: 'math', query: '不存在'), isEmpty);
  });

  test('先修：直接关系与闭包（默认仅 hard）', () async {
    final direct = await repo.directPrerequisites('p2');
    expect(direct.map((p) => p.id).toList(), ['p1']);

    final directAll = await repo.directPrerequisites('p1', hardOnly: false);
    expect(directAll.map((p) => p.id).toList(), ['p4']);

    final closure = await repo.prerequisiteClosure('p3');
    expect(closure.map((p) => p.id).toSet(), {'p1', 'p2'});
    // 若把 soft 也纳入，则 p4 也会出现。
    final closureSoft = await repo.prerequisiteClosure('p3', hardOnly: false);
    expect(closureSoft.map((p) => p.id).toSet(), {'p1', 'p2', 'p4'});
  });

  test('countPointsBySubject', () async {
    final counts = await repo.countPointsBySubject();
    expect(counts['math'], 4);
    expect(counts['physics'], 1);
  });

  test('addCustomSubject 新增非种子学科', () async {
    await repo.addCustomSubject(id: 'custom', name: '信息学', colorHex: '155E75');
    final subjects = await repo.listSubjects();
    expect(subjects.any((s) => s.id == 'custom' && !s.isSeed), isTrue);
  });
}
