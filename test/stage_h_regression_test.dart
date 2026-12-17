import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_mastery_model.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

DateTime _now = DateTime.utc(2026, 12, 16, 10);

QuestionRecordsCompanion _question(
  String id, {
  String subjectId = 'math',
  String subject = 'math',
  int grade = 3,
  DateTime? createdAt,
}) =>
    QuestionRecordsCompanion.insert(
      id: id,
      subject: subject,
      originalText: '原题 $id',
      correctedText: '',
      masteryLevel: 'new',
      contentStatus: 'ready',
      createdAt: createdAt ?? _now.subtract(const Duration(days: 3)),
      updatedAt: createdAt ?? _now.subtract(const Duration(days: 3)),
      subjectId: Value(subjectId),
      grade: Value(grade),
    );

KnowledgePointsCompanion _point(
  String id, {
  required String name,
  String subjectId = 'math',
  int grade = 3,
  String semester = '上学期',
  String source = 'seed',
  bool isSeed = true,
  String type = '',
}) =>
    KnowledgePointsCompanion.insert(
      id: id,
      subjectId: subjectId,
      name: name,
      grade: grade,
      semester: semester,
      domain: const Value('数与代数'),
      source: Value(source),
      isSeed: Value(isSeed),
      type: Value(type),
      isActive: const Value(true),
    );

QuestionKnowledgePointsCompanion _link(
  String questionId,
  String knowledgePointId,
) =>
    QuestionKnowledgePointsCompanion.insert(
      questionId: questionId,
      knowledgePointId: knowledgePointId,
      role: const Value('primary'),
      confidence: const Value(1.0),
      source: const Value('manual'),
      locked: const Value(true),
      createdAt: _now,
      updatedAt: _now,
    );

Future<void> _attempt(
  MasteryService mastery, {
  required String questionId,
  required String pointId,
  required bool correct,
  String context = 'practice',
  DateTime? at,
}) async {
  await mastery.recordAttempt(
    questionId: questionId,
    isCorrect: correct,
    context: context,
    knowledgePoints: [
      AttemptKnowledgeLink(knowledgePointId: pointId),
    ],
    createdAt: at,
  );
}

NotebookKnowledgeService _notebook(AppDatabase db) => NotebookKnowledgeService(db);

