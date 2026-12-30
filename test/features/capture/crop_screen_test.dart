import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/data/files/crop_image_processor.dart';
import 'package:smart_wrong_notebook/src/features/capture/application/crop_geometry.dart';
import 'package:smart_wrong_notebook/src/features/capture/presentation/widgets/crop_overlay.dart';

img.Image _quadrantImage({int width = 200, int height = 100}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  final halfW = width ~/ 2;
  final halfH = height ~/ 2;
  img.fillRect(image,
      x1: 0,
      y1: 0,
      x2: halfW - 1,
      y2: halfH - 1,
      color: img.ColorRgb8(220, 20, 20));
  img.fillRect(image,
      x1: halfW,
      y1: 0,
      x2: width - 1,
      y2: halfH - 1,
      color: img.ColorRgb8(20, 200, 20));
  img.fillRect(image,
      x1: 0,
      y1: halfH,
      x2: halfW - 1,
      y2: height - 1,
      color: img.ColorRgb8(20, 20, 220));
  img.fillRect(image,
      x1: halfW,
      y1: halfH,
      x2: width - 1,
      y2: height - 1,
      color: img.ColorRgb8(230, 200, 20));
  return image;
}

void _expectReddish(img.Pixel pixel) {
  expect(pixel.r, greaterThan(160));
  expect(pixel.g, lessThan(100));
  expect(pixel.b, lessThan(100));
}

void _expectBluish(img.Pixel pixel) {
  expect(pixel.b, greaterThan(160));
  expect(pixel.r, lessThan(100));
  expect(pixel.g, lessThan(100));
}

void _expectYellowish(img.Pixel pixel) {
  expect(pixel.r, greaterThan(160));
  expect(pixel.g, greaterThan(140));
  expect(pixel.b, lessThan(100));
}

