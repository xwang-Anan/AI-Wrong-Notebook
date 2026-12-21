import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/notebook_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';

DateTime _now = DateTime.utc(2026, 12, 21, 12);

QuestionRecordsCompanion _question(
  String id, {
  Subject subject = Subject.math,
  String subjectId = 'math',
  String text = '题目',
  List<String> aiTags = const <String>[],
  List<String> aiKnowledgePoints = const <String>[],
  List<String> customTags = const <String>[],
}) =>
    QuestionRecordsCompanion.insert(
      id: id,
      subject: subject.name,
      originalText: text,
      correctedText: text,
      masteryLevel: 'new',
      contentStatus: 'ready',
      createdAt: _now.subtract(const Duration(days: 3)),
      updatedAt: _now.subtract(const Duration(days: 3)),
      subjectId: Value(subjectId),
      grade: const Value(3),
      semester: const Value('上学期'),
      aiTags: Value(jsonEncode(aiTags)),
      aiKnowledgePoints: Value(jsonEncode(aiKnowledgePoints)),
      customTags: Value(customTags.join(',')),
    );

KnowledgePointsCompanion _point(
  String id, {
  String subjectId = 'math',
  required String name,
  String domain = '数与代数',
  String description = '',
  String source = 'seed',
  bool isSeed = true,
  String type = '',
  String masteryCriteriaJson = '[]',
}) =>
    KnowledgePointsCompanion.insert(
      id: id,
      subjectId: subjectId,
      name: name,
      grade: 3,
      semester: '上学期',
      domain: Value(domain),
      description: Value(description),
      masteryCriteriaJson: Value(masteryCriteriaJson),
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
  DateTime? at,
}) async {
  await mastery.recordAttempt(
    questionId: questionId,
    isCorrect: correct,
    context: 'practice',
    knowledgePoints: <AttemptKnowledgeLink>[
      AttemptKnowledgeLink(knowledgePointId: pointId),
    ],
    createdAt: at,
  );
}

