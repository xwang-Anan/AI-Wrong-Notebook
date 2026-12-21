import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/files/crop_image_processor.dart';
import 'package:smart_wrong_notebook/src/domain/models/content_status.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/features/capture/application/crop_geometry.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/widgets/crop_overlay.dart';

CropPreviewData _prepareCropPreviewInIsolate(Uint8List bytes) =>
    prepareCropPreview(bytes);

Uint8List _cropImageInIsolate(CropImageRequest request) =>
    cropImageBytes(request);

class ImageCropScreen extends ConsumerStatefulWidget {
  const ImageCropScreen({super.key});

  @override
  ConsumerState<ImageCropScreen> createState() => _ImageCropScreenState();
}

class _ImageCropScreenState extends ConsumerState<ImageCropScreen> {
  CropSelectionController? _controller;
  Uint8List? _originalBytes;
  CropPreviewData? _previewData;
  bool _loading = true;
  bool _cropping = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadImage();
    });
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  Future<void> _loadImage() async {
    final current = ref.read(currentQuestionProvider);
    final path = current?.imagePath.trim() ?? '';
    if (current == null || path.isEmpty) {
      setState(() {
        _loading = false;
        _error = '没有可裁剪的题目图片';
      });
      return;
    }
    final source = File(path);
    if (!await source.exists()) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '找不到原始图片，请重新拍摄或选择';
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final bytes = await source.readAsBytes();
      final preview = await compute(
        _prepareCropPreviewInIsolate,
        bytes,
        debugLabel: 'crop-prepare-preview',
      );
      if (!mounted) return;
      final oldController = _controller;
      final controller = CropSelectionController();
      setState(() {
        _controller = controller;
        _originalBytes = bytes;
        _previewData = preview;
        _loading = false;
      });
      oldController?.dispose();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '图片打开失败：$error';
      });
    }
  }

  void _cancel() {
    if (_cropping) return;
    if (ref.read(currentQuestionProvider) == null) {
      context.go('/');
    } else {
      context.go('/capture/correction');
    }
  }

  Future<void> _confirmCrop() async {
    final current = ref.read(currentQuestionProvider);
    final controller = _controller;
    final original = _originalBytes;
    if (current == null ||
        controller == null ||
        original == null ||
        _cropping) {
      return;
    }
    setState(() => _cropping = true);
    File? tempFile;
    try {
      final croppedBytes = await compute(
        _cropImageInIsolate,
        CropImageRequest(bytes: original, rect: controller.pixelRect),
        debugLabel: 'crop-image',
      );
      final sourceParent = File(current.imagePath).parent;
      tempFile = File(
        '${sourceParent.path}${Platform.pathSeparator}'
        '.crop_${DateTime.now().microsecondsSinceEpoch}.jpg',
      );
      await tempFile.writeAsBytes(croppedBytes, flush: true);
      final savedPath =
          await ref.read(imageStorageServiceProvider).saveImage(tempFile);
      final newRecord = QuestionRecord.draft(
        id: current.id,
        imagePath: savedPath,
        subject: current.subject,
        recognizedText: '',
      ).copyWith(contentStatus: ContentStatus.processing);
      ref.read(currentQuestionProvider.notifier).state = newRecord;
      if (mounted) {
        context.go('/analysis/loading');
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('裁剪失败：$error')),
        );
      }
    } finally {
      if (tempFile != null) {
        try {
          if (await tempFile.exists()) await tempFile.delete();
        } catch (_) {
          // 临时文件清理失败不影响已保存的裁剪结果。
        }
      }
      if (mounted) {
        setState(() => _cropping = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final preview = _previewData;
    final controller = _controller;
    return Scaffold(
      appBar: AppBar(
        title: const Text('框选题目'),
        leading: IconButton(
          key: const Key('crop-back'),
          icon: const Icon(CupertinoIcons.chevron_left),
          onPressed: _cancel,
        ),
        actions: <Widget>[
          TextButton(
            key: const Key('crop-reset'),
            onPressed: _loading || _cropping || controller == null
                ? null
                : controller.resetToFull,
            child: const Text('重置'),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: <Widget>[
            Expanded(
              child: Stack(
                fit: StackFit.expand,
                children: <Widget>[
                  if (_loading)
                    const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          CircularProgressIndicator(),
                          SizedBox(height: 16),
                          Text('正在加载图片...'),
                        ],
                      ),
                    )
                  else if (_error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(CupertinoIcons.exclamationmark_triangle,
                                size: 36),
                            const SizedBox(height: 12),
                            Text(
                              _error!,
                              key: const Key('crop-error'),
                              textAlign: TextAlign.center,
                            ),
                            const SizedBox(height: 16),
                            Wrap(
                              spacing: 12,
                              children: <Widget>[
                                OutlinedButton(
                                  onPressed: _cancel,
                                  child: const Text('返回'),
                                ),
                                FilledButton(
                                  onPressed: _loadImage,
                                  child: const Text('重试'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    )
                  else if (preview != null && controller != null)
                    CropStage(
                      imageBytes: preview.previewBytes,
                      imagePixelSize: preview.pixelSize,
                      controller: controller,
                    ),
                  if (_cropping)
                    const ColoredBox(
                      color: Color(0x66000000),
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text('正在裁剪...'),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: <Widget>[
                  const Icon(CupertinoIcons.info_circle, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      '把作答一起框进来可分析错因',
                      key: const Key('crop-hint'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: OutlinedButton(
                      key: const Key('crop-cancel'),
                      onPressed: _cropping ? null : _cancel,
                      child: const Text('取消'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      key: const Key('crop-confirm'),
                      onPressed: _loading ||
                              _cropping ||
                              preview == null ||
                              controller == null
                          ? null
                          : _confirmCrop,
                      child: Text(_cropping ? '正在裁剪...' : '完成框选'),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
