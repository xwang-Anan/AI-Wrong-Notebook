import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/repositories/question_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';

QuestionRecord _question({bool wasVerifierUsed = false}) {
  return QuestionRecord.draft(
    id: 'q-q6',
    imagePath: '',
    subject: Subject.math,
    recognizedText: '计算 1+4=？',
  ).copyWith(
    contentStatus: ContentStatus.ready,
    masteryLevel: MasteryLevel.newQuestion,
    printedQuestionText: '计算 1+4=？',
    studentHandwriting: '1+4=6',
    teacherMarks: '红笔圈出',
    analysisResult: AnalysisResult(
      finalAnswer: '5',
      steps: <String>['1+4=5'],
      aiTags: <String>[],
      knowledgePoints: <String>[],
      mistakeReason: '计算失误',
      mistakeReasonDetail: MistakeReason(
        category: '计算失误',
        detail: '把 1+4 算成了 6',
        evidence: MistakeReasonEvidence.inferred,
        confidence: MistakeReasonConfidence.low,
      ),
      studyAdvice: '检查进位',
      consistencyStatus: AnalysisConsistencyStatus.consistent,
      wasVerifierUsed: wasVerifierUsed,
    ),
  );
}

void main() {
  testWidgets('Q6 未调用验证器时不能显示已自动复核', (tester) async {
    final repository = InMemoryQuestionRepository();
    final question = _question();
    await repository.saveDraft(question);
    final container = ProviderContainer(
      overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repository),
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
    expect(find.textContaining('未调用自动复核'), findsOneWidget);
    expect(find.textContaining('已自动复核'), findsNothing);
  });

  testWidgets('Q6 真用验证器时显示已自动复核', (tester) async {
    final repository = InMemoryQuestionRepository();
    final question = _question(wasVerifierUsed: true);
    await repository.saveDraft(question);
    final container = ProviderContainer(
      overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repository),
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
    expect(find.textContaining('本次解析已自动复核'), findsOneWidget);
    expect(find.textContaining('未调用自动复核'), findsNothing);
  });

  testWidgets('Q6 详情页提供三部分入口并醒目标注推测错因', (tester) async {
    final repository = InMemoryQuestionRepository();
    final question = _question();
    await repository.saveDraft(question);
    final container = ProviderContainer(
      overrides: <Override>[
        questionRepositoryProvider.overrideWithValue(repository),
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

    expect(find.byKey(const ValueKey<String>('question-parts-button')),
        findsOneWidget);
    expect(find.textContaining('未调用自动复核'), findsOneWidget);
    expect(find.textContaining('已自动复核'), findsNothing);

    await tester.tap(
      find.byKey(const ValueKey<String>('question-parts-button')),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey<String>('question-part-printed')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('question-part-handwriting')),
        findsOneWidget);
    expect(find.byKey(const ValueKey<String>('question-part-teacher')),
        findsOneWidget);
    expect(find.text('计算 1+4=？'), findsWidgets);
    expect(find.text('1+4=6'), findsWidgets);
    expect(find.text('红笔圈出'), findsWidgets);
    Navigator.of(
      tester.element(
        find.byKey(const ValueKey<String>('question-part-printed')),
      ),
    ).pop();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey<String>('mistake-reason-inferred-label')),
      300,
    );
    expect(
      find.byKey(const ValueKey<String>('mistake-reason-inferred-label')),
      findsOneWidget,
    );
  });
}
