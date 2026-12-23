import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show KnowledgePointRow, PaperRow;
import 'package:smart_wrong_notebook/src/domain/services/paper_blueprint.dart';

import 'paper_preview_screen.dart';

/// 7.12：组卷蓝图页 —— 选范围（科目/年级/学期/知识点）与题量分值，
/// 一键生成试卷或 A/B 平行卷。
class PaperBlueprintScreen extends ConsumerStatefulWidget {
  const PaperBlueprintScreen({super.key});

  @override
  ConsumerState<PaperBlueprintScreen> createState() =>
      _PaperBlueprintScreenState();
}

class _PaperBlueprintScreenState extends ConsumerState<PaperBlueprintScreen> {
  final TextEditingController _titleController =
      TextEditingController(text: '复习卷');
  final TextEditingController _questionsController =
      TextEditingController(text: '5');
  final TextEditingController _scoreController =
      TextEditingController(text: '100');
  final TextEditingController _durationController =
      TextEditingController(text: '30');
  final TextEditingController _searchController = TextEditingController();

  String? _subjectId;
  int? _grade;
  String? _semester;
  bool _termInitialized = false;
  String _scopeMode = 'unmastered';
  bool _includePending = false;
  double _originalMinRatio = 0.5;
  final Map<String, double> _difficultyRatios = <String, double>{
    'basic': 0.4,
    'standard': 0.4,
    'challenge': 0.2,
  };
  final Map<String, double> _typeRatios = <String, double>{
    'choice': 0.4,
    'fill': 0.3,
    'solution': 0.3,
  };
  final int _randomSeed = DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  bool _generating = false;
  String? _progressText;
  final Set<String> _selectedPointIds = <String>{};
  Future<List<KnowledgePointRow>>? _pointsFuture;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_termInitialized) return;
    _termInitialized = true;
    final term = ref.read(currentSchoolTermProvider);
    if (term != null) {
      _grade = term.grade;
      _semester = term.semester;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _questionsController.dispose();
    _scoreController.dispose();
    _durationController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _selectSubject(String? subjectId) {
    if (subjectId == null || subjectId == _subjectId) return;
    setState(() {
      _subjectId = subjectId;
      _selectedPointIds.clear();
      _pointsFuture = ref.read(taxonomyRepositoryProvider).listPoints(
            subjectId: subjectId,
            grade: _grade,
            semester: _semester,
          );
    });
  }

  void _reloadPoints() {
    final subjectId = _subjectId;
    if (subjectId == null) return;
    setState(() {
      _selectedPointIds.clear();
      _pointsFuture = ref.read(taxonomyRepositoryProvider).listPoints(
            subjectId: subjectId,
            grade: _grade,
            semester: _semester,
          );
    });
  }

  int _intValue(TextEditingController controller, {int fallback = 0}) {
    return int.tryParse(controller.text.trim()) ?? fallback;
  }

  double _doubleValue(TextEditingController controller, {double fallback = 0}) {
    return double.tryParse(controller.text.trim()) ?? fallback;
  }

  PaperBlueprint _buildBlueprint() {
    final questions = max(1, _intValue(_questionsController, fallback: 5));
    final totalScore = max(1.0, _doubleValue(_scoreController, fallback: 100));
    final duration = _intValue(_durationController, fallback: 30);
    return PaperBlueprint(
      title: _titleController.text.trim().isEmpty
          ? '复习卷'
          : _titleController.text.trim(),
      subjectId: _subjectId!,
      grade: _grade,
      semester: _semester,
      // G4：选点仅在手动范围生效，切回全部/未掌握时不能残留旧选择。
      knowledgePointIds: _scopeMode == 'manual'
          ? _selectedPointIds.toList(growable: false)
          : const <String>[],
      totalQuestions: questions,
      totalScore: totalScore,
      durationMin: duration > 0 ? duration : null,
      difficultyRatios: _difficultyRatios,
      sourceRatios: const <String, double>{},
      questionTypeRatios: _typeRatios,
      scopeMode: _scopeMode,
      includePending: _includePending,
      originalMinRatio: _originalMinRatio,
      randomSeed: _randomSeed,
    );
  }

  Future<void> _generate(
      {required bool parallel, PaperBlueprint? retryBlueprint}) async {
    final subjectId = _subjectId;
    if (subjectId == null) {
      _showMessage('请先选择科目');
      return;
    }
    if (retryBlueprint == null &&
        _scopeMode == 'manual' &&
        _selectedPointIds.isEmpty &&
        !_includePending) {
      _showMessage('手动选点模式请至少选择一个知识点，或开启“包含待整理/通用兜底”');
      return;
    }
    if (_generating) return;
    final blueprint = retryBlueprint ?? _buildBlueprint();
    if (retryBlueprint == null) {
      // T15：同蓝图已有未做卷时先提示，避免重复生成堆积。
      PaperRow? existing;
      try {
        existing = await ref
            .read(paperRepositoryProvider)
            .findOpenPaperByBlueprint(blueprint);
      } catch (error) {
        if (mounted) _showMessage('检查已有试卷失败：$error');
        return;
      }
      if (existing != null && mounted) {
        final choice = await showDialog<int>(
          context: context,
          builder: (BuildContext dialogContext) => AlertDialog(
            title: const Text('已有同蓝图的未做试卷'),
            content: Text(
              '已存在未完成的「${existing!.title}」。\n'
              '可先查看已有试卷，避免重复生成。',
            ),
            actions: <Widget>[
              TextButton(
                key: const Key('paper-open-existing-button'),
                onPressed: () => Navigator.of(dialogContext).pop(0),
                child: const Text('查看已有卷'),
              ),
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(1),
                child: const Text('仍要新建'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(dialogContext).pop(-1),
                child: const Text('取消'),
              ),
            ],
          ),
        );
        if (!mounted || choice == null || choice == -1) return;
        if (choice == 0) {
          await Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => PaperPreviewScreen(paperId: existing!.id),
            ),
          );
          return;
        }
      }
    }
    setState(() {
      _generating = true;
      _progressText = '准备生成…';
    });
    try {
      final generator = ref.read(paperGenerationServiceProvider);
      // G5：默认始终启用自动补题，不再要求用户先打开开关并手选知识点。
      final filler = ref.read(paperVariantFillerProvider);
      if (parallel) {
        final results = await generator.generateParallelPair(
          blueprint: blueprint,
          variantFiller: filler,
          random: Random(blueprint.randomSeed ?? _randomSeed),
          onProgress: (stage, completed, total, detail) {
            if (!mounted) return;
            setState(() => _progressText = detail ?? stage);
          },
        );
        if (!mounted) return;
        final incomplete =
            results.where((r) => !r.selection.isComplete).toList();
        if (incomplete.isNotEmpty) {
          final details = <String>[];
          for (var i = 0; i < results.length; i++) {
            final r = results[i];
            final label = i == 0 ? 'A 卷' : 'B 卷';
            if (r.selection.isComplete) continue;
            details.add('$label：${r.selection.missingReason ?? '候选题目不足'}');
            for (final e in r.errors.take(3)) {
              details.add('  · $e');
            }
          }
          await showDialog<void>(
            context: context,
            builder: (dialogContext) => AlertDialog(
              title: const Text('已生成 A/B 卷，但存在缺口'),
              content: SingleChildScrollView(
                child: Text(details.join('\n')),
              ),
              actions: <Widget>[
                FilledButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('查看 A 卷'),
                ),
              ],
            ),
          );
          if (!mounted) return;
        }
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (_) => PaperPreviewScreen(paperId: results.first.paper.id),
          ),
        );
      } else {
        final result = await generator.generate(
          blueprint: blueprint,
          variantFiller: filler,
          random: Random(blueprint.randomSeed ?? _randomSeed),
          onProgress: (stage, completed, total, detail) {
            if (!mounted) return;
            setState(() => _progressText = detail ?? stage);
          },
        );
        if (!mounted) return;
        if (result.selection.isComplete) {
          await Navigator.of(context).pushReplacement<void, void>(
            MaterialPageRoute<void>(
              builder: (_) => PaperPreviewScreen(paperId: result.paper.id),
            ),
          );
          return;
        }
        // G5：部分成功可见，保留草稿并允许一键重试缺口。
        final retry = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('已生成草稿，但存在缺口'),
            content: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(result.selection.missingReason ?? '候选题目不足'),
                  if (result.errors.isNotEmpty) ...<Widget>[
                    const SizedBox(height: 8),
                    for (final e in result.errors.take(5))
                      Text('· $e',
                          style: const TextStyle(fontSize: AppFontSizes.label)),
                  ],
                ],
              ),
            ),
            actions: <Widget>[
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('查看草稿'),
              ),
              FilledButton(
                key: const Key('paper-retry-missing-button'),
                onPressed: () => Navigator.of(dialogContext).pop(true),
                child: const Text('重试补齐缺口'),
              ),
            ],
          ),
        );
        if (!mounted) return;
        if (retry == true) {
          setState(() => _generating = false);
          await _generate(parallel: false, retryBlueprint: blueprint);
          return;
        }
        await Navigator.of(context).pushReplacement<void, void>(
          MaterialPageRoute<void>(
            builder: (_) => PaperPreviewScreen(paperId: result.paper.id),
          ),
        );
      }
    } catch (e) {
      if (mounted) _showMessage('生成失败：$e');
    } finally {
      if (mounted) {
        setState(() {
          _generating = false;
          _progressText = null;
        });
      }
    }
  }

  void _showMessage(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final subjectsAsync = ref.watch(subjectsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('新建试卷')),
      body: subjectsAsync.when(
        loading: () => const Center(child: Text('加载中…')),
        error: (Object e, _) => Center(child: Text('加载失败：$e')),
        data: (subjects) {
          if (subjects.isEmpty) {
            return const Center(child: Text('暂无科目，请先导入种子数据'));
          }
          if (_subjectId == null) {
            _subjectId = subjects.first.id;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _reloadPoints();
            });
          }
          return ListView(
            padding: const EdgeInsets.all(AppSpacing.md),
            children: <Widget>[
              _SectionCard(
                title: '基本信息',
                children: <Widget>[
                  TextField(
                    controller: _titleController,
                    decoration: const InputDecoration(labelText: '试卷标题'),
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          key: const Key('paper-subject-dropdown'),
                          initialValue: _subjectId,
                          decoration: const InputDecoration(labelText: '科目'),
                          items: <DropdownMenuItem<String>>[
                            for (final s in subjects)
                              DropdownMenuItem<String>(
                                value: s.id,
                                child: Text(s.name),
                              ),
                          ],
                          onChanged: _selectSubject,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: DropdownButtonFormField<int?>(
                          initialValue: _grade,
                          decoration: const InputDecoration(labelText: '年级'),
                          items: <DropdownMenuItem<int?>>[
                            const DropdownMenuItem<int?>(
                              value: null,
                              child: Text('全部年级'),
                            ),
                            for (var g = 1; g <= 12; g++)
                              DropdownMenuItem<int?>(
                                value: g,
                                child: Text('$g 年级'),
                              ),
                          ],
                          onChanged: (v) {
                            setState(() => _grade = v);
                            _reloadPoints();
                          },
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: DropdownButtonFormField<String?>(
                          initialValue: _semester,
                          decoration: const InputDecoration(labelText: '学期'),
                          items: const <DropdownMenuItem<String?>>[
                            DropdownMenuItem<String?>(
                              value: null,
                              child: Text('全部学期'),
                            ),
                            DropdownMenuItem<String?>(
                              value: '上学期',
                              child: Text('上学期'),
                            ),
                            DropdownMenuItem<String?>(
                              value: '下学期',
                              child: Text('下学期'),
                            ),
                          ],
                          onChanged: (v) {
                            setState(() => _semester = v);
                            _reloadPoints();
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _SectionCard(
                title: '题量与分值',
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          key: const Key('paper-question-count-field'),
                          controller: _questionsController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '题目数量'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: TextField(
                          key: const Key('paper-total-score-field'),
                          controller: _scoreController,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: '总分'),
                        ),
                      ),
                      const SizedBox(width: AppSpacing.sm),
                      Expanded(
                        child: TextField(
                          controller: _durationController,
                          keyboardType: TextInputType.number,
                          decoration:
                              const InputDecoration(labelText: '时长(分钟)'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppSpacing.sm),
                  Text(
                    '原题保底比例：${(_originalMinRatio * 100).round()}%（不足部分由 AI 自动补变式题）',
                    style: const TextStyle(fontSize: AppFontSizes.label),
                  ),
                  Slider(
                    key: const Key('paper-original-ratio-slider'),
                    value: _originalMinRatio,
                    min: 0,
                    max: 1,
                    divisions: 10,
                    label: '${(_originalMinRatio * 100).round()}%',
                    onChanged: (v) => setState(() => _originalMinRatio = v),
                  ),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: <Widget>[
                      _ratioSlider(
                        key: 'paper-difficulty-basic-slider',
                        label: '基础',
                        map: _difficultyRatios,
                        field: 'basic',
                      ),
                      _ratioSlider(
                        key: 'paper-difficulty-standard-slider',
                        label: '中档',
                        map: _difficultyRatios,
                        field: 'standard',
                      ),
                      _ratioSlider(
                        key: 'paper-difficulty-challenge-slider',
                        label: '较难',
                        map: _difficultyRatios,
                        field: 'challenge',
                      ),
                    ],
                  ),
                  const Text(
                    '题型比例（标签不可靠时按实际题型降级并按缺口说明）',
                    style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: <Widget>[
                      _ratioSlider(
                        key: 'paper-type-choice-slider',
                        label: '选择',
                        map: _typeRatios,
                        field: 'choice',
                      ),
                      _ratioSlider(
                        key: 'paper-type-fill-slider',
                        label: '填空',
                        map: _typeRatios,
                        field: 'fill',
                      ),
                      _ratioSlider(
                        key: 'paper-type-solution-slider',
                        label: '解答',
                        map: _typeRatios,
                        field: 'solution',
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: AppSpacing.sm),
              _SectionCard(
                title: '组卷范围',
                children: <Widget>[
                  DropdownButtonFormField<String>(
                    key: const Key('paper-scope-mode-dropdown'),
                    initialValue: _scopeMode,
                    decoration: const InputDecoration(labelText: '范围模式'),
                    items: const <DropdownMenuItem<String>>[
                      DropdownMenuItem<String>(
                        value: 'unmastered',
                        child: Text('未掌握知识点（默认）'),
                      ),
                      DropdownMenuItem<String>(
                        value: 'allWrong',
                        child: Text('全部错题涉及知识点'),
                      ),
                      DropdownMenuItem<String>(
                        value: 'manual',
                        child: Text('手动选择知识点'),
                      ),
                      DropdownMenuItem<String>(
                        value: 'thisSemester',
                        child: Text('本学期错题（含归档薄弱知识点）'),
                      ),
                      DropdownMenuItem<String>(
                        value: 'last30Days',
                        child: Text('近 30 天错题'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _scopeMode = v);
                    },
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    _scopeMode == 'manual'
                        ? '手动选点仍按当前科目/年级/学期过滤'
                        : (_scopeMode == 'unmastered'
                            ? '自动按真实掌握度（无作答记录不参与判断，low=<60%）筛出薄弱点'
                            : _scopeMode == 'allWrong'
                                ? '汇总当前科目错题所涉及的全部知识点'
                                : _scopeMode == 'thisSemester'
                                    ? '只取本学期创建的错题；旧学段未掌握薄弱点仍会按要求携带'
                                    : '只取近 30 天创建的错题'),
                    style: const TextStyle(
                      fontSize: AppFontSizes.label,
                      color: AppColors.inkSecondary,
                    ),
                  ),
                  SwitchListTile(
                    key: const Key('paper-include-pending-switch'),
                    contentPadding: EdgeInsets.zero,
                    title: const Text('包含待整理/通用兜底错题'),
                    subtitle: const Text('未关联知识点或落入兜底点的错题，建议先补分类'),
                    value: _includePending,
                    onChanged: (v) => setState(() => _includePending = v),
                  ),
                  if (_scopeMode == 'manual') ...<Widget>[
                    const SizedBox(height: AppSpacing.xs),
                    TextField(
                      controller: _searchController,
                      decoration: const InputDecoration(
                        labelText: '搜索知识点',
                        prefixIcon: Icon(Icons.search),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    FutureBuilder<List<KnowledgePointRow>>(
                      future: _pointsFuture,
                      builder: (BuildContext context,
                          AsyncSnapshot<List<KnowledgePointRow>> snapshot) {
                        if (snapshot.connectionState != ConnectionState.done) {
                          return const Padding(
                            padding: EdgeInsets.all(AppSpacing.md),
                            child: Text('加载知识点…'),
                          );
                        }
                        if (snapshot.hasError) {
                          return Padding(
                            padding: const EdgeInsets.all(AppSpacing.md),
                            child: Text('加载知识点失败：${snapshot.error}'),
                          );
                        }
                        final points =
                            snapshot.data ?? const <KnowledgePointRow>[];
                        final keyword =
                            _searchController.text.trim().toLowerCase();
                        final filtered = keyword.isEmpty
                            ? points
                            : points
                                .where((p) =>
                                    p.name.toLowerCase().contains(keyword))
                                .toList(growable: false);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            Row(
                              children: <Widget>[
                                Text(
                                  '共 ${points.length} 个知识点，已选 ${_selectedPointIds.length}',
                                  style: const TextStyle(
                                    fontSize: AppFontSizes.label,
                                    color: AppColors.inkSecondary,
                                  ),
                                ),
                                const Spacer(),
                                if (_selectedPointIds.isNotEmpty)
                                  TextButton(
                                    onPressed: () =>
                                        setState(_selectedPointIds.clear),
                                    child: const Text('清空选择'),
                                  ),
                              ],
                            ),
                            if (points.isEmpty)
                              const Padding(
                                padding: EdgeInsets.all(AppSpacing.md),
                                child: Text('该范围暂无知识点，请先在知识点管理中创建'),
                              )
                            else
                              ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxHeight: 320),
                                child: ListView.builder(
                                  shrinkWrap: true,
                                  itemCount: filtered.length,
                                  itemBuilder:
                                      (BuildContext context, int index) {
                                    final point = filtered[index];
                                    final selected =
                                        _selectedPointIds.contains(point.id);
                                    return CheckboxListTile(
                                      value: selected,
                                      dense: true,
                                      title: Text(
                                        point.name,
                                        style: const TextStyle(
                                          fontSize: AppFontSizes.secondary,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                      subtitle: Text(
                                        '${point.grade} 年级 · ${point.semester}'
                                        '${point.domain.isEmpty ? '' : ' · ${point.domain}'}',
                                        style: const TextStyle(
                                          fontSize: AppFontSizes.caption,
                                          color: AppColors.inkSecondary,
                                        ),
                                      ),
                                      onChanged: (bool? value) {
                                        setState(() {
                                          if (value == true) {
                                            _selectedPointIds.add(point.id);
                                          } else {
                                            _selectedPointIds.remove(point.id);
                                          }
                                        });
                                      },
                                    );
                                  },
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_progressText != null) ...<Widget>[
                const LinearProgressIndicator(),
                const SizedBox(height: AppSpacing.xs),
                Text(
                  _progressText!,
                  key: const Key('paper-generation-progress'),
                  style: const TextStyle(
                    fontSize: AppFontSizes.label,
                    color: AppColors.inkSecondary,
                  ),
                ),
                const SizedBox(height: AppSpacing.sm),
              ],
              FilledButton(
                key: const Key('paper-generate-button'),
                onPressed:
                    _generating ? null : () => _generate(parallel: false),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppLayoutTokens.primaryButtonHeight,
                  ),
                ),
                child: _generating ? const Text('生成中…') : const Text('生成试卷'),
              ),
              const SizedBox(height: AppSpacing.sm),
              OutlinedButton(
                key: const Key('paper-generate-parallel-button'),
                onPressed: _generating ? null : () => _generate(parallel: true),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(
                    AppLayoutTokens.primaryButtonHeight,
                  ),
                ),
                child: const Text('生成 A/B 平行卷'),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _ratioSlider({
    required String key,
    required String label,
    required Map<String, double> map,
    required String field,
  }) {
    return SizedBox(
      width: 140,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '$label ${((map[field] ?? 0) * 100).round()}%',
            style: const TextStyle(fontSize: AppFontSizes.label),
          ),
          Slider(
            key: Key(key),
            value: (map[field] ?? 0).clamp(0, 1),
            min: 0,
            max: 1,
            divisions: 10,
            onChanged: (v) => setState(() => map[field] = v),
          ),
        ],
      ),
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(AppRadii.lg),
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            title,
            style: const TextStyle(
              fontSize: AppFontSizes.secondary,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          ...children,
        ],
      ),
    );
  }
}
