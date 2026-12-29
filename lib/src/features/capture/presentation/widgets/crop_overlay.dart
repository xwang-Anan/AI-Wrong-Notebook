import 'dart:typed_data';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:smart_wrong_notebook/src/features/capture/application/crop_geometry.dart';

/// 自研固定照片框选舞台：
///
/// * 照片固定适配后不平移、不缩放；
/// * 只有选框响应手势（四角四边调整、框内移动、框外不处理）；
/// * 照片包在独立的 RepaintBoundary 中，拖动时只重绘选框覆盖层，
///   避免彩色墨水屏整屏闪动。
class CropStage extends StatelessWidget {
  const CropStage({
    super.key,
    required this.imageBytes,
    required this.imagePixelSize,
    required this.controller,
  });

  /// W8（saito 2026-12-29 澄清）：进入框选时图框落在照片边缘，
  /// 照片周边保留安全区域，避免手势与操作冲突。
  /// 安全区 = 手柄触控半宽 28dp + 手势净距 12dp = 40dp，
  /// 保证初始图框在照片边上时，手柄触控区距舞台边仍 ≥12dp，
  /// 不贴屏边触发系统边缘手势；不再四边统一内缩 64dp。
  static const double handleTouchSize = 56;
  static const double gestureClearance = 12;
  static const double handleEdgeInset =
      handleTouchSize / 2 + gestureClearance;

  final Uint8List imageBytes;
  final Size imagePixelSize;
  final CropSelectionController controller;

  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final stageSize = Size(constraints.maxWidth, constraints.maxHeight);
        final imageRect = CropGeometry.fitImageRect(
          available: stageSize,
          imageSize: imagePixelSize,
          margin: handleEdgeInset,
        );
        controller.setLayout(
          imageRect: imageRect,
          imagePixelSize: imagePixelSize,
        );
        return ColoredBox(
          color: surface,
          child: GestureDetector(
            key: const Key('crop-stage-gesture'),
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.start,
            supportedDevices: const <PointerDeviceKind>{
              PointerDeviceKind.touch,
              PointerDeviceKind.stylus,
              PointerDeviceKind.invertedStylus,
            },
            onPanStart: (DragStartDetails details) {
              controller.beginDrag(details.localPosition);
            },
            onPanUpdate: (DragUpdateDetails details) {
              controller.updateDrag(details.localPosition);
            },
            onPanEnd: (_) => controller.endDrag(),
            onPanCancel: controller.endDrag,
            child: Stack(
              fit: StackFit.expand,
              children: <Widget>[
                Positioned.fromRect(
                  rect: imageRect,
                  child: RepaintBoundary(
                    child: Image.memory(
                      imageBytes,
                      key: const Key('crop-preview-image'),
                      fit: BoxFit.fill,
                      filterQuality: FilterQuality.medium,
                      gaplessPlayback: true,
                      excludeFromSemantics: true,
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        key: const Key('crop-selection-overlay'),
                        painter: CropOverlayPainter(controller),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 选框覆盖层：只在照片内选区外压暗，并绘制高对比度边框与 8 个手柄。
class CropOverlayPainter extends CustomPainter {
  CropOverlayPainter(this.controller) : super(repaint: controller);

  final CropSelectionController controller;

  @override
  void paint(Canvas canvas, Size size) {
    final imageRect = controller.imageRect;
    if (imageRect.isEmpty) return;
    final crop = controller.selectionRectOnScreen;

    final dimPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(imageRect)
      ..addRect(crop);
    canvas.drawPath(dimPath, Paint()..color = const Color(0x99000000));

    // 黑白双层边框保证在浅色纸张/深色照片上都清晰可见，不依赖彩色。
    canvas.drawRect(
      crop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4
        ..color = Colors.black,
    );
    canvas.drawRect(
      crop,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..color = Colors.white,
    );

    final handlePoints = CropGeometry.handlePoints(crop);
    for (final point in handlePoints) {
      final outer = Rect.fromCenter(center: point, width: 24, height: 24);
      final inner = Rect.fromCenter(center: point, width: 15, height: 15);
      canvas.drawRRect(
        RRect.fromRectAndRadius(outer, const Radius.circular(3)),
        Paint()..color = Colors.black,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(inner, const Radius.circular(2)),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CropOverlayPainter oldDelegate) => true;
}
