import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show KnowledgePointRow;
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/data/services/subject_analysis_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/features/taxonomy/presentation/subject_knowledge_map_screen.dart';

/// 科目分析（6.4 错因/薄弱排行、6.5 章节热力图、6.8 学年/学期过滤）。
///
/// 墨水屏优先：纯静态卡片与列表、无色块语义（同时用文字表达状态）、
/// 边框区分等级，避免依赖颜色或动画。
class SubjectAnalysisScreen extends ConsumerStatefulWidget {
  const SubjectAnalysisScreen({super.key});

  @override
  ConsumerState<SubjectAnalysisScreen> createState() =>
      _SubjectAnalysisScreenState();
}

class _SubjectAnalysisScreenState extends ConsumerState<SubjectAnalysisScreen> {
  String? _subjectId;
  String? _schoolYear;
  bool _onlyCurrentTerm = true;
  bool _initialized = false;
  Future<SubjectAnalysisReport>? _future;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    final subjects = ref.read(subjectsProvider).valueOrNull;
    if (subjects != null && subjects.isNotEmpty) {
      _subjectId = subjects.first.id;
      _reload();
    }
  }

  void _reload() {
    final subjectId = _subjectId;
    if (subjectId == null) return;
    final term = ref.read(currentSchoolTermProvider);
    final useTerm = _onlyCurrentTerm && term != null;
    setState(() {
      _future = ref.read(subjectAnalysisServiceProvider).build(
            subjectId: subjectId,
            grade: useTerm ? term.grade : null,
            semester: useTerm ? term.semester : null,
            schoolYear: _schoolYear,
          );
    });
  }

  /// Q4：复发提示上的家长改判入口（按当前范围批量改，不伪造“已确证”）。
  Future<void> _showOverrideDialog(String fromCategory) async {
    final subjectId = _subjectId;
    if (subjectId == null) return;
    final chosen = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('把「$fromCategory」改判为'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (final category in MistakeReason.categories)
                if (category != fromCategory)
                  ListTile(
                    key: ValueKey('override-category-$category'),
                    dense: true,
                    title: Text(category),
                    onTap: () => Navigator.of(dialogContext).pop(category),
                  ),
            ],
          ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ],
      ),
    );
    if (chosen == null || chosen == fromCategory) return;
    final term = ref.read(currentSchoolTermProvider);
    final useTerm = _onlyCurrentTerm && term != null;
    final count =
        await ref.read(subjectAnalysisServiceProvider).overrideMistakeCategory(
              subjectId: subjectId,
              fromCategory: fromCategory,
              toCategory: chosen,
              grade: useTerm ? term.grade : null,
              semester: useTerm ? term.semester : null,
              schoolYear: _schoolYear,
            );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已改判 $count 题：$fromCategory → $chosen')),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    final subjectsAsync = ref.watch(subjectsProvider);
    final term = ref.watch(currentSchoolTermProvider);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('科目分析')),
      body: subjectsAsync.when(
        loading: () => const Center(child: Text('加载中…')),
        error: (e, _) => Center(child: Text('加载失败：$e')),
        data: (subjects) {
          if (subjects.isEmpty) {
            return const Center(child: Text('暂无科目'));
          }
          if (_subjectId == null || !subjects.any((s) => s.id == _subjectId)) {
            _subjectId = subjects.first.id;
            WidgetsBinding.instance.addPostFrameCallback((_) => _reload());
          }
          final allQuestions = ref.watch(questionListProvider).valueOrNull ??
              const <QuestionRecord>[];
          final years = <String>{
            for (final q in allQuestions)
              if ((q.schoolYear ?? '').trim().isNotEmpty) q.schoolYear!.trim(),
          }.toList()
            ..sort();
          return ListView(
            padding: const EdgeInsets.fromLTRB(
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.md,
              AppSpacing.xxl,
            ),
            children: <Widget>[
              Wrap(
                spacing: AppSpacing.sm,
                runSpacing: AppSpacing.sm,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: <Widget>[
                  _SubjectDropdown(
                    subjects: subjects,
                    value: _subjectId!,
                    onChanged: (id) {
                      _subjectId = id;
                      _reload();
                    },
                  ),
                  FilterChip(
                    label: Text(
                      term == null
                          ? '学期过滤：未配置学生档案（显示全部）'
                          : '仅当前学期：${term.grade}年级 ${term.semester}',
                    ),
                    selected: _onlyCurrentTerm && term != null,
                    onSelected: term == null
                        ? null
                        : (value) {
                            _onlyCurrentTerm = value;
                            _reload();
                          },
                  ),
                  if (years.isNotEmpty)
                    DropdownButton<String?>(
                      key: const Key('analysis-school-year'),
                      value: _schoolYear,
                      items: <DropdownMenuItem<String?>>[
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('全部学年'),
                        ),
                        for (final year in years)
                          DropdownMenuItem<String?>(
                            value: year,
                            child: Text('$year学年'),
                          ),
                      ],
                      onChanged: (value) {
                        _schoolYear = value;
                        _reload();
                      },
                    ),
                  if (term == null)
                    TextButton(
                      onPressed: () => showDialog<void>(
                        context: context,
                        builder: (context) => AlertDialog(
                          title: const Text('尚未配置学生档案'),
                          content: const Text(
                            '在「设置 → 学生档案」填写入学年份后，可按当前年级/学期过滤分析结果。'
                            '现在显示全部年级与学期的错题。',
                          ),
                          actions: <Widget>[
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('知道了'),
                            ),
                          ],
                        ),
                      ),
                      child: const Text('如何配置'),
                    ),
                  for (final subject in subjects)
                    if (subject.id == _subjectId)
                      TextButton(
                        onPressed: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) =>
                                SubjectKnowledgeMapScreen(subject: subject),
                          ),
                        ),
                        child: const Text('查看学习地图'),
                      ),
                ],
              ),
              const SizedBox(height: AppSpacing.md),
              if (_onlyCurrentTerm && term != null)
                Text(
                  '当前范围：${term.grade}年级 ${term.semester}（${term.schoolYear}学年）',
                  style: AppTextStyles.label(color: AppColors.inkMuted),
                ),
              const SizedBox(height: AppSpacing.sm),
              if (_future == null)
                const Padding(
                  padding: EdgeInsets.all(AppSpacing.xl),
                  child: Text('请选择科目'),
                )
              else
                FutureBuilder<SubjectAnalysisReport>(
                  future: _future,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting) {
                      return const Padding(
                        padding: EdgeInsets.all(AppSpacing.xl),
                        child: Text('正在统计…'),
                      );
                    }
                    if (snapshot.hasError) {
                      return Padding(
                        padding: const EdgeInsets.all(AppSpacing.xl),
                        child: Text('统计失败：${snapshot.error}'),
                      );
                    }
                    final report = snapshot.data;
                    if (report == null) return const SizedBox.shrink();
                    return _ReportView(
                      report: report,
                      onOverrideCategory: _showOverrideDialog,
                    );
                  },
                ),
              if (theme.brightness == Brightness.light) const SizedBox.shrink(),
            ],
          );
        },
      ),
    );
  }
}

