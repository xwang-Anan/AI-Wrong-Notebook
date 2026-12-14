import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    show PaperRow;

import 'paper_blueprint_screen.dart';
import 'paper_preview_screen.dart';

/// 7.12：试卷列表与新建入口。
///
/// 墨水屏友好：白底卡片 + 深色描边，不使用阴影与动画，状态用文字明确表达。
class PaperListScreen extends ConsumerStatefulWidget {
  const PaperListScreen({super.key});

  @override
  ConsumerState<PaperListScreen> createState() => _PaperListScreenState();
}

class _PaperListScreenState extends ConsumerState<PaperListScreen> {
  Future<List<PaperRow>>? _future;

  @override
  void initState() {
    super.initState();
    _future = ref.read(paperRepositoryProvider).listPapers();
  }

  void _reload() {
    setState(() {
      _future = ref.read(paperRepositoryProvider).listPapers();
    });
  }

  Future<void> _openBlueprint() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(builder: (_) => const PaperBlueprintScreen()),
    );
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('试卷'),
        actions: <Widget>[
          Padding(
            padding: const EdgeInsets.only(right: AppSpacing.sm),
            child: FilledButton(
              key: const Key('paper-create-button'),
              onPressed: _openBlueprint,
              child: const Text('新建试卷'),
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<PaperRow>>(
        future: _future,
        builder: (BuildContext context, AsyncSnapshot<List<PaperRow>> snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: Text('加载中…'));
          }
          if (snapshot.hasError) {
            return Center(child: Text('加载失败：${snapshot.error}'));
          }
          final papers = snapshot.data ?? const <PaperRow>[];
          if (papers.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(AppSpacing.xl),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    const Text(
                      '还没有试卷',
                      style: TextStyle(
                        fontSize: AppFontSizes.sectionTitle,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    const Text(
                      '按知识点或薄弱点组卷，支持 A/B 平行卷与本地种子题。',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: AppFontSizes.secondary,
                        color: AppColors.inkSecondary,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.lg),
                    FilledButton(
                      onPressed: _openBlueprint,
                      child: const Text('新建试卷'),
                    ),
                  ],
                ),
              ),
            );
          }
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                maxWidth: AppLayoutTokens.maxLandscapeWidth,
              ),
              child: ListView.separated(
                padding: const EdgeInsets.all(AppSpacing.md),
                itemCount: papers.length,
                separatorBuilder: (_, __) =>
                    const SizedBox(height: AppSpacing.sm),
                itemBuilder: (BuildContext context, int index) {
                  return _PaperCard(paper: papers[index]);
                },
              ),
            ),
          );
        },
      ),
    );
  }
}

class _PaperCard extends StatelessWidget {
  const _PaperCard({required this.paper});

  final PaperRow paper;

  @override
  Widget build(BuildContext context) {
    final ready = paper.status == 'ready';
    final meta = <String>[
      if (paper.subjectId.isNotEmpty) paper.subjectId,
      if (paper.totalScore != null) '总分 ${paper.totalScore!.toStringAsFixed(0)}',
      if (paper.durationMin != null) '${paper.durationMin} 分钟',
      _dateLabel(paper.createdAt),
    ];
    return Card(
      elevation: 0,
      color: AppColors.paper,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.lg),
        side: const BorderSide(
          color: AppColors.border,
          width: AppBorderWidths.thin,
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.all(AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: Text(
                    paper.title,
                    style: const TextStyle(
                      fontSize: AppFontSizes.body,
                      fontWeight: FontWeight.w700,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: AppSpacing.xs),
                _StatusChip(
                  label: ready ? '就绪' : '草稿',
                  color: ready ? AppColors.success : AppColors.warning,
                ),
              ],
            ),
            const SizedBox(height: AppSpacing.xs),
            Text(
              meta.join(' · '),
              style: const TextStyle(
                fontSize: AppFontSizes.label,
                color: AppColors.inkSecondary,
              ),
            ),
            if (paper.note.isNotEmpty) ...<Widget>[
              const SizedBox(height: AppSpacing.xs),
              Text(
                paper.note,
                style: const TextStyle(
                  fontSize: AppFontSizes.caption,
                  color: AppColors.warning,
                ),
              ),
            ],
            const SizedBox(height: AppSpacing.sm),
            Wrap(
              spacing: AppSpacing.xs,
              runSpacing: AppSpacing.xs,
              children: <Widget>[
                OutlinedButton(
                  onPressed: () {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => PaperPreviewScreen(paperId: paper.id),
                      ),
                    );
                  },
                  child: const Text('预览'),
                ),
                FilledButton(
                  onPressed: () {
                    Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) => PaperPreviewScreen(
                          paperId: paper.id,
                          autoStart: true,
                        ),
                      ),
                    );
                  },
                  child: const Text('做卷'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  static String _dateLabel(DateTime date) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${date.year}-${two(date.month)}-${two(date.day)}';
  }
}

class _StatusChip extends StatelessWidget {
  const _StatusChip({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacing.xs,
        vertical: AppSpacing.xxs,
      ),
      decoration: BoxDecoration(
        color: AppColors.paper,
        borderRadius: BorderRadius.circular(AppRadii.sm),
        border: Border.all(color: color, width: AppBorderWidths.thin),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: AppFontSizes.caption,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