void _useDesktopSurface(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 900);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  group('L1 单题知识点归属三态', () {
    test('已关联显示具体点元数据，仅兜底与未关联分别给出原因', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point(
            'p-seed',
            name: '分数加法',
            description: '同分母分数相加，分母不变，分子相加。',
            masteryCriteriaJson: jsonEncode(<String>['能正确计算', '能说明算理']),
          ),
          _point(
            'p-fallback',
            name: '通用数学',
            source: 'fallback',
            isSeed: false,
            type: 'fallback',
          ),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-linked'),
          _question('q-fallback'),
          _question('q-unlinked', aiKnowledgePoints: <String>['旧文本知识点']),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-linked', 'p-seed'),
          _link('q-fallback', 'p-fallback'),
        ]);
      });
      final repo = DriftQuestionRepository(db);
      final service = NotebookKnowledgeService(db);

      final linked = await service.loadQuestionAttribution(
        question: (await repo.getById('q-linked'))!,
        now: _now,
      );
      expect(linked.state, QuestionKnowledgeState.linked);
      expect(linked.points, hasLength(1));
      final point = linked.points.single;
      expect(point.id, 'p-seed');
      expect(point.name, '分数加法');
      expect(point.sourceLabel, '种子');
      expect(point.isFallback, isFalse);
      expect(point.grade, 3);
      expect(point.semester, '上学期');
      expect(point.domain, '数与代数');
      expect(point.description, contains('分母不变'));
      expect(point.masteryCriteria, ['能正确计算', '能说明算理']);

      final fallback = await service.loadQuestionAttribution(
        question: (await repo.getById('q-fallback'))!,
        now: _now,
      );
      expect(fallback.state, QuestionKnowledgeState.fallback);
      expect(fallback.points.single.isFallback, isTrue);
      expect(fallback.points.single.sourceLabel, '兜底');
      expect(fallback.reason, contains('仅关联兜底'));

      final unlinked = await service.loadQuestionAttribution(
        question: (await repo.getById('q-unlinked'))!,
        now: _now,
      );
      expect(unlinked.state, QuestionKnowledgeState.unlinked);
      expect(unlinked.points, isEmpty);
      expect(unlinked.reason, contains('尚未写入关联表'));
    });
  });

  group('L2/L3/L5 错题本卡片、左栏与复发', () {
    testWidgets('卡片只显示关联知识点并保留自定义标签，左栏分组折叠与点选联动',
        (tester) async {
      _useDesktopSurface(tester);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-fraction', name: '分数加法'),
          _point(
            'p-triangle',
            name: '三角形面积',
            domain: '图形与几何',
            source: 'custom',
            isSeed: false,
          ),
        ]);
        b.insertAll(db.questionRecords, [
          _question(
            'q1',
            text: '甲题：分数加法',
            aiTags: <String>['旧AI标签'],
            aiKnowledgePoints: <String>['旧文本知识点'],
            customTags: <String>['课堂'],
          ),
          _question('q2', text: '乙题：三角形面积'),
          _question('q3', text: '丙题待整理'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q1', 'p-fraction'),
          _link('q2', 'p-triangle'),
        ]);
      });
      // 已掌握后再次答错：自动回到未掌握并标记复发。
      await _attempt(
        mastery,
        questionId: 'q1',
        pointId: 'p-fraction',
        correct: true,
        at: _now.subtract(const Duration(days: 2)),
      );
      await _attempt(
        mastery,
        questionId: 'q1',
        pointId: 'p-fraction',
        correct: false,
        at: _now.subtract(const Duration(hours: 1)),
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider.overrideWithValue(
              DriftQuestionRepository(db),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: NotebookScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 卡片显示关联知识点，不再显示 aiTags / aiKnowledgePoints 旧文本。
      expect(
        find.byKey(const ValueKey<String>('question-card-point-q1-p-fraction')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('question-card-point-q2-p-triangle')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('question-card-pending-q3')),
        findsOneWidget,
      );
      expect(find.text('旧AI标签'), findsNothing);
      expect(find.text('旧文本知识点'), findsNothing);
      expect(find.text('课堂'), findsOneWidget);

      // 左栏按领域分组，默认折叠；待整理桶独立显示。
      expect(
        find.byKey(const ValueKey<String>('notebook-domain-math-数与代数')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('notebook-domain-math-图形与几何')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('notebook-point-pending')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('notebook-point-p-fraction')),
        findsNothing,
      );

      await tester.tap(
        find.byKey(const ValueKey<String>('notebook-domain-math-数与代数')),
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey<String>('notebook-point-p-fraction')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey<String>('notebook-point-recurred-p-fraction')),
        findsOneWidget,
      );
      expect(find.text('复发'), findsOneWidget);

      // 点击卡片知识点：清空旧筛选并联动左栏选中、组自动展开。
      await tester.tap(
        find.byKey(const ValueKey<String>('question-card-point-q2-p-triangle')),
      );
      await tester.pumpAndSettle();
      expect(find.text('乙题：三角形面积'), findsOneWidget);
      expect(find.text('甲题：分数加法'), findsNothing);
      expect(
        find.byKey(const ValueKey<String>('notebook-point-p-triangle')),
        findsOneWidget,
      );

      // 再点击左栏知识点，只保留该知识点的题目。
      await tester.tap(
        find.byKey(const ValueKey<String>('notebook-point-p-fraction')),
      );
      await tester.pumpAndSettle();
      expect(find.text('甲题：分数加法'), findsOneWidget);
      expect(find.text('乙题：三角形面积'), findsNothing);
    });

    test('优先级排序把复发点所在领域排到前面，章节排序不被复发打乱', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-number', name: '分数加法'),
          _point('p-shape', name: '三角形面积', domain: '图形与几何'),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-number'),
          _question('q-shape'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-number', 'p-number'),
          _link('q-shape', 'p-shape'),
        ]);
      });
      await _attempt(
        mastery,
        questionId: 'q-number',
        pointId: 'p-number',
        correct: false,
        at: _now.subtract(const Duration(days: 2)),
      );
      await _attempt(
        mastery,
        questionId: 'q-shape',
        pointId: 'p-shape',
        correct: false,
        at: _now.subtract(const Duration(hours: 1)),
      );
      final index = await NotebookKnowledgeService(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      final priority = index.domainGroupsFor(
        NotebookPointFilter.unmastered,
        sort: NotebookPointSort.priority,
      );
      expect(priority.first.domain, '图形与几何');
      final chapter = index.domainGroupsFor(
        NotebookPointFilter.unmastered,
        sort: NotebookPointSort.chapter,
      );
      expect(chapter.map((g) => g.domain).toList(), ['图形与几何', '数与代数']);
    });

    test('L4 语数英三科各自按领域两级分组并汇总题目/未掌握数，全掌握组沉底', () async {
      final db = AppDatabase.memory();
      addTearDown(db.close);
      final mastery = MasteryService(db, clock: () => _now);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point('p-math-number', name: '分数加法', domain: '数与代数'),
          _point('p-math-shape', name: '图形面积', domain: '图形与几何'),
          _point(
            'p-chinese-poem',
            name: '古诗默写',
            domain: '古诗文',
            subjectId: 'chinese',
          ),
          _point(
            'p-english-tense',
            name: '时态',
            domain: '语法',
            subjectId: 'english',
          ),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-math-1'),
          _question('q-math-2'),
          _question('q-math-3'),
          _question('q-chinese', subject: Subject.chinese, subjectId: 'chinese'),
          _question('q-english', subject: Subject.english, subjectId: 'english'),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-math-1', 'p-math-number'),
          _link('q-math-2', 'p-math-number'),
          _link('q-math-3', 'p-math-shape'),
          _link('q-chinese', 'p-chinese-poem'),
          _link('q-english', 'p-english-tense'),
        ]);
      });
      // 数学「图形面积」已掌握，其余知识点未掌握。
      await _attempt(
        mastery,
        questionId: 'q-math-3',
        pointId: 'p-math-shape',
        correct: true,
        at: _now.subtract(const Duration(hours: 2)),
      );

      final index = await NotebookKnowledgeService(db).load(
        questions: await DriftQuestionRepository(db).listAll(),
        now: _now,
      );
      expect(index.subjects, containsAll(<Subject>[
        Subject.chinese,
        Subject.math,
        Subject.english,
      ]));

      final groups = index.domainGroupsFor(
        NotebookPointFilter.all,
        sort: NotebookPointSort.priority,
      );
      NotebookDomainGroup groupOf(Subject subject, String domain) =>
          groups.firstWhere(
            (g) =>
                !g.isPendingGroup &&
                g.points.first.subject == subject &&
                g.domain == domain,
          );

      final mathNumber = groupOf(Subject.math, '数与代数');
      expect(mathNumber.totalQuestionCount, 2);
      expect(mathNumber.unmasteredCount, 1);
      expect(mathNumber.allMastered, isFalse);

      final mathShape = groupOf(Subject.math, '图形与几何');
      expect(mathShape.totalQuestionCount, 1);
      expect(mathShape.unmasteredCount, 0);
      expect(mathShape.allMastered, isTrue);

      final chinese = groupOf(Subject.chinese, '古诗文');
      expect(chinese.totalQuestionCount, 1);
      expect(chinese.unmasteredCount, 1);

      final english = groupOf(Subject.english, '语法');
      expect(english.totalQuestionCount, 1);
      expect(english.unmasteredCount, 1);

      // L5：未掌握组在前，全掌握组沉底。
      expect(groups.last.domain, '图形与几何');
    });
  });

  group('L1 详情页所属知识点区块', () {
    testWidgets('显示来源、掌握状态与折叠元数据', (tester) async {
      _useDesktopSurface(tester);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point(
            'p-detail',
            name: '分数加法',
            description: '同分母分数相加。',
            masteryCriteriaJson: jsonEncode(<String>['能正确计算']),
          ),
        ]);
        b.insert(db.questionRecords, _question('q-detail'));
        b.insert(
          db.questionKnowledgePoints,
          _link('q-detail', 'p-detail'),
        );
      });
      final question = (await DriftQuestionRepository(db).getById('q-detail'))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider.overrideWithValue(
              DriftQuestionRepository(db),
            ),
            currentQuestionProvider.overrideWith((ref) => question),
          ],
          child: const MaterialApp(
            home: QuestionDetailScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 详情页是懒加载列表，先滚动到所属知识点区块再断言。
      final rightScrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('question-knowledge-section')),
        300,
        scrollable: rightScrollable,
      );
      expect(find.byKey(const Key('question-knowledge-section')), findsOneWidget);
      expect(
        find.byKey(const ValueKey<String>('question-knowledge-point-p-detail')),
        findsOneWidget,
      );
      expect(find.text('分数加法'), findsOneWidget);
      expect(find.text('来源：种子'), findsOneWidget);

      await tester.ensureVisible(
        find.byKey(const ValueKey<String>('question-knowledge-meta-p-detail')),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('question-knowledge-meta-p-detail')),
      );
      await tester.pumpAndSettle();
      expect(find.text('掌握标准：'), findsOneWidget);
      expect(find.text('能正确计算'), findsOneWidget);
      expect(find.text('同分母分数相加。'), findsOneWidget);
    });

    testWidgets('未关联状态显示待整理原因', (tester) async {
      _useDesktopSurface(tester);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point(
            'p-fallback',
            name: '通用数学',
            source: 'fallback',
            isSeed: false,
            type: 'fallback',
          ),
        ]);
        b.insertAll(db.questionRecords, [
          _question('q-unlinked'),
          _question('q-fallback'),
        ]);
        b.insert(db.questionKnowledgePoints, _link('q-fallback', 'p-fallback'));
      });
      final repo = DriftQuestionRepository(db);
      final unlinked = (await repo.getById('q-unlinked'))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider.overrideWithValue(repo),
            currentQuestionProvider.overrideWith((ref) => unlinked),
          ],
          child: const MaterialApp(
            home: QuestionDetailScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final scrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const Key('question-knowledge-unlinked')),
        300,
        scrollable: scrollable,
      );
      expect(find.byKey(const Key('question-knowledge-unlinked')),
          findsOneWidget);
      expect(find.textContaining('待整理：'), findsOneWidget);
    });

    testWidgets('仅兜底状态显示兜底来源与待补分类', (tester) async {
      _useDesktopSurface(tester);
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point(
            'p-fallback',
            name: '通用数学',
            source: 'fallback',
            isSeed: false,
            type: 'fallback',
          ),
        ]);
        b.insert(db.questionRecords, _question('q-fallback'));
        b.insert(db.questionKnowledgePoints, _link('q-fallback', 'p-fallback'));
      });
      final repo = DriftQuestionRepository(db);
      final fallback = (await repo.getById('q-fallback'))!;
      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider.overrideWithValue(repo),
            currentQuestionProvider.overrideWith((ref) => fallback),
          ],
          child: const MaterialApp(
            home: QuestionDetailScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final fallbackScrollable = find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey<String>('question-knowledge-point-p-fallback')),
        300,
        scrollable: fallbackScrollable,
      );
      expect(
        find.byKey(const ValueKey<String>('question-knowledge-point-p-fallback')),
        findsOneWidget,
      );
      expect(find.text('来源：兜底'), findsOneWidget);
      expect(find.text('兜底 · 待补分类'), findsOneWidget);
    });
  });

  group('L6 BOOX Tab10C Pro 横竖屏布局', () {
    testWidgets('长知识点名与长题干在 2480×1860 物理尺寸下不溢出，左栏单行截断',
        (tester) async {
      final longPointName =
          List<String>.filled(12, '分数加法与通分约分综合应用').join();
      const longDomain = '数与代数领域中关于分数运算与数量关系的综合应用';
      final db = AppDatabase.memory();
      addTearDown(db.close);
      await db.batch((b) {
        b.insertAll(db.knowledgePoints, [
          _point(
            'p-long',
            name: longPointName,
            domain: longDomain,
          ),
        ]);
        b.insertAll(db.questionRecords, [
          _question(
            'q-long',
            text: List<String>.filled(30, '已知甲数是乙数的三分之二，求两数关系。').join(),
          ),
        ]);
        b.insertAll(db.questionKnowledgePoints, [
          _link('q-long', 'p-long'),
        ]);
      });

      // 2480×1860、DPR 2.0 对应 BOOX Tab10C Pro 的横屏/竖屏逻辑尺寸。
      tester.view.devicePixelRatio = 2.0;
      tester.view.physicalSize = const Size(2480, 1860);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ProviderScope(
          overrides: <Override>[
            appDatabaseProvider.overrideWithValue(db),
            questionRepositoryProvider.overrideWithValue(
              DriftQuestionRepository(db),
            ),
          ],
          child: const MaterialApp(
            home: Scaffold(body: NotebookScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final groupKey = ValueKey<String>(
        'notebook-domain-math-$longDomain',
      );
      expect(find.byKey(groupKey), findsOneWidget);

      // 展开领域组后，超长知识点名必须单行省略而不是把左栏撑破。
      await tester.tap(find.byKey(groupKey));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('notebook-point-p-long')),
          findsOneWidget);
      expect(tester.takeException(), isNull);

      // 竖屏 BOOX 尺寸：切到 1860×2480。
      tester.view.physicalSize = const Size(1860, 2480);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(groupKey), findsOneWidget);
    });
  });
}