void main() {
  group('H1/H2/H6 左栏知识点与计数', () {
    test('只列出已有错题知识点；隐藏/兜底/无错题点不进左栏，待整理计数一致', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p1', name: '分数加法'),
          _point('pNoWrong', name: '没有错题的点'),
          _point('pHidden', name: '被隐藏的点'),
          _point('pWeak', name: '薄弱点'),
          _point('pFallback',
              name: '通用兜底', source: 'fallback', isSeed: false, type: 'fallback'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q1'),
          _question('q2'),
          _question('q3'),
          _question('q4'),
          _question('q5'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q1', 'p1'),
          _link('q2', 'pHidden'),
          _link('q3', 'pFallback'),
          _link('q5', 'pWeak'),
        ]);
      });
      await TaxonomyRepository(db).setPointHidden('pHidden', true);
      await _attempt(mastery, questionId: 'q1', pointId: 'p1', correct: true);
      await _attempt(mastery, questionId: 'q5', pointId: 'pWeak', correct: false);

      final questions = await DriftQuestionRepository(db).listAll();
      final index = await _notebook(db).load(questions: questions, now: _now);

      expect(index.warning, isNull);
      expect(index.subjects, [Subject.math]);
      expect(index.pointsById.keys.toSet(), {'p1', 'pWeak'});
      expect(index.pointsById.containsKey('pNoWrong'), isFalse);
      expect(index.pointsById.containsKey('pHidden'), isFalse);
      expect(index.pointsById.containsKey('pFallback'), isFalse);
      expect(index.pointsById['p1']!.mastered, isTrue);
      expect(index.pointsById['p1']!.questionCount, 1);
      expect(index.pointsById['pWeak']!.mastered, isFalse);
      expect(index.pointsById['pWeak']!.questionCount, 1);

      expect(index.pendingQuestionIds, {'q2', 'q3', 'q4'});
      final pending = index.groups.single.pending;
      expect(pending.questionCount, 3);
      expect(pending.questionIds, {'q2', 'q3', 'q4'});
      expect(pending.isPending, isTrue);

      // 计数三档来自同一份索引，互斥且与右侧题目 ID 集合一致。
      expect(index.allCount(subject: Subject.math), 3);
      expect(index.masteredCount(subject: Subject.math), 1);
      expect(index.unmasteredCount(subject: Subject.math), 2);
      expect(
        index.pointsFor(NotebookPointFilter.unmastered, subject: Subject.math)
            .map((p) => p.id)
            .toSet(),
        {'pWeak', NotebookKnowledgeIndex.pendingId},
      );
      expect(
        index.sortedFor(NotebookPointFilter.unmastered,
                sort: NotebookPointSort.priority)
            .map((p) => p.id)
            .toSet(),
        {'pWeak', NotebookKnowledgeIndex.pendingId},
      );
    });

    test('内存退路带 warning，且把无知识点文本的题放进待整理', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.into(db.questionRecords).insert(_question('q1'));
      final questions = await DriftQuestionRepository(db).listAll();
      final index = _notebook(db).fallback(questions, warning: '当前为纯内存词库');

      expect(index.warning, '当前为纯内存词库');
      expect(index.pointsById, isEmpty);
      expect(index.pendingQuestionIds, {'q1'});
      expect(index.unmasteredCount(subject: Subject.math), 1);
    });
  });

  group('H3 掌握度判定与自动回落', () {
    test('已掌握点最近一次自动作答再错自动回未掌握并置顶，理由可见', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('pMaster', name: '已掌握点'),
          _point('pDrop', name: '再错回落点', grade: 4),
        ]);
        b.insertAll(db.questionRecords, [
          _question('qM'),
          _question('qD'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('qM', 'pMaster'),
          _link('qD', 'pDrop'),
        ]);
      });
      await _attempt(mastery,
          questionId: 'qM', pointId: 'pMaster', correct: true,
          at: _now.subtract(const Duration(days: 2)));
      await _attempt(mastery,
          questionId: 'qD', pointId: 'pDrop', correct: true,
          at: _now.subtract(const Duration(days: 2)));
      var index = await _notebook(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      expect(index.pointsById['pDrop']!.mastered, isTrue);

      await _attempt(mastery,
          questionId: 'qD', pointId: 'pDrop', correct: false, at: _now);
      index = await _notebook(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      final drop = index.pointsById['pDrop']!;
      expect(drop.mastered, isFalse);
      expect(drop.band, isNot(MasteryBand.mastered));
      expect(drop.demotedFromMastered, isTrue);
      expect(drop.pinned, isTrue);
      expect(drop.cause, contains('已回到未掌握'));
      expect(drop.lastAttemptWrong, isTrue);

      // 置顶：即使另一个点仍已掌握，再错回落点排在前面。
      final sorted = index.sortedFor(NotebookPointFilter.all);
      expect(sorted.first.id, 'pDrop');
      // 按章节排序则按年级/学期/领域/名称，不置顶。
      final chapter = index.sortedFor(NotebookPointFilter.all,
          sort: NotebookPointSort.chapter);
      expect(chapter.first.id, 'pMaster');
    });

    test('自评只算降权证据，不能单独把一个点算成已掌握', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('pSelf', name: '自评点'),
        ]);
        b.insertAll(db.questionRecords, [_question('qS')]);
        b.insertAll(db.questionKnowledgePoints, [_link('qS', 'pSelf')]);
      });
      await _attempt(mastery,
          questionId: 'qS', pointId: 'pSelf', correct: true,
          at: _now.subtract(const Duration(days: 3)));
      await _attempt(mastery,
          questionId: 'qS', pointId: 'pSelf', correct: true,
          at: _now.subtract(const Duration(days: 2)));
      await _attempt(mastery,
          questionId: 'qS',
          pointId: 'pSelf',
          correct: false,
          context: 'self_assess',
          at: _now);
      final index = await _notebook(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      final self = index.pointsById['pSelf']!;
      expect(self.mastered, isTrue);
      expect(self.masteryScore, isNotNull);
      expect(self.masteryScore!, greaterThan(0.85));
      expect(self.demotedFromMastered, isFalse);
      expect(self.lastAttemptWrong, isFalse);
      expect(self.evidenceCount, 3);
    });
  });

  group('H4 先修提示与 H1 候选召回', () {
    test('左栏显示未掌握先修点，先修点掌握后提示消失', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('pMain', name: '一元一次方程'),
          _point('pPre', name: '等式性质'),
        ]);
        b.insert(db.questionRecords, _question('qMain'));
        b.insert(db.questionKnowledgePoints, _link('qMain', 'pMain'));
        b.insert(
          db.knowledgePrerequisites,
          KnowledgePrerequisitesCompanion.insert(
            knowledgePointId: 'pMain',
            prerequisiteId: 'pPre',
            source: const Value('custom'),
          ),
        );
      });
      var index = await _notebook(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      var hints = index.pointsById['pMain']!.unmasteredPrerequisites;
      expect(hints.map((p) => p.id), ['pPre']);
      expect(hints.single.name, '等式性质');
      // 先修点本身没有错题，不单独出现在左栏点列表里。
      expect(index.pointsById.containsKey('pPre'), isFalse);

      await _attempt(mastery,
          questionId: 'qMain', pointId: 'pPre', correct: true);
      index = await _notebook(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      expect(index.pointsById['pMain']!.unmasteredPrerequisites, isEmpty);
    });

    test('组卷候选只取可见点，隐藏点/被合并来源点不进候选', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('pVisible', name: '可见点'),
          _point('pHidden', name: '隐藏点'),
          _point('pMerged', name: '合并来源点', source: 'custom', isSeed: false),
        ]);
        b.insertAll(db.questionRecords, [
          _question('qVisible'),
          _question('qHidden'),
          _question('qMerged'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('qVisible', 'pVisible'),
          _link('qHidden', 'pHidden'),
          _link('qMerged', 'pMerged'),
        ]);
      });
      await TaxonomyRepository(db).setPointHidden('pHidden', true);
      await TaxonomyRepository(db)
          .mergePoints(sourceId: 'pMerged', targetId: 'pVisible');

      const blueprint = PaperBlueprint(
        title: 'H1 可见点召回',
        subjectId: 'math',
        grade: 3,
        semester: '上学期',
        totalQuestions: 5,
        totalScore: 100,
        difficultyRatios: {},
        scopeMode: 'allWrong',
      );
      final candidates =
          await PaperCandidateService(db).loadCandidates(blueprint);
      final pointIds = candidates.map((c) => c.knowledgePointId).toSet();
      expect(pointIds, {'pVisible'});
      expect(candidates.any((c) => c.questionId == 'qHidden'), isFalse);
      expect(candidates.any((c) => c.questionId == 'qVisible'), isTrue);
      // 合并后来源点消失，其错题归属到保留点，不会再次以旧点名义召回。
      expect(candidates.any((c) => c.questionId == 'qMerged'), isTrue);
      expect(candidates.where((c) => c.questionId == 'qMerged').single.knowledgePointId,
          'pVisible');
    });
  });
}
