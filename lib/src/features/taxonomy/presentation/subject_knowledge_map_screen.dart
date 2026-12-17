import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/local/app_database.dart'
    hide QuestionRecord;
import 'package:smart_wrong_notebook/src/data/repositories/taxonomy_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/mastery_level.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import '../../../app/theme/design_tokens.dart';

class _MapData {
  _MapData({
    required this.units,
    required this.points,
    required this.questionCountByPoint,
    required this.questionIdsByPoint,
  });

  final List<CurriculumUnitRow> units;
  final List<KnowledgePointRow> points;
  final Map<String, int> questionCountByPoint;
  final Map<String, Set<String>> questionIdsByPoint;
}

/// 学习地图：学科 → 年级/学期 → 单元/章 → 知识点，同时提供领域视图与搜索。
class SubjectKnowledgeMapScreen extends ConsumerStatefulWidget {
  const SubjectKnowledgeMapScreen({super.key, required this.subject});

  final SubjectView subject;

  @override
  ConsumerState<SubjectKnowledgeMapScreen> createState() =>
      _SubjectKnowledgeMapScreenState();
}

class _SubjectKnowledgeMapScreenState
    extends ConsumerState<SubjectKnowledgeMapScreen> {
  int _grade = 1;
  String _semester = '上学期';
  bool _domainView = false;
  String _query = '';
  Future<_MapData>? _future;
  bool _initialized = false;
  int _portraitSegment = 0; // 0 = 章节，1 = 题目
  String? _selectedPointId;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      final term = ref.read(currentSchoolTermProvider);
      if (term != null) {
        _grade = term.grade;
        _semester = term.semester;
      }
      _load();
    }
  }

  void _load() {
    final grade = _grade;
    final semester = _semester;
    setState(() {
      _future = () async {
        final repo = ref.read(taxonomyRepositoryProvider);
        final db = ref.read(appDatabaseProvider);
        final results = await Future.wait<Object>(<Future<Object>>[
          repo.listUnits(
            subjectId: widget.subject.id,
            grade: grade,
            semester: semester,
          ),
          repo.listVisiblePoints(
            subjectId: widget.subject.id,
            grade: grade,
            semester: semester,
          ),
          db.select(db.questionKnowledgePoints).get(),
          (db.select(db.questionRecords)
                ..where((t) => t.deletedAt.isNull()))
              .map((t) => t.id)
              .get(),
        ]);
        final units = results[0] as List<CurriculumUnitRow>;
        final points = results[1] as List<KnowledgePointRow>;
        final links = results[2] as List<QuestionKnowledgePointRow>;
        final activeIds = (results[3] as List<String>).toSet();
        final counts = <String, int>{};
        final idsByPoint = <String, Set<String>>{};
        for (final link in links) {
          if (!activeIds.contains(link.questionId)) continue;
          counts[link.knowledgePointId] =
              (counts[link.knowledgePointId] ?? 0) + 1;
          idsByPoint
              .putIfAbsent(link.knowledgePointId, () => <String>{})
              .add(link.questionId);
        }
        return _MapData(
          units: units,
          points: points,
          questionCountByPoint: counts,
          questionIdsByPoint: idsByPoint,
        );
      }();
    });
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.subject.name),
        actions: <Widget>[
          IconButton(
            key: const Key('add-knowledge-point-button'),
            tooltip: '新增知识点',
            icon: const Icon(CupertinoIcons.add),
            onPressed: _addPoint,
          ),
          IconButton(
            key: const Key('consolidate-similar-points-button'),
            tooltip: '整理相似自建知识点',
            icon: const Icon(CupertinoIcons.arrow_up),
            onPressed: _consolidateSimilar,
          ),
          IconButton(
            key: const Key('merge-logs-button'),
            tooltip: '合并记录',
            icon: const Icon(CupertinoIcons.list_bullet),
            onPressed: _showMergeLogs,
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 840;
          return Column(
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: <Widget>[
                    DropdownButton<int>(
                      value: _grade,
                      items: <DropdownMenuItem<int>>[
                        for (var g = 1; g <= 12; g++)
                          DropdownMenuItem<int>(
                            value: g,
                            child: Text('$g年级'),
                          ),
                      ],
                      onChanged: (value) {
                        if (value == null) return;
                        _grade = value;
                        _load();
                      },
                    ),
                    SegmentedButton<String>(
                      segments: const <ButtonSegment<String>>[
                        ButtonSegment<String>(
                            value: '上学期', label: Text('上学期')),
                        ButtonSegment<String>(
                            value: '下学期', label: Text('下学期')),
                      ],
                      selected: <String>{_semester},
                      onSelectionChanged: (selection) {
                        if (selection.isEmpty) return;
                        _semester = selection.first;
                        _load();
                      },
                    ),
                    ChoiceChip(
                      label: Text(_domainView ? '按领域' : '按章节'),
                      selected: _domainView,
                      onSelected: (value) {
                        setState(() => _domainView = value);
                      },
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                child: TextField(
                  decoration: const InputDecoration(
                    hintText: '搜索知识点名称、领域',
                    prefixIcon: Icon(CupertinoIcons.search, size: 18),
                  ),
                  onChanged: (value) {
                    setState(() => _query = value.trim());
                  },
                ),
              ),
              if (!wide)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
                  child: _MapSegmentBar(
                    labels: const <String>['章节', '题目'],
                    keys: const <String>[
                      'map-portrait-chapters',
                      'map-portrait-questions',
                    ],
                    selectedIndex: _portraitSegment,
                    onChanged: (index) =>
                        setState(() => _portraitSegment = index),
                  ),
                ),
              Expanded(
                child: wide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          SizedBox(
                            width: 360,
                            child: _buildPointTree(colorScheme),
                          ),
                          const VerticalDivider(width: 1, thickness: 1),
                          Expanded(
                            child: _buildQuestionPane(
                              colorScheme,
                              showPointPicker: false,
                            ),
                          ),
                        ],
                      )
                    : (_portraitSegment == 0
                        ? _buildMapList(colorScheme)
                        : _buildQuestionPane(
                            colorScheme,
                            showPointPicker: true,
                          )),
              ),
            ],
          );
        },
      ),
    );
  }

  List<KnowledgePointRow> _filteredPoints(_MapData data) {
    final query = _query.toLowerCase();
    return data.points.where((p) {
      if (query.isEmpty) return true;
      return p.name.toLowerCase().contains(query) ||
          p.domain.toLowerCase().contains(query);
    }).toList();
  }

  Map<String, List<KnowledgePointRow>> _groupPoints(
    _MapData data,
    List<KnowledgePointRow> points,
  ) {
    final unitNames = <String, String>{
      for (final u in data.units) u.id: u.name,
    };
    final groups = <String, List<KnowledgePointRow>>{};
    for (final p in points) {
      final key = _domainView
          ? (p.domain.isEmpty ? '未分类领域' : p.domain)
          : (p.unitId == null
              ? '未归属章节'
              : (unitNames[p.unitId] ?? p.unitId!));
      groups.putIfAbsent(key, () => <KnowledgePointRow>[]).add(p);
    }
    return groups;
  }

  List<String> _sortedGroupKeys(Map<String, List<KnowledgePointRow>> groups) {
    return groups.keys.toList()
      ..sort((a, b) => groups[b]!.length.compareTo(groups[a]!.length));
  }

  Widget _buildMapList(ColorScheme colorScheme) {
    return FutureBuilder<_MapData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: Text('正在加载学习地图…'));
        }
        if (snapshot.hasError) {
          return Center(child: Text('加载失败: ${snapshot.error}'));
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: Text('暂无数据'));
        }
        final points = _filteredPoints(data);
        if (points.isEmpty) {
          return const Center(child: Text('当前筛选下暂无知识点'));
        }
        final groups = _groupPoints(data, points);
        final keys = _sortedGroupKeys(groups);
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          itemCount: keys.length,
          itemBuilder: (context, index) {
            final key = keys[index];
            final list = groups[key]!;
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: colorScheme.surface,
                borderRadius: BorderRadius.circular(AppRadii.lg),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                  width: AppBorderWidths.thin,
                ),
              ),
              child: ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                title: Text(
                  '$key（${list.length}）',
                  style: TextStyle(
                    fontSize: AppFontSizes.body,
                    fontWeight: FontWeight.w700,
                    color: colorScheme.onSurface,
                  ),
                ),
                children: <Widget>[
                  for (final p in list)
                    ListTile(
                      dense: true,
                      title: Text(
                        p.name,
                        style: TextStyle(
                          fontSize: AppFontSizes.secondary,
                          color: colorScheme.onSurface,
                        ),
                      ),
                      subtitle: Text(
                        '${p.grade}年级 · ${p.semester}'
                        ' · ${data.questionCountByPoint[p.id] ?? 0} 题'
                        '${p.source != 'seed' ? ' · 自建' : ''}',
                        style: TextStyle(
                          fontSize: AppFontSizes.label,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          PopupMenuButton<String>(
                            key: Key('point-menu-${p.id}'),
                            icon: const Icon(
                              CupertinoIcons.ellipsis,
                              size: 18,
                            ),
                            onSelected: (action) {
                              switch (action) {
                                case 'rename':
                                  _renamePoint(p);
                                case 'hide':
                                  _hidePoint(p);
                                case 'merge':
                                  _mergePoint(p);
                                case 'delete':
                                  _deleteCustomPoint(p);
                              }
                            },
                            itemBuilder: (_) => <PopupMenuEntry<String>>[
                              const PopupMenuItem<String>(
                                value: 'rename',
                                child: Text('重命名'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'merge',
                                child: Text('合并到…'),
                              ),
                              const PopupMenuItem<String>(
                                value: 'hide',
                                child: Text('隐藏'),
                              ),
                              if (!p.isSeed)
                                const PopupMenuItem<String>(
                                  value: 'delete',
                                  child: Text('删除自建点'),
                                ),
                            ],
                          ),
                          const Icon(
                            CupertinoIcons.chevron_right,
                            size: 16,
                          ),
                        ],
                      ),
                      onTap: () => _showPointQuestions(p),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildPointTree(ColorScheme colorScheme) {
    return FutureBuilder<_MapData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: Text('正在加载学习地图…'));
        }
        if (snapshot.hasError) {
          return Center(child: Text('加载失败: ${snapshot.error}'));
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: Text('暂无数据'));
        }
        final points = _filteredPoints(data);
        if (points.isEmpty) {
          return const Center(child: Text('当前筛选下暂无知识点'));
        }
        final groups = _groupPoints(data, points);
        final keys = _sortedGroupKeys(groups);
        return ListView.builder(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
          itemCount: keys.length,
          itemBuilder: (context, index) {
            final key = keys[index];
            final list = groups[key]!;
            return ExpansionTile(
              key: PageStorageKey<String>('map-tree-$key'),
              initiallyExpanded: true,
              shape: const Border(),
              collapsedShape: const Border(),
              title: Text(
                '$key（${list.length}）',
                style: TextStyle(
                  fontSize: AppFontSizes.secondary,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              children: <Widget>[
                for (final p in list)
                  ListTile(
                    key: Key('map-tree-point-${p.id}'),
                    dense: true,
                    selected: _selectedPointId == p.id,
                    selectedTileColor:
                        colorScheme.primary.withValues(alpha: 0.10),
                    title: Text(
                      p.name,
                      style: TextStyle(
                        fontSize: AppFontSizes.secondary,
                        fontWeight: _selectedPointId == p.id
                            ? FontWeight.w700
                            : FontWeight.w500,
                        color: colorScheme.onSurface,
                      ),
                    ),
                    subtitle: Text(
                      '${p.grade}年级 · ${p.semester} · '
                      '${data.questionCountByPoint[p.id] ?? 0} 题',
                      style: TextStyle(
                        fontSize: AppFontSizes.label,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                    onTap: () => setState(() => _selectedPointId = p.id),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildQuestionPane(
    ColorScheme colorScheme, {
    required bool showPointPicker,
  }) {
    return FutureBuilder<_MapData>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: Text('正在加载…'));
        }
        if (snapshot.hasError) {
          return Center(child: Text('加载失败: ${snapshot.error}'));
        }
        final data = snapshot.data;
        if (data == null) {
          return const Center(child: Text('暂无数据'));
        }
        final points = _filteredPoints(data);
        final selected =
            points.where((p) => p.id == _selectedPointId).toList();
        final linkedIds = <String>{};
        if (selected.isNotEmpty) {
          linkedIds.addAll(
            data.questionIdsByPoint[selected.first.id] ?? const <String>{},
          );
        } else {
          for (final p in points) {
            linkedIds.addAll(
              data.questionIdsByPoint[p.id] ?? const <String>{},
            );
          }
        }
        final all =
            ref.watch(questionListProvider).valueOrNull ?? const <QuestionRecord>[];
        final questions = all.where((q) => linkedIds.contains(q.id)).toList();
        final header = selected.isNotEmpty
            ? '${selected.first.name}（${questions.length} 题）'
            : '全部知识点（${questions.length} 题）';
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (showPointPicker)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                child: DropdownButton<String>(
                  key: const Key('map-question-point-picker'),
                  isExpanded: true,
                  value: selected.isNotEmpty ? selected.first.id : '',
                  items: <DropdownMenuItem<String>>[
                    const DropdownMenuItem<String>(
                      value: '',
                      child: Text('全部知识点'),
                    ),
                    for (final p in points)
                      DropdownMenuItem<String>(
                        value: p.id,
                        child: Text(p.name),
                      ),
                  ],
                  onChanged: (value) {
                    setState(() {
                      _selectedPointId =
                          (value == null || value.isEmpty) ? null : value;
                    });
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      header,
                      style: TextStyle(
                        fontSize: AppFontSizes.secondary,
                        fontWeight: FontWeight.w700,
                        color: colorScheme.onSurface,
                      ),
                    ),
                  ),
                  if (selected.isNotEmpty)
                    TextButton(
                      key: const Key('map-clear-point-filter'),
                      onPressed: () =>
                          setState(() => _selectedPointId = null),
                      child: const Text('全部'),
                    ),
                ],
              ),
            ),
            if (questions.isEmpty)
              const Expanded(child: Center(child: Text('暂无关联错题')))
            else
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  itemCount: questions.length,
                  itemBuilder: (context, index) {
                    final q = questions[index];
                    final text = q.normalizedQuestionText.trim().isNotEmpty
                        ? q.normalizedQuestionText.trim()
                        : q.extractedQuestionText.trim();
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      decoration: BoxDecoration(
                        color: colorScheme.surface,
                        borderRadius: BorderRadius.circular(AppRadii.lg),
                        border: Border.all(
                          color: colorScheme.outlineVariant,
                          width: AppBorderWidths.thin,
                        ),
                      ),
                      child: ListTile(
                        key: Key('map-question-${q.id}'),
                        title: Text(
                          text.length > 60
                              ? '${text.substring(0, 60)}…'
                              : text,
                          style: TextStyle(
                            fontSize: AppFontSizes.secondary,
                            color: colorScheme.onSurface,
                          ),
                        ),
                        subtitle: Text(
                          '${q.subject.label} · ${_masteryLabel(q.masteryLevel)}',
                          style: TextStyle(
                            fontSize: AppFontSizes.label,
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        onTap: () {
                          ref.read(currentQuestionProvider.notifier).state = q;
                          context.go('/notebook/question/${q.id}');
                        },
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _addPoint() async {
    final nameController = TextEditingController();
    final domainController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('新增知识点'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            TextField(
              key: const Key('new-point-name-field'),
              controller: nameController,
              decoration: const InputDecoration(labelText: '知识点名称'),
            ),
            TextField(
              key: const Key('new-point-domain-field'),
              controller: domainController,
              decoration: const InputDecoration(labelText: '领域（可选）'),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '将加入：${_grade}年级 · $_semester',
                style: const TextStyle(fontSize: AppFontSizes.label),
              ),
            ),
          ],
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-add-point-button'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final name = nameController.text.trim();
    nameController.dispose();
    final domain = domainController.text.trim();
    domainController.dispose();
    if (confirmed != true) return;
    if (name.isEmpty) {
      _toast('请输入知识点名称');
      return;
    }
    try {
      await ref.read(taxonomyRepositoryProvider).addCustomPoint(
            id: 'custom_${DateTime.now().microsecondsSinceEpoch}',
            subjectId: widget.subject.id,
            name: name,
            grade: _grade,
            semester: _semester,
            domain: domain,
          );
      _toast('已新增知识点「$name」');
      _load();
    } catch (e) {
      _toast('新增失败：$e');
    }
  }

  Future<void> _renamePoint(KnowledgePointRow point) async {
    final controller = TextEditingController(text: point.name);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('重命名「${point.name}」'),
        content: TextField(
          key: const Key('rename-point-field'),
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: '新名称'),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            key: const Key('confirm-rename-point-button'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    final name = controller.text.trim();
    controller.dispose();
    if (confirmed != true || name.isEmpty) return;
    try {
      await ref.read(taxonomyRepositoryProvider).renamePoint(point.id, name);
      _toast('已重命名为「$name」');
      _load();
    } catch (e) {
      _toast('重命名失败：$e');
    }
  }

  Future<void> _hidePoint(KnowledgePointRow point) async {
    try {
      await ref.read(taxonomyRepositoryProvider).setPointHidden(point.id, true);
      _toast('已隐藏「${point.name}」');
      _load();
    } catch (e) {
      _toast('隐藏失败：$e');
    }
  }

  Future<void> _mergePoint(KnowledgePointRow point) async {
    final target = await _pickTargetPoint(
      title: '把「${point.name}」合并到',
      excludeId: point.id,
    );
    if (target == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认合并知识点'),
        content: Text(
          '「${point.name}」的题目、作答与掌握度将迁移到「${target.name}」，'
          '并清理旧的关联记录。此操作不可撤销。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('合并'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(taxonomyRepositoryProvider).mergePoints(
            sourceId: point.id,
            targetId: target.id,
          );
      _toast('已合并到「${target.name}」');
      _load();
    } catch (e) {
      _toast('合并失败：$e');
    }
  }

  Future<void> _deleteCustomPoint(KnowledgePointRow point) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除自建知识点'),
        content: Text(
          '删除「${point.name}」后，其题目关联会迁移到同科目通用兜底点，'
          '合并记录会保留。此操作不可撤销。',
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final migrated = await ref
          .read(knowledgePointGovernanceServiceProvider)
          .deleteCustomPoint(pointId: point.id);
      _toast('已删除自建点，迁移 $migrated 条关联');
      _load();
    } catch (e) {
      _toast('删除失败：$e');
    }
  }

  Future<void> _consolidateSimilar() async {
    try {
      final merged = await ref
          .read(knowledgePointGovernanceServiceProvider)
          .consolidateSimilarCustomPoints(subjectId: widget.subject.id);
      _toast(merged == 0 ? '没有需要合并的相似自建点' : '已自动合并 $merged 个相似自建点');
      _load();
    } catch (e) {
      _toast('整理失败：$e');
    }
  }

  Future<void> _showMergeLogs() async {
    final logs = await ref
        .read(knowledgePointGovernanceServiceProvider)
        .listMergeLogs(subjectId: widget.subject.id);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('知识点合并记录'),
        content: SizedBox(
          width: 420,
          child: logs.isEmpty
              ? const Text('暂无合并记录')
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: logs.length,
                  itemBuilder: (_, index) {
                    final row = logs[index];
                    return ListTile(
                      dense: true,
                      title: Text(
                        '${row.sourcePointId} → ${row.targetPointId}',
                      ),
                      subtitle: Text(
                        '${row.reason} · ${row.operatorType} · '
                        '迁移 ${row.migratedLinkCount} 条',
                      ),
                    );
                  },
                ),
        ),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  Future<void> _moveQuestion(QuestionRecord question, KnowledgePointRow from) async {
    final target = await _pickTargetPoint(
      title: '移动「${_shortQuestion(question)}」到',
      excludeId: from.id,
    );
    if (target == null) return;
    try {
      final moved = await ref.read(taxonomyRepositoryProvider).moveQuestionLinks(
            questionId: question.id,
            fromPointId: from.id,
            toPointId: target.id,
          );
      _toast(moved ? '已移动到「${target.name}」' : '未找到原关联');
    } catch (e) {
      _toast('移动失败：$e');
    }
  }

  String _shortQuestion(QuestionRecord q) {
    final text = q.normalizedQuestionText.trim().isNotEmpty
        ? q.normalizedQuestionText.trim()
        : q.extractedQuestionText.trim();
    return text.length > 20 ? '${text.substring(0, 20)}…' : text;
  }

  Future<KnowledgePointRow?> _pickTargetPoint({
    required String title,
    required String excludeId,
  }) async {
    final repo = ref.read(taxonomyRepositoryProvider);
    final points = await repo.listVisiblePoints(subjectId: widget.subject.id);
    final candidates = points.where((p) => p.id != excludeId).toList();
    if (!mounted) return null;
    return showModalBottomSheet<KnowledgePointRow>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  title,
                  style: const TextStyle(
                    fontSize: AppFontSizes.secondary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Divider(height: 1),
              if (candidates.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('暂无可选知识点'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: candidates.length,
                    itemBuilder: (_, index) {
                      final p = candidates[index];
                      return ListTile(
                        key: Key('target-point-${p.id}'),
                        dense: true,
                        title: Text(
                          p.name,
                          style: const TextStyle(
                            fontSize: AppFontSizes.secondary,
                          ),
                        ),
                        subtitle: Text(
                          '${p.grade}年级 · ${p.semester}'
                          '${p.source != 'seed' ? ' · 自建' : ''}',
                          style: const TextStyle(fontSize: AppFontSizes.label),
                        ),
                        onTap: () => Navigator.pop(ctx, p),
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showPointQuestions(KnowledgePointRow point) async {
    final db = ref.read(appDatabaseProvider);
    final links = await (db.select(db.questionKnowledgePoints)
          ..where((t) => t.knowledgePointId.equals(point.id)))
        .get();
    final ids = links.map((e) => e.questionId).toSet();
    final all = ref.read(questionListProvider).valueOrNull ?? const <QuestionRecord>[];
    final questions = all.where((q) => ids.contains(q.id)).toList();
    if (!mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.7,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  '${point.name}（${questions.length} 题）',
                  style: TextStyle(
                    fontSize: AppFontSizes.sectionTitle,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const Divider(height: 1),
              if (questions.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('暂无关联错题'),
                )
              else
                Flexible(
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: questions.length,
                    itemBuilder: (context, index) {
                      final q = questions[index];
                      final text = q.normalizedQuestionText.trim().isNotEmpty
                          ? q.normalizedQuestionText.trim()
                          : q.extractedQuestionText.trim();
                      return ListTile(
                        title: Text(
                          text.length > 60 ? '${text.substring(0, 60)}…' : text,
                          style: const TextStyle(fontSize: AppFontSizes.secondary),
                        ),
                        subtitle: Text(
                          '${q.subject.label} · ${_masteryLabel(q.masteryLevel)}',
                          style: TextStyle(fontSize: AppFontSizes.label),
                        ),
                        trailing: PopupMenuButton<String>(
                          key: Key('question-move-menu-${q.id}'),
                          icon: const Icon(
                            CupertinoIcons.ellipsis,
                            size: 18,
                          ),
                          onSelected: (_) async {
                            Navigator.pop(ctx);
                            await _moveQuestion(q, point);
                          },
                          itemBuilder: (_) => const <PopupMenuEntry<String>>[
                            PopupMenuItem<String>(
                              value: 'move',
                              child: Text('移动到其他节点…'),
                            ),
                          ],
                        ),
                        onTap: () {
                          Navigator.pop(ctx);
                          ref.read(currentQuestionProvider.notifier).state = q;
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

String _masteryLabel(MasteryLevel level) {
  switch (level) {
    case MasteryLevel.newQuestion:
      return '未掌握';
    case MasteryLevel.reviewing:
      return '待复习';
    case MasteryLevel.mastered:
      return '已掌握';
  }
}

class _MapSegmentBar extends StatelessWidget {
  const _MapSegmentBar({
    required this.labels,
    required this.keys,
    required this.selectedIndex,
    required this.onChanged,
  });

  final List<String> labels;
  final List<String> keys;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      children: <Widget>[
        for (var i = 0; i < labels.length; i++) ...<Widget>[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 40,
              child: OutlinedButton(
                key: ValueKey<String>(keys[i]),
                onPressed: () => onChanged(i),
                style: OutlinedButton.styleFrom(
                  padding: EdgeInsets.zero,
                  backgroundColor: selectedIndex == i
                      ? colorScheme.primary
                      : colorScheme.surface,
                  foregroundColor: selectedIndex == i
                      ? colorScheme.onPrimary
                      : colorScheme.onSurface,
                  side: BorderSide(
                    color: selectedIndex == i
                        ? colorScheme.primary
                        : colorScheme.outline,
                    width: 1.5,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  textStyle: TextStyle(
                    fontSize: AppFontSizes.label,
                    fontWeight:
                        selectedIndex == i ? FontWeight.w700 : FontWeight.w500,
                  ),
                ),
                child: Text(labels[i]),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
