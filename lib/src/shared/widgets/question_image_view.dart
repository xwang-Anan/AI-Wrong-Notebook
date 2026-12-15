import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/theme/display_settings.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'package:smart_wrong_notebook/src/data/files/image_processing_service.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';

/// 6.7：展示图优先；未处理/无展示图时回退题目图片（兼容存量数据）。
String questionDisplayImagePath(QuestionRecord record) {
  final display = record.displayImagePath?.trim() ?? '';
  if (display.isNotEmpty) return display;
  return record.imagePath;
}

/// 打开题目图片全屏查看：默认灰度（记住设置），可切换黑白二值与增强。
void showQuestionFullImage(BuildContext context, String imagePath) {
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => QuestionFullImageViewer(imagePath: imagePath),
    ),
  );
}

class QuestionFullImageViewer extends ConsumerStatefulWidget {
  const QuestionFullImageViewer({super.key, required this.imagePath});

  final String imagePath;

  @override
  ConsumerState<QuestionFullImageViewer> createState() =>
      _QuestionFullImageViewerState();
}

class _QuestionFullImageViewerState
    extends ConsumerState<QuestionFullImageViewer> {
  late ImageDisplayMode _mode;
  late bool _enhanced;
  Future<File>? _binaryFuture;

  @override
  void initState() {
    super.initState();
    _mode = ref.read(displaySettingsProvider).imageDisplayMode;
    _enhanced = shouldEnhanceImages(context);
    _prepareBinary();
  }

  void _prepareBinary() {
    _binaryFuture = _mode == ImageDisplayMode.binary
        ? ImageProcessingService.shared.binaryDisplayFile(widget.imagePath)
        : null;
  }

  void _toggleMode() {
    final next = _mode == ImageDisplayMode.binary
        ? ImageDisplayMode.grayscale
        : ImageDisplayMode.binary;
    setState(() {
      _mode = next;
      _prepareBinary();
    });
    unawaited(ref.read(displaySettingsProvider.notifier).setImageDisplayMode(next));
  }

  @override
  Widget build(BuildContext context) {
    final eink = isEinkMode(context);
    final fg = eink ? const Color(0xFF111111) : Colors.white;
    final background = eink ? const Color(0xFFF7F7F7) : Colors.black;
    final isBinary = _mode == ImageDisplayMode.binary;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        backgroundColor: background,
        foregroundColor: fg,
        title: const Text('原图'),
        actions: <Widget>[
          TextButton(
            key: const Key('toggle-image-binary'),
            onPressed: _toggleMode,
            child: Text(isBinary ? '灰度' : '黑白二值'),
          ),
          if (!isBinary)
            TextButton(
              key: const Key('toggle-image-enhance'),
              onPressed: () => setState(() => _enhanced = !_enhanced),
              child: Text(_enhanced ? '原图' : '增强'),
            ),
        ],
      ),
      body: Center(
        child: isBinary
            ? FutureBuilder<File>(
                future: _binaryFuture,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const CircularProgressIndicator();
                  }
                  if (snapshot.hasError || snapshot.data == null) {
                    return _buildGrayscaleImage(context, cacheWidth: 1600);
                  }
                  return InteractiveViewer(
                    maxScale: 4,
                    child: Image.file(
                      snapshot.data!,
                      cacheWidth: 1600,
                      filterQuality: FilterQuality.none,
                      errorBuilder: (_, __, ___) =>
                          const Center(child: Text('图片加载失败')),
                    ),
                  );
                },
              )
            : InteractiveViewer(
                maxScale: 4,
                child: _buildGrayscaleImage(context, cacheWidth: 1600),
              ),
      ),
    );
  }

  Widget _buildGrayscaleImage(
    BuildContext context, {
    required int cacheWidth,
  }) {
    return ColorFiltered(
      colorFilter: _enhanced
          ? kEinkPhotoColorFilter
          : const ColorFilter.mode(Colors.transparent, BlendMode.dst),
      child: Image.file(
        File(widget.imagePath),
        cacheWidth: cacheWidth,
        filterQuality: FilterQuality.medium,
        errorBuilder: (_, __, ___) => const Center(child: Text('图片加载失败')),
      ),
    );
  }
}
