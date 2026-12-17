import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/data/services/import_task_service.dart';
import '../../../app/theme/design_tokens.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('设置')),
      // 设置页条目不多，用 SingleChildScrollView 一次性布局全部条目：
      // 墨水屏上不会因为懒加载出现空白块，也便于测试与无障碍朗读定位。
      body: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 840;
          final left = <Widget>[
          // Appearance
          Text('外观',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: Column(
              children: <Widget>[
                _SettingsListItem(
                  icon: CupertinoIcons.device_phone_portrait,
                  iconColor: const Color(0xFF1A4F8B),
                  lightIconBg: const Color(0xFFEDF2F8),
                  title: '墨屏与显示',
                  subtitle: '墨水屏模式 / 全局字号 / 照片增强',
                  onTap: () => context.go('/settings/display'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: <Widget>[
                      _ThemeButton(
                          label: '系统',
                          icon: CupertinoIcons.device_phone_portrait,
                          isSelected: themeMode == ThemeMode.system,
                          onTap: () => ref
                              .read(themeModeProvider.notifier)
                              .setMode(ThemeMode.system)),
                      const SizedBox(width: 8),
                      _ThemeButton(
                          label: '浅色',
                          icon: CupertinoIcons.sun_max,
                          isSelected: themeMode == ThemeMode.light,
                          onTap: () => ref
                              .read(themeModeProvider.notifier)
                              .setMode(ThemeMode.light)),
                      const SizedBox(width: 8),
                      _ThemeButton(
                          label: '深色',
                          icon: CupertinoIcons.moon,
                          isSelected: themeMode == ThemeMode.dark,
                          onTap: () => ref
                              .read(themeModeProvider.notifier)
                              .setMode(ThemeMode.dark)),
                    ],
                  ),
                ),
                if (isEinkMode(context))
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        Icon(CupertinoIcons.info_circle,
                            size: 16, color: colorScheme.onSurfaceVariant),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            '墨水屏模式下固定使用浅色主题，深色主题在该设备上灰雾较重。',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // Notifications
          Text('提醒',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              leading: const _SettingsIcon(
                icon: CupertinoIcons.bell,
                iconColor: Color(0xFFF97316),
                lightBg: Color(0xFFFFF7ED),
              ),
              title: Text('复习提醒',
                  style: TextStyle(fontSize: AppFontSizes.caption, color: colorScheme.onSurface)),
              subtitle: Text('发送待复习错题通知',
                  style: TextStyle(
                      fontSize: AppFontSizes.caption, color: colorScheme.onSurfaceVariant)),
              trailing: FilledButton.tonal(
                onPressed: () async {
                  final svc = ref.read(notificationServiceProvider);
                  await svc.checkAndNotify();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已发送复习提醒')),
                    );
                  }
                },
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  minimumSize: const Size(0, 32),
                ),
                child: const Text('发送', style: TextStyle(fontSize: AppFontSizes.caption)),
              ),
            ),
          ),
          const SizedBox(height: 24),
          // Student profile
          Text('学生档案',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: Column(
              children: <Widget>[
                _SettingsListItem(
                  icon: CupertinoIcons.person,
                  iconColor: const Color(0xFF1A4F8B),
                  lightIconBg: const Color(0xFFEAF2FB),
                  title: '学生档案',
                  subtitle: '入学年份 / 教材版本 / 当前学段',
                  onTap: () => context.go('/settings/profile'),
                ),
              ],
            ),
          ),
          ];
          final right = <Widget>[
          // AI Service
          Text('AI 服务',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: Column(
              children: <Widget>[
                _SettingsListItem(
                  icon: CupertinoIcons.sparkles,
                  iconColor: const Color(0xFF6366F1),
                  lightIconBg: const Color(0xFFEEF2FF),
                  title: 'AI 服务商配置',
                  onTap: () => context.go('/settings/provider'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                _SettingsListItem(
                  icon: CupertinoIcons.pencil,
                  iconColor: const Color(0xFFD97706),
                  lightIconBg: const Color(0xFFFFFBEB),
                  title: '提示词设置',
                  onTap: () => context.go('/settings/prompts'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // Content
          Text('内容',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: Column(
              children: <Widget>[
                _SettingsListItem(
                  icon: CupertinoIcons.folder,
                  iconColor: const Color(0xFF16A34A),
                  lightIconBg: const Color(0xFFF0FDF4),
                  title: '科目管理',
                  onTap: () => context.go('/settings/subjects'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                _SettingsListItem(
                  icon: CupertinoIcons.layers,
                  iconColor: const Color(0xFF8B5CF6),
                  lightIconBg: const Color(0xFFF5F3FF),
                  title: '待整理收件箱',
                  subtitle: '未分类 / 低置信度 / 科目待确认 / 迁移待确认',
                  onTap: () => context.go('/settings/inbox'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                _SettingsListItem(
                  icon: CupertinoIcons.book,
                  iconColor: const Color(0xFF0EA5E9),
                  lightIconBg: const Color(0xFFF0F9FF),
                  title: '错字词统计',
                  subtitle: '按字词聚合语文错字/错词',
                  onTap: () => context.go('/settings/wrong-words'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                const _ImportReviewToggle(),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                _SettingsListItem(
                  icon: CupertinoIcons.tray,
                  iconColor: const Color(0xFFEA580C),
                  lightIconBg: const Color(0xFFFFF7ED),
                  title: '数据管理',
                  subtitle: '导入 / 导出 / 清空',
                  onTap: () => context.go('/settings/data'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          // About
          Text('其他',
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 12),
          _SettingsSection(
            child: Column(
              children: <Widget>[
                _SettingsListItem(
                  icon: CupertinoIcons.info_circle,
                  iconColor: const Color(0xFF475569),
                  lightIconBg: const Color(0xFFF1F5F9),
                  title: '关于与数据来源',
                  subtitle: '种子数据版本与许可 / 开源许可证',
                  onTap: () => context.go('/settings/about'),
                ),
                Divider(
                    height: 1, indent: 56, color: colorScheme.outlineVariant),
                _SettingsListItem(
                  icon: CupertinoIcons.checkmark_seal,
                  iconColor: const Color(0xFF7C3AED),
                  lightIconBg: const Color(0xFFF5F3FF),
                  title: '种子数据抽样审核',
                  subtitle: '发布前抽样检查与纠错清单导出',
                  onTap: () => context.go('/settings/seed-audit'),
                ),
              ],
            ),
          ),
          ];
          if (!wide) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: <Widget>[...left, ...right],
              ),
            );
          }
          // 横屏：分类 + 表单双栏（列表与内容各自独立滚动）。
          return Padding(
            padding: const EdgeInsets.all(24),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: left,
                    ),
                  ),
                ),
                const SizedBox(width: 24),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: right,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _SettingsSection extends StatelessWidget {
  const _SettingsSection({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colorScheme.outlineVariant),
      ),
      child: child,
    );
  }
}

class _SettingsIcon extends StatelessWidget {
  const _SettingsIcon({
    required this.icon,
    required this.iconColor,
    required this.lightBg,
  });

  final IconData icon;
  final Color iconColor;
  final Color lightBg;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        color: isDark ? iconColor.withValues(alpha: 0.16) : lightBg,
        borderRadius: BorderRadius.circular(18),
      ),
      child: Icon(icon, size: 18, color: iconColor),
    );
  }
}

class _SettingsListItem extends StatelessWidget {
  const _SettingsListItem({
    required this.icon,
    required this.iconColor,
    required this.lightIconBg,
    required this.title,
    this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final Color iconColor;
  final Color lightIconBg;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: <Widget>[
            _SettingsIcon(
              icon: icon,
              iconColor: iconColor,
              lightBg: lightIconBg,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(title,
                      style: TextStyle(
                          fontSize: AppFontSizes.caption, color: colorScheme.onSurface)),
                  if (subtitle != null) ...<Widget>[
                    const SizedBox(height: 2),
                    Text(subtitle!,
                        style: TextStyle(
                            fontSize: AppFontSizes.caption, color: colorScheme.onSurfaceVariant)),
                  ],
                ],
              ),
            ),
            Icon(CupertinoIcons.chevron_right,
                size: 22,
                color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5)),
          ],
        ),
      ),
    );
  }
}

class _ThemeButton extends StatelessWidget {
  const _ThemeButton(
      {required this.label,
      required this.icon,
      required this.isSelected,
      required this.onTap});

  final String label;
  final IconData icon;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: isSelected
                ? colorScheme.primary
                : colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: isSelected
                    ? colorScheme.primary
                    : colorScheme.outlineVariant),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Icon(icon,
                  size: 20,
                  color: isSelected
                      ? colorScheme.onPrimary
                      : colorScheme.onSurfaceVariant),
              const SizedBox(height: 4),
              Text(label,
                  style: TextStyle(
                      fontSize: AppFontSizes.caption,
                      color: isSelected
                          ? colorScheme.onPrimary
                          : colorScheme.onSurfaceVariant)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 4.8：设置项“导入前人工校对”（默认开启）。
///
/// 开启时 AI 解析结果先进入待校对草稿（review），用户确认后再落库；
/// 关闭后解析完成即自动进入落库流程（auto）。
class _ImportReviewToggle extends ConsumerStatefulWidget {
  const _ImportReviewToggle();

  @override
  ConsumerState<_ImportReviewToggle> createState() =>
      _ImportReviewToggleState();
}

class _ImportReviewToggleState extends ConsumerState<_ImportReviewToggle> {
  bool? _enabled;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final raw = await ref
        .read(settingsRepositoryProvider)
        .getString(ImportTaskService.reviewBeforeSaveSettingKey);
    if (!mounted) return;
    setState(() => _enabled = raw != 'false');
  }

  Future<void> _setEnabled(bool value) async {
    setState(() => _enabled = value);
    await ref
        .read(settingsRepositoryProvider)
        .setString(ImportTaskService.reviewBeforeSaveSettingKey, value ? 'true' : 'false');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return ListTile(
      key: const Key('import-review-setting'),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: const _SettingsIcon(
        icon: CupertinoIcons.checkmark_shield,
        iconColor: Color(0xFF0F766E),
        lightBg: Color(0xFFECFDF5),
      ),
      title: Text('导入前人工校对',
          style: TextStyle(
              fontSize: AppFontSizes.caption, color: colorScheme.onSurface)),
      subtitle: Text('解析完成后先人工确认再入库；关闭则自动保存',
          style: TextStyle(
              fontSize: AppFontSizes.caption,
              color: colorScheme.onSurfaceVariant)),
      trailing: Switch(
        key: const Key('import-review-switch'),
        value: _enabled ?? true,
        onChanged: _enabled == null ? null : _setEnabled,
      ),
    );
  }
}
