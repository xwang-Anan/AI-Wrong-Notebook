import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';
import 'package:smart_wrong_notebook/src/data/services/seed_audit_service.dart';

/// 8.4：发布前抽样审核（当前年级语文/数学/英语的知识点、诊断题、种子题），
/// 审核结论写入本地纠错记录，可导出 JSON/CSV 纠错清单。
class SeedAuditScreen extends ConsumerStatefulWidget {
  const SeedAuditScreen({super.key});

  @override
  ConsumerState<SeedAuditScreen> createState() => _SeedAuditScreenState();
}

class _SeedAuditScreenState extends ConsumerState<SeedAuditScreen> {
  static const _subjects = <({String id, String label})>[
    (id: 'chinese', label: '语文'),
    (id: 'math', label: '数学'),
    (id: 'english', label: '英语'),
  ];

  int? _grade;
  Set<String> _selectedSubjects = {'chinese', 'math', 'english'};
  bool _loading = false;
  String? _seedVersion;
  List<SeedAuditItem> _items = const [];
  Map<String, SeedAuditCorrection> _corrections = const {};

  @override
  void initState() {
    super.initState();
    final term = ref.read(currentSchoolTermProvider);
    _grade = term?.grade ?? 7;
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    final grade = _grade;
    if (grade == null) return;
    setState(() => _loading = true);
    try {
      final service = ref.read(seedAuditServiceProvider);
      final items = await service.sampleCurrentGrade(
        grade: grade,
        subjectIds: _selectedSubjects.isEmpty
            ? const []
            : _subjects
                .where((s) => _selectedSubjects.contains(s.id))
                .map((s) => s.id)
                .toList(),
      );
      final corrections = await service.listCorrections();
      final version = await service.seedVersion();
      if (!mounted) return;
      setState(() {
        _items = items;
        _seedVersion = version;
        _corrections = {
          for (final c in corrections) '${c.targetType}:${c.targetId}': c,
        };
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('抽样失败：$e')),
      );
    }
  }

  Future<void> _reloadCorrections() async {
    final service = ref.read(seedAuditServiceProvider);
    final corrections = await service.listCorrections();
    if (!mounted) return;
    setState(() {
      _corrections = {
        for (final c in corrections) '${c.targetType}:${c.targetId}': c,
      };
    });
  }

  Future<void> _approve(SeedAuditItem item) async {
    final service = ref.read(seedAuditServiceProvider);
    await service.saveCorrection(
      SeedAuditCorrection(
        targetType: item.targetType,
        targetId: item.targetId,
        subjectId: item.subjectId,
        status: 'ok',
        createdAt: DateTime.now().toIso8601String(),
      ),
    );
    await _reloadCorrections();
  }

