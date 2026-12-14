import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import '../../../app/theme/design_tokens.dart';
import '../../taxonomy/presentation/subject_knowledge_map_screen.dart';

class SubjectManagementScreen extends ConsumerStatefulWidget {
  const SubjectManagementScreen({super.key});

  @override
  ConsumerState<SubjectManagementScreen> createState() =>
      _SubjectManagementScreenState();
}

class _SubjectManagementScreenState
    extends ConsumerState<SubjectManagementScreen> {
  bool _showArchived = false;
  late Future<List<SubjectView>> _subjectsFuture;

  @override
  void initState() {
    super.initState();
    _subjectsFuture = _loadSubjects();
  }

  Future<List<SubjectView>> _loadSubjects() {
    return ref.read(taxonomyRepositoryProvider).listSubjects(
          includeArchived: _showArchived,
          includeHidden: _showArchived,
        );
  }

  void _refresh() {
    setState(() {
      _subjectsFuture = _loadSubjects();
    });
    ref.invalidate(subjectsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final questionsAsync = ref.watch(questionListProvider);

    return Scaffold(
      appBar: AppBar(
        title: const Text('科目管理'),
        leading: IconButton(
            icon: const Icon(CupertinoIcons.chevron_left),
            onPressed: () => Navigator.of(context).pop()),
        actions: <Widget>[
          IconButton(
            tooltip: '显示已归档/隐藏的科目',
            icon: Icon(
              _showArchived
                  ? CupertinoIcons.eye_fill
                  : CupertinoIcons.eye_slash,
            ),
            onPressed: () {
              _showArchived = !_showArchived;
              _refresh();
            },
          ),
          IconButton(
            tooltip: '新增科目',
            icon: const Icon(CupertinoIcons.add),
            onPressed: () => _addCustomSubject(context, ref),
          ),
        ],
      ),
      body: FutureBuilder<List<SubjectView>>(
        future: _subjectsFuture,
        builder: (context, subjectsAsync) {
          if (subjectsAsync.connectionState == ConnectionState.waiting) {
            return const Center(child: Text('正在加载科目…'));
          }
          if (subjectsAsync.hasError) {
            return Center(child: Text('加载失败: ${subjectsAsync.error}'));
          }
          final subjects = subjectsAsync.data ?? const <SubjectView>[];
          return questionsAsync.when(
            loading: () => const Center(child: Text('正在加载错题…')),
            error: (e, _) => Center(child: Text('加载失败: $e')),
            data: (questions) {
              final now = DateTime.now();
              if (subjects.isEmpty) {
                return const Center(child: Text('暂无科目数据'));
              }
              return ListView.builder(
                padding: const EdgeInsets.all(16),
                itemCount: subjects.length,
                itemBuilder: (context, index) {
                  final subject = subjects[index];
                  final colorScheme = Theme.of(context).colorScheme;
                  final matched = questions
                      .where((q) =>
                          q.subjectId == subject.id ||
                          q.subject.label == subject.name)
                      .toList();
                  final due = matched
                      .where((q) =>
                          q.lastReviewedAt != null &&
                          q.lastReviewedAt!.isBefore(now))
                      .length;
                  final lastTime = matched.isEmpty
                      ? null
                      : matched
                          .map((q) => q.updatedAt)
                          .reduce((a, b) => a.isAfter(b) ? a : b);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Material(
                      color: colorScheme.surface,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                        side: BorderSide(color: colorScheme.outlineVariant),
                      ),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                        onTap: subject.archived
                            ? null
                            : () {
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => SubjectKnowledgeMapScreen(
                                        subject: subject),
                                  ),
                                );
                              },
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 12),
                          child: Row(
                            children: <Widget>[
                              Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: colorScheme.surface,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: colorScheme.outlineVariant,
                                    width: AppBorderWidths.thin,
                                  ),
                                ),
                                child: Icon(
                                  _subjectIcon(subject.id),
                                  size: 20,
                                  color: colorScheme.onSurface,
                                ),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: <Widget>[
                                    Text(
                                      subject.name +
                                          (subject.hidden ? '（已隐藏）' : '') +
                                          (subject.archived ? '（已归档）' : ''),
                                      style: TextStyle(
                                        fontSize: AppFontSizes.body,
                                        fontWeight: FontWeight.w700,
                                        color: colorScheme.onSurface,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      '${matched.length} 题 · 待复习 $due'
                                      '${lastTime != null ? ' · 最近 ${_fmtDate(lastTime)}' : ''}',
                                      style: TextStyle(
                                        fontSize: AppFontSizes.caption,
                                        color: colorScheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              PopupMenuButton<String>(
                                key: ValueKey('subject-menu-${subject.id}'),
                                onSelected: (action) =>
                                    _handleAction(subject.id, action),
                                itemBuilder: (context) => <PopupMenuEntry<String>>[
                                  PopupMenuItem<String>(
                                    value: subject.hidden ? 'show' : 'hide',
                                    child: Text(subject.hidden ? '启用科目' : '隐藏科目'),
                                  ),
                                  PopupMenuItem<String>(
                                    value: subject.archived ? 'restore' : 'archive',
                                    child: Text(subject.archived ? '恢复归档' : '归档'),
                                  ),
                                ],
                              ),
                              const Icon(CupertinoIcons.chevron_right, size: 18),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _handleAction(String subjectId, String action) async {
    final repo = ref.read(taxonomyRepositoryProvider);
    switch (action) {
      case 'hide':
        await repo.upsertSubjectOverride(subjectId, hidden: true);
        break;
      case 'show':
        await repo.upsertSubjectOverride(subjectId, hidden: false);
        break;
      case 'archive':
        await repo.upsertSubjectOverride(subjectId, archived: true);
        break;
      case 'restore':
        await repo.upsertSubjectOverride(subjectId, archived: false);
        break;
    }
    if (mounted) _refresh();
  }

  static IconData _subjectIcon(String id) {
    switch (id) {
      case 'chinese':
        return CupertinoIcons.book;
      case 'math':
        return CupertinoIcons.function;
      case 'english':
        return CupertinoIcons.chat_bubble_2;
      case 'physics':
      case 'chemistry':
      case 'biology':
      case 'science':
        return CupertinoIcons.bolt;
      case 'history':
      case 'morality':
      case 'politics':
        return CupertinoIcons.time;
      case 'geography':
        return CupertinoIcons.location;
      default:
        return CupertinoIcons.collections;
    }
  }

  static String _fmtDate(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<void> _addCustomSubject(BuildContext context, WidgetRef ref) async {
    final nameController = TextEditingController();
    final idController = TextEditingController(text: 'custom_');
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增自建科目'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              controller: idController,
              decoration: const InputDecoration(labelText: '科目 ID（英文，唯一）'),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: nameController,
              decoration: const InputDecoration(labelText: '显示名称'),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () async {
              final id = idController.text.trim();
              final name = nameController.text.trim();
              if (id.isEmpty || name.isEmpty) return;
              final repo = ref.read(taxonomyRepositoryProvider);
              await repo.addCustomSubject(id: id, name: name, colorHex: '555555');
              ref.invalidate(subjectsProvider);
              if (ctx.mounted) Navigator.pop(ctx);
              if (mounted) _refresh();
            },
            child: const Text('保存'),
          ),
        ],
      ),
    );
    nameController.dispose();
    idController.dispose();
  }
}
