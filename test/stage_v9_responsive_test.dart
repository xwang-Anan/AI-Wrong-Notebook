import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/app_root.dart';
import 'package:smart_wrong_notebook/src/app/layout/app_layout.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/actionable_stats_service.dart';
import 'package:smart_wrong_notebook/src/data/services/notebook_knowledge_service.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/features/home/presentation/home_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_attempt_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_preview_screen.dart';
import 'package:smart_wrong_notebook/src/features/review/presentation/review_screen.dart';

QuestionRecord _question(
  String id, {
  String text = '计算 1+4=？',
  MasteryLevel mastery = MasteryLevel.newQuestion,
  List<String> tags = const <String>[],
}) {
  return QuestionRecord.draft(
    id: id,
    imagePath: '',
    subject: Subject.math,
    recognizedText: text,
  ).copyWith(
    contentStatus: ContentStatus.ready,
    masteryLevel: mastery,
    printedQuestionText: text,
    customTags: tags,
    rootQuestionId: 'root-1',
    splitOrder: 2,
    analysisResult: const AnalysisResult(
      finalAnswer: '5',
      steps: <String>['1+4=5'],
      aiTags: <String>[],
      knowledgePoints: <String>[],
      mistakeReason: '计算失误',
      studyAdvice: '检查进位',
    ),
  );
}

