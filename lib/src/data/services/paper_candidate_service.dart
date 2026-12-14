import 'dart:convert';

import 'package:drift/drift.dart';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';
import 'package:smart_wrong_notebook/src/domain/services/seed_answer_judge.dart';

/// 7.8：按蓝图范围从本地数据库构建组卷候选集。
///
/// 候选来源（与任务清单一致）：
/// - `original`：用户录入的原题（question_records + question_knowledge_points）；
/// - `variant`：举一反三生成的变式题（generated_exercises）；
/// - `seed`：内置知识点种子题（seed_questions）；
/// - `diagnostic`：知识点诊断题（knowledge_points.diagnostic_question_json）。
///
/// 每道候选都携带一份可离线保存的题目快照，并附带最近作答 / 组卷使用 /
/// 掌握度 / 复习计划等统计，供 [PaperItemSelector] 计算选题优先级。
class PaperCandidateService {
  PaperCandidateService(this.db);

  final AppDatabase db;

  Future<List<PaperCandidate>> loadCandidates(PaperBlueprint blueprint) async {
    final scopePoints = await _loadScopePoints(blueprint);
    if (scopePoints.isEmpty) return const <PaperCandidate>[];
    final pointIds = scopePoints.map((p) => p.id).toSet();
    final pointName = {for (final p in scopePoints) p.id: p.name};
    final pointUnit = {for (final p in scopePoints) p.id: p.unitId};

    // ---- 掌握度 / 复习计划 ----
    final masteryRows = await (db.select(db.knowledgeMastery)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final masteryScore = {
      for (final row in masteryRows) row.knowledgePointId: row.score,
    };
    final scheduleRows = await (db.select(db.knowledgePointSchedules)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    final scheduleByPoint = {
      for (final row in scheduleRows) row.knowledgePointId: row,
    };

    // ---- 原题关联 ----
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.knowledgePointId.isIn(pointIds)))
        .get();
    // 同一道题可能关联多个知识点，这里只保留主考点（role 优先 primary，
    // 其次 confidence 高、更新时间新）作为原题归属，避免重复出题。
    final linkByQuestion = <String, QuestionKnowledgePointRow>{};
    const roleRank = <String, int>{'primary': 0, 'secondary': 1, 'related': 2};
    for (final link in links) {
      final existing = linkByQuestion[link.questionId];
      if (existing == null || _compareLink(link, existing, roleRank) < 0) {
        linkByQuestion[link.questionId] = link;
      }
    }
    var questionIds = linkByQuestion.keys.toList();

    // ---- 变式题（generated_exercises） ----
    final exerciseClauses = <Expression<bool>>[];
    if (pointIds.isNotEmpty) {
      exerciseClauses.add(db.generatedExercises.knowledgePointId.isIn(pointIds));
    }
    if (questionIds.isNotEmpty) {
      exerciseClauses.add(db.generatedExercises.questionId.isIn(questionIds));
    }
    final exerciseQuery = db.select(db.generatedExercises);
    if (exerciseClauses.isNotEmpty) {
      exerciseQuery.where((_) => exerciseClauses.reduce((a, b) => a | b));
    }
    final exercises = await exerciseQuery.get();
    final exerciseIds = exercises.map((e) => e.id).toList();

    // ---- 种子题 ----
    final seeds = await (db.select(db.seedQuestions)
          ..where((t) => t.topicId.isIn(pointIds) & t.isActive.equals(true)))
        .get();
    final seedIds = seeds.map((s) => s.id).toList();

    // ---- 原题记录 ----
    final directQuestions = questionIds.isEmpty
        ? const <QuestionRecord>[]
        : await (db.select(db.questionRecords)
              ..where((t) => t.id.isIn(questionIds) & t.deletedAt.isNull()))
            .get();
    // 7.15：材料题的多个小问共享 material_id，组卷时整组进入候选集；
    // 只要材料中至少一个小问关联到蓝图知识点，就把同材料的其它小问一并载入。
    final initialMaterialIds = <String>{
      for (final q in directQuestions)
        if ((q.materialId ?? '').trim().isNotEmpty) q.materialId!.trim(),
    };
    final questionById = <String, QuestionRecord>{
      for (final q in directQuestions) q.id: q,
    };
    if (initialMaterialIds.isNotEmpty) {
      final siblings = await (db.select(db.questionRecords)
            ..where((t) =>
                t.materialId.isIn(initialMaterialIds) & t.deletedAt.isNull()))
          .get();
      for (final q in siblings) {
        questionById.putIfAbsent(q.id, () => q);
      }
    }
    final allQuestions = questionById.values.toList();
    questionIds = allQuestions.map((q) => q.id).toList();
    final materialKp = <String, String>{};
    for (final q in allQuestions) {
      final mid = (q.materialId ?? '').trim();
      if (mid.isEmpty) continue;
      final link = linkByQuestion[q.id];
      if (link != null && pointIds.contains(link.knowledgePointId)) {
        materialKp.putIfAbsent(mid, () => link.knowledgePointId);
      }
    }
    final materialIds = <String>{...initialMaterialIds};
    final materials = await _loadMaterialSnapshots(materialIds);

    // ---- 最近作答 / 组卷使用统计 ----
    final attempts = await _loadAttempts(
      questionIds: questionIds,
      seedIds: seedIds,
      exerciseIds: exerciseIds,
    );
    final attemptsByQuestion = <String, List<AttemptRow>>{};
    final attemptsBySeed = <String, List<AttemptRow>>{};
    final attemptsByExercise = <String, List<AttemptRow>>{};
    for (final a in attempts) {
      if (a.questionId != null) {
        attemptsByQuestion.putIfAbsent(a.questionId!, () => []).add(a);
      }
      if (a.seedQuestionId != null) {
        attemptsBySeed.putIfAbsent(a.seedQuestionId!, () => []).add(a);
      }
      if (a.exerciseId != null) {
        attemptsByExercise.putIfAbsent(a.exerciseId!, () => []).add(a);
      }
    }
    final paperItems = await _loadPaperItems(
      questionIds: questionIds,
      seedIds: seedIds,
      pointIds: pointIds,
    );
    final papersByQuestion = <String, int>{};
    final papersBySeed = <String, int>{};
    for (final item in paperItems) {
      if (item.questionId != null) {
        papersByQuestion[item.questionId!] =
            (papersByQuestion[item.questionId!] ?? 0) + 1;
      }
      if (item.seedQuestionId != null) {
        papersBySeed[item.seedQuestionId!] =
            (papersBySeed[item.seedQuestionId!] ?? 0) + 1;
      }
    }

    final out = <PaperCandidate>[];

    // 1) 原题
    for (final question in allQuestions) {
      final linked = linkByQuestion[question.id];
      final mid = (question.materialId ?? '').trim();
      String? kpId = linked != null && pointIds.contains(linked.knowledgePointId)
          ? linked.knowledgePointId
          : null;
      kpId ??= materialKp[mid];
      if (kpId == null) continue;
      final analysis = _parseAnalysis(question.aiAnalysisJson);
      final prompt = _originalPrompt(question, analysis);
      if (prompt.isEmpty) continue;
      final answer = (analysis?.finalAnswer ?? '').trim();
      final explanation = _originalExplanation(analysis);
      final questionType = _normalizeQuestionType(question.questionType) ??
          _guessQuestionType(prompt, answer);
      final options = questionType == 'choice'
          ? _extractOptions(prompt)
          : const <Map<String, String>>[];
      final material = materials[mid];
      final snapshot = <String, dynamic>{
        'prompt': prompt,
        'options': options,
        'answer': answer,
        'explanation': explanation,
        'questionType': questionType,
        'difficulty': PaperSnapshot.normalizeDifficulty(question.difficulty),
        'knowledgePointId': kpId,
        'knowledgePointName': pointName[kpId] ?? '',
        'source': 'original',
        'questionId': question.id,
        'imagePath': question.originalImagePath,
        if (mid.isNotEmpty) 'materialId': mid,
        if (material != null) 'material': material,
      };
      final stats = _attemptStats(attemptsByQuestion[question.id]);
      final schedule = scheduleByPoint[kpId];
      out.add(PaperCandidate(
        source: 'original',
        questionId: question.id,
        knowledgePointId: kpId,
        difficulty: PaperSnapshot.normalizeDifficulty(question.difficulty),
        questionType: questionType,
        lastAttemptAt: stats.lastAt,
        lastCorrect: stats.lastCorrect,
        attemptCount: stats.count,
        paperUseCount: papersByQuestion[question.id] ?? 0,
        nextReviewAt: schedule?.nextReviewAt,
        masteryScore: masteryScore[kpId] ?? 0.5,
        unitId: pointUnit[kpId],
        materialId: mid.isEmpty ? null : mid,
        prompt: prompt,
        answer: answer,
        snapshot: snapshot,
      ));
    }

    // 2) 变式题
    for (final exercise in exercises) {
      if (exercise.qualityStatus == 'stale_analysis') continue;
      var kpId = exercise.knowledgePointId;
      if (kpId == null || !pointIds.contains(kpId)) {
        kpId = linkByQuestion[exercise.questionId]?.knowledgePointId;
      }
      if (kpId == null || !pointIds.contains(kpId)) continue;
      final prompt = exercise.question.trim();
      if (prompt.isEmpty || exercise.answer.trim().isEmpty) continue;
      final options = _decodeExerciseOptions(exercise.optionsJson);
      final questionType = options.isNotEmpty
          ? 'choice'
          : _guessQuestionType(prompt, exercise.answer);
      final origin = questionById[exercise.questionId];
      final originMaterialId = (origin?.materialId ?? '').trim();
      final isMaterialRequestion =
          exercise.generationMode == 'materialRequestion' &&
              originMaterialId.isNotEmpty;
      final originMaterial =
          isMaterialRequestion ? materials[originMaterialId] : null;
      final snapshot = <String, dynamic>{
        'prompt': prompt,
        'options': options,
        'answer': exercise.answer.trim(),
        'explanation': (exercise.explanation ?? '').trim(),
        'questionType': questionType,
        'difficulty': PaperSnapshot.normalizeDifficulty(exercise.difficulty),
        'knowledgePointId': kpId,
        'knowledgePointName': pointName[kpId] ?? '',
        'source': 'variant',
        'exerciseId': exercise.id,
        'originalQuestionId': exercise.questionId,
        'diagramDataJson': exercise.diagramDataJson,
        'generationMode': exercise.generationMode,
        if (isMaterialRequestion) 'materialId': originMaterialId,
        if (originMaterial != null) 'material': originMaterial,
      };
      final stats = _attemptStats(attemptsByExercise[exercise.id]);
      final schedule = scheduleByPoint[kpId];
      out.add(PaperCandidate(
        source: 'variant',
        exerciseId: exercise.id,
        knowledgePointId: kpId,
        difficulty: PaperSnapshot.normalizeDifficulty(exercise.difficulty),
        questionType: questionType,
        lastAttemptAt: stats.lastAt,
        lastCorrect: stats.lastCorrect,
        attemptCount: stats.count,
        paperUseCount: 0,
        nextReviewAt: schedule?.nextReviewAt,
        masteryScore: masteryScore[kpId] ?? 0.5,
        unitId: pointUnit[kpId],
        materialId: isMaterialRequestion ? originMaterialId : null,
        prompt: prompt,
        answer: exercise.answer.trim(),
        snapshot: snapshot,
      ));
    }

    // 3) 种子题
    for (final seed in seeds) {
      final kpId = seed.topicId;
      if (!pointIds.contains(kpId)) continue;
      final prompt = seed.prompt.trim();
      if (prompt.isEmpty) continue;
      final choices = SeedAnswerJudge.decodeChoices(seed.choicesJson);
      final options = choices
          .map((c) => <String, String>{'key': c.key, 'text': c.text})
          .toList();
      final questionType = _seedQuestionType(seed.type, options.isNotEmpty);
      final allowAccept = SeedAnswerJudge.decodeAccept(seed.acceptJson);
      final difficulty = PaperSnapshot.normalizeDifficulty(seed.difficulty);
      final snapshot = <String, dynamic>{
        'prompt': prompt,
        'options': options,
        'answer': (seed.answer ?? '').trim(),
        'explanation': seed.explanation.trim(),
        'questionType': questionType,
        'difficulty': difficulty,
        'knowledgePointId': kpId,
        'knowledgePointName': pointName[kpId] ?? '',
        'source': 'seed',
        'seedQuestionId': seed.id,
        'accept': allowAccept,
        'unordered': seed.unordered,
        'verify': seed.verify,
        'percent': seed.percent,
      };
      final stats = _attemptStats(attemptsBySeed[seed.id]);
      final schedule = scheduleByPoint[kpId];
      out.add(PaperCandidate(
        source: 'seed',
        seedQuestionId: seed.id,
        knowledgePointId: kpId,
        difficulty: difficulty,
        questionType: questionType,
        lastAttemptAt: stats.lastAt,
        lastCorrect: stats.lastCorrect,
        attemptCount: stats.count,
        paperUseCount: papersBySeed[seed.id] ?? 0,
        nextReviewAt: schedule?.nextReviewAt,
        masteryScore: masteryScore[kpId] ?? 0.5,
        unitId: pointUnit[kpId],
        prompt: prompt,
        answer: (seed.answer ?? '').trim(),
        snapshot: snapshot,
      ));
    }

    // 4) 诊断题
    for (final point in scopePoints) {
      final raw = point.diagnosticQuestionJson;
      if (raw == null || raw.trim().isEmpty) continue;
      Map<String, dynamic> data;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        data = Map<String, dynamic>.from(decoded);
      } catch (_) {
        continue;
      }
      final prompt = ((data['question'] ?? data['prompt'] ?? '') as Object?)
          .toString()
          .trim();
      final answer = ((data['answer'] ?? '') as Object?).toString().trim();
      if (prompt.isEmpty) continue;
      final rawOptions = data['choices'] ?? data['options'];
      final options = <Map<String, String>>[];
      if (rawOptions is List) {
        for (var i = 0; i < rawOptions.length; i++) {
          final item = rawOptions[i];
          if (item is Map) {
            options.add(<String, String>{
              'key': (item['key'] ?? String.fromCharCode(65 + i)).toString(),
              'text': (item['text'] ?? '').toString(),
            });
          } else if (item != null) {
            options.add(<String, String>{
              'key': String.fromCharCode(65 + i),
              'text': item.toString(),
            });
          }
        }
      }
      final questionType = options.isNotEmpty ? 'choice' : 'fill';
      final snapshot = <String, dynamic>{
        'prompt': prompt,
        'options': options,
        'answer': answer,
        'explanation': (data['explanation'] ?? '').toString(),
        'questionType': questionType,
        'difficulty': 'basic',
        'knowledgePointId': point.id,
        'knowledgePointName': point.name,
        'source': 'diagnostic',
      };
      final schedule = scheduleByPoint[point.id];
      out.add(PaperCandidate(
        source: 'diagnostic',
        knowledgePointId: point.id,
        difficulty: 'basic',
        questionType: questionType,
        lastAttemptAt: null,
        lastCorrect: null,
        attemptCount: 0,
        paperUseCount: 0,
        nextReviewAt: schedule?.nextReviewAt,
        masteryScore: masteryScore[point.id] ?? 0.5,
        unitId: point.unitId,
        prompt: prompt,
        answer: answer,
        snapshot: snapshot,
      ));
    }

