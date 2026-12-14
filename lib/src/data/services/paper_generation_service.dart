import 'dart:math';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';
import 'package:smart_wrong_notebook/src/domain/services/paper_snapshot.dart';

import 'paper_candidate_service.dart';
import 'paper_repository.dart';

/// 7.8–7.10：组卷生成结果。
class PaperGenerationResult {
  const PaperGenerationResult({
    required this.paper,
    required this.selection,
    required this.candidates,
  });

  final PaperRow paper;
  final PaperSelection selection;
  final List<PaperCandidate> candidates;

  List<PaperSelectedItem> get items => selection.items;
}

/// 7.10：变式题位复用「举一反三」生成与校验管线。
///
/// 当蓝图要求变式题（`sourceRatios['variant'] > 0`），而本地已有变式题不足时，
/// 对薄弱知识点 / 所选知识点下的原题调用 AI 举一反三生成，经过 AI 服务内部的
/// 校验（答案完整性、去重、自相矛盾过滤等）后转为题目快照进入候选集。
/// 生成失败时静默跳过，由后续选题按缺失原因提示，不阻塞原题/种子题组卷。
class PaperVariantFiller {
  PaperVariantFiller({
    required this.db,
    this.aiService,
    required this.loadQuestion,
  });

  final AppDatabase db;
  final AiAnalysisService? aiService;
  final Future<QuestionRecord?> Function(String questionId) loadQuestion;

  Future<List<PaperCandidate>> fill(
    PaperBlueprint blueprint,
    List<PaperCandidate> existing, {
    bool force = false,
  }) async {
    final ratio = blueprint.sourceRatios['variant'] ?? 0;
    final target = force ? blueprint.totalQuestions : (blueprint.totalQuestions * ratio).ceil();
    if (target <= 0) return const <PaperCandidate>[];
    var need = target - existing.where((c) => c.source == 'variant').length;
    if (need <= 0) return const <PaperCandidate>[];
    final pointIds = <String>{
      ...blueprint.weakPointIds,
      ...blueprint.knowledgePointIds,
    }.toList();
    if (pointIds.isEmpty) return const <PaperCandidate>[];
    final added = <PaperCandidate>[];
    final triedQuestions = <String>{};
    final ai = aiService;
    if (ai == null) return const <PaperCandidate>[];
    for (final kpId in pointIds) {
      if (need <= 0) break;
      final links = await (db.select(db.questionKnowledgePoints)
            ..where((t) => t.knowledgePointId.equals(kpId)))
          .get();
      for (final link in links) {
        if (need <= 0) break;
        if (!triedQuestions.add(link.questionId)) continue;
        final question = await loadQuestion(link.questionId);
        if (question == null) continue;
        try {
          final questionMaterialId = (question.materialId ?? '').trim();
          final isMaterialQuestion = questionMaterialId.isNotEmpty;
          final generated = isMaterialQuestion
              ? await ai.generateMaterialExercisesForQuestion(
                  question,
                  mode: ExerciseGenerationMode.materialRequestion,
                )
              : await ai.generateExercisesForQuestion(question);
          var produced = 0;
          for (final exercise in generated) {
            if (need <= 0) break;
            final prompt = exercise.question.trim();
            final answer = exercise.answer.trim();
            if (prompt.isEmpty || answer.isEmpty) continue;
            final options = _optionsFromExercise(exercise.options);
            final questionType = options.isNotEmpty
                ? 'choice'
                : (answer.length <= 16 ? 'fill' : 'solution');
            final difficulty =
                PaperSnapshot.normalizeDifficulty(exercise.difficulty);
            final snapshot = <String, dynamic>{
              'prompt': prompt,
              'options': options,
              'answer': answer,
              'explanation': exercise.explanation.trim(),
              'questionType': questionType,
              'difficulty': difficulty,
              'knowledgePointId': kpId,
              'source': 'variant',
              'originalQuestionId': question.id,
              'explanationSource': 'followUp',
              if (isMaterialQuestion) 'materialId': questionMaterialId,
              if (isMaterialQuestion)
                'generationMode': exercise.generationMode.name,
            };
            added.add(PaperCandidate(
              source: 'variant',
              knowledgePointId: kpId,
              difficulty: difficulty,
              questionType: questionType,
              prompt: prompt,
              answer: answer,
              snapshot: snapshot,
              masteryScore: 0.5,
            ));
            produced++;
            need--;
          }
          if (produced > 0) break; // 该知识点已生成，换下一个知识点。
        } catch (_) {
          // AI 未配置 / 网络失败 / 校验未通过：跳过该题，继续尝试其它题。
        }
      }
    }
    return added;
  }

