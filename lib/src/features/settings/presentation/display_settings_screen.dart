import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/app/theme/display_settings.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/data/services/question_image_post_processor.dart';

/// 墨屏与显示设置（BOOX Tab10C Pro 等彩色电子纸设备优化入口）。
class DisplaySettingsScreen extends ConsumerWidget {
  const DisplaySettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final display = ref.watch(displaySettingsProvider);
    final notifier = ref.read(displaySettingsProvider.notifier);
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eink = isEinkMode(context);

    return Scaffold(
      appBar: AppBar(
        title: const Text('墨屏与显示'),
        leading: IconButton(
          tooltip: '返回',
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      body: ListView(
        key: const Key('display-settings-scroll'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
        children: <Widget>[
          _InfoBanner(
            icon: CupertinoIcons.device_phone_portrait,
            title: '为 10.3 英寸彩色墨水屏优化',
            message: eink
                ? '当前已启用墨水屏显示模式：白底黑字高对比、正文放大、关闭动画与阴影，并固定使用浅色主题。'
                : '当前使用普通显示模式。建议在 BOOX 等墨水屏设备上开启下方的「墨水屏模式」。',
          ),
          const SizedBox(height: 20),
          Text('显示模式', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _Section(
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  key: const Key('eink-mode-switch'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  title: const Text('墨水屏模式'),
                  subtitle: const Text(
                    '高对比配色、全局字号放大、关闭页面动画与水波纹、固定浅色主题；'
                    '题目照片自动提升对比度，减少彩色墨水屏的灰雾与残影。',
                  ),
                  value: display.einkMode,
                  onChanged: (value) => notifier.setEinkMode(value),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: colorScheme.outlineVariant,
                ),
                SwitchListTile(
                  key: const Key('enhance-images-switch'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  title: const Text('题目照片增强'),
                  subtitle: const Text('提高照片对比度，让印刷体与手写笔迹更清晰。'),
                  value: display.enhanceImages,
                  onChanged: display.einkMode
                      ? (value) => notifier.setEnhanceImages(value)
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('题目图片', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _Section(
            child: Column(
              children: <Widget>[
                SwitchListTile(
                  key: const Key('keep-original-image-switch'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  title: const Text('保留彩色原图'),
                  subtitle: const Text(
                    '关闭时入库后生成灰度展示图并删除彩色原图（材料题、待人工核对、'
                    'OCR 空文本、低置信度题例外，确认完成前保留原图），可节省存储并减少彩色墨水屏抖动。',
                  ),
                  value: display.keepOriginalImage,
                  onChanged: (value) => notifier.setKeepOriginalImage(value),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: colorScheme.outlineVariant,
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      const Text('题目图片显示模式'),
                      const SizedBox(height: 4),
                      Text(
                        '灰度适合大多数题目照片；黑白二值适合纯文字/公式截图，全屏查看时可切换并记住选择。',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: <Widget>[
                          for (final mode in ImageDisplayMode.values)
                            ChoiceChip(
                              key: Key('image-display-mode-${mode.name}'),
                              label: Text(mode.label),
                              selected: display.imageDisplayMode == mode,
                              onSelected: (_) =>
                                  notifier.setImageDisplayMode(mode),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Divider(
                  height: 1,
                  indent: 16,
                  endIndent: 16,
                  color: colorScheme.outlineVariant,
                ),
                ListTile(
                  key: const Key('migrate-question-images'),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  title: const Text('迁移存量题目图片'),
                  subtitle: const Text(
                    '为已有题目补生成灰度展示图，并按设置清理原图；材料题/待核对题保留原图，失败可重试。',
                  ),
                  trailing: const Icon(CupertinoIcons.chevron_right),
                  onTap: () => showDialog<void>(
                    context: context,
                    barrierDismissible: false,
                    builder: (_) => const _ImageMigrationDialog(),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          Text('全局字号', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _Section(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: Text(
                          '当前 ${(display.textScale * 100).round()}%',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                      Text(
                        '10.3 寸建议 115% ~ 130%',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: <Widget>[
                      for (final preset in DisplaySettings.textScalePresets)
                        _TextScaleOption(
                          key: Key(
                            'text-scale-${preset.toStringAsFixed(2)}',
                          ),
                          label: '${(preset * 100).round()}%',
                          selected: (display.textScale - preset).abs() < 0.005,
                          onTap: () => notifier.setTextScale(preset),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: colorScheme.surface,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: colorScheme.outlineVariant,
                        width: eink ? 1.5 : 1,
                      ),
                    ),
                    child: const Text(
                      '预览：函数 f(x)=ax²+bx+c 的顶点坐标为 (-b/2a, (4ac-b²)/4a)。'
                      '阅读时长较长时，可适当放大字号并配合设备自带的刷新模式。',
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('墨水屏使用建议', style: theme.textTheme.titleMedium),
          const SizedBox(height: 8),
          _Section(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: const <Widget>[
                _Tip(index: '1', text: '阅读错题时使用 BOOX 的「普通刷新」，翻页再用「极速刷新」，可兼顾清晰度与速度。'),
                _Tip(index: '2', text: '关闭系统的「深色模式」；本应用在墨水屏模式下已固定浅色，深色底会使残影明显。'),
                _Tip(index: '3', text: '识别题目照片时保持光线均匀，必要时在裁剪页放大拍摄区域后再识别。'),
                _Tip(index: '4', text: '手写批注推荐使用黑色笔迹，彩色笔迹在 150ppi 彩色层上会偏淡。'),
              ],
            ),
          ),
          const SizedBox(height: 24),
          OutlinedButton.icon(
            key: const Key('reset-display-settings'),
            onPressed: () async {
              await notifier.setEinkMode(DisplaySettings.defaults.einkMode);
              await notifier
                  .setTextScale(DisplaySettings.defaults.textScale);
              await notifier.setEnhanceImages(
                  DisplaySettings.defaults.enhanceImages);
              await notifier.setKeepOriginalImage(
                  DisplaySettings.defaults.keepOriginalImage);
              await notifier.setImageDisplayMode(
                  DisplaySettings.defaults.imageDisplayMode);
            },
            icon: const Icon(CupertinoIcons.arrow_counterclockwise, size: 18),
            label: const Text('恢复默认显示设置'),
          ),
        ],
      ),
    );
  }
}

class _TextScaleOption extends StatelessWidget {
  const _TextScaleOption({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final eink = isEinkMode(context);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          constraints: const BoxConstraints(minWidth: 72, minHeight: 56),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? colorScheme.primary
                : colorScheme.surface,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: selected
                  ? colorScheme.primary
                  : colorScheme.outlineVariant,
              width: eink ? 1.5 : 1,
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  color: selected
                      ? colorScheme.onPrimary
                      : colorScheme.onSurface,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final eink = isEinkMode(context);
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colorScheme.outlineVariant,
          width: eink ? 1.5 : 1,
        ),
      ),
      child: child,
    );
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final eink = isEinkMode(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: eink ? colorScheme.outline : colorScheme.outlineVariant,
          width: eink ? 1.5 : 1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(icon, size: 22, color: colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(title, style: theme.textTheme.titleSmall),
                const SizedBox(height: 4),
                Text(message, style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Tip extends StatelessWidget {
  const _Tip({required this.index, required this.text});

  final String index;
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(
            index,
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(text, style: theme.textTheme.bodySmall)),
        ],
      ),
    );
  }
}

/// 6.7：存量题目图片迁移（可中断、失败保留原图并可重试）。
class _ImageMigrationDialog extends ConsumerStatefulWidget {
  const _ImageMigrationDialog();

  @override
  ConsumerState<_ImageMigrationDialog> createState() =>
      _ImageMigrationDialogState();
}

class _ImageMigrationDialogState extends ConsumerState<_ImageMigrationDialog> {
  bool _running = true;
  String _status = '准备中…';
  ImageMigrationReport? _report;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run());
  }

  Future<void> _run() async {
    setState(() {
      _running = true;
      _error = null;
      _report = null;
      _status = '准备中…';
    });
    try {
      final report = await ref
          .read(questionImagePostProcessorProvider)
          .migrateExistingQuestions(
        onProgress: (processed, total) {
          if (mounted) {
            setState(() => _status = '已处理 $processed / $total');
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _running = false;
        _status = '完成';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = '$e';
        _running = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final report = _report;
    final failed = report?.failed ?? 0;
    return AlertDialog(
      title: const Text('迁移存量题目图片'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          if (_running) ...<Widget>[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
            Text(_status),
          ] else if (_error != null) ...<Widget>[
            Text('迁移出错：$_error'),
            const SizedBox(height: 8),
            const Text('已处理的题目不受影响，可重试继续。'),
          ] else if (report != null) ...<Widget>[
            Text('共 ${report.total} 道待处理'),
            Text('已处理 ${report.processed} 道'
                '（删除原图 ${report.deletedOriginals}，保留原图 ${report.keptOriginal}）'),
            Text('跳过 ${report.skipped}，失败 ${report.failed}'),
            if (report.orphanRemoved > 0 || report.orphanFailures > 0)
              Text('孤儿图片清理：删除 ${report.orphanRemoved}，'
                  '失败 ${report.orphanFailures}'),
            if (failed > 0) ...<Widget>[
              const SizedBox(height: 8),
              Text('有 $failed 道失败，已保留彩色原图，可重试。'),
            ],
            if (report.orphanFailures > 0) ...<Widget>[
              const SizedBox(height: 8),
              Text('有 ${report.orphanFailures} 张孤儿图片清理失败，请检查存储权限后重试。'),
            ],
          ],
        ],
      ),
      actions: <Widget>[
        if (!_running &&
            (_error != null || failed > 0 || (report?.orphanFailures ?? 0) > 0))
          TextButton(
            key: const Key('retry-image-migration'),
            onPressed: _run,
            child: const Text('重试'),
          ),
        TextButton(
          key: const Key('close-image-migration'),
          onPressed: _running ? null : () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    );
  }
}
