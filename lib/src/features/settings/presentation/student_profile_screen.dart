import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/providers.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../domain/models/student_profile.dart';
import '../../../domain/services/school_calendar.dart';

/// 学生档案：填写一次入学年份与教材版本，学段/年级/学期随日期自动推算，
/// 不需要逐题填写。修改入学年份只影响此后新保存的题目，不回写历史题目。
class StudentProfileScreen extends ConsumerStatefulWidget {
  const StudentProfileScreen({super.key});

  @override
  ConsumerState<StudentProfileScreen> createState() =>
      _StudentProfileScreenState();
}

class _StudentProfileScreenState extends ConsumerState<StudentProfileScreen> {
  final TextEditingController _yearController = TextEditingController();
  final Map<String, TextEditingController> _textbookControllers =
      <String, TextEditingController>{};
  bool _initialized = false;

  @override
  void dispose() {
    _yearController.dispose();
    for (final controller in _textbookControllers.values) {
      controller.dispose();
    }
    super.dispose();
  }

  void _initFromProfile(StudentProfile profile) {
    if (_initialized) return;
    _initialized = true;
    _yearController.text = profile.enrollmentYear?.toString() ?? '';
    for (final entry in profile.textbookVersions.entries) {
      _textbookControllers[entry.key] = TextEditingController(text: entry.value);
    }
  }

  int? _parseYear(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    final year = int.tryParse(text);
    if (year == null) return null;
    final current = DateTime.now().year;
    if (year < 1990 || year > current) return null;
    return year;
  }

  Future<void> _save(StudentProfile current) async {
    final year = _parseYear(_yearController.text);
    final versions = <String, String>{};
    for (final entry in _textbookControllers.entries) {
      final value = entry.value.text.trim();
      if (value.isNotEmpty) versions[entry.key] = value;
    }
    await ref.read(studentProfileProvider.notifier).save(
          current.copyWith(
            enrollmentYear: year,
            clearEnrollmentYear: year == null,
            textbookVersions: versions,
          ),
        );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('学生档案已保存')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final profile = ref.watch(studentProfileProvider);
    _initFromProfile(profile);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final subjectsAsync = ref.watch(subjectsProvider);
    final previewYear = _parseYear(_yearController.text);
    final term = previewYear != null
        ? SchoolCalendar.resolve(DateTime.now(), previewYear)
        : null;

    return Scaffold(
      appBar: AppBar(
        title: const Text('学生档案'),
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: SingleChildScrollView(
        key: const Key('student-profile-scroll'),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colorScheme.outlineVariant, width: 1.5),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Icon(CupertinoIcons.person_crop_circle,
                          size: 22, color: colorScheme.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          '只需填写上小学一年级的年份和正在使用的教材版本（可选）。'
                          '系统按当前日期自动推算学年、学期和年级，每年 9 月随新学年自动升年级；'
                          '历史题目保留保存时的年级快照，不会随档案变化。',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                Text('入学年份', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                TextField(
                  key: const Key('enrollment-year-field'),
                  controller: _yearController,
                  keyboardType: TextInputType.number,
                  inputFormatters: <TextInputFormatter>[
                    FilteringTextInputFormatter.digitsOnly,
                    LengthLimitingTextInputFormatter(4),
                  ],
                  decoration: const InputDecoration(
                    labelText: '上小学一年级的年份',
                    hintText: '例如 2021',
                    border: OutlineInputBorder(),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 16),
                Container(
                  key: const Key('student-profile-preview'),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: colorScheme.surface,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: colorScheme.outlineVariant, width: 1.5),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text('当前推算结果', style: theme.textTheme.titleSmall),
                      const SizedBox(height: 6),
                      if (term != null)
                        Text(
                          term.promptLine,
                          style: theme.textTheme.bodyLarge?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        )
                      else
                        Text(
                          '尚未填写有效入学年份；未配置前 AI 解析不会注入年级约束，'
                          '新题也不会自动记录学段/年级快照（可在题目编辑页补录）。',
                          style: theme.textTheme.bodyMedium,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 24),
                Text('教材版本（可选，按科目）', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                subjectsAsync.when(
                  loading: () => const Padding(
                    padding: EdgeInsets.all(16),
                    child: Text('正在加载科目…'),
                  ),
                  error: (error, _) => Text('科目加载失败：$error'),
                  data: (subjects) => Column(
                    children: <Widget>[
                      for (final subject in subjects)
                        if (subject.stageRange.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: Row(
                              children: <Widget>[
                                SizedBox(
                                  width: 96,
                                  child: Text(
                                    subject.name,
                                    style: theme.textTheme.bodyLarge,
                                  ),
                                ),
                                Expanded(
                                  child: TextField(
                                    key: Key('textbook-version-${subject.id}'),
                                    controller: _textbookControllers.putIfAbsent(
                                      subject.id,
                                      TextEditingController.new,
                                    ),
                                    decoration: const InputDecoration(
                                      hintText: '如：人教版 / 统编版 / 北师大版',
                                      border: OutlineInputBorder(),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  key: const Key('student-profile-save'),
                  onPressed: () => _save(profile),
                  icon: const Icon(CupertinoIcons.checkmark_alt, size: 18),
                  label: const Text(
                    '保存档案',
                    style: TextStyle(fontSize: AppFontSizes.body),
                  ),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(0, AppLayoutTokens.primaryButtonHeight),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
