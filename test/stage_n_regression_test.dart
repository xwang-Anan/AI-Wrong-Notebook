import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/actionable_stats_service.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/data/services/review_queue_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_archive_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/home_screen.dart';

final DateTime _now = DateTime(2026, 12, 21, 12);

QuestionRecordsCompanion _question(
  String id, {
  String? text,
  String masteryLevel = 'new',
  String subjectId = 'math',
  String? stage,
  String? normalizedHash,
  String? imagePath,
  DateTime? createdAt,
  DateTime? updatedAt,
}) =>
    QuestionRecordsCompanion.insert(
      id: id,
      subject: Subject.math.name,
      originalText: text ?? '题目 $id',
      correctedText: text ?? '题目 $id',
      masteryLevel: masteryLevel,
      contentStatus: 'ready',
      createdAt: createdAt ?? _now.subtract(const Duration(days: 3)),
      updatedAt: updatedAt ?? _now.subtract(const Duration(days: 3)),
      subjectId: Value(subjectId),
      stage: Value(stage),
      normalizedHash: Value(normalizedHash),
      originalImagePath: Value(imagePath ?? '/tmp/$id.jpg'),
    );

KnowledgePointsCompanion _point(String id, {String name = '知识点'}) =>
    KnowledgePointsCompanion.insert(
      id: id,
      subjectId: 'math',
      name: name,
      grade: 8,
      semester: '上学期',
      source: const Value('seed'),
      isSeed: const Value(true),
      isActive: const Value(true),
    );

QuestionKnowledgePointsCompanion _link(
  String questionId,
  String pointId, {
  String role = 'primary',
  String source = 'manual',
  bool mistakeRelated = true,
}) =>
    QuestionKnowledgePointsCompanion.insert(
      questionId: questionId,
      knowledgePointId: pointId,
      role: Value(role),
      confidence: const Value(1.0),
      source: Value(source),
      mistakeRelated: Value(mistakeRelated),
      locked: const Value(true),
      createdAt: _now,
      updatedAt: _now,
    );

KnowledgeMasteryCompanion _mastery(
  String pointId,
  double score, {
  DateTime? masteredAt,
}) =>
    KnowledgeMasteryCompanion.insert(
      knowledgePointId: pointId,
      score: Value(score),
      evidenceCount: const Value(2),
      evaluatedAt: _now,
      masteredAt: Value(masteredAt),
    );

KnowledgePointSchedulesCompanion _schedule(String pointId, DateTime next) =>
    KnowledgePointSchedulesCompanion.insert(
      knowledgePointId: pointId,
      nextReviewAt: Value(next),
      updatedAt: _now,
    );

