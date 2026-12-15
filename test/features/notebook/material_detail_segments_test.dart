import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/services/material_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/features/notebook/presentation/question_detail_screen.dart';

void main() {
  testWidgets(
      'portrait material question detail switches between passage, question and analysis',
      (tester) async {
    final db = AppDatabase.memory();
    addTearDown(db.close);
    final service = MaterialService(db);
    // MaterialService.addPage 会做真实文件 IO（pageHash），testWidgets 的
    // FakeAsync 区域里必须放在 runAsync 中，否则 Future 永不完成。
    final materialId = (await tester.runAsync(() async {
      final id = await service.createMaterial(
        subjectId: 'chinese',
        title: '春天',
        ocrText: '春天来了，万物复苏。',
      );
      await service.addPage(
        id,
        '/tmp/page1.jpg',
        ocrText: '第一页原文：柳树发芽了。',
      );
      return id;
    }))!;
    final now = DateTime(2026);
    final question = QuestionRecord(
      id: 'q-material-1',
      imagePath: '/tmp/q.jpg',
      subject: Subject.chinese,
      extractedQuestionText: '根据材料回答问题',
      normalizedQuestionText: '根据材料回答问题',
      contentFormat: QuestionContentFormat.plain,
      tags: const <String>[],
      createdAt: now,
      updatedAt: now,
      lastReviewedAt: null,
      reviewCount: 0,
      isFavorite: false,
      contentStatus: ContentStatus.ready,
      masteryLevel: MasteryLevel.newQuestion,
      materialId: materialId,
      analysisResult: const AnalysisResult(
        finalAnswer: '答案示例',
        steps: <String>['第一步'],
        aiTags: <String>['阅读'],
        knowledgePoints: <String>['理解'],
        mistakeReason: '未读原文',
        studyAdvice: '先读材料',
        subject: Subject.chinese,
      ),
    );

    await tester.binding.setSurfaceSize(const Size(420, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final container = ProviderContainer(
      overrides: <Override>[
        appDatabaseProvider.overrideWithValue(db),
        currentQuestionProvider.overrideWith((ref) => question),
      ],
    );
    addTearDown(container.dispose);

    await tester.pumpWidget(UncontrolledProviderScope(
      container: container,
      child: const MaterialApp(home: QuestionDetailScreen()),
    ));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byKey(const Key('detail-segment-passage')), findsOneWidget);
    expect(find.byKey(const Key('detail-segment-question')), findsOneWidget);
    expect(find.byKey(const Key('detail-segment-analysis')), findsOneWidget);
    // 默认显示“题目”分段
    expect(find.text('原题'), findsOneWidget);

    await tester.tap(find.byKey(const Key('detail-segment-passage')));
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    expect(find.text('第一页原文：柳树发芽了。'), findsOneWidget);
    expect(find.text('春天来了，万物复苏。'), findsNothing);
    expect(find.text('第 1 页'), findsOneWidget);

    await tester.tap(find.byKey(const Key('detail-segment-analysis')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('答案示例'), findsOneWidget);
  });
}
