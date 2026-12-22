import 'dart:convert';

import 'package:drift/drift.dart' hide isNotNull, isNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/analysis_version_service.dart';
import 'package:smart_wrong_notebook/src/data/services/follow_up_revision_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

class _FakeAiService extends AiAnalysisService {
  _FakeAiService(this.response)
      : super(settingsRepository: InMemorySettingsRepository());

  Map<String, dynamic> response;
  String? lastCandidateContext;
  String? lastKnowledgeContext;

  @override
  Future<Map<String, dynamic>> proposeFollowUpRevision({
    required QuestionRecord question,
    required List<AiFollowUpMessage> history,
    required String candidateContext,
    String knowledgeContext = '',
    String materialContext = '',
    String questionPartsContext = '',
  }) async {
    lastCandidateContext = candidateContext;
    lastKnowledgeContext = knowledgeContext;
    return response;
  }

  @override
  Future<String> currentModelName() async => 'deepseek-flash';
}

void main() {
  late AppDatabase db;
  late AnalysisVersionService versionService;
  late TaxonomyRepository taxonomy;
  late _FakeAiService ai;
  late FollowUpRevisionService service;
  final baseTime = DateTime(2026, 2, 20, 9);
  var tick = 0;

  QuestionRecord buildQuestion() {
    return QuestionRecord.draft(
      id: 'q1',
      imagePath: '',
      subject: Subject.math,
      recognizedText: '解方程 2x+1=5',
    ).copyWith(
      subjectId: 'math',
      grade: 7,
      semester: '上学期',
      difficulty: 'standard',
      analysisResult: const AnalysisResult(
        subject: Subject.math,
        finalAnswer: 'x=2',
        finalAnswerDerivation: '移项得 2x=4，x=2',
        reconstructedQuestionText: '解方程 2x+1=5',
        visualAssumptions: null,
        visualAssumptionStatus: VisualAssumptionStatus.none,
        steps: <String>['移项', '化简', '求解'],
        aiTags: <String>['方程'],
        knowledgePoints: <String>['一元一次方程'],
        mistakeReason: '移项未变号',
        studyAdvice: '复习移项法则',
        consistencyStatus: AnalysisConsistencyStatus.unchecked,
        consistencyNote: '',
        wasVerifierUsed: false,
      ),
    );
  }

  setUp(() async {
    tick = 0;
    db = AppDatabase.memory();
    versionService = AnalysisVersionService(
      db,
      clock: () => baseTime.add(Duration(minutes: tick++)),
    );
    taxonomy = TaxonomyRepository(db);
    ai = _FakeAiService(<String, dynamic>{});
    service = FollowUpRevisionService(
      aiService: ai,
      db: db,
      taxonomyRepository: taxonomy,
      versionService: versionService,
      clock: () => baseTime.add(Duration(minutes: tick++)),
    );

    await db.into(db.subjects).insert(
          SubjectsCompanion.insert(id: 'math', name: '数学'),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp0',
            subjectId: 'math',
            name: '等式性质',
            grade: 7,
            semester: '上学期',
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp1',
            subjectId: 'math',
            name: '一元一次方程',
            grade: 7,
            semester: '上学期',
            masteryCriteriaJson: const Value('["能解一元一次方程"]'),
          ),
        );
    await db.into(db.knowledgePoints).insert(
          KnowledgePointsCompanion.insert(
            id: 'kp2',
            subjectId: 'math',
            name: '一元一次不等式',
            grade: 7,
            semester: '下学期',
          ),
        );
    await db.into(db.knowledgePrerequisites).insert(
          KnowledgePrerequisitesCompanion.insert(
            knowledgePointId: 'kp1',
            prerequisiteId: 'kp0',
          ),
        );
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q1',
            subject: '数学',
            originalText: '解方程 2x+1=5',
            correctedText: '解方程 2x+1=5',
            masteryLevel: 'notMastered',
            contentStatus: 'active',
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: 'kp1',
            role: const Value('primary'),
            analysisVersion: const Value(1),
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );
  });

  tearDown(() async {
    await db.close();
  });

  test('propose 生成修订提案，丢弃候选集外的知识点并注入知识点上下文', () async {
    ai.response = <String, dynamic>{
      'primaryKnowledgePointId': 'kp2',
      'secondaryKnowledgePointIds': <String>['kp_not_exist'],
      'steps': <String>['移项', '求解'],
      'mistakeReason': '移项忘记变号',
      'difficulty': 'basic',
      'changes': <String>['步骤更简洁'],
      'needsReview': false,
    };

    final proposal = await service.propose(
      question: buildQuestion(),
      history: const <AiFollowUpMessage>[
        AiFollowUpMessage(role: 'user', content: '这里为什么这样移项？'),
        AiFollowUpMessage(role: 'assistant', content: '移项需要变号。'),
      ],
    );

    expect(proposal.primaryKnowledgePointId, 'kp2');
    expect(proposal.primaryKnowledgePointName, '一元一次不等式');
    expect(proposal.currentPrimaryKnowledgePointId, 'kp1');
    expect(proposal.currentPrimaryKnowledgePointName, '一元一次方程');
    expect(proposal.secondaryKnowledgePointIds, isEmpty);
    expect(proposal.warnings.join(), contains('kp_not_exist'));
    expect(proposal.stepsChanged, isTrue);
    expect(proposal.mistakeReasonChanged, isTrue);
    expect(proposal.difficultyChanged, isTrue);
    expect(proposal.changes, <String>['步骤更简洁']);
    expect(proposal.hasAnyChange, isTrue);
    expect(ai.lastKnowledgeContext, contains('掌握标准'));
    expect(ai.lastKnowledgeContext, contains('先修知识'));
    expect(ai.lastKnowledgeContext, contains('等式性质'));
    expect(ai.lastCandidateContext, contains('kp1'));
  });

  test('apply 写入新解析版本，更新知识点并保留锁定分类', () async {
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q1',
            knowledgePointId: 'kp_locked',
            role: const Value('secondary'),
            locked: const Value(true),
            analysisVersion: const Value(1),
            createdAt: baseTime,
            updatedAt: baseTime,
          ),
        );
    ai.response = <String, dynamic>{
      'primaryKnowledgePointId': 'kp2',
      'steps': <String>['移项', '求解'],
      'mistakeReason': '移项忘记变号',
      'studyAdvice': '先复习等式性质',
      'difficulty': 'basic',
    };
    final proposal = await service.propose(
      question: buildQuestion(),
      history: const <AiFollowUpMessage>[
        AiFollowUpMessage(role: 'user', content: '为什么？'),
        AiFollowUpMessage(role: 'assistant', content: '因为移项要变号。'),
      ],
    );
    final row = await service.apply(
      question: buildQuestion(),
      proposal: proposal,
    );

    expect(row.version, 1);
    expect(row.source, AnalysisVersionService.sourceFollowupRevision);
    expect(row.model, 'deepseek-flash');
    final saved = jsonDecode(row.resultJson) as Map<String, dynamic>;
    expect(saved['primaryKnowledgePointId'], 'kp2');
    expect(saved['difficulty'], 'basic');
    // Q2：追问修订后的错因必须重建为结构化四件套，不能保留旧 detail 字符串。
    final savedReason = saved['mistakeReason'] as Map<String, dynamic>;
    expect(savedReason['detail'], '移项忘记变号');
    expect(savedReason['category'], '');
    expect(savedReason['evidence'], 'inferred');

    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(
      links.map((l) => '${l.knowledgePointId}/${l.role}/${l.locked}').toSet(),
      {'kp2/primary/false', 'kp_locked/secondary/true'},
    );
    final question = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q1')))
        .getSingle();
    expect(question.difficulty, 'basic');
    expect(question.errorType, '移项忘记变号');
    expect(
      (await versionService.versionsOf('q1')).map((v) => v.version).toList(),
      <int>[1],
    );
  });

  test('knowledgeContextFor 返回当前知识点掌握标准与先修知识', () async {
    final context = await service.knowledgeContextFor(buildQuestion());
    expect(context, contains('一元一次方程'));
    expect(context, contains('掌握标准'));
    expect(context, contains('能解一元一次方程'));
    expect(context, contains('先修知识'));
    expect(context, contains('等式性质'));
  });

  test('rollback 恢复旧解析与分类关联', () async {
    await versionService.saveVersion(
      questionId: 'q1',
      resultJson: <String, dynamic>{
        'analysis': 'v1',
        'primaryKnowledgePointId': 'kp1',
      },
    );
    ai.response = <String, dynamic>{
      'primaryKnowledgePointId': 'kp2',
      'steps': <String>['移项', '求解'],
    };
    final proposal = await service.propose(
      question: buildQuestion(),
      history: const <AiFollowUpMessage>[
        AiFollowUpMessage(role: 'user', content: '为什么？'),
        AiFollowUpMessage(role: 'assistant', content: '因为移项要变号。'),
      ],
    );
    await service.apply(question: buildQuestion(), proposal: proposal);

    final rolled = await service.rollback('q1', 1);
    expect(rolled, isNotNull);
    expect(rolled!.version, 3);
    expect(rolled.source, AnalysisVersionService.sourceRollback);
    expect(
      (await versionService.versionsOf('q1')).map((v) => v.version).toList(),
      <int>[3, 2, 1],
    );
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((l) => l.knowledgePointId).toSet(), {'kp1'});
  });
}