  List<Map<String, String>> _optionsFromExercise(List<String>? rawOptions) {
    if (rawOptions == null || rawOptions.isEmpty) {
      return const <Map<String, String>>[];
    }
    final out = <Map<String, String>>[];
    for (var i = 0; i < rawOptions.length; i++) {
      final text = rawOptions[i].trim();
      if (text.isEmpty) continue;
      final match = RegExp(r'^([A-D])[\.、．)）]\s*(.*)$').firstMatch(text);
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
    return out;
  }
}

/// 7.8–7.10：蓝图 → 候选 → 选题 → 持久化试卷。
class PaperGenerationService {
  PaperGenerationService(
    this.db, {
    PaperCandidateService? candidateService,
    PaperRepository? repository,
    DateTime Function()? clock,
  })  : _candidates = candidateService ?? PaperCandidateService(db),
        _repository = repository ?? PaperRepository(db, clock: clock),
        _clock = clock ?? DateTime.now;

  final AppDatabase db;
  final PaperCandidateService _candidates;
  final PaperRepository _repository;
  final DateTime Function() _clock;

  Future<PaperGenerationResult> generate({
    required PaperBlueprint blueprint,
    PaperVariantFiller? variantFiller,
    Random? random,
  }) async {
    var pool = await _candidates.loadCandidates(blueprint);
    if (variantFiller != null) {
      final added = await variantFiller.fill(blueprint, pool);
      if (added.isNotEmpty) pool = <PaperCandidate>[...pool, ...added];
    }
    final selection =
        PaperItemSelector.select(blueprint, pool, now: _clock(), random: random);
    final paper = await _repository.createPaper(
      blueprint: blueprint,
      items: selection.items,
      source: 'generated',
      status: selection.isComplete ? 'ready' : 'draft',
      note: selection.missingReason ?? '',
    );
    return PaperGenerationResult(
      paper: paper,
      selection: selection,
      candidates: pool,
    );
  }

  /// 7.11：A/B 平行卷。B 卷从候选池中排除 A 卷已选题目（按题目身份），
  /// 避免同一道题在两份卷中重复出现；试卷标题自动追加「（A 卷）/（B 卷）」。
  Future<List<PaperGenerationResult>> generateParallelPair({
    required PaperBlueprint blueprint,
    PaperVariantFiller? variantFiller,
    Random? random,
  }) async {
    var pool = await _candidates.loadCandidates(blueprint);
    if (variantFiller != null) {
      final added = await variantFiller.fill(blueprint, pool);
      if (added.isNotEmpty) pool = <PaperCandidate>[...pool, ...added];
    }
    final selectionA =
        PaperItemSelector.select(blueprint, pool, now: _clock(), random: random);
    final usedIdentity = <String>{
      for (final item in selectionA.items) item.candidate.identity,
    };
    final poolB = pool
        .where((c) => !usedIdentity.contains(c.identity))
        .toList(growable: false);
    final selectionB =
        PaperItemSelector.select(blueprint, poolB, now: _clock(), random: random);
    final blueprintA = _withTitle(blueprint, '${blueprint.title}（A 卷）');
    final blueprintB = _withTitle(blueprint, '${blueprint.title}（B 卷）');
    final paperA = await _repository.createPaper(
      blueprint: blueprintA,
      items: selectionA.items,
      source: 'parallel',
      status: selectionA.isComplete ? 'ready' : 'draft',
      note: selectionA.missingReason ?? '',
    );
    final paperB = await _repository.createPaper(
      blueprint: blueprintB,
      items: selectionB.items,
      source: 'parallel',
      status: selectionB.isComplete ? 'ready' : 'draft',
      note: selectionB.missingReason ?? '',
    );
    return <PaperGenerationResult>[
      PaperGenerationResult(
        paper: paperA,
        selection: selectionA,
        candidates: pool,
      ),
      PaperGenerationResult(
        paper: paperB,
        selection: selectionB,
        candidates: poolB,
      ),
    ];
  }

  PaperBlueprint _withTitle(PaperBlueprint blueprint, String title) {
    return PaperBlueprint.fromJson(<String, dynamic>{
      ...blueprint.toJson(),
      'title': title,
    });
  }
}
