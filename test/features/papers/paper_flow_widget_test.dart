import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_attempt_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_list_screen.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_preview_screen.dart';

void main() {
  late AppDatabase db;
  late PaperRow paper;

  setUp(() async {
    db = AppDatabase.memory();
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
    await db.into(db.seedQuestions).insert(
          SeedQuestionsCompanion.insert(
            id: 's1',
            topicId: 'kp1',
            prompt: '1+1=?',
            answer: const Value('A'),
            choicesJson:
                const Value('[{"key":"A","text":"2"},{"key":"B","text":"3"}]'),
            type: const Value('choice'),
            difficulty: const Value('standard'),
          ),
        );
    await db.into(db.seedQuestions).insert(
          SeedQuestionsCompanion.insert(
            id: 's2',
            topicId: 'kp1',
            prompt: '计算 2+3',
            answer: const Value('5'),
            type: const Value('numeric'),
            difficulty: const Value('standard'),
          ),
        );
    final snapshot = <String, dynamic>{
      'prompt': '1+1=?',
      'options': const <Map<String, String>>[
        <String, String>{'key': 'A', 'text': '2'},
        <String, String>{'key': 'B', 'text': '3'},
      ],
      'answer': 'A',
      'explanation': '因为 1+1=2。',
      'questionType': 'choice',
      'difficulty': 'standard',
      'knowledgePointId': 'kp1',
      'source': 'seed',
      'seedQuestionId': 's1',
    };
    const blueprint = PaperBlueprint(
      title: '做卷测试',
      subjectId: 'math',
      knowledgePointIds: <String>['kp1'],
      totalQuestions: 1,
      totalScore: 10,
    );
    paper = await repository.createPaper(
      blueprint: blueprint,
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
  });

  tearDown(() async {
    await db.close();
  });

  Widget subject(Widget home) {
    final container = ProviderContainer(
      overrides: <Override>[appDatabaseProvider.overrideWithValue(db)],
    );
    addTearDown(container.dispose);
    return UncontrolledProviderScope(
      container: container,
      child: MaterialApp(home: home),
    );
  }

  testWidgets('预览页显示题目并在切换后显示答案与解析', (WidgetTester tester) async {
    await tester.pumpWidget(subject(PaperPreviewScreen(paperId: paper.id)));
    await tester.pumpAndSettle();

    expect(find.text('做卷测试'), findsWidgets);
    expect(find.text('1+1=?'), findsOneWidget);
    expect(find.text('答案：A'), findsNothing);

    await tester.tap(find.byKey(const Key('paper-toggle-answers-button')));
    await tester.pumpAndSettle();

    expect(find.text('答案：A'), findsOneWidget);
    expect(find.textContaining('因为 1+1=2。'), findsOneWidget);
  });

  testWidgets('做卷页选择选项并交卷后进入结果页并显示答对', (WidgetTester tester) async {
    await tester.pumpWidget(subject(PaperAttemptScreen(paperId: paper.id)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('A. 2'));
    await tester.pumpAndSettle();
    expect(find.text('已选'), findsOneWidget);

    await tester.tap(find.byKey(const Key('paper-submit-button')));
    await tester.pumpAndSettle();
    expect(find.text('确认交卷？'), findsOneWidget);

    await tester.tap(find.text('交卷').last);
    await tester.pumpAndSettle();

    expect(find.text('作答结果'), findsOneWidget);
    expect(find.text('答对'), findsOneWidget);
    expect(find.text('你的答案：A'), findsOneWidget);
    expect(find.text('参考答案：A'), findsOneWidget);
  });

  testWidgets('结果页已判题可改判并刷新对错与总分', (WidgetTester tester) async {
    final item = (await PaperRepository(db).itemsOf(paper.id)).single;
    await tester.pumpWidget(subject(PaperAttemptScreen(paperId: paper.id)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A. 2'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('paper-submit-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('交卷').last);
    await tester.pumpAndSettle();
    expect(find.text('答对'), findsOneWidget);

    await tester.tap(find.byKey(Key('regrade-wrong-${item.id}')));
    await tester.pumpAndSettle();
    expect(find.text('答错'), findsOneWidget);
    expect(find.text('改判为对'), findsOneWidget);

    await tester.tap(find.byKey(Key('regrade-correct-${item.id}')));
    await tester.pumpAndSettle();
    expect(find.text('答对'), findsOneWidget);
  });

  testWidgets('试卷列表按草稿/待做/已完成归档分段', (WidgetTester tester) async {
    final now = DateTime(2026, 2, 20, 11);
    final repository = PaperRepository(db, clock: () => now);
    const emptyBlueprint = PaperBlueprint(
      title: '草稿卷',
      subjectId: 'math',
      knowledgePointIds: <String>['kp1'],
      totalQuestions: 1,
      totalScore: 10,
    );
    await repository.createPaper(
      blueprint: emptyBlueprint,
      items: const <PaperSelectedItem>[],
      status: 'draft',
    );
    final completed = await repository.createPaper(
      blueprint: const PaperBlueprint(
        title: '已完成卷',
        subjectId: 'math',
        knowledgePointIds: <String>['kp1'],
        totalQuestions: 1,
        totalScore: 10,
      ),
      items: const <PaperSelectedItem>[],
    );
    await db.into(db.paperAttempts).insert(
          PaperAttemptsCompanion.insert(
            id: 'attempt-completed',
            paperId: completed.id,
            startedAt: now,
            submittedAt: Value(now),
            status: const Value('submitted'),
            totalScore: const Value(10),
            correctCount: const Value(1),
            totalCount: const Value(1),
          ),
        );

    await tester.pumpWidget(subject(const PaperListScreen()));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('paper-drafts-header')), findsOneWidget);
    expect(find.byKey(const Key('paper-pending-header')), findsOneWidget);
    expect(find.byKey(const Key('paper-archived-section')), findsOneWidget);
    expect(find.text('草稿'), findsOneWidget);
    expect(find.text('待做'), findsOneWidget);
    expect(find.text('已完成归档（1）'), findsOneWidget);
  });

  testWidgets('删除试卷不删除或回滚已写入掌握度', (WidgetTester tester) async {
    final now = DateTime(2026, 2, 20, 11);
    await db.into(db.knowledgeMastery).insert(
          KnowledgeMasteryCompanion.insert(
            knowledgePointId: 'kp1',
            score: const Value(0.75),
            evaluatedAt: now,
          ),
        );
    await tester.pumpWidget(subject(const PaperListScreen()));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(ValueKey<String>('paper-delete-${paper.id}')));
    await tester.pumpAndSettle();
    expect(find.textContaining('掌握度不会回滚'), findsOneWidget);
    await tester.tap(find.byKey(const Key('paper-delete-confirm')));
    await tester.pumpAndSettle();

    final repository = PaperRepository(db);
    expect(await repository.byId(paper.id), isNull);
    final mastery = await db.select(db.knowledgeMastery).getSingleOrNull();
    expect(mastery?.score, 0.75);
  });

  testWidgets('已完成试卷锁定卷面编辑入口', (WidgetTester tester) async {
    final now = DateTime(2026, 2, 20, 11);
    final item = (await PaperRepository(db).itemsOf(paper.id)).single;
    await db.into(db.paperAttempts).insert(
          PaperAttemptsCompanion.insert(
            id: 'attempt-locked',
            paperId: paper.id,
            startedAt: now,
            submittedAt: Value(now),
            status: const Value('submitted'),
            totalScore: const Value(10),
            correctCount: const Value(1),
            totalCount: const Value(1),
          ),
        );
    await tester.pumpWidget(subject(PaperPreviewScreen(paperId: paper.id)));
    await tester.pumpAndSettle();

    expect(
        find.byKey(const Key('paper-completed-locked-notice')), findsOneWidget);
    expect(find.byKey(ValueKey<String>('paper-replace-item-${item.id}')),
        findsNothing);
    expect(find.byKey(ValueKey<String>('paper-remove-item-${item.id}')),
        findsNothing);
    expect(
        find.byKey(ValueKey<String>('paper-points-${item.id}')), findsNothing);
  });

  testWidgets('未完成试卷可换题并显示新题目', (WidgetTester tester) async {
    final now = DateTime(2026, 2, 20, 10);
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q2',
            subject: 'math',
            originalText: '可换题',
            correctedText: '可换题：2+2=?',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            questionType: const Value('choice'),
            difficulty: const Value('basic'),
            subjectId: const Value('math'),
          ),
        );
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q2',
            knowledgePointId: 'kp1',
            role: const Value('primary'),
            confidence: const Value(1.0),
            source: const Value('manual'),
            locked: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final item = (await PaperRepository(db).itemsOf(paper.id)).single;
    await tester.pumpWidget(subject(PaperPreviewScreen(paperId: paper.id)));
    await tester.pumpAndSettle();

    await tester
        .tap(find.byKey(ValueKey<String>('paper-replace-item-${item.id}')));
    await tester.pumpAndSettle();
    expect(find.text('选择替换题目'), findsOneWidget);
    await tester.tap(find.byKey(const Key('paper-replace-option-0-0')));
    await tester.pumpAndSettle();

    expect(find.textContaining('可换题'), findsWidgets);
    expect(find.text('换题失败：null'), findsNothing);
  });
}
