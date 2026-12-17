import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme/design_tokens.dart';
import '../../../core/diagnostics/ai_timing.dart';
import '../../../data/remote/ai/ai_json_client.dart';
import '../../../data/services/seed_importer.dart';

/// 「关于与数据来源」：种子数据版本/来源/许可、基座项目与参考项目许可证说明。
class AboutScreen extends ConsumerStatefulWidget {
  const AboutScreen({super.key});

  static const String seedRepoUrl =
      'https://github.com/xiaoyang111222/cn-math-taxonomy';
  static const String baseRepoUrl =
      'https://github.com/tjunsh/ai-wrong-notebook';
  static const String projectRepoUrl =
      'https://github.com/xwang-Anan/AI-Wrong-Notebook';
  static const String referenceRepoUrl =
      'https://github.com/margrop/wrong-notebook';
  static const String wttwinsUrl = 'https://github.com/wttwins';

  static Future<void> _open(BuildContext context, String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('无法打开链接：$url')),
      );
    }
  }

  @override
  ConsumerState<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends ConsumerState<AboutScreen> {
  bool _repairing = false;
  bool _upgrading = false;
  bool _checkingUpgrade = false;
  SeedUpgradePlan? _upgradePlan;
  final Set<String> _selectedUpgradeKeys = <String>{};

  Future<void> _copyTiming() async {
    await Clipboard.setData(ClipboardData(text: AiTiming.exportText()));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已复制 ${AiTiming.recent.length} 行耗时记录')),
    );
  }

  Future<void> _repair() async {
    if (_repairing) return;
    setState(() => _repairing = true);
    try {
      final result = await ref.read(seedImporterProvider).repair();
      ref.invalidate(seedStatusProvider);
      ref.invalidate(seedLicenseInfoProvider);
      ref.invalidate(subjectsProvider);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.imported
              ? '种子数据已重新校验并修复（${result.version}，跳过用户节点 ${result.skippedUserNodes} 个）'
              : '种子数据校验通过，无需修复'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('种子数据修复失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _repairing = false);
    }
  }

  Future<void> _checkUpgrade() async {
    if (_checkingUpgrade) return;
    setState(() => _checkingUpgrade = true);
    try {
      final plan = await ref.read(seedImporterProvider).upgradeDiff();
      if (!mounted) return;
      setState(() {
        _upgradePlan = plan;
        _selectedUpgradeKeys
          ..clear()
          ..addAll(plan?.items.map((i) => i.key) ?? const <String>[]);
      });
      if (plan == null || plan.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前已是最新种子数据版本，无升级差异')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('检查种子升级失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _checkingUpgrade = false);
    }
  }

  Future<void> _applyUpgrade({required bool all}) async {
    if (_upgrading) return;
    final plan = _upgradePlan;
    if (plan == null) return;
    final keys = all
        ? plan.items.map((i) => i.key).toSet()
        : Set<String>.from(_selectedUpgradeKeys);
    if (keys.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('请先勾选要采纳的升级项')),
      );
      return;
    }
    setState(() => _upgrading = true);
    try {
      final result = await ref
          .read(seedImporterProvider)
          .applyUpgrade(selectedKeys: keys);
      ref.invalidate(seedStatusProvider);
      ref.invalidate(seedLicenseInfoProvider);
      ref.invalidate(subjectsProvider);
      if (!mounted) return;
      setState(() {
        _upgradePlan = null;
        _selectedUpgradeKeys.clear();
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(result.imported
              ? '已采纳 ${keys.length} 项种子升级（${result.version}）'
              : '没有可采纳的升级项'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('采纳种子升级失败：$e')),
      );
    } finally {
      if (mounted) setState(() => _upgrading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final infoAsync = ref.watch(seedLicenseInfoProvider);
    final info = infoAsync.asData?.value ?? const <String, String?>{};
    final statusAsync = ref.watch(seedStatusProvider);
    final status = statusAsync.asData?.value;

    Widget section(String title, List<Widget> children) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Text(
            title,
            style: theme.textTheme.titleMedium
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: colorScheme.outlineVariant,
                width: 1.5,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: children,
            ),
          ),
        ],
      );
    }

    Widget row(String label, String value) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: 84,
              child: Text(
                label,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            Expanded(
              child: SelectableText(
                value.isEmpty ? '—' : value,
                style: theme.textTheme.bodyLarge,
              ),
            ),
          ],
        ),
      );
    }

    Widget linkButton(String label, String url) {
      return Padding(
        padding: const EdgeInsets.only(top: 6),
        child: OutlinedButton.icon(
          onPressed: () => AboutScreen._open(context, url),
          icon: const Icon(CupertinoIcons.link, size: 18),
          label: Text(label, style: const TextStyle(fontSize: AppFontSizes.label)),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(0, 48),
            alignment: Alignment.centerLeft,
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('关于与数据来源'),
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: SingleChildScrollView(
        key: const Key('about-scroll'),
        padding: const EdgeInsets.fromLTRB(24, 16, 24, 40),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                Text(
                  'AI 错题本',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '版本 1.0.0 — 面向 BOOX Tab10C Pro 彩色墨水屏与 DeepSeek API 优化',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 24),
                section('知识点种子数据', <Widget>[
                  row('名称', 'CN 课程知识点体系（cn-math-taxonomy）'),
                  row('版本', info['version'] ?? '首次启动时导入'),
                  row(
                    '完整性',
                    status == null
                        ? '检查中…'
                        : status.healthy
                            ? '通过（SHA-256 与数据数量一致）'
                            : '异常（${status.issues.length} 项）',
                  ),
                  if (status != null && !status.healthy)
                    for (final issue in status.issues)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          '· $issue',
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                  if (status != null && status.upgradeAvailable)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '· 有可用升级：${status.importedVersion ?? '无'} → ${status.version ?? '未知'}，请检查差异后采纳',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('seed-upgrade-check-button'),
                    onPressed: _checkingUpgrade || _upgrading ? null : _checkUpgrade,
                    icon: const Icon(CupertinoIcons.arrow_up_circle, size: 18),
                    label: Text(
                      _checkingUpgrade ? '正在检查升级…' : '检查种子升级（仅提示差异）',
                      style: const TextStyle(fontSize: AppFontSizes.label),
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  if (_upgradePlan != null)
                    Container(
                      margin: const EdgeInsets.only(top: 8, bottom: 8),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: colorScheme.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Text(
                            '种子升级差异：${_upgradePlan!.fromVersion ?? '无'} → ${_upgradePlan!.toVersion}（共 ${_upgradePlan!.items.length} 项）',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '采纳前旧版本继续可用；未勾选的项保持现状，可下次继续采纳。',
                            style: theme.textTheme.bodyMedium,
                          ),
                          if (_upgradePlan!.isEmpty)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 8),
                              child: Text('内容无差异'),
                            )
                          else
                            for (final item in _upgradePlan!.items)
                              CheckboxListTile(
                                key: Key('seed-upgrade-item-${item.key}'),
                                contentPadding: EdgeInsets.zero,
                                controlAffinity: ListTileControlAffinity.leading,
                                value: _selectedUpgradeKeys.contains(item.key),
                                onChanged: _upgrading
                                    ? null
                                    : (checked) {
                                        setState(() {
                                          if (checked == true) {
                                            _selectedUpgradeKeys.add(item.key);
                                          } else {
                                            _selectedUpgradeKeys.remove(item.key);
                                          }
                                        });
                                      },
                                title: Text(item.title),
                                subtitle: Text(item.detail),
                              ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            children: <Widget>[
                              OutlinedButton(
                                key: const Key('seed-upgrade-apply-selected'),
                                onPressed: _upgrading || _selectedUpgradeKeys.isEmpty
                                    ? null
                                    : () => _applyUpgrade(all: false),
                                child: Text('采纳选中（${_selectedUpgradeKeys.length}）'),
                              ),
                              FilledButton(
                                key: const Key('seed-upgrade-apply-all'),
                                onPressed: _upgrading
                                    ? null
                                    : () => _applyUpgrade(all: true),
                                child: Text(_upgrading ? '正在采纳…' : '整批采纳'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    key: const Key('seed-repair-button'),
                    onPressed: _repairing ? null : _repair,
                    icon: const Icon(CupertinoIcons.arrow_2_circlepath, size: 18),
                    label: Text(
                      _repairing ? '正在校验修复…' : '校验并修复种子数据',
                      style: const TextStyle(fontSize: AppFontSizes.label),
                    ),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                      alignment: Alignment.centerLeft,
                    ),
                  ),
                  const SizedBox(height: 8),
                  row('来源', 'github.com/xiaoyang111222/cn-math-taxonomy'),
                  row('许可证', 'CC BY-NC 4.0（署名—非商业性使用 4.0 国际）'),
                  row('署名', info['attribution'] ?? 'CN 课程知识点体系 contributors'),
                  if (info['importedAt'] != null)
                    row('导入时间', info['importedAt']!),
                  const SizedBox(height: 8),
                  Text(
                    '种子数据仅供非商业使用；如需商业化发布，须另行取得授权或替换为自有分类体系。'
                    '知识点由 AI 生成并经过程序校验，未经一线教师逐条审核，不代表官方教材或官方课标原文。',
                    style: theme.textTheme.bodyMedium?.copyWith(height: 1.55),
                  ),
                  linkButton('打开种子数据仓库', AboutScreen.seedRepoUrl),
                  linkButton(
                    'CC BY-NC 4.0 许可证全文',
                    'https://creativecommons.org/licenses/by-nc/4.0/legalcode.zh-hans',
                  ),
                ]),
                const SizedBox(height: 24),
                section('本项目', <Widget>[
                  row('名称', 'xwang-Anan/AI-Wrong-Notebook'),
                  row('版本', 'v1.0.0'),
                  row('许可证', 'MIT License'),
                  linkButton('打开项目仓库', AboutScreen.projectRepoUrl),
                ]),
                const SizedBox(height: 24),
                section('基座项目', <Widget>[
                  row('名称', 'tjunsh/ai-wrong-notebook'),
                  row('许可证', 'MIT License'),
                  row('说明', '保留原作者版权声明与 MIT 许可证；本项目在其基础上增加 '
                      'DeepSeek 接入、墨水屏显示优化、知识点体系与学习地图等能力。'),
                  linkButton('打开基座项目仓库', AboutScreen.baseRepoUrl),
                ]),
                const SizedBox(height: 24),
                section('参考项目', <Widget>[
                  row('名称', 'margrop/wrong-notebook'),
                  row('许可证', 'MIT License'),
                  row('说明', '仅作为功能与工程参考（导入校对与幂等任务、小问结构化、'
                      '掌握度规则、组卷规则、Mock AI 测试等）；'
                      '翻译其纯算法或测试用例时保留 wttwins 与 margrop 的版权和许可证说明。'),
                  linkButton('打开参考项目仓库', AboutScreen.referenceRepoUrl),
                  linkButton('wttwins 项目/许可证', AboutScreen.wttwinsUrl),
                ]),
                const SizedBox(height: 24),
                section('AI 分段耗时（最近）', <Widget>[
                  if (AiJsonClient.lastJsonModeFallbackNotice != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: SelectableText(
                        '接口降级：${AiJsonClient.lastJsonModeFallbackNotice}',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  if (AiTiming.recent.isEmpty)
                    Text('暂无记录；拍照解析后会自动记录各阶段耗时（仅阶段名与毫秒数）。',
                        style: theme.textTheme.bodyMedium)
                  else
                    for (final line in AiTiming.recent.reversed.take(12))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: SelectableText(
                          line,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 12,
                    runSpacing: 8,
                    children: <Widget>[
                      OutlinedButton.icon(
                        key: const Key('ai-timing-refresh'),
                        onPressed: () => setState(() {}),
                        icon: const Icon(CupertinoIcons.arrow_2_circlepath,
                            size: 18),
                        label: const Text('刷新',
                            style: TextStyle(fontSize: AppFontSizes.label)),
                      ),
                      const SizedBox(width: 12),
                      OutlinedButton.icon(
                        key: const Key('ai-timing-clear'),
                        onPressed: AiTiming.recent.isEmpty
                            ? null
                            : () {
                                AiTiming.reset();
                                setState(() {});
                              },
                        icon: const Icon(CupertinoIcons.delete, size: 18),
                        label: const Text('清空',
                            style: TextStyle(fontSize: AppFontSizes.label)),
                      ),
                      OutlinedButton.icon(
                        key: const Key('ai-timing-copy-all'),
                        onPressed: AiTiming.recent.isEmpty
                            ? null
                            : () => _copyTiming(),
                        icon: const Icon(CupertinoIcons.doc_on_doc, size: 18),
                        label: const Text('复制全部',
                            style: TextStyle(fontSize: AppFontSizes.label)),
                      ),
                    ],
                  ),
                  if (AiTiming.recent.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        '共 ${AiTiming.recent.length} 行（最多保留 300 行）；'
                        '“复制全部”后粘贴保存即可提交真机耗时证据。',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