class _SubjectDropdown extends StatelessWidget {
  const _SubjectDropdown({
    required this.subjects,
    required this.value,
    required this.onChanged,
  });

  final List<SubjectView> subjects;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.sm),
      decoration: BoxDecoration(
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: DropdownButton<String>(
        value: value,
        underline: const SizedBox.shrink(),
        style: AppTextStyles.body(color: AppColors.ink),
        items: <DropdownMenuItem<String>>[
          for (final s in subjects)
            DropdownMenuItem<String>(
              value: s.id,
              child: Text(s.name),
            ),
        ],
        onChanged: (id) {
          if (id != null) onChanged(id);
        },
      ),
    );
  }
}

class _ReportView extends StatelessWidget {
  const _ReportView({
    required this.report,
    required this.onOverrideCategory,
  });

  final SubjectAnalysisReport report;
  final ValueChanged<String> onOverrideCategory;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        _SectionCard(
          title: '${report.subjectName} · 总体情况',
          children: <Widget>[
            _KeyValueRow(label: '错题数', value: '${report.questionCount} 题'),
            _KeyValueRow(
              label: '未掌握错题',
              value: '${report.unmasteredQuestionCount} 题',
            ),
            _KeyValueRow(
              label: '作答次数',
              value: '${report.attemptCount} 次',
            ),
            _KeyValueRow(
              label: '作答正确率',
              value: report.accuracy == null
                  ? '暂无作答'
                  : '${(report.accuracy! * 100).round()}%',
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        _SectionCard(
          title: '错因分布',
          children: <Widget>[
            if (report.mistakeCategoryCounts.isEmpty &&
                report.inferredMistakeCategoryCounts.isEmpty &&
                report.errorTypeCounts.isEmpty)
              const Text('暂无错因记录')
            else ...<Widget>[
              ...(report.mistakeCategoryCounts.entries.toList()
                    ..sort((a, b) => b.value.compareTo(a.value)))
                  .map((e) => _KeyValueRow(
                        label: '${e.key}（已确证/仅答案）',
                        value: '${e.value} 题',
                      )),
              if (report.inferredMistakeCategoryCounts.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                const Text(
                  '以下为推断错因（不计入分布，仅供核对）：',
                  style: TextStyle(fontWeight: FontWeight.w600),
                ),
                ...(report.inferredMistakeCategoryCounts.entries.toList()
                      ..sort((a, b) => b.value.compareTo(a.value)))
                    .map((e) => _KeyValueRow(
                          label: '${e.key}（推断）',
                          value: '${e.value} 题',
                        )),
              ],
              if (report.recurrenceHints.isNotEmpty) ...<Widget>[
                const SizedBox(height: AppSpacing.sm),
                for (final hint in report.recurrenceHints)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(bottom: AppSpacing.xs),
                          child: Text(hint),
                        ),
                      ),
                      TextButton(
                        key: ValueKey(
                          'override-recurrence-${hint.hashCode}',
                        ),
                        onPressed: () {
                          final match = RegExp(r'「([^」]+)」').firstMatch(hint);
                          if (match != null) {
                            onOverrideCategory(match.group(1)!);
                          }
                        },
                        child: const Text('家长改判'),
                      ),
                    ],
                  ),
              ],
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        _SectionCard(
          title: '章节热力图',
          hint: '等级 1–3 同时用边框浓度和文字标注，不依赖颜色；空白章节显示「未诊断」。',
          children: report.chapters.isEmpty
              ? const <Widget>[Text('当前范围暂无章节数据')]
              : <Widget>[
                  Wrap(
                    spacing: AppSpacing.sm,
                    runSpacing: AppSpacing.sm,
                    children: <Widget>[
                      for (final cell in report.chapters)
                        _ChapterCell(cell: cell),
                    ],
                  ),
                ],
        ),
        const SizedBox(height: AppSpacing.md),
        _SectionCard(
          title: '薄弱知识点排行',
          hint: '排序依据：掌握度、未掌握数、近30天正确率、是否超过21天未练习。',
          children: report.weakPoints.isEmpty
              ? const <Widget>[Text('暂无薄弱知识点（先完成知识点分类与练习）')]
              : <Widget>[
                  for (final row in report.weakPoints) _WeakPointCard(row: row),
                ],
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({
    required this.title,
    required this.children,
    this.hint,
  });

  final String title;
  final String? hint;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: AppColors.paper,
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
        borderRadius: BorderRadius.circular(AppRadii.lg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(title, style: AppTextStyles.sectionTitle(color: AppColors.ink)),
          if (hint != null) ...<Widget>[
            const SizedBox(height: AppSpacing.xs),
            Text(hint!,
                style: AppTextStyles.caption(color: AppColors.inkMuted)),
          ],
          const SizedBox(height: AppSpacing.sm),
          ...children,
        ],
      ),
    );
  }
}

