import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide AnalysisJob, AiConversationMessage, GeneratedExercise, QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/analysis/presentation/exercise_practice_screen.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';

class _ExerciseGeneratingAiService extends AiAnalysisService {
  _ExerciseGeneratingAiService() : super(settingsRepository: InMemorySettingsRepository());

  int generateCallCount = 0;

  @override
  Future<List<GeneratedExercise>> generateExercisesForQuestion(
    QuestionRecord question,
  ) async {
    generateCallCount++;
    final now = DateTime(2026, 12, 16);
    return <GeneratedExercise>[
      GeneratedExercise(
        id: '${question.id}-round-1-exercise-1',
        questionId: question.id,
        generationMode: ExerciseGenerationMode.practice,
        difficulty: '简单',
        question: '已知 x+2=5，求 x',
        options: const <String>['A. 1', 'B. 2', 'C. 3', 'D. 4'],
        answer: 'C',
        explanation: '两边同时减 2，得到 x=3。',
        createdAt: now,
        order: 0,
      ),
      GeneratedExercise(
        id: '${question.id}-round-1-exercise-2',
        questionId: question.id,
        generationMode: ExerciseGenerationMode.practice,
        difficulty: '同级',
        question: '已知 y+4=9，求 y',
        options: const <String>['A. 3', 'B. 4', 'C. 5', 'D. 6'],
        answer: 'C',
        explanation: '两边同时减 4，得到 y=5。',
        createdAt: now,
        order: 1,
      ),
      GeneratedExercise(
        id: '${question.id}-round-1-exercise-3',
        questionId: question.id,
        generationMode: ExerciseGenerationMode.practice,
        difficulty: '提高',
        question: '已知 2z+1=7，求 z',
        options: const <String>['A. 2', 'B. 3', 'C. 4', 'D. 5'],
        answer: 'B',
        explanation: '先移项得 2z=6，再除以 2 得 z=3。',
        createdAt: now,
        order: 2,
      ),
    ];
  }
}

QuestionRecord _question({
  String id = 'q-flow',
  List<GeneratedExercise> savedExercises = const <GeneratedExercise>[],
}) {
  final now = DateTime(2026, 12, 16);
  return QuestionRecord(
    id: id,
    imagePath: '/tmp/$id.jpg',
    subject: Subject.math,
    extractedQuestionText: '解方程 x+2=5',
    normalizedQuestionText: '解方程 x+2=5',
    contentFormat: QuestionContentFormat.plain,
    tags: const <String>[],
    createdAt: now,
    updatedAt: now,
    lastReviewedAt: null,
    reviewCount: 0,
    isFavorite: false,
    contentStatus: ContentStatus.ready,
    masteryLevel: MasteryLevel.newQuestion,
    analysisResult: const AnalysisResult(
      finalAnswer: 'x=3',
      steps: <String>['两边同时减 2'],
      aiTags: <String>['一次方程'],
      knowledgePoints: <String>['移项法则'],
      mistakeReason: '移项未变号',
      studyAdvice: '注意移项变号',
      subject: Subject.math,
    ),
    savedExercises: savedExercises,
    aiTags: const <String>['一次方程'],
    aiKnowledgePoints: <String>['移项法则'],
  );
}

Future<ProviderContainer> _containerFor(
  DriftQuestionRepository repo, {
  required QuestionRecord question,
  required AiAnalysisService aiService,
}) async {
  return ProviderContainer(
    overrides: <Override>[
      questionRepositoryProvider.overrideWithValue(repo),
      settingsRepositoryProvider
          .overrideWithValue(InMemorySettingsRepository()),
      aiAnalysisServiceProvider.overrideWithValue(aiService),
      currentQuestionProvider.overrideWith((ref) => question),
    ],
  );
}

void main() {
  late AppDatabase db;
  late DriftQuestionRepository repo;

  setUp(() {
    db = AppDatabase.memory();
    repo = DriftQuestionRepository(db);
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('生成练习退出详情后重进仍在且不重复生成', (tester) async {
    final question = _question();
    await repo.saveDraft(question);
    final service = _ExerciseGeneratingAiService();
    final container = ProviderContainer(
      overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repo),
        settingsRepositoryProvider
            .overrideWithValue(InMemorySettingsRepository()),
        aiAnalysisServiceProvider.overrideWithValue(service),
        currentQuestionProvider.overrideWith((ref) => question),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: QuestionDetailScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('生成举一反三'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.ancestor(
      of: find.text('生成举一反三'),
      matching: find.byType(FilledButton),
    ));
    await tester.pumpAndSettle();

    expect(service.generateCallCount, 1);
    final saved = (await repo.getById(question.id))!;
    expect(saved.savedExercises, hasLength(3));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final reopenedService = _ExerciseGeneratingAiService();
    final reopened = (await repo.getById(question.id))!;
    final reopenedContainer = await _containerFor(
      repo,
      question: reopened,
      aiService: reopenedService,
    );
    addTearDown(reopenedContainer.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: reopenedContainer,
      child: const MaterialApp(home: QuestionDetailScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('继续练习'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('继续练习'), findsOneWidget);
    expect(reopenedService.generateCallCount, 0);
    final afterReopen = (await repo.getById(question.id))!;
    expect(afterReopen.savedExercises, hasLength(3));
  });

  testWidgets('练习答题保存后退出详情重进仍有答题记录', (tester) async {
    final exercise = GeneratedExercise(
      id: 'e-flow-1',
      questionId: 'q-flow',
      generationMode: ExerciseGenerationMode.practice,
      difficulty: '同级',
      question: '练习题1',
      options: const <String>['A. 2', 'B. 3'],
      answer: 'A',
      explanation: '解析1',
      createdAt: DateTime(2026, 12, 16),
      order: 0,
      roundIndex: 1,
      roundTotal: 1,
    );
    final question = _question(savedExercises: <GeneratedExercise>[exercise]);
    await repo.saveDraft(question);
    final service = AiAnalysisService.fake();
    final container = await _containerFor(
      repo,
      question: question,
      aiService: service,
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: ExercisePracticeScreen()),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('A'));
    await tester.pump();
    await tester.tap(find.text('提交答案'));
    await tester.pumpAndSettle();
    expect(find.text('回答正确'), findsOneWidget);

    final saved = (await repo.getById(question.id))!;
    expect(saved.savedExercises.single.userAnswer, 'A');
    expect(saved.savedExercises.single.isCorrect, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    final reopened = (await repo.getById(question.id))!;
    final reopenedContainer = await _containerFor(
      repo,
      question: reopened,
      aiService: AiAnalysisService.fake(),
    );
    addTearDown(reopenedContainer.dispose);
    await tester.pumpWidget(UncontrolledProviderScope(
      container: reopenedContainer,
      child: const MaterialApp(home: QuestionDetailScreen()),
    ));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('1/1 已答'),
      220,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    expect(find.text('1/1 已答'), findsOneWidget);
  });
}
