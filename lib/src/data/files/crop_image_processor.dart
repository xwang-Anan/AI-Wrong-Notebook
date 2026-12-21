import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Size;

import 'package:image/image.dart' as img;
import 'package:smart_wrong_notebook/src/features/capture/application/crop_geometry.dart';

/// 框选预览：已按 EXIF 方向摆正并压缩到适合屏幕显示的 JPEG。
class CropPreviewData {
  const CropPreviewData({
    required this.previewBytes,
    required this.width,
    required this.height,
  });

  final Uint8List previewBytes;

  /// 摆正后的原图像素宽高（坐标换算基准）。
  final int width;
  final int height;

  Size get pixelSize => Size(width.toDouble(), height.toDouble());
}

class CropImageRequest {
  const CropImageRequest({required this.bytes, required this.rect});

  final Uint8List bytes;
  final CropPixelRect rect;
}

/// 在后台 isolate 执行：解码原图、烘焙 EXIF 方向、生成屏幕预览。
///
/// 不在这里裁切；裁切时仍会对原始字节重新解码，避免预览二次压缩损失。
CropPreviewData prepareCropPreview(
  Uint8List bytes, {
  int maxPreviewLongEdge = 2000,
}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) {
    throw const FormatException('无法解码图片');
  }
  final oriented = img.bakeOrientation(decoded);
  final width = oriented.width;
  final height = oriented.height;
  final longest = math.max(width, height);
  img.Image preview = oriented;
  if (longest > maxPreviewLongEdge) {
    final scale = maxPreviewLongEdge / longest;
    preview = img.copyResize(
      oriented,
      width: math.max(1, (width * scale).round()),
      height: math.max(1, (height * scale).round()),
      interpolation: img.Interpolation.average,
    );
  }
  return CropPreviewData(
    previewBytes: img.encodeJpg(preview, quality: 90),
    width: width,
    height: height,
  );
}

/// 在后台 isolate 执行：按屏幕选框换算出的原图像素矩形裁切。
Uint8List cropImageBytes(CropImageRequest request) {
  final decoded = img.decodeImage(request.bytes);
  if (decoded == null) {
    throw const FormatException('无法解码图片');
  }
  final oriented = img.bakeOrientation(decoded);
  final maxX = oriented.width;
  final maxY = oriented.height;
  final rect = request.rect;
  final left = rect.left.clamp(0, maxX - 1).toInt();
  final top = rect.top.clamp(0, maxY - 1).toInt();
  final right = rect.right.clamp(left + 1, maxX).toInt();
  final bottom = rect.bottom.clamp(top + 1, maxY).toInt();
  final cropped = img.copyCrop(
    oriented,
    x: left,
    y: top,
    width: right - left,
    height: bottom - top,
  );
  return img.encodeJpg(cropped, quality: 82);
}
