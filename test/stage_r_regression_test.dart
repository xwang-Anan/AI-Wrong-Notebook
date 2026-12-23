import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/actionable_stats_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_candidate_service.dart';
import 'package:smart_wrong_notebook/src/data/services/review_queue_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/analysis_field_codec.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_archive_service.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/home_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/notebook_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_screen.dart';

final DateTime _now = DateTime(2026, 12, 21, 12);

QuestionRecordsCompanion _question(
  String id, {
  String text = '题目',
  String masteryLevel = 'new',
  String? stage = 'junior',
  DateTime? createdAt,
  String? subjectId = 'math',
}) =>
    QuestionRecordsCompanion.insert(
      id: id,
      subject: Subject.math.name,
      originalText: text,
      correctedText: text,
      masteryLevel: masteryLevel,
      contentStatus: 'ready',
      createdAt: createdAt ?? _now.subtract(const Duration(days: 2)),
      updatedAt: createdAt ?? _now.subtract(const Duration(days: 2)),
      subjectId: Value(subjectId),
      stage: Value(stage),
      originalImagePath: Value('/tmp/$id.jpg'),
    );

KnowledgePointsCompanion _point(
  String id, {
  String name = '知识点',
  String subjectId = 'math',
  bool isActive = true,
  String source = 'seed',
  String type = 'conceptual',
  bool isSeed = true,
  String domain = '数与代数',
}) =>
    KnowledgePointsCompanion.insert(
      id: id,
      subjectId: subjectId,
      name: name,
      grade: 3,
      semester: '上学期',
      source: Value(source),
      isSeed: Value(isSeed),
      isActive: Value(isActive),
      type: Value(type),
      domain: Value(domain),
    );

