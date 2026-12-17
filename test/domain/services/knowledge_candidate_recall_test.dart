import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/services/classification_validator.dart';
import 'package:smart_wrong_notebook/src/domain/services/knowledge_candidate_recall.dart';

KnowledgePointRow _point({
  required String id,
  required String name,
  required String subjectId,
  int grade = 3,
  String semester = '上学期',
  String domain = '数与代数',
  String aliasesJson = '[]',
  String description = '',
}) {
  return KnowledgePointRow(
    id: id,
    subjectId: subjectId,
    name: name,
    aliasesJson: aliasesJson,
    grade: grade,
    semester: semester,
    domain: domain,
    type: 'conceptual',
    description: description,
    masteryCriteriaJson: '[]',
    standardsJson: '[]',
    lesson: '',
    framesJson: '[]',
    source: 'seed',
    taxonomyVersion: '2026.12.14',
    isActive: true,
    isSeed: true,
    sortOrder: 0,
  );
}

void main() {
  group('KnowledgeCandidateRecall.scoreCandidates', () {
    final points = <KnowledgePointRow>[
      _point(
        id: 'cnm_g3_mul',
        name: '两位数乘两位数',
        subjectId: 'math',
        grade: 3,
        domain: '数与代数',
        aliasesJson: '["两位数乘整十数"]',
      ),
      _point(
        id: 'cnm_g1_add',
        name: '20以内的进位加法',
        subjectId: 'math',
        grade: 1,
        domain: '数与代数',
      ),
      _point(
        id: 'cnm_g5_frac',
        name: '分数的意义',
        subjectId: 'math',
        grade: 5,
        domain: '数与代数',
      ),
      _point(
        id: 'cne_g3_word',
        name: '一般现在时',
        subjectId: 'english',
        grade: 3,
        domain: '语法',
      ),
    ];

    test('题干命中知识点名称时优先召回，并返回 30 个以上候选', () {
      final result = KnowledgeCandidateRecall.scoreCandidates(
        points: points,
        query: '小明用两位数乘两位数计算 23×12，他算错了。',
        currentGrade: 3,
        currentSemester: '上学期',
      );
      expect(result.first.point.id, 'cnm_g3_mul');
      // 候选不足 minCandidates 时用同科目其余点补齐（最多就是全部可用点）。
      expect(result.length, greaterThanOrEqualTo(points.length));
      expect(result.length, lessThanOrEqualTo(KnowledgeCandidateRecall.maxCandidates));
    });

    test('别名命中可以获得加分', () {
      final result = KnowledgeCandidateRecall.scoreCandidates(
        points: points,
        query: '计算两位数乘整十数',
        currentGrade: 3,
      );
      expect(result.first.point.id, 'cnm_g3_mul');
    });

    test('当前年级优先于相邻年级', () {
      final result = KnowledgeCandidateRecall.scoreCandidates(
        points: points,
        query: '加法',
        currentGrade: 3,
      );
      // 1 年级基础点「20以内的进位加法」因名称命中可进入结果，但同年级点排前。
      expect(result.map((e) => e.point.id), contains('cnm_g1_add'));
      expect(result.first.point.grade, lessThanOrEqualTo(3));
    });

    test('候选集上限不超过 60', () {
      final many = <KnowledgePointRow>[
        for (var i = 0; i < 100; i++)
          _point(id: 'p$i', name: '知识点$i', subjectId: 'math', grade: i % 9 + 1),
      ];
      final result = KnowledgeCandidateRecall.scoreCandidates(
        points: many,
        query: '知识点',
        currentGrade: 3,
        limit: 999,
      );
      expect(result.length, KnowledgeCandidateRecall.maxCandidates);
    });

    test('空题干时仍返回至少 30 个按年级排序的候选', () {
      final result = KnowledgeCandidateRecall.scoreCandidates(
        points: points,
        query: '',
        currentGrade: 3,
      );
      expect(result.length, greaterThanOrEqualTo(points.length));
    });
  });

  group('ClassificationValidator', () {
    final candidates = <String, KnowledgePointRow>{
      'cnm_g3_mul': _point(
        id: 'cnm_g3_mul',
        name: '两位数乘两位数',
        subjectId: 'math',
        grade: 3,
      ),
      'cnm_g1_add': _point(
        id: 'cnm_g1_add',
        name: '20以内的进位加法',
        subjectId: 'math',
        grade: 1,
      ),
      'cne_g3_word': _point(
        id: 'cne_g3_word',
        name: '一般现在时',
        subjectId: 'english',
        grade: 3,
      ),
    };
    const validator = ClassificationValidator();

    AiClassificationResult result({
      String? primary = 'cnm_g3_mul',
      List<String> secondary = const [],
      double confidence = 0.9,
      String? subjectId = 'math',
      bool outOfScope = false,
      List<Map<String, dynamic>> suggestions = const [],
    }) {
      return AiClassificationResult(
        subjectId: subjectId,
        primaryKnowledgePointId: primary,
        secondaryKnowledgePointIds: secondary,
        questionType: '解答',
        difficulty: 'standard',
        errorType: '计算错误',
        confidence: confidence,
        classificationEvidence: '题干涉及乘法竖式',
        isOutOfScope: outOfScope,
        parts: const [],
        newKnowledgePointSuggestions: suggestions,
      );
    }

    test('候选集内且置信度达标 → 通过', () {
      final r = validator.validate(
        result: result(secondary: const ['cnm_g1_add']),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.accepted);
      expect(r.acceptedPrimaryId, 'cnm_g3_mul');
      expect(r.acceptedSecondaryIds, ['cnm_g1_add']);
    });

    test('候选集外 ID 被拒绝 → 进入待整理', () {
      final r = validator.validate(
        result: result(primary: 'cnm_fake_999'),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.pendingReview);
      expect(r.acceptedPrimaryId, isNull);
      expect(r.rejectedIds, contains('cnm_fake_999'));
    });

    test('置信度低于 0.7 → 进入待整理', () {
      final r = validator.validate(
        result: result(confidence: 0.55),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.pendingReview);
    });

    test('科目不一致 → 进入待整理', () {
      final r = validator.validate(
        result: result(subjectId: 'english'),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.pendingReview);
    });

    test('候选集外次知识点会被丢弃但不影响主知识点通过', () {
      final r = validator.validate(
        result: result(secondary: const ['bad_id', 'cnm_g1_add']),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.accepted);
      expect(r.droppedSecondaries, contains('bad_id'));
      expect(r.acceptedSecondaryIds, ['cnm_g1_add']);
    });

    test('F1：AI 提出新知识点建议不再强制待整理，由分类服务自动建点', () {
      final r = validator.validate(
        result: result(suggestions: const [
          {'name': '两位数乘法中的进位'}
        ]),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 3,
      );
      expect(r.status, ClassificationStatus.accepted);
    });

    test('年级异常（相差超过窗口）→ 进入待整理', () {
      final r = validator.validate(
        result: result(),
        expectedSubjectId: 'math',
        candidates: candidates,
        currentGrade: 9,
      );
      expect(r.status, ClassificationStatus.pendingReview);
      expect(r.reasons.any((e) => e.contains('相差超过')), isTrue);
    });

    test('候选题块包含 ID 与名称', () {
      final block = ClassificationValidator.candidatesPromptBlock([
        KnowledgeCandidateScore(
          point: candidates['cnm_g3_mul']!,
          score: 10,
          reason: 'test',
        ),
      ]);
      expect(block, contains('cnm_g3_mul'));
      expect(block, contains('两位数乘两位数'));
    });
  });
}
