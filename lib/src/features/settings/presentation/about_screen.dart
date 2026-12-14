import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../app/providers.dart';
import '../../../app/theme/design_tokens.dart';

/// 「关于与数据来源」：种子数据版本/来源/许可、基座项目与参考项目许可证说明。
class AboutScreen extends ConsumerWidget {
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

  Future<void> _open(BuildContext context, String url) async {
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
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final infoAsync = ref.watch(seedLicenseInfoProvider);
    final info = infoAsync.asData?.value ?? const <String, String?>{};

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
          onPressed: () => _open(context, url),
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
                  linkButton('打开种子数据仓库', seedRepoUrl),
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
                  linkButton('打开项目仓库', projectRepoUrl),
                ]),
                const SizedBox(height: 24),
                section('基座项目', <Widget>[
                  row('名称', 'tjunsh/ai-wrong-notebook'),
                  row('许可证', 'MIT License'),
                  row('说明', '保留原作者版权声明与 MIT 许可证；本项目在其基础上增加 '
                      'DeepSeek 接入、墨水屏显示优化、知识点体系与学习地图等能力。'),
                  linkButton('打开基座项目仓库', baseRepoUrl),
                ]),
                const SizedBox(height: 24),
                section('参考项目', <Widget>[
                  row('名称', 'margrop/wrong-notebook'),
                  row('许可证', 'MIT License'),
                  row('说明', '仅作为功能与工程参考（导入校对与幂等任务、小问结构化、'
                      '掌握度规则、组卷规则、Mock AI 测试等）；'
                      '翻译其纯算法或测试用例时保留 wttwins 与 margrop 的版权和许可证说明。'),
                  linkButton('打开参考项目仓库', referenceRepoUrl),
                  linkButton('wttwins 项目/许可证', wttwinsUrl),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
