import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/school_calendar.dart';
import 'package:smart_wrong_notebook/src/features/settings/presentation/seed_audit_screen.dart';

void main() {
  late AppDatabase db;

  const term = SchoolTerm(
    schoolYear: '2025-2026',
    schoolYearStartYear: 2025,
    grade: 7,
    stage: SchoolStage.junior,
    semester: '上学期',
  );

  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    await db.into(db.taxonomyVersions).insert(
          TaxonomyVersionsCompanion.insert(
            id: '2026.12.14',
            importedAt: DateTime(2026, 12, 14),
            sourceCommit: const Value('abc'),
            license: const Value('CC BY-NC 4.0'),
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp_math_g7_1',
            subjectId: 'math',
            name: '有理数的加法',
            grade: 7,
            semester: '上学期',
            domain: const Value('数与代数'),
            type: const Value('procedural'),
            description: const Value('掌握有理数加法法则'),
            masteryCriteriaJson: const Value('["能正确计算异号两数相加"]'),
            diagnosticQuestionJson: const Value(
              '{"prompt":"计算 -3 + 5","answer":"2","explanation":"异号相加取绝对值较大的符号",'
              '"choices":[{"label":"A","text":"-8"},{"label":"B","text":"2"}]}',
            ),
            taxonomyVersion: const Value('2026.12.14'),
          ),
        );
    await db.into(db.seedQuestions).insert(
          SeedQuestionsCompanion.insert(
            id: 'sq_math_1',
            topicId: 'kp_math_g7_1',
            prompt: '计算 (-7) + (+4)',
            answer: const Value('-3'),
            explanation: const Value('异号相加，取绝对值较大的符号'),
            choicesJson: const Value(
              '[{"label":"A","text":"-3"},{"label":"B","text":"3"}]',
            ),
            taxonomyVersion: const Value('2026.12.14'),
          ),
        );
  });

  tearDown(() async => db.close());

  Widget buildSubject() {
    return ProviderScope(
      // 放大测试视图，确保 ListView 内的按钮均已构建。
      overrides: [
        appDatabaseProvider.overrideWithValue(db),
        currentSchoolTermProvider.overrideWithValue(term),
      ],
      child: const MaterialApp(home: SeedAuditScreen()),
    );
  }

  testWidgets('抽样显示当前年级知识点、诊断题与种子题，并可标记通过', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    expect(find.text('种子数据抽样审核'), findsOneWidget);
    expect(find.text('有理数的加法'), findsOneWidget);
    expect(find.textContaining('计算 (-7) + (+4)'), findsOneWidget);
    expect(find.text('未审核'), findsNWidgets(3));
    expect(find.textContaining('种子版本：2026.12.14'), findsOneWidget);

    await tester.tap(find.byKey(const Key('seed-audit-approve-knowledgePoint:kp_math_g7_1')));
    await tester.pumpAndSettle();

    expect(find.text('已通过'), findsOneWidget);
    expect(find.textContaining('已审核 1 项'), findsOneWidget);
  });

  testWidgets('标记问题弹窗保存后记录问题并显示', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();

    await tester.ensureVisible(
      find.byKey(const Key('seed-audit-issue-seedQuestion:sq_math_1')),
    );
    await tester.tap(find.byKey(const Key('seed-audit-issue-seedQuestion:sq_math_1')));
    await tester.pumpAndSettle();

    expect(find.text('标记问题：种子题'), findsOneWidget);
    await tester.enterText(
      find.byKey(const Key('seed-audit-note-field')),
      '解析有误',
    );
    await tester.enterText(
      find.byKey(const Key('seed-audit-correction-field')),
      '正确答案应为 -11',
    );
    await tester.tap(find.byKey(const Key('seed-audit-save-issue')));
    await tester.pumpAndSettle();

    expect(find.text('有问题'), findsOneWidget);
    expect(find.textContaining('记录问题 1 条'), findsOneWidget);
    expect(find.textContaining('解析有误'), findsOneWidget);
  });

  testWidgets('筛选语文后重新抽样', (tester) async {
    tester.view.physicalSize = const Size(900, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(buildSubject());
    await tester.pumpAndSettle();
    expect(find.text('有理数的加法'), findsOneWidget);

    await tester.tap(find.byKey(const Key('seed-audit-subject-math')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('seed-audit-subject-chinese')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('seed-audit-subject-english')));
    await tester.pumpAndSettle();

    expect(find.text('有理数的加法'), findsNothing);
    expect(find.textContaining('本次抽样 0 项'), findsOneWidget);
  });
}