    return out;
  }

  Future<Map<String, Map<String, dynamic>>> _loadMaterialSnapshots(
      Set<String> materialIds) async {
    if (materialIds.isEmpty) return const <String, Map<String, dynamic>>{};
    final rows = await (db.select(db.stimulusMaterials)
          ..where((t) => t.id.isIn(materialIds)))
        .get();
    final pageRows = await (db.select(db.materialPages)
          ..where((t) => t.materialId.isIn(materialIds)))
        .get();
    final pagesByMaterial = <String, List<Map<String, dynamic>>>{};
    for (final page in pageRows) {
      pagesByMaterial.putIfAbsent(page.materialId, () => []).add(<String, dynamic>{
        'id': page.id,
        'pageOrder': page.pageOrder,
        'imagePath': page.imagePath,
        'ocrText': page.ocrText,
        'recognitionStatus': page.recognitionStatus,
      });
    }
    for (final list in pagesByMaterial.values) {
      list.sort((a, b) =>
          (a['pageOrder'] as int? ?? 0).compareTo(b['pageOrder'] as int? ?? 0));
    }
    final out = <String, Map<String, dynamic>>{};
    for (final m in rows) {
      out[m.id] = <String, dynamic>{
        'id': m.id,
        'title': m.title,
        'materialType': m.materialType,
        'language': m.language,
        'text': m.ocrText,
        'ocrStatus': m.ocrStatus,
        'pages': pagesByMaterial[m.id] ?? const <Map<String, dynamic>>[],
      };
    }
    return out;
  }

  Future<List<KnowledgePointRow>> _loadScopePoints(
      PaperBlueprint blueprint) async {
    final scopeIds = <String>{
      ...blueprint.knowledgePointIds,
      ...blueprint.weakPointIds,
    };
    final query = db.select(db.knowledgePoints);
    if (scopeIds.isNotEmpty) {
      query.where((t) => t.id.isIn(scopeIds));
    } else {
      query.where((t) => t.subjectId.equals(blueprint.subjectId));
      final grade = blueprint.grade;
      if (grade != null) {
        query.where((t) => t.grade.equals(grade));
      }
      final semester = blueprint.semester;
      if (semester != null && semester.trim().isNotEmpty) {
        query.where((t) => t.semester.equals(semester));
      }
    }
    return query.get();
  }

  Future<List<AttemptRow>> _loadAttempts({
    required List<String> questionIds,
    required List<String> seedIds,
    required List<String> exerciseIds,
  }) async {
    final clauses = <Expression<bool>>[];
    if (questionIds.isNotEmpty) {
      clauses.add(db.attempts.questionId.isIn(questionIds));
    }
    if (seedIds.isNotEmpty) {
      clauses.add(db.attempts.seedQuestionId.isIn(seedIds));
    }
    if (exerciseIds.isNotEmpty) {
      clauses.add(db.attempts.exerciseId.isIn(exerciseIds));
    }
    if (clauses.isEmpty) return const <AttemptRow>[];
    final query = db.select(db.attempts);
    query.where((_) => clauses.reduce((a, b) => a | b));
    return query.get();
  }

  Future<List<PaperItemRow>> _loadPaperItems({
    required List<String> questionIds,
    required List<String> seedIds,
    required Set<String> pointIds,
  }) async {
    final clauses = <Expression<bool>>[];
    if (questionIds.isNotEmpty) {
      clauses.add(db.paperItems.questionId.isIn(questionIds));
    }
    if (seedIds.isNotEmpty) {
      clauses.add(db.paperItems.seedQuestionId.isIn(seedIds));
    }
    if (pointIds.isNotEmpty) {
      clauses.add(db.paperItems.knowledgePointId.isIn(pointIds));
    }
    final query = db.select(db.paperItems);
    if (clauses.isNotEmpty) {
      query.where((_) => clauses.reduce((a, b) => a | b));
    }
    return query.get();
  }

  ({DateTime? lastAt, bool? lastCorrect, int count}) _attemptStats(
      List<AttemptRow>? rows) {
    if (rows == null || rows.isEmpty) {
      return (lastAt: null, lastCorrect: null, count: 0);
    }
    final sorted = [...rows]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
    final last = sorted.last;
    return (lastAt: last.createdAt, lastCorrect: last.isCorrect, count: rows.length);
  }

  int _compareLink(QuestionKnowledgePointRow a, QuestionKnowledgePointRow b,
      Map<String, int> roleRank) {
    final rankA = roleRank[a.role] ?? 3;
    final rankB = roleRank[b.role] ?? 3;
    if (rankA != rankB) return rankA.compareTo(rankB);
    final conf = b.confidence.compareTo(a.confidence);
    if (conf != 0) return conf;
    return b.updatedAt.compareTo(a.updatedAt);
  }

  AnalysisResult? _parseAnalysis(String? json) {
    if (json == null || json.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) {
        return AnalysisResult.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // 旧数据可能不是完整的分析 JSON，忽略。
    }
    return null;
  }

  String _originalPrompt(QuestionRecord row, AnalysisResult? analysis) {
    final reconstructed = analysis?.reconstructedQuestionText.trim() ?? '';
    if (reconstructed.isNotEmpty) return reconstructed;
    final corrected = row.correctedText.trim();
    if (corrected.isNotEmpty) return corrected;
    return row.originalText.trim();
  }

  String _originalExplanation(AnalysisResult? analysis) {
    if (analysis == null) return '';
    final parts = <String>[
      ...analysis.steps.where((s) => s.trim().isNotEmpty),
      if (analysis.finalAnswerDerivation.trim().isNotEmpty)
        analysis.finalAnswerDerivation.trim(),
    ];
    return parts.join('\n');
  }

  String? _normalizeQuestionType(String? value) {
    final v = (value ?? '').trim().toLowerCase();
    if (v == 'choice' || v == 'single_choice' || v == 'multi_choice') {
      return 'choice';
    }
    if (v == 'fill' ||
        v == 'blank' ||
        v == 'numeric' ||
        v == 'number' ||
        v == 'judge' ||
        v == 'true_false') {
      return 'fill';
    }
    if (v == 'solution' || v == 'essay' || v == 'short_answer') {
      return 'solution';
    }
    return null;
  }

  String _seedQuestionType(String type, bool hasOptions) {
    final normalized = _normalizeQuestionType(type);
    if (normalized != null) return normalized;
    if (hasOptions) return 'choice';
    if (type == 'short' || type == 'self') {
      return type == 'self' ? 'solution' : 'fill';
    }
    return 'fill';
  }

  String _guessQuestionType(String prompt, String answer) {
    if (_extractOptions(prompt).isNotEmpty) return 'choice';
    if (prompt.contains('____') ||
        prompt.contains('___') ||
        prompt.contains('（ ）') ||
        prompt.contains('( )')) {
      return 'fill';
    }
    final trimmedAnswer = answer.trim();
    if (trimmedAnswer.isNotEmpty &&
        trimmedAnswer.length <= 16 &&
        !prompt.contains('证明') &&
        !prompt.contains('解答') &&
        !prompt.contains('说明理由')) {
      return 'fill';
    }
    return 'solution';
  }

  List<Map<String, String>> _extractOptions(String prompt) {
    final options = <Map<String, String>>[];
    final regex = RegExp(r'(?:^|\n)\s*([A-D])[\.、．)）]\s*([^\n]+)');
    for (final match in regex.allMatches(prompt)) {
      options.add(<String, String>{
        'key': match.group(1)!,
        'text': match.group(2)!.trim(),
      });
    }
    return options;
  }

  List<Map<String, String>> _decodeExerciseOptions(String? optionsJson) {
    if (optionsJson == null || optionsJson.trim().isEmpty) {
      return const <Map<String, String>>[];
    }
    try {
      final decoded = jsonDecode(optionsJson);
      if (decoded is! List) return const <Map<String, String>>[];
      final out = <Map<String, String>>[];
      for (var i = 0; i < decoded.length; i++) {
        final item = decoded[i];
        if (item is Map) {
          final text = (item['text'] ?? item['value'] ?? '').toString();
          final key = (item['key'] ?? String.fromCharCode(65 + i)).toString();
          if (text.trim().isEmpty) continue;
          out.add(<String, String>{'key': key, 'text': text});
        } else if (item != null) {
          final text = item.toString().trim();
          if (text.isEmpty) continue;
          final match =
              RegExp(r'^([A-D])[\.、．)）]\s*(.*)$').firstMatch(text);
          if (match != null) {
            out.add(<String, String>{
              'key': match.group(1)!,
              'text': match.group(2)!,
            });
          } else {
            out.add(<String, String>{
              'key': String.fromCharCode(65 + i),
              'text': text,
            });
          }
        }
      }
      return out;
    } catch (_) {
      return const <Map<String, String>>[];
    }
  }
}
