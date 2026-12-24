import 'dart:convert';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/mastery_service.dart';
import 'package:smart_wrong_notebook/src/data/services/subject_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';

void main() {
  late AppDatabase db;
  late MasteryService mastery;
  late SubjectAnalysisService service;
  final now = DateTime(2026, 2, 20, 10);

  setUp(() async {
    db = AppDatabase.memory();
    mastery = MasteryService(db, clock: () => now);
    service = SubjectAnalysisService(db, TaxonomyRepository(db), mastery);

    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(id: 'math', name: '数学'),
        );
    await db.into(db.curriculumUnits).insert(
          CurriculumUnitsCompanion.insert(
            id: 'unit-fraction',
            subjectId: 'math',
            grade: 5,
            semester: '上学期',
            name: '分数的认识',
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp-add',
            subjectId: 'math',
            unitId: const Value('unit-fraction'),
            name: '分数加法',
            grade: 5,
            semester: '上学期',
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp-mul',
            subjectId: 'math',
            unitId: const Value('unit-fraction'),
            name: '分数乘法',
            grade: 5,
            semester: '上学期',
          ),
        );
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '1/2 + 1/3 = ?',
            correctedText: '1/2 + 1/3 = ?',
            masteryLevel: 'newQuestion',
            contentStatus: 'active',
            subjectId: const Value('math'),
            errorType: const Value('计算错误'),
            grade: const Value(5),
            semester: const Value('上学期'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: 'kp-add',
            role: const Value('primary'),
            createdAt: now,
            updatedAt: now,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  test('聚合错题/错因/章节/薄弱排行，无作答显示暂无作答', () async {
    // 先无作答：正确率必须为 null，章节格为“有错题·未作答”，不能让无数据变 0%。
    final empty = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(empty.subjectName, '数学');
    expect(empty.questionCount, 1);
    expect(empty.unmasteredQuestionCount, 1);
    expect(empty.attemptCount, 0);
    expect(empty.accuracy, isNull);
    expect(empty.errorTypeCounts, {'计算错误': 1});
    expect(empty.chapters.single.statusLabel, '有错题·未作答');
    expect(empty.chapters.single.accuracy, isNull);
    expect(empty.chapters.single.heatLevel, 1);
    expect(empty.weakPoints, hasLength(1));
    expect(empty.weakPoints.single.recentLabel, '近期未练习');
    expect(empty.weakPoints.single.unmasteredQuestions, 1);
    expect(empty.weakPoints.single.totalQuestions, 1);
    expect(empty.weakPoints.single.unmasteredShare, 1.0);

    // 作答一次错误：错因分布、章节热力等级与薄弱排行依据随之变化。
    await mastery.recordAttempt(
      questionId: 'q1',
      isCorrect: false,
      context: 'practice',
      errorType: '计算错误',
      knowledgePoints: const [AttemptKnowledgeLink(knowledgePointId: 'kp-add')],
      createdAt: now.subtract(const Duration(days: 1)),
    );
    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(report.attemptCount, 1);
    expect(report.accuracy, 0.0);
    expect(report.chapters.single.attemptCount, 1);
    expect(report.chapters.single.statusLabel, '薄弱');
    expect(report.chapters.single.heatLevel, 3);
    expect(report.weakPoints.single.entry.knowledgePointId, 'kp-add');
    expect(report.weakPoints.single.evidenceCount, 1);
    expect(report.weakPoints.single.recentLabel, contains('近30天正确率 0%'));
  });

  test('未归入当前章节的知识点单独聚合；无错题章节为未诊断', () async {
    await db.into(db.curriculumUnits).insert(
          CurriculumUnitsCompanion.insert(
            id: 'unit-empty',
            subjectId: 'math',
            grade: 5,
            semester: '上学期',
            name: '空章节',
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp-orphan',
            subjectId: 'math',
            name: '未归章知识点',
            grade: 5,
            semester: '上学期',
          ),
        );
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: 'kp-orphan',
            role: const Value('secondary'),
            createdAt: now,
            updatedAt: now,
          ),
        );

    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    final byName = {for (final c in report.chapters) c.name: c};
    expect(byName['空章节']!.statusLabel, '未诊断');
    expect(byName['空章节']!.questionCount, 0);
    expect(byName['分数的认识']!.questionCount, 1);
    expect(byName['未归入当前章节']!.questionCount, 1);
    expect(report.errorTypeCounts, {'计算错误': 1});
  });

  test('无学生档案/无学期过滤时统计该科目全部错题', () async {
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q2',
            subject: '数学',
            originalText: '2/3 × 3 = ?',
            correctedText: '2/3 × 3 = ?',
            masteryLevel: 'mastered',
            contentStatus: 'active',
            subjectId: const Value('math'),
            errorType: const Value('审题错误'),
            grade: const Value(6),
            semester: const Value('下学期'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final all = await service.build(subjectId: 'math', now: now);
    expect(all.questionCount, 2);
    expect(all.unmasteredQuestionCount, 1);
    expect(all.errorTypeCounts, {'计算错误': 1, '审题错误': 1});
    final term = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(term.questionCount, 1);
  });

  test('D1：作答按 attempt 去重、过滤范围外与软删除题目，并改用 scoreRate 判定正确', () async {
    // 范围外题目（不同年级）与软删除题目的作答都不应计入当前筛选。
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q2',
            subject: '数学',
            originalText: '2/3 × 3 = ?',
            correctedText: '2/3 × 3 = ?',
            masteryLevel: 'newQuestion',
            contentStatus: 'active',
            subjectId: const Value('math'),
            grade: const Value(6),
            semester: const Value('下学期'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q3',
            subject: '数学',
            originalText: '已删除题',
            correctedText: '已删除题',
            masteryLevel: 'newQuestion',
            contentStatus: 'active',
            subjectId: const Value('math'),
            grade: const Value(5),
            semester: const Value('上学期'),
            deletedAt: Value(now),
            createdAt: now,
            updatedAt: now,
          ),
        );

    // 当前范围内一道题，同一 attempt 关联两个知识点：
    // score=9/points=10（若误用 score/points 会判对），但 scoreRate=0.5 应判错。
    await mastery.recordAttempt(
      questionId: 'q1',
      context: 'practice',
      result: 'graded',
      score: 9,
      points: 10,
      scoreRate: 0.5,
      knowledgePoints: const [
        AttemptKnowledgeLink(knowledgePointId: 'kp-add'),
        AttemptKnowledgeLink(knowledgePointId: 'kp-mul', role: 'secondary'),
      ],
      createdAt: now.subtract(const Duration(hours: 1)),
    );
    await mastery.recordAttempt(
      questionId: 'q2',
      isCorrect: true,
      context: 'practice',
      knowledgePoints: const [AttemptKnowledgeLink(knowledgePointId: 'kp-add')],
      createdAt: now.subtract(const Duration(hours: 2)),
    );
    await mastery.recordAttempt(
      questionId: 'q3',
      isCorrect: true,
      context: 'practice',
      knowledgePoints: const [AttemptKnowledgeLink(knowledgePointId: 'kp-add')],
      createdAt: now.subtract(const Duration(hours: 3)),
    );

    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(report.attemptCount, 1);
    expect(report.correctAttemptCount, 0);
    expect(report.accuracy, 0.0);
    expect(report.chapters.single.attemptCount, 1);
    expect(report.chapters.single.correctAttemptCount, 0);
  });

  test('K6 错因分布只计有作答证据，inferred 单独计数', () async {
    Future<void> insertQuestion({
      required String id,
      required MistakeReason reason,
    }) async {
      final analysis = AnalysisResult(
        finalAnswer: '5/6',
        steps: const <String>['1/2+1/3=5/6'],
        aiTags: const <String>[],
        knowledgePoints: const <String>[],
        mistakeReason: reason.displayText,
        studyAdvice: '',
        mistakeReasonDetail: reason,
      );
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: id,
              subject: '数学',
              originalText: '1/2 + 1/3 = ?',
              correctedText: '1/2 + 1/3 = ?',
              masteryLevel: 'newQuestion',
              contentStatus: 'active',
              subjectId: const Value('math'),
              grade: const Value(5),
              semester: const Value('上学期'),
              aiAnalysisJson: Value(jsonEncode(analysis.toJson())),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    await insertQuestion(
      id: 'q-work',
      reason: const MistakeReason(
        category: '计算失误',
        detail: '把 1/2+1/3 的通分结果写成了 2/5',
        evidence: MistakeReasonEvidence.studentWork,
        divergencePoint: '第 1 步',
        confidence: MistakeReasonConfidence.high,
      ),
    );
    await insertQuestion(
      id: 'q-inferred',
      reason: const MistakeReason(
        category: '概念不懂',
        detail: '可能没有理解异分母分数加法的通分',
        evidence: MistakeReasonEvidence.inferred,
        confidence: MistakeReasonConfidence.low,
      ),
    );

    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(report.mistakeCategoryCounts['计算失误'], 1);
    expect(report.mistakeCategoryCounts.containsKey('概念不懂'), isFalse);
    expect(report.inferredMistakeCategoryCounts['概念不懂'], 1);
  });

  test('V6/U5 复发提示只对概念/方法类触发，不误报计算失误与审题漏看', () async {
    Future<void> insertReason(
      String id,
      String category,
      String detail,
    ) async {
      final analysis = AnalysisResult(
        finalAnswer: '5/6',
        steps: const <String>['1/2+1/3=5/6'],
        aiTags: const <String>[],
        knowledgePoints: const <String>[],
        mistakeReason: '$category：$detail',
        studyAdvice: '',
        mistakeReasonDetail: MistakeReason(
          category: category,
          detail: detail,
          evidence: MistakeReasonEvidence.studentWork,
          divergencePoint: '第 1 步',
          confidence: MistakeReasonConfidence.high,
        ),
      );
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: id,
              subject: '数学',
              originalText: '1/2 + 1/3 = ?',
              correctedText: '1/2 + 1/3 = ?',
              masteryLevel: 'newQuestion',
              contentStatus: 'active',
              subjectId: const Value('math'),
              grade: const Value(5),
              semester: const Value('上学期'),
              aiAnalysisJson: Value(jsonEncode(analysis.toJson())),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    for (var i = 0; i < 3; i++) {
      await insertReason('q-calc-$i', '计算失误', '把通分结果写错了，步骤编号 $i');
      await insertReason('q-reading-$i', '审题漏看', '漏看题目中的单位要求，题目编号 $i');
      await insertReason('q-concept-$i', '概念不懂', '没有理解异分母分数通分规则 $i');
    }
    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(report.mistakeCategoryCounts['计算失误'], 3);
    expect(report.mistakeCategoryCounts['审题漏看'], 3);
    expect(report.mistakeCategoryCounts['概念不懂'], 3);
    expect(report.recurrenceHints.join(), contains('概念不懂'));
    expect(report.recurrenceHints.join(), isNot(contains('计算失误')));
    expect(report.recurrenceHints.join(), isNot(contains('审题漏看')));
  });

  test('Q4 旧串进入未分类，非法类别不计入分布，家长改判迁移类别', () async {
    Future<void> insertAnalysis({
      required String id,
      required Map<String, dynamic> json,
    }) async {
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: id,
              subject: '数学',
              originalText: '1/2 + 1/3 = ?',
              correctedText: '1/2 + 1/3 = ?',
              masteryLevel: 'newQuestion',
              contentStatus: 'active',
              subjectId: const Value('math'),
              grade: const Value(5),
              semester: const Value('上学期'),
              aiAnalysisJson: Value(jsonEncode(json)),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    await insertAnalysis(
      id: 'q-legacy',
      json: <String, dynamic>{
        'finalAnswer': '5/6',
        'steps': <String>['1/2+1/3=5/6'],
        'aiTags': <String>[],
        'knowledgePoints': <String>[],
        'mistakeReason': '把进位写错了',
        'studyAdvice': '',
      },
    );
    await insertAnalysis(
      id: 'q-illegal',
      json: <String, dynamic>{
        'finalAnswer': '5/6',
        'steps': <String>['1/2+1/3=5/6'],
        'aiTags': <String>[],
        'knowledgePoints': <String>[],
        'mistakeReason': const MistakeReason(
          category: '粗心',
          detail: '没有通分',
          evidence: MistakeReasonEvidence.inferred,
          confidence: MistakeReasonConfidence.low,
        ).toJson(),
        'studyAdvice': '',
      },
    );

    final before = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(
        before.inferredMistakeCategoryCounts[MistakeReason.uncategorized], 1);
    expect(before.mistakeCategoryCounts.containsKey('粗心'), isFalse);
    expect(before.inferredMistakeCategoryCounts.containsKey('粗心'), isFalse);
    final updated = await service.overrideMistakeCategory(
      subjectId: 'math',
      fromCategory: MistakeReason.uncategorized,
      toCategory: '计算失误',
      grade: 5,
      semester: '上学期',
    );
    expect(updated, 1);
    final after = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    expect(after.inferredMistakeCategoryCounts['计算失误'], 1);
    expect(
        after.inferredMistakeCategoryCounts
            .containsKey(MistakeReason.uncategorized),
        isFalse);
  });

  test('Q4 五词错因（字形/拼音/拼写/作图/单位）落库后完整进入分布', () async {
    for (final category in const <String>['字形', '拼音', '拼写', '作图', '单位']) {
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: 'q-five-$category',
              subject: '数学',
              originalText: '$category 错题',
              correctedText: '$category 错题',
              masteryLevel: 'newQuestion',
              contentStatus: 'active',
              subjectId: const Value('math'),
              grade: const Value(5),
              semester: const Value('上学期'),
              aiAnalysisJson: Value(jsonEncode(<String, dynamic>{
                'finalAnswer': '5/6',
                'steps': <String>['1/2+1/3=5/6'],
                'aiTags': <String>[],
                'knowledgePoints': <String>[],
                'mistakeReason': const MistakeReason(
                  category: '单位',
                  detail: '把 5kg 写成 5g，单位看错',
                  evidence: MistakeReasonEvidence.answerOnly,
                  confidence: MistakeReasonConfidence.medium,
                ).copyWith(category: category).toJson(),
                'studyAdvice': '',
              })),
              createdAt: now,
              updatedAt: now,
            ),
          );
    }

    final report = await service.build(
      subjectId: 'math',
      grade: 5,
      semester: '上学期',
      now: now,
    );
    for (final category in const <String>['字形', '拼音', '拼写', '作图', '单位']) {
      expect(report.mistakeCategoryCounts[category], 1);
    }
  });
}