void _useSize(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

GoRouter _shellRouter() {
  RouteBase tab(String path, String label) => GoRoute(
        path: path,
        builder: (_, __) => Scaffold(body: Center(child: Text('$label内容'))),
      );
  return GoRouter(
    initialLocation: '/',
    routes: <RouteBase>[
      StatefulShellRoute.indexedStack(
        builder: (_, __, StatefulNavigationShell shell) =>
            ScaffoldWithNavBar(navigationShell: shell),
        branches: <StatefulShellBranch>[
          StatefulShellBranch(routes: <RouteBase>[tab('/', '首页')]),
          StatefulShellBranch(routes: <RouteBase>[tab('/notebook', '错题本')]),
          StatefulShellBranch(routes: <RouteBase>[tab('/review', '复习')]),
          StatefulShellBranch(routes: <RouteBase>[tab('/settings', '设置')]),
        ],
      ),
    ],
  );
}

void main() {
  test('V9 AppLayout 断点与主流程模式', () {
    final phone = AppLayout.fromSize(const Size(360, 800));
    expect(phone.breakpoint, AppBreakpoint.compact);
    expect(phone.useNavigationRail, isFalse);
    expect(phone.contentMaxWidth, 760);

    final phoneWide = AppLayout.fromSize(const Size(430, 932));
    expect(phoneWide.breakpoint, AppBreakpoint.compact);
    expect(phoneWide.useNavigationRail, isFalse);

    final tablet = AppLayout.fromSize(const Size(840, 1264));
    expect(tablet.breakpoint, AppBreakpoint.expanded);
    expect(tablet.useNavigationRail, isTrue);
    expect(tablet.contentMaxWidth, 760);

    final landscape = AppLayout.fromSize(const Size(1024, 768));
    expect(landscape.contentMaxWidth, 900);
  });

  testWidgets('V9 360 手机竖屏显示底部导航', (tester) async {
    _useSize(tester, const Size(360, 800));
    final router = _shellRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
    expect(find.text('首页'), findsOneWidget);
  });

  testWidgets('V9 430 手机竖屏不溢出且仍为底部导航', (tester) async {
    _useSize(tester, const Size(430, 932));
    final router = _shellRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationBar), findsOneWidget);
  });

  testWidgets('V9 840 宽屏使用侧边导航，BOOX 不回退', (tester) async {
    _useSize(tester, const Size(1024, 768));
    final router = _shellRouter();
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('V9 360 详情页批次标签和长标签换行不溢出', (tester) async {
    _useSize(tester, const Size(360, 800));
    final repository = InMemoryQuestionRepository();
    final question = _question(
      'q-long',
      tags: <String>[
        '超长自定义标签一用于验证窄屏自动换行布局',
        '超长自定义标签二用于验证窄屏自动换行布局',
        '超长自定义标签三用于验证窄屏自动换行布局',
      ],
    );
    await repository.saveDraft(question);
    final container = ProviderContainer(overrides: <Override>[
      questionRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    container.read(currentQuestionProvider.notifier).state = question;

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: QuestionDetailScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('拍照批次 · 第 2 题'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('V9 1024 详情页双栏，原题与解析并排', (tester) async {
    _useSize(tester, const Size(1024, 768));
    final repository = InMemoryQuestionRepository();
    final question = _question('q-wide');
    await repository.saveDraft(question);
    final container = ProviderContainer(overrides: <Override>[
      questionRepositoryProvider.overrideWithValue(repository),
    ]);
    addTearDown(container.dispose);
    container.read(currentQuestionProvider.notifier).state = question;

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: Scaffold(body: QuestionDetailScreen())),
    ));
    await tester.pumpAndSettle();
    expect(find.byType(VerticalDivider), findsWidgets);
    expect(find.text('1+4=5'), findsWidgets);
  });

  testWidgets('V9 360 首页统计与最近错题不溢出', (tester) async {
    _useSize(tester, const Size(360, 800));
    final repository = InMemoryQuestionRepository();
    await repository.saveDrafts(<QuestionRecord>[
      _question('q-home-1'),
      _question('q-home-2', text: '一条很长很长的题目文本用于验证手机竖屏下不会横向溢出'),
    ]);
    final container = ProviderContainer(overrides: <Override>[
      questionRepositoryProvider.overrideWithValue(repository),
      currentSchoolTermProvider.overrideWithValue(null),
      actionableStatsProvider.overrideWith((_) async => const ActionableStats(
            weakTop: <WeakPointStat>[],
            recurred: <NotebookPointSummary>[],
            dueUnreviewedCount: 1,
            monthlyNewlyMasteredCount: 1,
            mistakeCategoryCounts: <String, int>{},
            inferredMistakeCategoryCounts: <String, int>{},
          )),
    ]);
    addTearDown(container.dispose);
    final router = GoRouter(routes: <RouteBase>[
      GoRoute(
        path: '/',
        builder: (_, __) => const Scaffold(body: HomeScreen()),
      ),
    ]);
    addTearDown(router.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ));
    await tester.pumpAndSettle();
    expect(find.text('学习统计'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('V9 360 复习页摘要不溢出', (tester) async {
    _useSize(tester, const Size(360, 800));
    final repository = InMemoryQuestionRepository();
    await repository.saveDrafts(<QuestionRecord>[
      _question('q-review-1'),
      _question('q-review-2', text: '第二道待复习题目'),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repository),
      ],
      child: const MaterialApp(home: ReviewScreen()),
    ));
    await tester.pumpAndSettle();
    expect(find.text('整体进度'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('V9 360 试卷预览与做卷选择不溢出', (tester) async {
    _useSize(tester, const Size(360, 800));
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final now = DateTime(2026, 2, 20, 10);
    final repository = PaperRepository(db, clock: () => now);
    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(
            id: 'math',
            name: '数学',
            colorHex: const Value('#1A4F8B'),
            icon: const Value('calculate'),
            sortOrder: const Value(1),
            isSeed: const Value(true),
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp1',
            subjectId: 'math',
            name: '一元二次方程',
            grade: 9,
            semester: '上学期',
          ),
        );
    final snapshot = <String, dynamic>{
      'prompt': '1+1=?',
      'options': const <Map<String, String>>[
        <String, String>{'key': 'A', 'text': '2'},
        <String, String>{'key': 'B', 'text': '3'},
      ],
      'answer': 'A',
      'questionType': 'choice',
      'difficulty': 'standard',
      'knowledgePointId': 'kp1',
    };
    final paper = await repository.createPaper(
      blueprint: const PaperBlueprint(
        title: '手机做卷测试',
        subjectId: 'math',
        knowledgePointIds: <String>['kp1'],
        totalQuestions: 1,
        totalScore: 10,
      ),
      items: <PaperSelectedItem>[
        PaperSelectedItem(
          candidate: PaperCandidate(
            source: 'seed',
            seedQuestionId: 's1',
            knowledgePointId: 'kp1',
            difficulty: 'standard',
            questionType: 'choice',
            prompt: '1+1=?',
            answer: 'A',
            snapshot: snapshot,
          ),
          priorityScore: 1,
          reason: 'test',
          points: 10,
        ),
      ],
    );
    final container = ProviderContainer(overrides: <Override>[
      appDatabaseProvider.overrideWithValue(db),
    ]);
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: PaperPreviewScreen(paperId: paper.id)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('手机做卷测试'), findsWidgets);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: PaperAttemptScreen(paperId: paper.id)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A. 2'));
    await tester.pumpAndSettle();
    expect(find.text('已选'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