  Future<void> _markIssue(SeedAuditItem item) async {
    final issueTypes = _issueTypesFor(item.targetType);
    var issueType = issueTypes.first;
    var note = '';
    var correctionText = '';
    var applyOverride = true;
    final saved = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('标记问题：${_typeLabel(item.targetType)}'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('问题类型', style: TextStyle(fontSize: AppFontSizes.label)),
                const SizedBox(height: 6),
                DropdownButtonFormField<String>(
                  key: const Key('seed-audit-issue-type'),
                  initialValue: issueType,
                  items: [
                    for (final t in issueTypes)
                      DropdownMenuItem(value: t, child: Text(t)),
                  ],
                  onChanged: (v) {
                    if (v != null) setDialogState(() => issueType = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('seed-audit-note-field'),
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: '问题说明',
                    hintText: '描述哪里有问题，便于回馈上游',
                  ),
                  onChanged: (v) => note = v,
                ),
                const SizedBox(height: 12),
                TextField(
                  key: const Key('seed-audit-correction-field'),
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: '修正内容（可选）',
                    hintText: item.targetType == 'knowledgePoint'
                        ? '填写正确的知识点名称'
                        : '填写正确答案 / 解析要点',
                  ),
                  onChanged: (v) => correctionText = v,
                ),
                if (item.targetType == 'knowledgePoint') ...[
                  const SizedBox(height: 8),
                  CheckboxListTile(
                    key: const Key('seed-audit-apply-override'),
                    contentPadding: EdgeInsets.zero,
                    value: applyOverride,
                    title: const Text('同时写入用户覆盖层（自定义名称/备注）'),
                    onChanged: (v) =>
                        setDialogState(() => applyOverride = v ?? false),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('取消'),
            ),
            FilledButton(
              key: const Key('seed-audit-save-issue'),
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('保存问题'),
            ),
          ],
        ),
      ),
    );
    if (saved != true) return;
    final service = ref.read(seedAuditServiceProvider);
    await service.saveCorrection(
      SeedAuditCorrection(
        targetType: item.targetType,
        targetId: item.targetId,
        subjectId: item.subjectId,
        status: 'issue',
        issueType: issueType,
        note: note.trim(),
        correctionText: correctionText.trim(),
        createdAt: DateTime.now().toIso8601String(),
      ),
      applyOverride: applyOverride && item.targetType == 'knowledgePoint',
    );
    await _reloadCorrections();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已记录问题，可在导出纠错清单中查看')),
      );
    }
  }

  Future<void> _export({required bool json}) async {
    final service = ref.read(seedAuditServiceProvider);
    final corrections = await service.listCorrections();
    if (corrections.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前没有可导出的审核记录')),
        );
      }
      return;
    }
    try {
      final dir = await getApplicationDocumentsDirectory();
      final exportDir = Directory('${dir.path}/exports');
      await exportDir.create(recursive: true);
      final timestamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-')
          .replaceFirst('Z', '');
      if (json) {
        final file = File('${exportDir.path}/seed-audit-$timestamp.json');
        await file.writeAsString(
          const JsonEncoder.withIndent('  ').convert(await service.exportJson()),
        );
        if (!mounted) return;
        await Share.shareXFiles(
          [XFile(file.path)],
          text: '导出 ${corrections.length} 条种子数据纠错记录（JSON）',
        );
      } else {
        final file = File('${exportDir.path}/seed-audit-$timestamp.csv');
        await file.writeAsString(await service.exportCsv());
        if (!mounted) return;
        await Share.shareXFiles(
          [XFile(file.path)],
          text: '导出 ${corrections.length} 条种子数据纠错记录（CSV）',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('导出失败：$e')),
        );
      }
    }
  }

  List<String> _issueTypesFor(String targetType) {
    switch (targetType) {
      case 'knowledgePoint':
        return const [
          '知识点名称错误',
          '描述/掌握标准错误',
          '年级学期归属错误',
          '先修关系错误',
          '其他',
        ];
      case 'diagnosticQuestion':
        return const ['诊断题答案错误', '诊断题解析错误', '诊断题与知识点不匹配', '其他'];
      default:
        return const ['种子题题目错误', '种子题答案错误', '种子题解析错误', '种子题选项错误', '其他'];
    }
  }

  String _typeLabel(String targetType) {
    switch (targetType) {
      case 'knowledgePoint':
        return '知识点';
      case 'diagnosticQuestion':
        return '诊断题';
      default:
        return '种子题';
    }
  }

  String _subjectLabel(String subjectId) {
    for (final s in _subjects) {
      if (s.id == subjectId) return s.label;
    }
    return subjectId;
  }

  List<String> _detailLines(SeedAuditItem item) {
    final d = item.detail;
    String str(Object? v) => v == null ? '' : v.toString();
    String choiceList(Object? raw) {
      if (raw is! List) return '';
      final buffer = StringBuffer();
      for (final c in raw) {
        if (c is Map) {
          final label = str(c['label'] ?? c['key'] ?? '');
          final text = str(c['text'] ?? c['content'] ?? '');
          buffer.write(label.isEmpty ? '$text  ' : '$label. $text  ');
        } else {
          buffer.write('$c  ');
        }
      }
      return buffer.toString().trim();
    }

    switch (item.targetType) {
      case 'knowledgePoint':
        final criteria = d['masteryCriteria'];
        final criteriaText = criteria is List
            ? criteria.map((e) => e.toString()).where((e) => e.isNotEmpty).join('；')
            : str(criteria);
        return [
          '领域：${str(d['domain'])} · 类型：${str(d['type'])}',
          if (str(d['description']).isNotEmpty) '描述：${str(d['description'])}',
          if (criteriaText.isNotEmpty) '掌握标准：$criteriaText',
          if (str(d['lesson']).isNotEmpty) '课程内容：${str(d['lesson'])}',
        ];
      case 'diagnosticQuestion':
        final choices = choiceList(d['choices']);
        return [
          '题目：${str(d['prompt'])}',
          if (choices.isNotEmpty) '选项：$choices',
          '答案：${str(d['answer'])}',
          if (str(d['explanation']).isNotEmpty) '解析：${str(d['explanation'])}',
        ];
      default:
        final choices = choiceList(d['choices']);
        return [
          '难度：${str(d['difficulty'])} · 类型：${str(d['type'])}',
          '题目：${str(d['prompt'])}',
          if (choices.isNotEmpty) '选项：$choices',
          '答案：${str(d['answer'])}',
          if (str(d['explanation']).isNotEmpty) '解析：${str(d['explanation'])}',
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final reviewed = _items
        .where((i) => _corrections.containsKey(i.stableKey))
        .length;
    final issues = _corrections.values.where((c) => c.status == 'issue').length;
    return Scaffold(
      appBar: AppBar(
        title: const Text('种子数据抽样审核'),
        actions: [
          PopupMenuButton<bool>(
            key: const Key('seed-audit-export'),
            tooltip: '导出纠错清单',
            icon: const Icon(Icons.upload_file_outlined),
            onSelected: (json) => _export(json: json),
            itemBuilder: (_) => const [
              PopupMenuItem(value: true, child: Text('导出纠错清单 JSON')),
              PopupMenuItem(value: false, child: Text('导出纠错清单 CSV')),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: EdgeInsets.all(AppLayoutTokens.contentMarginPortrait * 0.75),
        children: [
          Text(
            '发布前抽样审核当前年级的语文、数学、英语知识点、诊断题和种子题。'
            '发现问题会记录到本地纠错清单，知识点可同时写入用户覆盖层。'
            '未经审核的数据不作为官方内容。',
            style: theme.textTheme.bodyMedium,
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('年级'),
                  const SizedBox(width: 8),
                  DropdownButton<int>(
                    key: const Key('seed-audit-grade'),
                    value: _grade,
                    items: [
                      for (var g = 1; g <= 12; g++)
                        DropdownMenuItem(value: g, child: Text('$g 年级')),
                    ],
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _grade = v);
                      _load();
                    },
                  ),
                ],
              ),
              for (final s in _subjects)
                FilterChip(
                  key: Key('seed-audit-subject-${s.id}'),
                  label: Text(s.label),
                  selected: _selectedSubjects.contains(s.id),
                  onSelected: (on) {
                    setState(() {
                      if (on) {
                        _selectedSubjects.add(s.id);
                      } else {
                        _selectedSubjects.remove(s.id);
                      }
                    });
                    _load();
                  },
                ),
              OutlinedButton.icon(
                key: const Key('seed-audit-resample'),
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh),
                label: const Text('重新抽样'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            '种子版本：${_seedVersion?.isNotEmpty == true ? _seedVersion : '未导入'} · '
            '本次抽样 ${_items.length} 项 · 已审核 $reviewed 项 · 记录问题 $issues 条',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: Text('抽样中…')),
            )
          else if (_items.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                '当前年级在所选的语文/数学/英语科目下没有可审核的种子数据。'
                '请确认种子数据已导入，或切换年级/科目。',
                style: theme.textTheme.bodyMedium,
              ),
            )
          else
            for (final subject in _selectedSubjects.toList()
              ..sort((a, b) => _subjects
                  .indexWhere((s) => s.id == a)
                  .compareTo(_subjects.indexWhere((s) => s.id == b))))
              if (_items.any((i) => i.subjectId == subject)) ...[
                Padding(
                  padding: const EdgeInsets.only(top: 8, bottom: 6),
                  child: Text(
                    _subjectLabel(subject),
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                for (final item in _items.where((i) => i.subjectId == subject))
                  _SeedAuditCard(
                    item: item,
                    typeLabel: _typeLabel(item.targetType),
                    correction: _corrections[item.stableKey],
                    detailLines: _detailLines(item),
                    onApprove: () => _approve(item),
                    onMarkIssue: () => _markIssue(item),
                  ),
              ],
        ],
      ),
    );
  }
}

class _SeedAuditCard extends StatelessWidget {
  const _SeedAuditCard({
    required this.item,
    required this.typeLabel,
    required this.correction,
    required this.detailLines,
    required this.onApprove,
    required this.onMarkIssue,
  });

  final SeedAuditItem item;
  final String typeLabel;
  final SeedAuditCorrection? correction;
  final List<String> detailLines;
  final VoidCallback onApprove;
  final VoidCallback onMarkIssue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = correction?.status;
    final statusText = status == 'ok'
        ? '已通过'
        : status == 'issue'
            ? '有问题'
            : '未审核';
    final statusColor = status == 'ok'
        ? AppColors.success
        : status == 'issue'
            ? AppColors.error
            : AppColors.inkMuted;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    border: Border.all(color: AppColors.border, width: 1.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(typeLabel,
                      style: const TextStyle(fontSize: AppFontSizes.caption)),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    border: Border.all(color: statusColor, width: 1.2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(statusText,
                      style: TextStyle(
                          fontSize: AppFontSizes.caption, color: statusColor)),
                ),
                if (item.grade > 0)
                  Text('${item.grade} 年级 ${item.semester}',
                      style: theme.textTheme.bodySmall),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              item.title,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            for (final line in detailLines)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(line, style: theme.textTheme.bodyMedium),
              ),
            if (correction != null &&
                correction!.status == 'issue' &&
                (correction!.note.isNotEmpty ||
                    correction!.correctionText.isNotEmpty)) ...[
              const SizedBox(height: 6),
              Text(
                '记录：${correction!.issueType}'
                '${correction!.note.isNotEmpty ? ' · ${correction!.note}' : ''}'
                '${correction!.correctionText.isNotEmpty ? ' · 修正：${correction!.correctionText}' : ''}',
                style: TextStyle(
                    fontSize: AppFontSizes.label, color: AppColors.error),
              ),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 10,
              runSpacing: 6,
              children: [
                OutlinedButton(
                  key: Key('seed-audit-approve-${item.stableKey}'),
                  onPressed: onApprove,
                  child: const Text('通过'),
                ),
                OutlinedButton(
                  key: Key('seed-audit-issue-${item.stableKey}'),
                  onPressed: onMarkIssue,
                  child: const Text('标记问题'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