void main() {
  group('N1 今日复习队列', () {
    test('到期题优先，薄弱未到期题随后，已掌握未到期题不进队列', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-due'),
          _point('p-weak'),
          _point('p-future'),
          _point('p-mastered'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-due'),
          _question('q-weak'),
          _question('q-future', masteryLevel: 'mastered'),
          _question('q-mastered', masteryLevel: 'mastered'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-due', 'p-due'),
          _link('q-weak', 'p-weak'),
          _link('q-future', 'p-future'),
          _link('q-mastered', 'p-mastered'),
        ]);
        b.insertAll(db.knowledgeMastery, [
          _mastery('p-weak', 0.2),
          _mastery('p-future', 1.0),
          _mastery('p-mastered', 1.0),
          _mastery('p-due', 0.4),
        ]);
        b.insertAll(db.knowledgePointSchedules, [
          _schedule('p-due', _now.subtract(const Duration(days: 1))),
          _schedule('p-weak', _now.add(const Duration(days: 3))),
          _schedule('p-future', _now.add(const Duration(days: 3))),
          _schedule('p-mastered', _now.add(const Duration(days: 3))),
        ]);
      });
      final repo = DriftQuestionRepository(db);
      final active = await repo.listAll();
      final queue = await ReviewQueueService(db, clock: () => _now)
          .build(activeQuestions: active, now: _now);

      expect(queue.questions.map((q) => q.id).toList(),
          <String>['q-due', 'q-weak']);
      expect(queue.dueCount, 1);
      expect(queue.items.first.due, isTrue);
      expect(queue.items[1].due, isFalse);
      expect(queue.items[1].weakness, closeTo(0.8, 0.001));
    });

    test('空状态返回空队列', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final queue = await ReviewQueueService(db, clock: () => _now)
          .build(activeQuestions: const [], now: _now);
      expect(queue.isEmpty, isTrue);
      expect(queue.questions, isEmpty);
    });
  });

  group('N2 可行动统计', () {
    test('统计薄弱点、携带旧学段点、到期数与本月新掌握', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-active', name: '薄弱当前点'),
          _point('p-archived', name: '旧学段薄弱点'),
          _point('p-new-mastered', name: '本月新掌握点'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-active'),
          _question('q-archived', stage: 'primary'),
          _question(
            'q-mastered',
            masteryLevel: 'mastered',
            createdAt: _now.subtract(const Duration(days: 5)),
            updatedAt: _now.subtract(const Duration(days: 1)),
          ),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-active', 'p-active'),
          _link('q-archived', 'p-archived'),
        ]);
        b.insertAll(db.knowledgeMastery, [
          _mastery('p-active', 0.2),
          _mastery('p-archived', 0.1),
          _mastery(
            'p-new-mastered',
            1.0,
            masteredAt: _now.subtract(const Duration(days: 1)),
          ),
        ]);
        b.insertAll(db.knowledgePointSchedules, [
          _schedule('p-active', _now.subtract(const Duration(days: 1))),
        ]);
      });
      final repo = DriftQuestionRepository(db);
      final all = await repo.listAll();
      const archive = SchoolArchiveService();
      const term = SchoolTerm(
        schoolYear: '2025-2026',
        schoolYearStartYear: 2025,
        grade: 8,
        stage: SchoolStage.junior,
        semester: '上学期',
      );
      final active = archive.active(all, term: term);
      final archived = archive.archived(all, term: term);
      expect(active.map((q) => q.id), isNot(contains('q-archived')));
      expect(archived.map((q) => q.id), <String>['q-archived']);

      final stats = await ActionableStatsService(db, clock: () => _now).build(
        activeQuestions: active,
        archivedQuestions: archived,
        now: _now,
      );
      expect(stats.weakTop.map((w) => w.point.id).toSet(),
          <String>{'p-active', 'p-archived'});
      expect(
        stats.weakTop.firstWhere((w) => w.point.id == 'p-active').carried,
        isFalse,
      );
      expect(
        stats.weakTop.firstWhere((w) => w.point.id == 'p-archived').carried,
        isTrue,
      );
      expect(stats.dueUnreviewedCount, 1);
      expect(stats.monthlyNewlyMasteredCount, 1);
    });

    testWidgets('统计数字可点击进入对应处理页面', (tester) async {
      final repo = InMemoryQuestionRepository();
      final container = ProviderContainer(overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repo),
        currentSchoolTermProvider.overrideWithValue(null),
        actionableStatsProvider.overrideWith((_) async => const ActionableStats(
              weakTop: <WeakPointStat>[],
              recurred: <NotebookPointSummary>[],
              dueUnreviewedCount: 2,
              monthlyNewlyMasteredCount: 1,
              mistakeCategoryCounts: <String, int>{},
              inferredMistakeCategoryCounts: <String, int>{},
            )),
      ]);
      addTearDown(container.dispose);
      final router = GoRouter(routes: <RouteBase>[
        GoRoute(
            path: '/', builder: (_, __) => const Scaffold(body: HomeScreen())),
        GoRoute(
            path: '/notebook',
            builder: (_, __) => const Scaffold(body: Text('错题本目标页'))),
        GoRoute(
            path: '/review',
            builder: (_, __) => const Scaffold(body: Text('复习目标页'))),
      ]);
      addTearDown(router.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('home-stat-due')));
      await tester.tap(find.byKey(const Key('home-stat-due')));
      await tester.pumpAndSettle();
      expect(find.text('复习目标页'), findsOneWidget);

      router.go('/');
      await tester.pumpAndSettle();
      await tester
          .ensureVisible(find.byKey(const Key('home-stat-month-mastered')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('home-stat-month-mastered')));
      await tester.pumpAndSettle();
      expect(find.text('错题本目标页'), findsOneWidget);
      expect(
          container.read(selectedMasteryFilterProvider), MasteryLevel.mastered);
    });
  });

  group('N3 待处理收件箱', () {
    test('聚合材料不全与重复题，支持批量忽略且持久化', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.into(db.subjects).insert(SubjectsCompanion.insert(
            id: 'math',
            name: '数学',
          ));
      await db.batch((b) {
        b.insertAll(db.questionRecords, [
          _question('q-material', text: '', imagePath: ''),
          _question('q-image-only', text: '', imagePath: '/tmp/only.jpg'),
          _question('q-dup1', text: '重复题', normalizedHash: 'hash-1'),
          _question('q-dup2', text: '重复题', normalizedHash: 'hash-1'),
        ]);
      });
      final service = InboxService(
        db,
        links: KnowledgeLinkEditor(db, clock: () => _now),
        taxonomy: TaxonomyRepository(db),
        clock: () => _now,
      );

      final first = await service.list();
      expect(
        first
            .where((i) => i.kind == InboxKind.materialIncomplete)
            .map((i) => i.questionId)
            .toList(),
        <String>['q-material'],
      );
      final dup =
          first.singleWhere((i) => i.kind == InboxKind.duplicateQuestion);
      expect(dup.questionId, 'q-dup1');
      expect(dup.duplicateQuestionIds, <String>['q-dup2']);

      final handled = await service.batchDismiss(<InboxItem>[
        first.firstWhere((i) => i.kind == InboxKind.materialIncomplete),
        dup,
      ]);
      expect(handled, 2);
      final second = await service.list();
      expect(
          second.where((i) => i.kind == InboxKind.materialIncomplete), isEmpty);
      expect(
          second.where((i) => i.kind == InboxKind.duplicateQuestion), isEmpty);
      expect(second.any((i) => i.kind == InboxKind.subjectPending), isFalse);
    });
  });

  group('N4 学段归档与范围组卷', () {
    test('无学段快照不误归档，旧学段进入归档', () {
      const term = SchoolTerm(
        schoolYear: '2025-2026',
        schoolYearStartYear: 2025,
        grade: 8,
        stage: SchoolStage.junior,
        semester: '上学期',
      );
      const service = SchoolArchiveService();
      final noStage = QuestionRecord.draft(
        id: 'q-no-stage',
        imagePath: '/tmp/q.jpg',
        subject: Subject.math,
        recognizedText: '题目',
      );
      final primary = noStage.copyWith(stage: 'primary');
      final current = noStage.copyWith(stage: 'junior');
      expect(service.isArchived(noStage, term), isFalse);
      expect(service.isArchived(primary, term), isTrue);
      expect(service.isArchived(current, term), isFalse);
    });

    test('thisSemester 与 last30Days 圈定不同候选范围', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final now = DateTime.now();
      final start = (now.month >= 9 || now.month == 1)
          ? DateTime(now.year, 9, 1)
          : DateTime(now.year, 2, 1);
      final semesterStart =
          now.month == 1 ? DateTime(now.year - 1, 9, 1) : start;
      final mid = semesterStart.add(const Duration(days: 1));
      final hasMid = mid.isBefore(now.subtract(const Duration(days: 31)));
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-recent'),
          _point('p-mid'),
          _point('p-old'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-recent',
              createdAt: now.subtract(const Duration(days: 5))),
          if (hasMid) _question('q-mid', createdAt: mid),
          _question('q-old',
              createdAt: now.subtract(const Duration(days: 200))),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-recent', 'p-recent'),
          if (hasMid) _link('q-mid', 'p-mid'),
          _link('q-old', 'p-old'),
        ]);
        b.insertAll(db.knowledgeMastery, [
          _mastery('p-recent', 0.4),
          if (hasMid) _mastery('p-mid', 0.4),
          _mastery('p-old', 0.2),
        ]);
      });
      final service = PaperCandidateService(db);
      PaperBlueprint blueprint(String scopeMode) => PaperBlueprint(
            title: '范围卷',
            subjectId: 'math',
            totalQuestions: 10,
            totalScore: 100,
            scopeMode: scopeMode,
          );

      final last30 = await service.loadCandidates(blueprint('last30Days'));
      expect(last30.map((c) => c.questionId).toList(), <String>['q-recent']);

      final semester = await service.loadCandidates(blueprint('thisSemester'));
      final ids = semester.map((c) => c.questionId).toList();
      expect(ids, contains('q-recent'));
      if (hasMid) expect(ids, contains('q-mid'));
      expect(ids, isNot(contains('q-old')));
    });

    test('归档开关只影响错题本，不把旧学段混入复习队列', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.questionRecords, [
          _question('q-current', stage: 'junior'),
          _question('q-archived', stage: 'primary'),
        ]);
      });
      const term = SchoolTerm(
        schoolYear: '2025-2026',
        schoolYearStartYear: 2025,
        grade: 8,
        stage: SchoolStage.junior,
        semester: '上学期',
      );
      final container = ProviderContainer(overrides: [
        appDatabaseProvider.overrideWithValue(db),
        questionRepositoryProvider
            .overrideWithValue(DriftQuestionRepository(db)),
        currentSchoolTermProvider.overrideWithValue(term),
      ]);
      addTearDown(container.dispose);

      final active = await container.read(activeQuestionListProvider.future);
      expect(active.map((q) => q.id).toList(), <String>['q-current']);

      container.read(showArchivedQuestionsProvider.notifier).state = true;
      final activeAfterToggle =
          await container.read(activeQuestionListProvider.future);
      expect(
          activeAfterToggle.map((q) => q.id).toList(), <String>['q-current']);
      final all = await container.read(questionListProvider.future);
      expect(all.map((q) => q.id).toSet(), <String>{'q-current', 'q-archived'});
      final queue = await container.read(reviewQueueProvider.future);
      expect(queue.questions.map((q) => q.id).toList(),
          isNot(contains('q-archived')));
    });
  });
}