class _KeyValueRow extends StatelessWidget {
  const _KeyValueRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpacing.xs),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Expanded(
            child: Text(label, style: AppTextStyles.body(color: AppColors.ink)),
          ),
          Text(value, style: AppTextStyles.bodyStrong(color: AppColors.ink)),
        ],
      ),
    );
  }
}

class _ChapterCell extends StatelessWidget {
  const _ChapterCell({required this.cell});

  final ChapterHeatCell cell;

  @override
  Widget build(BuildContext context) {
    final width = cell.heatLevel >= 3
        ? AppBorderWidths.focus
        : cell.heatLevel == 2
            ? AppBorderWidths.standard
            : AppBorderWidths.thin;
    return Container(
      width: 210,
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.paper,
        border: Border.all(color: AppColors.border, width: width),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            cell.name,
            style: AppTextStyles.label(color: AppColors.ink),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '错题 ${cell.questionCount} · 作答 ${cell.attemptCount}',
            style: AppTextStyles.caption(color: AppColors.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '正确率 ${cell.accuracy == null ? '暂无作答' : '${(cell.accuracy! * 100).round()}%'}',
            style: AppTextStyles.caption(color: AppColors.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '状态：${cell.statusLabel}',
            style: AppTextStyles.caption(color: AppColors.ink),
          ),
        ],
      ),
    );
  }
}