QuestionKnowledgePointsCompanion _link(
  String questionId,
  String pointId, {
  String role = 'primary',
}) =>
    QuestionKnowledgePointsCompanion.insert(
      questionId: questionId,
      knowledgePointId: pointId,
      role: Value(role),
      confidence: const Value(1.0),
      source: const Value('manual'),
      mistakeRelated: const Value(true),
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

SchoolTerm _term() => const SchoolTerm(
      schoolYear: '2025-2026',
      schoolYearStartYear: 2025,
      grade: 8,
      stage: SchoolStage.junior,
      semester: '上学期',
    );

void main() {
  group('R1 复发与重开', () {
    test('从未掌握不标复发；掌握后答错才复发；掌握后新题重开回到未掌握', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-never', name: '从未掌握'),
          _point('p-recur', name: '掌握后再错'),
          _point('p-reopen', name: '掌握后重开'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-never'),
          _question('q-recur'),
          _question('q-reopen-old'),
          _question('q-reopen-new'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-never', 'p-never'),
          _link('q-recur', 'p-recur'),
          _link('q-reopen-old', 'p-reopen'),
        ]);
      });
      final mastery = MasteryService(db, clock: () => _now);
      await mastery.recordAttempt(
        questionId: 'q-never',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-never'),
        ],
        isCorrect: false,
        scoreRate: 0,
        createdAt: _now.subtract(const Duration(hours: 1)),
      );
      await mastery.recordAttempt(
        questionId: 'q-recur',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-recur'),
        ],
        isCorrect: true,
        scoreRate: 1,
        createdAt: _now.subtract(const Duration(hours: 2)),
      );
      await mastery.recordAttempt(
        questionId: 'q-recur',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-recur'),
        ],
        isCorrect: false,
        scoreRate: 0,
        createdAt: _now.subtract(const Duration(hours: 1)),
      );
      await mastery.recordAttempt(
        questionId: 'q-reopen-old',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-reopen'),
        ],
        isCorrect: true,
        scoreRate: 1,
        createdAt: _now.subtract(const Duration(hours: 2)),
      );
      expect((await mastery.masteryFor('p-reopen'))!.band.name, 'mastered');

      await KnowledgeLinkEditor(db, clock: () => _now).setManualLinks(
        questionId: 'q-reopen-new',
        primaryId: 'p-reopen',
      );
      final index = await NotebookKnowledgeService(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      final never = index.point('p-never')!;
      expect(never.mastered, isFalse);
      expect(never.recurred, isFalse);
      final recur = index.point('p-recur')!;
      expect(recur.mastered, isFalse);
      expect(recur.recurred, isTrue);
      final reopen = index.point('p-reopen')!;
      expect(reopen.mastered, isFalse);
      expect(reopen.reopened, isTrue);
      expect(reopen.recurred, isFalse);
      expect(reopen.masteryScore!, lessThan(0.60));
      expect(reopen.cause, contains('同主题新错题待重练'));

      final unmasteredIds = index
          .pointsFor(NotebookPointFilter.unmastered)
          .map((p) => p.id)
          .toList();
      expect(unmasteredIds,
          containsAll(<String>['p-never', 'p-recur', 'p-reopen']));
      expect(index.point('p-reopen')!.reopened, isTrue);
    });
  });

  group('R3 待整理原因与归属', () {
    test('待整理显示真实持久化原因，详情归属包含跨科已关联点', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-math', name: '分数加法'),
          _point('p-chinese', name: '古诗默写', subjectId: 'chinese'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-cross', text: '跨科题'),
          _question(
            'q-pending',
            text: '待整理题',
            createdAt: _now.subtract(const Duration(minutes: 1)),
          ),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-cross', 'p-math'),
          _link('q-cross', 'p-chinese', role: 'secondary'),
        ]);
      });
      await db.into(db.settingsEntries).insert(
            SettingsEntriesCompanion.insert(
              key: 'pending_classification_q-pending',
              value: jsonEncode(<String, Object?>{
                'reasons': <String>['科目识别失败', '无可用知识点'],
              }),
              updatedAt: _now,
            ),
          );
      final repo = DriftQuestionRepository(db);
      final service = NotebookKnowledgeService(db);
      final question = (await repo.getById('q-cross'))!;
      final attribution = await service.loadQuestionAttribution(
        question: question,
        now: _now,
      );
      expect(attribution.state, QuestionKnowledgeState.linked);
      expect(attribution.points.map((p) => p.id).toSet(),
          <String>{'p-math', 'p-chinese'});

      final index = await service.load(
        questions: await repo.listAll(),
        now: _now,
      );
      final pending = index.subjects
          .map((s) => index.groups.firstWhere((g) => g.subject == s).pending)
          .firstWhere((p) => p.isPending && p.questionCount > 0);
      expect(pending.cause, contains('科目识别失败'));
      expect(pending.cause, contains('无可用知识点'));
      final domainGroups = index.domainGroupsFor(
        NotebookPointFilter.all,
        subject: Subject.math,
      );
      expect(domainGroups, isNotEmpty);
      expect(domainGroups.last.isPendingGroup, isTrue);
    });

    testWidgets('编辑器不显示隐藏/兜底点，跨科已关联点可见且保存不丢失', (tester) async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-math', name: '分数加法'),
          _point('p-chinese', name: '古诗默写', subjectId: 'chinese'),
          _point('p-hidden', name: '隐藏点', isActive: false),
          _point(
            'p-fallback',
            name: '通用数学',
            type: 'fallback',
            source: 'fallback',
            isSeed: false,
          ),
        ]);
        b.insertAll(db.questionRecords, [_question('q-edit', text: '编辑题')]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-edit', 'p-math'),
          _link('q-edit', 'p-chinese', role: 'secondary'),
        ]);
      });
      final repo = DriftQuestionRepository(db);
      final question = (await repo.getById('q-edit'))!;
      final container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(db),
          questionRepositoryProvider.overrideWithValue(repo),
        ],
      );
      addTearDown(container.dispose);
      container.read(currentQuestionProvider.notifier).state = question;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: QuestionDetailScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final editButton =
          find.byKey(const Key('question-knowledge-edit-button'));
      await tester.ensureVisible(editButton);
      await tester.pumpAndSettle();
      await tester.tap(editButton);
      await tester.pumpAndSettle();

      expect(find.text('分数加法'), findsWidgets);
      expect(find.text('古诗默写'), findsWidgets);
      expect(find.text('隐藏点'), findsNothing);
      expect(find.text('通用数学'), findsNothing);

      await tester.tap(find.text('保存并锁定'));
      await tester.pumpAndSettle();
      final links = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.questionId.equals('q-edit')))
          .get();
      expect(links.map((e) => e.knowledgePointId).toSet(),
          <String>{'p-math', 'p-chinese'});
    });

    testWidgets('左栏点选知识点清空旧筛选并同步搜索框文本', (tester) async {
      tester.view.physicalSize = const Size(1400, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-a', name: '分数加法'),
          _point('p-b', name: '三角形面积'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-a', text: '甲题：分数加法'),
          _question('q-b', text: '乙题：三角形面积'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-a', 'p-a'),
          _link('q-b', 'p-b'),
        ]);
      });
      final container = ProviderContainer(
        overrides: <Override>[
          appDatabaseProvider.overrideWithValue(db),
          questionRepositoryProvider
              .overrideWithValue(DriftQuestionRepository(db)),
        ],
      );
      addTearDown(container.dispose);
      container.read(searchQueryProvider.notifier).state = '旧搜索词';
      container.read(selectedMasteryFilterProvider.notifier).state =
          MasteryLevel.mastered;
      container.read(selectedCreatedTodayFilterProvider.notifier).state = true;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: NotebookScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final domainKey =
          find.byKey(const ValueKey<String>('notebook-domain-math-数与代数'));
      if (find
          .byKey(const ValueKey<String>('notebook-point-p-a'))
          .evaluate()
          .isEmpty) {
        await tester.tap(domainKey.first);
        await tester.pumpAndSettle();
      }
      await tester.tap(
        find.byKey(const ValueKey<String>('notebook-point-p-a')),
      );
      await tester.pumpAndSettle();
      expect(container.read(searchQueryProvider), '');
      expect(container.read(selectedMasteryFilterProvider), isNull);
      expect(container.read(selectedCreatedTodayFilterProvider), isFalse);
      expect(container.read(selectedNotebookPointProvider), 'p-a');
      final searchField = tester.widget<TextField>(
        find.byType(TextField).first,
      );
      expect(searchField.controller!.text, '');
    });
  });

  group('R4 统计口径', () {
    test('真实薄弱总数不被截断，本月新掌握按 masteredAt 且编辑不刷新', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final points = <String>['p-w1', 'p-w2', 'p-w3', 'p-w4', 'p-w5', 'p-w6'];
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          for (var i = 1; i <= 6; i++) _point('p-w$i', name: '薄弱点$i'),
          _point('p-old-mastered', name: '上月已掌握'),
          _point('p-new-mastered', name: '本月新掌握'),
        ]);
        b.insertAll(db.questionRecords, [
          for (var i = 1; i <= 6; i++) _question('q-w$i'),
          _question(
            'q-old-mastered',
            masteryLevel: 'mastered',
            createdAt: _now.subtract(const Duration(days: 40)),
          ),
          _question(
            'q-new-mastered',
            masteryLevel: 'mastered',
            createdAt: _now.subtract(const Duration(days: 1)),
          ),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          for (var i = 1; i <= 6; i++) _link('q-w$i', points[i - 1]),
          _link('q-old-mastered', 'p-old-mastered'),
          _link('q-new-mastered', 'p-new-mastered'),
        ]);
        b.insertAll(db.knowledgeMastery, [
          for (var i = 1; i <= 6; i++) _mastery('p-w$i', 0.2, masteredAt: null),
        ]);
      });
      final mastery = MasteryService(db, clock: () => _now);
      await mastery.recordAttempt(
        questionId: 'q-old-mastered',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-old-mastered'),
        ],
        isCorrect: true,
        scoreRate: 1,
        createdAt: _now.subtract(const Duration(days: 40)),
      );
      await mastery.recordAttempt(
        questionId: 'q-new-mastered',
        knowledgePoints: const <AttemptKnowledgeLink>[
          AttemptKnowledgeLink(knowledgePointId: 'p-new-mastered'),
        ],
        isCorrect: true,
        scoreRate: 1,
        createdAt: _now.subtract(const Duration(days: 1)),
      );
      await (db.update(db.knowledgeMastery)
            ..where((t) => t.knowledgePointId.equals('p-old-mastered')))
          .write(
        KnowledgeMasteryCompanion(
          masteredAt: Value(DateTime(2026, 10, 15)),
        ),
      );
      await (db.update(db.knowledgeMastery)
            ..where((t) => t.knowledgePointId.equals('p-new-mastered')))
          .write(
        KnowledgeMasteryCompanion(
          masteredAt: Value(_now.subtract(const Duration(days: 1))),
        ),
      );
      final repo = DriftQuestionRepository(db);
      final stats = await ActionableStatsService(db, clock: () => _now).build(
        activeQuestions: await repo.listAll(),
        now: _now,
      );
      expect(stats.weakPointTotal, 6);
      expect(stats.weakTop, hasLength(5));
      expect(stats.monthlyNewlyMasteredCount, 1);

      final old = (await repo.getById('q-old-mastered'))!;
      await repo.update(old.copyWith(normalizedQuestionText: '编辑后的题干'));
      final afterEdit =
          await ActionableStatsService(db, clock: () => _now).build(
        activeQuestions: await repo.listAll(),
        now: _now,
      );
      expect(afterEdit.monthlyNewlyMasteredCount, 1);
    });
  });

  group('R2 四处界面知识点口径一致', () {
    testWidgets('首页卡片显示关联知识点名，不显示橙色 aiTags', (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [_point('p-home', name: '分数加法')]);
        b.insertAll(db.questionRecords, [
          _question(
            'q-home',
            text: '首页测试题',
            masteryLevel: 'mastered',
          ).copyWith(aiTags: Value(encodeStoredStringList(const ['旧AI标签']))),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-home', 'p-home'),
        ]);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider
                .overrideWithValue(DriftQuestionRepository(db)),
          ],
          child: const MaterialApp(
            home: Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final key = const ValueKey<String>('home-knowledge-q-home-分数加法');
      await tester.scrollUntilVisible(
        find.byKey(key),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(key), findsOneWidget);
      expect(find.text('旧AI标签'), findsNothing);
      expect(find.text('分数加法'), findsWidgets);
    });

    testWidgets('复习卡片显示关联知识点名，不显示橙色 aiTags', (tester) async {
      tester.view.physicalSize = const Size(1400, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [_point('p-review', name: '分数加法')]);
        b.insertAll(db.questionRecords, [
          _question('q-review', text: '复习测试题')
              .copyWith(aiTags: Value(encodeStoredStringList(const ['旧AI标签']))),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-review', 'p-review'),
        ]);
      });
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider
                .overrideWithValue(DriftQuestionRepository(db)),
          ],
          child: const MaterialApp(home: ReviewScreen()),
        ),
      );
      await tester.pumpAndSettle();
      final key = const ValueKey<String>('review-knowledge-q-review-分数加法');
      await tester.scrollUntilVisible(
        find.byKey(key),
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(find.byKey(key), findsOneWidget);
      expect(find.text('旧AI标签'), findsNothing);
      expect(find.text('分数加法'), findsWidgets);
    });
  });

  group('R5 学段归档与组卷口径', () {
    test('未来学段不归档；过去学段归档；无 mastery 旧薄弱点被本学期范围携带', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final term = _term();
      expect(
        const SchoolArchiveService().isStageArchived('primary', term),
        isTrue,
      );
      expect(
        const SchoolArchiveService().isStageArchived('senior', term),
        isFalse,
      );
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-carry', name: '旧学段薄弱无掌握行'),
          _point('p-future', name: '未来学段点'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-archived', stage: 'primary'),
          _question('q-active', stage: 'junior'),
          _question('q-future', stage: 'senior'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-archived', 'p-carry'),
          _link('q-active', 'p-carry'),
          _link('q-future', 'p-future'),
        ]);
        b.insertAll(db.knowledgeMastery, [
          _mastery('p-future', 0.4),
        ]);
      });
      final service = PaperCandidateService(db, currentTerm: () => term);
      PaperBlueprint blueprint(String scope) => PaperBlueprint(
            title: '范围卷',
            subjectId: 'math',
            totalQuestions: 10,
            totalScore: 100,
            scopeMode: scope,
          );

      final last30 = await service.loadCandidates(blueprint('last30Days'));
      final last30Ids =
          last30.map((c) => c.questionId ?? c.exerciseId).toList();
      expect(last30Ids, contains('q-future'));
      expect(last30Ids, isNot(contains('q-archived')));

      final semester = await service.loadCandidates(blueprint('thisSemester'));
      final semesterIds =
          semester.map((c) => c.questionId ?? c.exerciseId).toList();
      expect(semesterIds, contains('q-active'));
      expect(semesterIds, contains('q-future'));
      expect(semesterIds, isNot(contains('q-archived')));
    });
  });

  group('R6 静默失败与工程门', () {
    test('统计与复习队列 provider 失败显式抛出', () async {
      final container = ProviderContainer(
        overrides: <Override>[
          activeQuestionListProvider.overrideWith(
            (ref) => Future<List<QuestionRecord>>.error(
              StateError('boom'),
            ),
          ),
        ],
      );
      addTearDown(container.dispose);
      await expectLater(
        container.read(actionableStatsProvider.future),
        throwsA(isA<StateError>()),
      );
      await expectLater(
        container.read(reviewQueueProvider.future),
        throwsA(isA<StateError>()),
      );
    });

    test('CI 与 Release 流程包含 analyze 与 test 门禁', () {
      final ci = File('.github/workflows/ci.yml').readAsStringSync();
      expect(ci, contains('flutter analyze --no-fatal-infos'));
      expect(ci, contains('flutter test'));
      final release = File('.github/workflows/release.yml').readAsStringSync();
      expect(release, contains('flutter analyze --no-fatal-infos'));
      expect(release, contains('flutter test'));
    });

    testWidgets('首页统计加载失败时显示错误提示', (tester) async {
      final container = ProviderContainer(
        overrides: <Override>[
          activeQuestionListProvider.overrideWith((_) async => []),
          actionableStatsProvider.overrideWith(
            (_) => Future<ActionableStats>.error(StateError('统计故障')),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(
            home: Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('home-stats-error')), findsOneWidget);
      expect(find.textContaining('统计加载失败'), findsOneWidget);
      expect(find.byKey(const Key('home-inbox-button')), findsOneWidget);
      expect(find.text('待整理收件箱'), findsOneWidget);
    });

    testWidgets('复习队列加载失败时显示错误提示', (tester) async {
      final container = ProviderContainer(
        overrides: <Override>[
          questionRepositoryProvider
              .overrideWithValue(InMemoryQuestionRepository()),
          activeQuestionListProvider.overrideWith((_) async => []),
          reviewQueueProvider.overrideWith(
            (_) => Future<ReviewQueue>.error(StateError('队列故障')),
          ),
        ],
      );
      addTearDown(container.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: const MaterialApp(home: ReviewScreen()),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('review-queue-error')), findsOneWidget);
      expect(find.textContaining('复习队列加载失败'), findsOneWidget);
    });
  });
}