Future<void> _pumpStage(
  WidgetTester tester, {
  required Size stageSize,
  required Size imageSize,
  required CropSelectionController controller,
}) async {
  final sample = img.Image(width: 8, height: 4, numChannels: 3);
  img.fill(sample, color: img.ColorRgb8(240, 240, 240));
  final bytes = Uint8List.fromList(img.encodePng(sample));
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: stageSize.width,
            height: stageSize.height,
            child: CropStage(
              imageBytes: bytes,
              imagePixelSize: imageSize,
              controller: controller,
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  group('CropGeometry 坐标与布局', () {
    test('横屏/竖屏都完整适配并保持比例', () {
      final landscape = CropGeometry.fitImageRect(
        available: const Size(800, 400),
        imageSize: const Size(1000, 1400),
      );
      expect(landscape.width / landscape.height, closeTo(1000 / 1400, 0.001));
      expect(landscape.left, greaterThanOrEqualTo(0));
      expect(landscape.top, greaterThanOrEqualTo(0));
      expect(landscape.right, lessThanOrEqualTo(800));
      expect(landscape.bottom, lessThanOrEqualTo(400));

      final portrait = CropGeometry.fitImageRect(
        available: const Size(400, 800),
        imageSize: const Size(1000, 1400),
      );
      expect(portrait.width / portrait.height, closeTo(1000 / 1400, 0.001));
      expect(portrait.left, greaterThanOrEqualTo(0));
      expect(portrait.top, greaterThanOrEqualTo(0));
      expect(portrait.right, lessThanOrEqualTo(400));
      expect(portrait.bottom, lessThanOrEqualTo(800));
    });

    test('归一化选框换算原图像素，框哪裁哪', () {
      final rect = CropGeometry.toPixelRect(
        const Rect.fromLTRB(0.5, 0.5, 1, 1),
        const Size(200, 100),
      );
      expect(rect,
          const CropPixelRect(left: 100, top: 50, right: 200, bottom: 100));
      final full = CropGeometry.toPixelRect(
        const Rect.fromLTRB(0, 0, 1, 1),
        const Size(200, 100),
      );
      expect(
          full, const CropPixelRect(left: 0, top: 0, right: 200, bottom: 100));
    });
  });

  group('自研框选图像处理', () {
    test('框选右下象限裁出对应像素内容', () {
      final source =
          Uint8List.fromList(img.encodeJpg(_quadrantImage(), quality: 95));
      final rect = CropGeometry.toPixelRect(
        const Rect.fromLTRB(0.5, 0.5, 1, 1),
        const Size(200, 100),
      );
      final cropped =
          cropImageBytes(CropImageRequest(bytes: source, rect: rect));
      final decoded = img.decodeImage(cropped)!;
      expect(decoded.width, 100);
      expect(decoded.height, 50);
      _expectYellowish(decoded.getPixel(50, 25));
    });

    test('框选左上象限裁出红色内容', () {
      final source =
          Uint8List.fromList(img.encodeJpg(_quadrantImage(), quality: 95));
      final rect = CropGeometry.toPixelRect(
        const Rect.fromLTRB(0, 0, 0.5, 0.5),
        const Size(200, 100),
      );
      final decoded = img.decodeImage(
        cropImageBytes(CropImageRequest(bytes: source, rect: rect)),
      )!;
      expect(decoded.width, 100);
      expect(decoded.height, 50);
      _expectReddish(decoded.getPixel(50, 25));
    });

    test('EXIF orientation=6 烘焙后再裁切，方向不回归', () {
      final image = img.Image(width: 120, height: 60, numChannels: 3);
      img.fillRect(image,
          x1: 0, y1: 0, x2: 59, y2: 59, color: img.ColorRgb8(220, 20, 20));
      img.fillRect(image,
          x1: 60, y1: 0, x2: 119, y2: 59, color: img.ColorRgb8(20, 20, 220));
      image.exif.imageIfd.orientation = 6;
      final encoded = Uint8List.fromList(img.encodeJpg(image, quality: 95));
      final bytes = img.injectJpgExif(encoded, image.exif)!;
      expect(img.decodeJpgExif(bytes)!.imageIfd.orientation, 6);

      final preview = prepareCropPreview(bytes);
      expect(preview.width, 60);
      expect(preview.height, 120);
      final previewImage = img.decodeImage(preview.previewBytes)!;
      expect(previewImage.width, 60);
      expect(previewImage.height, 120);
      // orientation=6 顺时针转 90°：原左半红 → 摆正后上半红。
      _expectReddish(previewImage.getPixel(30, 20));
      _expectBluish(previewImage.getPixel(30, 100));

      final topHalf = CropGeometry.toPixelRect(
        const Rect.fromLTRB(0, 0, 1, 0.5),
        Size(preview.width.toDouble(), preview.height.toDouble()),
      );
      final cropped = img.decodeImage(
        cropImageBytes(CropImageRequest(bytes: bytes, rect: topHalf)),
      )!;
      expect(cropped.width, 60);
      expect(cropped.height, 60);
      _expectReddish(cropped.getPixel(30, 30));
    });

    test('预览压缩到长边上限但保留原图坐标尺寸', () {
      final bytes = Uint8List.fromList(
        img.encodeJpg(_quadrantImage(width: 240, height: 120), quality: 92),
      );
      final preview = prepareCropPreview(bytes, maxPreviewLongEdge: 120);
      expect(preview.width, 240);
      expect(preview.height, 120);
      final decoded = img.decodeImage(preview.previewBytes)!;
      expect(decoded.width, 120);
      expect(decoded.height, 60);
    });

    test('无法解码的图片明确报错', () {
      expect(
        () => prepareCropPreview(Uint8List.fromList(<int>[1, 2, 3])),
        throwsFormatException,
      );
      expect(
        () => cropImageBytes(
          CropImageRequest(
            bytes: Uint8List.fromList(<int>[1, 2, 3]),
            rect: const CropPixelRect(left: 0, top: 0, right: 10, bottom: 10),
          ),
        ),
        throwsFormatException,
      );
    });
  });

  group('CropSelectionController 手势语义', () {
    CropSelectionController controllerFor(Size stageSize, Size imageSize) {
      final imageRect = CropGeometry.fitImageRect(
        available: stageSize,
        imageSize: imageSize,
      );
      final controller = CropSelectionController();
      controller.setLayout(imageRect: imageRect, imagePixelSize: imageSize);
      return controller;
    }

    test('手柄触控区 ≥56dp，四角四边与框内可命中，框外不可', () {
      final controller =
          controllerFor(const Size(400, 600), const Size(200, 100));
      final crop = controller.selectionRectOnScreen;
      expect(controller.handleTouchSize, greaterThanOrEqualTo(56));
      // 角手柄向外偏 25dp 仍命中（56dp 触控区的一半为 28dp）。
      final outsideCorner = crop.topLeft + const Offset(-25, -25);
      expect(controller.handleAt(outsideCorner), CropHandle.topLeft);
      expect(controller.handleAt(crop.topCenter), CropHandle.top);
      expect(controller.handleAt(crop.centerRight), CropHandle.right);
      expect(controller.handleAt(crop.bottomLeft), CropHandle.bottomLeft);
      expect(controller.handleAt(crop.center), CropHandle.move);
      expect(controller.handleAt(const Offset(5, 5)), isNull);
    });

    test('拖框外不改选框和照片位置', () {
      final controller =
          controllerFor(const Size(400, 600), const Size(200, 100));
      final imageRect = controller.imageRect;
      controller.beginDrag(const Offset(5, 5));
      controller.updateDrag(const Offset(100, 100));
      controller.endDrag();
      expect(controller.selection, const Rect.fromLTRB(0, 0, 1, 1));
      expect(controller.imageRect, imageRect);
    });

    test('框内整体移动并限制在照片内', () {
      final controller =
          controllerFor(const Size(400, 600), const Size(200, 100));
      final crop = controller.selectionRectOnScreen;
      // 先向内收出 80×40dp，给整体移动留出空间。
      controller.beginDrag(crop.topLeft);
      controller.updateDrag(crop.topLeft + const Offset(80, 40));
      controller.endDrag();
      final shrunk = controller.selectionRectOnScreen;
      controller.beginDrag(shrunk.center);
      controller.updateDrag(shrunk.center + const Offset(-40, -20));
      controller.endDrag();
      final expectedDx = 40 / controller.imageRect.width;
      final expectedDy = 20 / controller.imageRect.height;
      expect(controller.selection.left, closeTo(expectedDx, 0.0001));
      expect(controller.selection.top, closeTo(expectedDy, 0.0001));
      expect(
        controller.selection.width,
        closeTo(1 - 80 / controller.imageRect.width, 0.0001),
      );
      expect(
        controller.selection.height,
        closeTo(1 - 40 / controller.imageRect.height, 0.0001),
      );
      // 往右上继续拖不能越界。
      final moved = controller.selectionRectOnScreen;
      controller.beginDrag(moved.center);
      controller.updateDrag(moved.center + const Offset(500, 500));
      controller.endDrag();
      expect(controller.selection.right, lessThanOrEqualTo(1.0));
      expect(controller.selection.bottom, lessThanOrEqualTo(1.0));
    });

    test('最小高度 40dp、最小宽度 80dp，不设行数概念', () {
      final controller =
          controllerFor(const Size(400, 600), const Size(200, 100));
      final crop = controller.selectionRectOnScreen;
      // 左边拖过头，宽度只能缩到 80dp。
      controller.beginDrag(crop.centerLeft);
      controller.updateDrag(crop.centerLeft + const Offset(500, 0));
      controller.endDrag();
      expect(controller.selectionRectOnScreen.width, closeTo(80, 0.01));

      // 上边拖过头，高度只能缩到 40dp。
      final topCrop = controller.selectionRectOnScreen;
      controller.beginDrag(topCrop.topCenter);
      controller.updateDrag(topCrop.topCenter + const Offset(0, 500));
      controller.endDrag();
      expect(controller.selectionRectOnScreen.height, closeTo(40, 0.01));
    });
  });

  group('CropStage 手势与横竖屏', () {
    Offset stageGlobal(WidgetTester tester, Offset local) {
      final topLeft =
          tester.getTopLeft(find.byKey(const Key('crop-stage-gesture')));
      return topLeft + local;
    }

    testWidgets('四角手柄拖动，框外点击不移动照片', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(400, 600),
        imageSize: const Size(200, 100),
        controller: controller,
      );
      final imageRectBefore = controller.imageRect;
      final crop = controller.selectionRectOnScreen;
      await tester.dragFrom(
          stageGlobal(tester, crop.topLeft), const Offset(60, 30));
      await tester.pump();
      expect(controller.selection.left,
          closeTo(60 / imageRectBefore.width, 0.001));
      expect(controller.selection.top,
          closeTo(30 / imageRectBefore.height, 0.001));
      expect(controller.selection.right, 1);
      expect(controller.selection.bottom, 1);

      final afterShrink = controller.selection;
      await tester.dragFrom(
          stageGlobal(tester, const Offset(5, 5)), const Offset(50, 50));
      await tester.pump();
      expect(controller.selection, afterShrink);
      expect(controller.imageRect, imageRectBefore);
    });

    testWidgets('手写笔拖动手柄与手指一致', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(400, 600),
        imageSize: const Size(200, 100),
        controller: controller,
      );
      final crop = controller.selectionRectOnScreen;
      final gesture = await tester.startGesture(
        stageGlobal(tester, crop.topLeft),
        kind: PointerDeviceKind.stylus,
      );
      await gesture.moveBy(const Offset(40, 20));
      await gesture.up();
      await tester.pump();
      expect(controller.selection.left, greaterThan(0));
      expect(controller.selection.top, greaterThan(0));
    });

    testWidgets('横屏拖拽后换算回原图像素正确', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(760, 380),
        imageSize: const Size(800, 600),
        controller: controller,
      );
      final rect = controller.imageRect;
      final drag = Offset(rect.width * 0.25, rect.height * 0.2);
      await tester.dragFrom(stageGlobal(tester, rect.topLeft), drag);
      await tester.pump();
      final pixels = controller.pixelRect;
      expect(pixels.left, closeTo(200, 1));
      expect(pixels.top, closeTo(120, 1));
      expect(pixels.right, 800);
      expect(pixels.bottom, 600);
    });

    testWidgets('竖屏拖拽后换算回原图像素正确', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(400, 560),
        imageSize: const Size(800, 600),
        controller: controller,
      );
      final rect = controller.imageRect;
      final drag = Offset(rect.width * 0.25, rect.height * 0.2);
      // V5：图像内缩安全边距后仍从右上角内侧 1px 命中手柄，验证缩放换算。
      final start = stageGlobal(tester, rect.topRight - const Offset(1, 1));
      await tester.dragFrom(
        start,
        Offset(-drag.dx, drag.dy),
      );
      await tester.pump();
      final pixels = controller.pixelRect;
      expect(pixels.left, 0);
      expect(pixels.top, closeTo(120, 1));
      expect(pixels.right, closeTo(600, 1));
      expect(pixels.bottom, 600);
    });

    testWidgets('一行题可框选成功（最小高度以上）', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(400, 600),
        imageSize: const Size(1200, 1600),
        controller: controller,
      );
      final rect = controller.imageRect;
      // 先缩掉顶部和底部，再拖出约一行高的选框。
      await tester.dragFrom(
        stageGlobal(tester, rect.topLeft),
        Offset(rect.width * 0.1, rect.height * 0.4),
      );
      await tester.pump();
      await tester.dragFrom(
        stageGlobal(tester, controller.selectionRectOnScreen.bottomCenter),
        Offset(0, -rect.height * 0.25),
      );
      await tester.pump();
      expect(controller.selectionRectOnScreen.height, greaterThanOrEqualTo(40));
      expect(controller.selectionRectOnScreen.width, greaterThanOrEqualTo(80));
      final pixels = controller.pixelRect;
      expect(pixels.width, greaterThan(0));
      expect(pixels.height, greaterThan(0));
    });

    testWidgets('W8 初始图框落在照片边缘，安全区含手势净距', (WidgetTester tester) async {
      final controller = CropSelectionController();
      await _pumpStage(
        tester,
        stageSize: const Size(400, 600),
        imageSize: const Size(200, 100),
        controller: controller,
      );
      final rect = controller.imageRect;
      // 进入框选：图框与照片边缘完全重合。
      expect(controller.selectionRectOnScreen, rect);
      expect(CropStage.handleEdgeInset, 40);
      // 手柄触控区距舞台边 ≥12dp，不贴屏边触发系统手势。
      expect(rect.left - CropStage.handleTouchSize / 2,
          greaterThanOrEqualTo(CropStage.gestureClearance));
      expect(rect.top - CropStage.handleTouchSize / 2,
          greaterThanOrEqualTo(CropStage.gestureClearance));
      expect(400 - rect.right - CropStage.handleTouchSize / 2,
          greaterThanOrEqualTo(CropStage.gestureClearance));
      expect(600 - rect.bottom - CropStage.handleTouchSize / 2,
          greaterThanOrEqualTo(CropStage.gestureClearance));
      expect(rect.left, greaterThanOrEqualTo(CropStage.handleEdgeInset));
      expect(rect.top, greaterThanOrEqualTo(CropStage.handleEdgeInset));
      expect(rect.right, lessThanOrEqualTo(400 - CropStage.handleEdgeInset));
      expect(rect.bottom, lessThanOrEqualTo(600 - CropStage.handleEdgeInset));

      final crop = controller.selectionRectOnScreen;
      await tester.dragFrom(
          stageGlobal(tester, crop.topLeft), const Offset(-500, -500));
      await tester.pump();
      final dragged = controller.selectionRectOnScreen;
      expect(dragged.left, closeTo(rect.left, 0.5));
      expect(dragged.top, closeTo(rect.top, 0.5));
    });
  });
}