class _WeakPointCard extends ConsumerWidget {
  const _WeakPointCard({required this.row});

  final WeakPointRow row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entry = row.entry;
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.paper,
        border: Border.all(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${entry.rank}. ${entry.name}',
            style: AppTextStyles.bodyStrong(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '掌握度 ${(entry.masteryScore * 100).round()}% · ${entry.band.label}',
            style: AppTextStyles.label(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            '未掌握 ${row.unmasteredQuestions}/${row.totalQuestions} 题'
            ' · 未掌握占比 ${row.unmasteredShare == null ? '—' : '${(row.unmasteredShare! * 100).round()}%'}',
            style: AppTextStyles.secondary(color: AppColors.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            row.recentLabel,
            style: AppTextStyles.secondary(color: AppColors.inkSecondary),
          ),
          const SizedBox(height: AppSpacing.xxs),
          Text(
            row.unmasteredShare == null && row.totalQuestions == 0
                ? '暂无关联错题'
                : '证据量 ${row.evidenceCount} 次作答',
            style: AppTextStyles.caption(color: AppColors.inkMuted),
          ),
          const SizedBox(height: AppSpacing.xs),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton(
              key: Key('weak-diagnose-${entry.knowledgePointId}'),
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                builder: (_) => _PrerequisiteDiagnosisSheet(
                  pointId: entry.knowledgePointId,
                  name: entry.name,
                ),
              ),
              child: const Text('先修诊断'),
            ),
          ),
        ],
      ),
    );
  }
}

/// 6.6：先修回溯诊断——沿 hard 先修边回溯前置知识点，并给出其基础种子题。
class _PrerequisiteDiagnosisSheet extends ConsumerWidget {
  const _PrerequisiteDiagnosisSheet({
    required this.pointId,
    required this.name,
  });

  final String pointId;
  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final repo = ref.watch(taxonomyRepositoryProvider);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.lg),
        child: FutureBuilder<List<KnowledgePointRow>>(
          future:
              repo.prerequisiteClosure(pointId, maxDepth: 4, hardOnly: true),
          builder: (BuildContext context,
              AsyncSnapshot<List<KnowledgePointRow>> snapshot) {
            if (!snapshot.hasData) {
              return const SizedBox(
                height: 180,
                child: Center(child: Text('正在回溯先修知识点…')),
              );
            }
            final prerequisites = snapshot.data!;
            return SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('先修诊断 · $name',
                      style: AppTextStyles.sectionTitle(color: AppColors.ink)),
                  const SizedBox(height: AppSpacing.xs),
                  Text(
                    prerequisites.isEmpty
                        ? '该知识点没有 hard 先修边。若反复出错，更可能是审题/粗心或方法迁移问题，建议先重做原题并对照解析。'
                        : '沿 hard 先修边共回溯到 ${prerequisites.length} 个前置知识点。若这些前置基础题也答错，说明存在基础缺失；若都能答对，更可能是方法迁移或审题问题。',
                    style:
                        AppTextStyles.secondary(color: AppColors.inkSecondary),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  for (final point in prerequisites.take(6))
                    _PrerequisiteCard(point: point),
                  const SizedBox(height: AppSpacing.sm),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _PrerequisiteCard extends StatelessWidget {
  const _PrerequisiteCard({required this.point});

  final KnowledgePointRow point;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpacing.sm),
      padding: const EdgeInsets.all(AppSpacing.sm),
      decoration: BoxDecoration(
        color: AppColors.paper,
        border:
            Border.all(color: AppColors.border, width: AppBorderWidths.thin),
        borderRadius: BorderRadius.circular(AppRadii.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            '${point.name}（${point.grade} 年级${point.semester.isEmpty ? '' : ' · ${point.semester}'}）',
            style: AppTextStyles.bodyStrong(color: AppColors.ink),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            '不再展示种子诊断题；组卷时如该前置点有错题，会按真实掌握度自动纳入，并由 AI 按需补充变式题。',
            style: AppTextStyles.secondary(color: AppColors.inkSecondary),
          ),
        ],
      ),
    );
  }
}
