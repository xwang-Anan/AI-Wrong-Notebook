import 'dart:convert';

import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_json_client.dart';
import 'package:smart_wrong_notebook/src/data/repositories/drift_question_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/inbox_service.dart';
import 'package:smart_wrong_notebook/src/data/services/knowledge_link_editor.dart';
import 'package:smart_wrong_notebook/src/data/services/legacy_classification_migrator.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart'
    show buildSplitQuestionRecord;
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_split_session.dart';
import 'package:smart_wrong_notebook/src/domain/services/question_classification_service.dart';

import '../../support/mock_ai_server.dart';

Future<void> _insertPoint(
  AppDatabase db, {
  required String id,
  required String name,
  required int grade,
  String subjectId = 'math',
  String semester = '上学期',
}) async {
  await db.into(db.knowledgePoints).insert(
        KnowledgePointsCompanion.insert(
          id: id,
          subjectId: subjectId,
          name: name,
          grade: grade,
          semester: semester,
          type: const Value('conceptual'),
        ),
      );
}

QuestionRecord _record(
  String id, {
  required Subject subject,
  String? subjectId,
  int? grade,
  String text = '计算 23×12 的结果。',
  List<String> aiKnowledgePoints = const <String>[],
  List<String> tags = const <String>[],
  String? errorType,
  String? materialId,
  AnalysisResult? analysisResult,
}) {
  final now = DateTime(2026, 12, 15);
  return QuestionRecord(
    id: id,
    imagePath: '/tmp/$id.jpg',
    subject: subject,
    subjectId: subjectId,
    grade: grade,
    extractedQuestionText: text,
    normalizedQuestionText: text,
    contentFormat: QuestionContentFormat.plain,
    tags: tags,
    createdAt: now,
    updatedAt: now,
    lastReviewedAt: null,
    reviewCount: 0,
    isFavorite: false,
    contentStatus: ContentStatus.ready,
    masteryLevel: MasteryLevel.newQuestion,
    analysisResult: analysisResult ??
        const AnalysisResult(
          finalAnswer: '答案 276',
          steps: <String>['先算 23×2', '再算 23×10'],
          aiTags: <String>[],
          knowledgePoints: <String>[],
          mistakeReason: '',
          studyAdvice: '',
        ),
    aiKnowledgePoints: aiKnowledgePoints,
    errorType: errorType,
    materialId: materialId,
  );
}

String _aiJson({
  String? subjectId = 'math',
  String? primary = 'cnm_g3_mul',
  List<String> secondary = const <String>[],
  double confidence = 0.92,
}) {
  return jsonEncode(<String, dynamic>{
    'subjectId': subjectId,
    'primaryKnowledgePointId': primary,
    'secondaryKnowledgePointIds': secondary,
    'questionType': '解答',
    'difficulty': 'standard',
    'errorType': '计算错误',
    'confidence': confidence,
    'classificationEvidence': '题干为两位数乘法',
    'isOutOfScope': false,
    'parts': <dynamic>[],
    'newKnowledgePointSuggestions': <dynamic>[],
  });
}

