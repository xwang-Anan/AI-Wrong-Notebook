import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/services/paper_repository.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/features/papers/presentation/paper_attempt_screen.dart';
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
            choicesJson: const Value(
                '[{"key":"A","text":"2"},{"key":"B","text":"3"}]'),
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
}
