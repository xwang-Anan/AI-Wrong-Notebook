import 'dart:math';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/generated_exercise.dart';
import 'package:smart_wrong_notebook/src/domain/models/exercise_generation_spec.dart';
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
    this.errors = const <String>[],
  });

  final PaperRow paper;
  final PaperSelection selection;
  final List<PaperCandidate> candidates;

  /// G5：补题/生成过程中的可见失败（不静默丢弃）。
  final List<String> errors;

  List<PaperSelectedItem> get items => selection.items;
}

/// 7.10：变式题位复用「举一反三」生成与校验管线。
///
/// 当蓝图要求变式题（`sourceRatios['variant'] > 0`），而本地已有变式题不足时，
/// 对薄弱知识点 / 所选知识点下的原题调用 AI 举一反三生成，经过 AI 服务内部的
/// 校验（答案完整性、去重、自相矛盾过滤等）后转为题目快照进入候选集。
/// 生成失败时把原因写入 [failures] 并由页面展示，不静默丢弃；已生成的题仍可入选。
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
    int? shortfall,
    List<String>? failures,
    void Function(int completed, int total)? onProgress,
  }) async {
    final ratio = blueprint.sourceRatios['variant'] ?? 0;
    final ratioTarget = force
        ? blueprint.totalQuestions
        : (blueprint.totalQuestions * ratio).ceil();
    final existingVariants =
        existing.where((c) => c.source == 'variant').length;
    final shortage = shortfall ??
        (blueprint.totalQuestions - existing.length)
            .clamp(0, blueprint.totalQuestions);
    // G5：比例目标与候选缺口取较大值，候选不足时自动补足变式题。
    final target = ratioTarget > existingVariants + shortage
        ? ratioTarget
        : existingVariants + shortage;
    if (target <= 0) return const <PaperCandidate>[];
    var need = target - existingVariants;
    if (need <= 0) return const <PaperCandidate>[];
    final totalNeed = need;
    final pointIds = <String>{
      ...blueprint.knowledgePointIds,
      ...existing.map((c) => c.knowledgePointId),
    }.toList();
    pointIds.removeWhere((id) => id == 'pending_classification');
    if (pointIds.isEmpty) {
      failures?.add('无法自动补题：没有可用的知识点');
      return const <PaperCandidate>[];
    }
    final ai = aiService;
    if (ai == null) {
      failures?.add('无法自动补题：AI 未配置');
      return const <PaperCandidate>[];
    }
    final added = <PaperCandidate>[];
    final triedQuestions = <String>{};
    final seenPrompts = <String>{
      for (final c in existing)
        if (c.prompt.trim().isNotEmpty) c.prompt.trim(),
    };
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
          for (final exercise in generated) {
            if (need <= 0) break;
            if (exercise.effectiveGenerationLevel ==
                ExerciseGenerationLevel.originalRetry) {
              continue;
            }
            final prompt = exercise.question.trim();
            final answer = exercise.answer.trim();
            if (prompt.isEmpty || answer.isEmpty) continue;
            // G5：与候选池已有题目去重，避免同一题干重复入选。
            if (!seenPrompts.add(prompt)) continue;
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
              'generationLevel': exercise.effectiveGenerationLevel.name,
              if (exercise.id.isNotEmpty) 'exerciseId': exercise.id,
              'originalQuestionId': question.id,
              'explanationSource': 'followUp',
              if (isMaterialQuestion) 'materialId': questionMaterialId,
              if (isMaterialQuestion)
                'generationMode': exercise.generationMode.name,
            };
            added.add(PaperCandidate(
              source: 'variant',
              exerciseId: exercise.id.isEmpty ? null : exercise.id,
              generationLevel: exercise.effectiveGenerationLevel,
              knowledgePointId: kpId,
              difficulty: difficulty,
              questionType: questionType,
              prompt: prompt,
              answer: answer,
              snapshot: snapshot,
              masteryScore: -1,
            ));
            need--;
          }
        } catch (e) {
          // G5：失败可见，继续尝试其它题，不静默吞掉。
          failures?.add('知识点 $kpId 的题目 ${link.questionId} 举一反三失败：$e');
        }
      }
      onProgress?.call(totalNeed - need, totalNeed);
    }
    if (added.length < totalNeed) {
      failures?.add('自动补题未完成：还需 $totalNeed 题，实际生成 ${added.length} 题');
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
    Set<String> excludedIdentities = const <String>{},
    void Function(String stage, int completed, int total, String? detail)?
        onProgress,
  }) async {
    final errors = <String>[];
    onProgress?.call('loading', 0, blueprint.totalQuestions, '加载候选题目');
    var pool = await _candidates.loadCandidates(blueprint);
    if (excludedIdentities.isNotEmpty) {
      pool = pool
          .where(
              (candidate) => !excludedIdentities.contains(candidate.identity))
          .toList();
    }
    if (variantFiller != null) {
      onProgress?.call('filling', 0, blueprint.totalQuestions, '自动补齐缺口题目');
      final added = await variantFiller.fill(
        blueprint,
        pool,
        failures: errors,
        onProgress: (done, total) =>
            onProgress?.call('filling', done, total, '正在自动补题 $done/$total'),
      );
      if (added.isNotEmpty) pool = <PaperCandidate>[...pool, ...added];
      if (excludedIdentities.isNotEmpty) {
        pool = pool
            .where(
                (candidate) => !excludedIdentities.contains(candidate.identity))
            .toList();
      }
      if (errors.isNotEmpty) {
        onProgress?.call('filling', 0, blueprint.totalQuestions, errors.first);
      }
    }
    onProgress?.call('selecting', 0, blueprint.totalQuestions, '按掌握度与覆盖选题');
    final selection = PaperItemSelector.select(blueprint, pool,
        now: _clock(), random: random);
    onProgress?.call(
        'saving', selection.items.length, blueprint.totalQuestions, '保存试卷');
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
      errors: errors,
    );
  }

  /// 7.11：A/B 平行卷。B 卷从候选池中排除 A 卷已选题目（按题目身份），
  /// 避免同一道题在两份卷中重复出现；试卷标题自动追加「（A 卷）/（B 卷）」。
  Future<List<PaperGenerationResult>> generateParallelPair({
    required PaperBlueprint blueprint,
    PaperVariantFiller? variantFiller,
    Random? random,
    void Function(String stage, int completed, int total, String? detail)?
        onProgress,
  }) async {
    final errorsA = <String>[];
    final errorsB = <String>[];
    final total = blueprint.totalQuestions;
    onProgress?.call('loading', 0, total, '加载候选题目');
    var pool = await _candidates.loadCandidates(blueprint);
    if (variantFiller != null) {
      onProgress?.call('filling', 0, total, 'A 卷自动补齐缺口题目');
      final added = await variantFiller.fill(
        blueprint,
        pool,
        failures: errorsA,
        onProgress: (done, need) =>
            onProgress?.call('filling', done, need, 'A 卷自动补题 $done/$need'),
      );
      if (added.isNotEmpty) pool = <PaperCandidate>[...pool, ...added];
    }
    onProgress?.call('selecting', 0, total, 'A 卷按掌握度与覆盖选题');
    final selectionA = PaperItemSelector.select(blueprint, pool,
        now: _clock(), random: random);
    final usedIdentity = <String>{
      for (final item in selectionA.items) item.candidate.identity,
    };
    final usedPrompts = <String>{
      for (final item in selectionA.items)
        if (item.candidate.prompt.trim().isNotEmpty)
          item.candidate.prompt.trim(),
    };
    final poolB = pool
        .where((c) =>
            !usedIdentity.contains(c.identity) &&
            !usedPrompts.contains(c.prompt.trim()))
        .toList(growable: false);
    var effectivePoolB = poolB;
    if (variantFiller != null && poolB.length < blueprint.totalQuestions) {
      onProgress?.call('filling', 0, total, 'B 卷自动补齐缺口题目');
      final addedB = await variantFiller.fill(
        blueprint,
        poolB,
        failures: errorsB,
        onProgress: (done, need) =>
            onProgress?.call('filling', done, need, 'B 卷自动补题 $done/$need'),
      );
      if (addedB.isNotEmpty) {
        // G5：B 卷补题后再次剔除与 A 卷题目身份或题干相同的题。
        effectivePoolB = <PaperCandidate>[
          ...poolB,
          ...addedB.where((c) =>
              !usedIdentity.contains(c.identity) &&
              !usedPrompts.contains(c.prompt.trim())),
        ];
      }
    }
    onProgress?.call('selecting', 0, total, 'B 卷按掌握度与覆盖选题');
    final selectionB = PaperItemSelector.select(blueprint, effectivePoolB,
        now: _clock(), random: random);
    final blueprintA = _withTitle(blueprint, '${blueprint.title}（A 卷）');
    final blueprintB = _withTitle(blueprint, '${blueprint.title}（B 卷）');
    onProgress?.call('saving', 0, total, '保存 A/B 卷');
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
        errors: errorsA,
      ),
      PaperGenerationResult(
        paper: paperB,
        selection: selectionB,
        candidates: effectivePoolB,
        errors: errorsB,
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