void main() {
  late AppDatabase db;
  late InMemorySettingsRepository settings;

  setUp(() async {
    db = AppDatabase.memory();
    settings = InMemorySettingsRepository();
    await _insertPoint(db, id: 'cnm_g3_mul', name: '两位数乘两位数', grade: 3);
    await _insertPoint(db, id: 'cnm_g3_add', name: '三位数加法', grade: 3);
  });

  tearDown(() async {
    await db.close();
  });

  QuestionClassificationService buildService(MockAiServer server) {
    return QuestionClassificationService(
      db: db,
      taxonomy: TaxonomyRepository(db),
      settingsRepository: settings,
      client: AiJsonClient(
        settingsRepository: settings,
        dio: dioWith(server),
        retryDelay: Duration.zero,
      ),
    );
  }

  Future<MockAiServer> configuredServer(MockAiResponder responder) async {
    final server = MockAiServer(responder);
    await settings.saveAiProviderConfig(
      const AiProviderConfig(
        id: 'local',
        displayName: 'Local',
        baseUrl: 'http://127.0.0.1:1/v1',
        model: 'deepseek-chat',
        apiKey: 'test-key',
      ),
    );
    return server;
  }

  test('P0-1/P1-9 保存时回填可确定的 subjectId，小学政治映射为 morality', () async {
    expect(Subject.morality.label, '道德与法治');
    expect(taxonomySubjectIdFor(Subject.politics, grade: 5), 'morality');
    expect(taxonomySubjectIdFor(Subject.politics, grade: 11), 'politics');
    expect(taxonomySubjectIdFor(Subject.morality), 'morality');

    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q1', subject: Subject.math, grade: 3));
    final mathRow = await repo.getById('q1');
    expect(mathRow!.subjectId, 'math');

    await repo.saveDraft(_record('q2', subject: Subject.politics, grade: 5));
    final moralityRow = await repo.getById('q2');
    expect(moralityRow!.subjectId, 'morality');

    await repo.saveDraft(_record('q3', subject: Subject.politics, grade: 11));
    final politicsRow = await repo.getById('q3');
    expect(politicsRow!.subjectId, 'politics');
  });

  test('P0-1 classifySavedQuestion 读取落库 subjectId 与完整上下文并真实落库关联',
      () async {
    final server = await configuredServer(
      (_) => MockAiServer.completion(
        _aiJson(
          subjectId: '数学', // 2.4：中文科目名应归一化为期望 subjectId。
          primary: 'cnm_g3_mul',
          secondary: <String>['cnm_g3_add'],
        ),
      ),
    );
    final repo = DriftQuestionRepository(db);
    final record = _record(
      'q1',
      subject: Subject.math,
      grade: 3,
      aiKnowledgePoints: <String>['两位数乘两位数'],
      tags: <String>['计算'],
      errorType: '计算错误',
    );
    await repo.saveDraft(record);

    final service = buildService(server);
    final outcome = await service.classifySavedQuestion('q1');
    expect(outcome.applied, isTrue);

    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q1')))
        .get();
    expect(links.map((e) => e.knowledgePointId),
        containsAll(<String>['cnm_g3_mul', 'cnm_g3_add']));

    final body = server.requests.single.data as Map<String, dynamic>;
    final messages = body['messages'] as List;
    final prompt = (messages.last as Map)['content'] as String;
    expect(prompt, contains('subjectId=math'));
    expect(prompt, contains('两位数乘两位数'));
    expect(prompt, contains('先算 23×2'));
    expect(prompt, contains('计算错误'));
    expect(prompt, contains('计算'));
  });

  test('P0-1 无法确定 subjectId 的题不猜科目，写入待整理并写明原因', () async {
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_unknown', subject: Subject.unknown));
    final server = await configuredServer(
      (_) => MockAiServer.completion(_aiJson()),
    );
    final service = buildService(server);

    final outcome = await service.classifySavedQuestion('q_unknown');
    expect(outcome.applied, isFalse);
    final row = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q_unknown')))
        .getSingle();
    expect(row.value, contains('无法确定'));
  });

  test('P0-1 分类调用失败写入待整理；无候选走兜底归属', () async {
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_math', subject: Subject.math, grade: 3));
    // 数学有候选，但 AI 返回非 JSON → 待整理且原因含错误信息。
    final badServer = await configuredServer(
      (_) => MockAiServer.completion('这不是 JSON'),
    );
    final badService = buildService(badServer);
    final outcome = await badService.classifySavedQuestion('q_math');
    expect(outcome.applied, isFalse);
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q_math')))
        .getSingle();
    expect(pending.value, contains('reasons'));
    final pendingJson = jsonDecode(pending.value) as Map<String, dynamic>;
    final reasons =
        (pendingJson['reasons'] as List<dynamic>).map((e) => '$e').join(' ');
    expect(reasons, isNotEmpty);

    final inbox = InboxService(
      db,
      links: KnowledgeLinkEditor(db),
      taxonomy: TaxonomyRepository(db),
    );
    final items = await inbox.list();
    final item = items.firstWhere((e) => e.questionId == 'q_math');
    expect(item.reasons, isNotEmpty);

    // 英语科目没有任何候选知识点 → 阶段 F 自动兜底归属，不再进待整理。
    await repo.saveDraft(_record('q_eng', subject: Subject.english, grade: 3));
    final noCandidateService = buildService(
      await configuredServer((_) => MockAiServer.completion(_aiJson())),
    );
    final noCandidate =
        await noCandidateService.classifySavedQuestion('q_eng');
    expect(noCandidate.applied, isTrue);
    final linkEng = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_eng')))
        .getSingle();
    expect(linkEng.source, 'fallback');
    final pointEng = await (db.select(db.knowledgePoints)
          ..where((t) => t.id.equals(linkEng.knowledgePointId)))
        .getSingle();
    expect(pointEng.source, 'fallback');
    expect(pointEng.type, 'fallback');
    final pendingEng = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q_eng')))
        .getSingleOrNull();
    expect(pendingEng?.value ?? '', isEmpty);
  });

  test('P0-1 分类输入包含阅读材料上下文', () async {
    final now = DateTime(2026, 12, 15);
    await db.into(db.stimulusMaterials).insert(
          StimulusMaterialsCompanion.insert(
            id: 'mat1',
            subjectId: 'math',
            title: const Value('材料标题'),
            ocrText: const Value('材料正文：小明家有 23 箱苹果，每箱 12 个。'),
            fingerprint: 'fp-mat1',
            createdAt: now,
            updatedAt: now,
          ),
        );
    final server = await configuredServer(
      (_) => MockAiServer.completion(_aiJson()),
    );
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record(
      'q_mat',
      subject: Subject.math,
      grade: 3,
      materialId: 'mat1',
      text: '根据材料，一共有多少个苹果？',
    ));
    final service = buildService(server);
    await service.classifySavedQuestion('q_mat');
    final body = server.requests.single.data as Map<String, dynamic>;
    final messages = body['messages'] as List;
    final prompt = (messages.last as Map)['content'] as String;
    expect(prompt, contains('小明家有 23 箱苹果'));
  });

  test('P0-1 classifyUnlinkedQuestions 仅处理未关联题，失败题进入待整理', () async {
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_a', subject: Subject.math, grade: 3,
        text: '甲题：计算 23×12。'));
    await repo.saveDraft(_record('q_b', subject: Subject.math, grade: 3,
        text: '乙题：计算 23×12。'));
    await repo.saveDraft(_record('q_linked', subject: Subject.math, grade: 3,
        text: '丙题：计算 23×12。'));
    final now = DateTime.now();
        await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q_linked',
            knowledgePointId: 'cnm_g3_mul',
            role: const Value('primary'),
            locked: const Value(true),
            createdAt: now,
            updatedAt: now,
          ),
        );

    var call = 0;
    final server = await configuredServer((options) {
      final body = options.data as Map<String, dynamic>;
      final messages = body['messages'] as List;
      final prompt = (messages.last as Map)['content'] as String;
      call++;
      if (prompt.contains('乙题')) {
        return MockAiServer.completion('这不是 JSON');
      }
      if (prompt.contains('甲题')) return MockAiServer.completion(_aiJson());
      return MockAiServer.completion(_aiJson(primary: 'cnm_g3_add'));
    });
    final service = buildService(server);
    final report = await service.classifyUnlinkedQuestions();
    expect(report.total, 2);
    expect(report.succeeded, 1);
    expect(report.pending, 1);
    expect(call, 2);

    final linksA = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_a')))
        .get();
    expect(linksA.map((e) => e.knowledgePointId), contains('cnm_g3_mul'));
    final pendingB = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q_b')))
        .getSingle();
    expect(pendingB.value, contains('reasons'));
    final linksLinked = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_linked')))
        .get();
    expect(linksLinked, hasLength(1));
    expect(linksLinked.single.knowledgePointId, 'cnm_g3_mul');
    expect(linksLinked.single.locked, isTrue);
  });

  test('P1-2 老数据迁移只跑一次，唯一 primary，低置信度进待整理', () async {
    await _insertPoint(db, id: 'kp_add', name: '三位数加法', grade: 3);
    await _insertPoint(db, id: 'kp_mul', name: '乘法', grade: 3);
    await _insertPoint(db,
        id: 'kp_morality', name: '道德与法治常识', grade: 5, subjectId: 'morality');
    await _insertPoint(db,
        id: 'kp_politics', name: '政治生活', grade: 11, subjectId: 'politics');
    final now = DateTime.now();
    Future<void> insertLegacy(
      String id,
      String subject,
      String kpText, {
      int? grade,
    }) async {
      await db.into(db.questionRecords).insert(
            QuestionRecordsCompanion.insert(
              id: id,
              subject: subject,
              originalText: '题目$id',
              correctedText: '题目$id',
              masteryLevel: 'newQuestion',
              contentStatus: 'ready',
              createdAt: now,
              updatedAt: now,
              aiKnowledgePoints: Value(kpText),
              grade: Value(grade),
            ),
          );
    }

    await insertLegacy('q_legacy', '数学', '两位数乘两位数,三位数加法,乘法运算',
        grade: 3);
    await insertLegacy('q_pol_unknown', '政治', '政治生活');
    await insertLegacy('q_pol_grade5', '政治', '道德与法治常识', grade: 5);

    final migrator = LegacyClassificationMigrator(db);
    final migrated = await migrator.migrate();
    expect(migrated, greaterThanOrEqualTo(2));

    final legacyLinks = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_legacy')))
        .get();
    final primaries = legacyLinks.where((e) => e.role == 'primary').toList();
    expect(primaries, hasLength(1));
    expect(primaries.single.knowledgePointId, 'cnm_g3_mul');
    final addLink =
        legacyLinks.firstWhere((e) => e.knowledgePointId == 'cnm_g3_add');
    expect(addLink.role, 'secondary');
    expect(addLink.source, 'migration');
    // 短名称仅被包含（“乘法运算”含“乘法”）→ 中置信度待确认，不自动生效。
    final shortLink = legacyLinks.firstWhere((e) => e.knowledgePointId == 'kp_mul');
    expect(shortLink.source, 'migration_pending');

    final polUnknown = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q_pol_unknown')))
        .getSingle();
    expect(polUnknown.subjectId, isNull);
    final polGrade5 = await (db.select(db.questionRecords)
          ..where((t) => t.id.equals('q_pol_grade5')))
        .getSingle();
    expect(polGrade5.subjectId, 'morality');
    final linksGrade5 = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_pol_grade5')))
        .get();
    expect(linksGrade5.map((e) => e.knowledgePointId), contains('kp_morality'));

    // 用户手动清空后再次启动迁移：不能复活，且只运行一次。
    await (db.delete(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_legacy')))
        .go();
    final secondRun = await LegacyClassificationMigrator(db).migrate();
    expect(secondRun, 0);
    final linksAfter = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_legacy')))
        .get();
    expect(linksAfter, isEmpty);
  });

  test('B6 种子未就绪时不写迁移标记，种子就绪后可迁移老题', () async {
    await db.delete(db.knowledgePoints).go();
    final now = DateTime.now();
    await db.into(db.questionRecords).insert(
          QuestionRecordsCompanion.insert(
            id: 'q_seed_missing',
            subject: '数学',
            originalText: '计算 23×12',
            correctedText: '计算 23×12',
            masteryLevel: 'newQuestion',
            contentStatus: 'ready',
            createdAt: now,
            updatedAt: now,
            subjectId: const Value('math'),
            grade: const Value(3),
            aiKnowledgePoints: const Value('两位数乘两位数'),
          ),
        );

    final first = await LegacyClassificationMigrator(db).migrate();
    expect(first, 0);
    final markerBefore = await (db.select(db.settingsEntries)
          ..where(
              (t) => t.key.equals(LegacyClassificationMigrator.settingsKey)))
        .getSingleOrNull();
    expect(markerBefore, isNull);

    await _insertPoint(db, id: 'kp_seed_mul', name: '两位数乘两位数', grade: 3);
    final second = await LegacyClassificationMigrator(db).migrate();
    expect(second, 1);
    final markerAfter = await (db.select(db.settingsEntries)
          ..where(
              (t) => t.key.equals(LegacyClassificationMigrator.settingsKey)))
        .getSingleOrNull();
    expect(markerAfter?.value, LegacyClassificationMigrator.migrationVersion);
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_seed_missing')))
        .get();
    expect(links.map((e) => e.knowledgePointId), contains('kp_seed_mul'));
  });

  test('B6 migration_pending 题纳入补分类并成功替换为 AI 链接', () async {
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_mig_pending',
        subject: Subject.math, grade: 3, text: '甲题：计算 23×12。'));
    final now = DateTime.now();
    await db.into(db.questionKnowledgePoints).insert(
          QuestionKnowledgePointsCompanion.insert(
            questionId: 'q_mig_pending',
            knowledgePointId: 'cnm_g3_add',
            role: const Value('secondary'),
            source: const Value('migration_pending'),
            createdAt: now,
            updatedAt: now,
          ),
        );
    final server = await configuredServer((options) {
      return MockAiServer.completion(_aiJson(primary: 'cnm_g3_mul'));
    });
    final report = await buildService(server).classifyUnlinkedQuestions();
    expect(report.total, 1);
    expect(report.succeeded, 1);
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_mig_pending')))
        .get();
    expect(links, hasLength(1));
    expect(links.single.knowledgePointId, 'cnm_g3_mul');
    expect(links.single.source, 'ai');
    expect(links.single.role, 'primary');
  });

  test('B3 未落库时分类明确抛题不存在；落库后触发失败写入可见待整理',
      () async {
    final server = await configuredServer(
      (_) => MockAiServer.completion(_aiJson()),
    );
    final service = buildService(server);
    await expectLater(
      service.classifySavedQuestion('q_not_saved'),
      throwsA(isA<StateError>()),
    );
    expect(server.requests, isEmpty);

    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_b3', subject: Subject.math, grade: 3));
    await service.recordFailure('q_b3', StateError('题目不存在：q_b3'));
    final pending = await (db.select(db.settingsEntries)
          ..where((t) => t.key.equals('pending_classification_q_b3')))
        .getSingle();
    expect(pending.value, contains('题目不存在：q_b3'));
    final inbox = InboxService(
      db,
      links: KnowledgeLinkEditor(db),
      taxonomy: TaxonomyRepository(db),
    );
    final items = await inbox.list();
    expect(
      items.firstWhere((e) => e.questionId == 'q_b3').reasons.join(' '),
      contains('题目不存在：q_b3'),
    );
  });

  test('2.4 小学道德与法治题目的候选知识点来自 morality 体系', () async {
    await _insertPoint(db,
        id: 'cnm_morality',
        name: '未成年人保护',
        grade: 5,
        subjectId: 'morality');
    final server = await configuredServer(
      (_) => MockAiServer.completion(
        _aiJson(
          subjectId: 'morality',
          primary: 'cnm_morality',
          secondary: const <String>[],
        ),
      ),
    );
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record(
      'q_morality',
      subject: Subject.morality,
      grade: 5,
      text: '根据未成年人保护法，学校的做法是否正确？',
    ));
    final seenPrompts = server.requests;
    final service = buildService(server);
    final outcome = await service.classifySavedQuestion('q_morality');
    expect(outcome.applied, isTrue);
    final body = seenPrompts.single.data as Map<String, dynamic>;
    final messages = body['messages'] as List;
    final prompt = (messages.last as Map)['content'] as String;
    expect(prompt, contains('cnm_morality'));
    expect(prompt, isNot(contains('cnm_g3_mul')));
  });

  test('P0-1 拆分题同步 subjectId 保存后按 mock AI 候选真实落库关联', () async {
    await _insertPoint(db,
        id: 'cnm_morality_split', name: '未成年人保护', grade: 5, subjectId: 'morality');
    final source = _record(
      'q_split_source',
      subject: Subject.politics,
      grade: 5,
      text: '根据材料回答问题。',
    );
    final records = <QuestionRecord>[
      buildSplitQuestionRecord(
        source: source,
        draft: const QuestionSplitDraft(
          id: 's1',
          text: '（1）未成年人保护法的意义是什么？',
          selected: true,
          originalOrder: 1,
        ),
        sortOrder: 1,
      ),
      buildSplitQuestionRecord(
        source: source,
        draft: const QuestionSplitDraft(
          id: 's2',
          text: '（2）学校应如何保护未成年人？',
          selected: true,
          originalOrder: 2,
        ),
        sortOrder: 2,
      ),
    ];
    expect(records.map((r) => r.subjectId).toSet(), {'morality'});
    await DriftQuestionRepository(db).saveDrafts(records);

    final server = await configuredServer(
      (_) => MockAiServer.completion(
        _aiJson(
          subjectId: 'morality',
          primary: 'cnm_morality_split',
          secondary: const <String>[],
        ),
      ),
    );
    final service = buildService(server);
    for (final record in records) {
      final outcome = await service.classifySavedQuestion(record.id);
      expect(outcome.applied, isTrue);
    }
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.isIn(<String>[
                'q_split_source-1',
                'q_split_source-2',
              ])))
        .get();
    expect(links, hasLength(2));
    expect(
      links.map((e) => e.knowledgePointId).toSet(),
      {'cnm_morality_split'},
    );
  });

  test('J1 分类遇到 400 response_format 不兼容时去参数重试一次并成功落库', () async {
    AiJsonClient.resetDiagnostics();
    final repo = DriftQuestionRepository(db);
    await repo.saveDraft(_record('q_format', subject: Subject.math, grade: 3));
    var calls = 0;
    final server = await configuredServer((_) {
      calls++;
      if (calls == 1) {
        return MockAiServer.error(400, 'response_format is not supported');
      }
      return MockAiServer.completion(_aiJson());
    });
    final outcome = await buildService(server).classifySavedQuestion('q_format');
    expect(outcome.applied, isTrue);
    expect(calls, 2);
    expect(server.requests, hasLength(2));
    final first = server.requests[0].data as Map<String, dynamic>;
    final second = server.requests[1].data as Map<String, dynamic>;
    expect(first.containsKey('response_format'), isTrue);
    expect(second.containsKey('response_format'), isFalse);
    expect(AiJsonClient.lastJsonModeFallbackNotice, isNotNull);

    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.questionId.equals('q_format')))
        .get();
    expect(links.map((e) => e.knowledgePointId), contains('cnm_g3_mul'));
  });
}
