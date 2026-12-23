import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

/// 当前正在拖动的框选命中区域。
enum CropHandle {
  topLeft,
  top,
  topRight,
  right,
  bottomRight,
  bottom,
  bottomLeft,
  left,
  move,
}

/// 原图像素坐标下的裁剪矩形（右/下为开区间）。
class CropPixelRect {
  const CropPixelRect({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final int left;
  final int top;
  final int right;
  final int bottom;

  int get width => right - left;
  int get height => bottom - top;

  @override
  bool operator ==(Object other) =>
      other is CropPixelRect &&
      other.left == left &&
      other.top == top &&
      other.right == right &&
      other.bottom == bottom;

  @override
  int get hashCode => Object.hash(left, top, right, bottom);

  @override
  String toString() =>
      'CropPixelRect($left,$top)-($right,$bottom) ${width}x$height';
}

/// 框选框与照片布局的纯几何换算，不依赖任何平台通道。
class CropGeometry {
  CropGeometry._();

  /// 适配框选舞台：照片完整显示、居中、不加边距留在 [margin] 内，
  /// 固定不动，不提供平移/缩放。
  static Rect fitImageRect({
    required Size available,
    required Size imageSize,
    double margin = 0,
  }) {
    if (available.width <= 0 ||
        available.height <= 0 ||
        imageSize.width <= 0 ||
        imageSize.height <= 0) {
      return Rect.zero;
    }
    final effectiveMargin =
        math.min(margin, math.min(available.width, available.height) / 4);
    final maxWidth = available.width - effectiveMargin * 2;
    final maxHeight = available.height - effectiveMargin * 2;
    final scale = math.min(
      maxWidth / imageSize.width,
      maxHeight / imageSize.height,
    );
    final width = imageSize.width * scale;
    final height = imageSize.height * scale;
    return Rect.fromLTWH(
      (available.width - width) / 2,
      (available.height - height) / 2,
      width,
      height,
    );
  }

  /// 归一化选框（0..1 相对原图）换算为原图像素矩形。
  static CropPixelRect toPixelRect(Rect normalized, Size imagePixelSize) {
    final width = imagePixelSize.width.round();
    final height = imagePixelSize.height.round();
    if (width <= 0 || height <= 0) {
      return const CropPixelRect(left: 0, top: 0, right: 0, bottom: 0);
    }
    final left = (normalized.left.clamp(0.0, 1.0) * width)
        .round()
        .clamp(0, width - 1)
        .toInt();
    final top = (normalized.top.clamp(0.0, 1.0) * height)
        .round()
        .clamp(0, height - 1)
        .toInt();
    final right = (normalized.right.clamp(0.0, 1.0) * width)
        .round()
        .clamp(left + 1, width)
        .toInt();
    final bottom = (normalized.bottom.clamp(0.0, 1.0) * height)
        .round()
        .clamp(top + 1, height)
        .toInt();
    return CropPixelRect(
      left: left,
      top: top,
      right: right,
      bottom: bottom,
    );
  }

  /// 8 个可见手柄中心点：四角 + 四边中点。
  static List<Offset> handlePoints(Rect rect) {
    return <Offset>[
      rect.topLeft,
      rect.topCenter,
      rect.topRight,
      rect.centerRight,
      rect.bottomRight,
      rect.bottomCenter,
      rect.bottomLeft,
      rect.centerLeft,
    ];
  }
}

/// 框选交互状态：整张照片固定，只由选框手势更新 [selection]。
///
/// [selection] 始终用相对原图的 0..1 归一化坐标保存，
/// 因此横竖屏旋转、布局变化后选框仍对应同一块原图区域。
class CropSelectionController extends ChangeNotifier {
  CropSelectionController({
    Rect initialSelection = const Rect.fromLTRB(0, 0, 1, 1),
    Rect? resetSelection,
    this.minSelectionWidth = 80,
    this.minSelectionHeight = 40,
    this.handleTouchSize = 56,
  })  : _selection = initialSelection,
        _resetSelection = resetSelection ?? initialSelection;

  /// 屏幕逻辑像素下的最小选框尺寸（约 80dp × 40dp）。
  final double minSelectionWidth;
  final double minSelectionHeight;

  /// 手柄触控区边长（≥56dp）。
  final double handleTouchSize;

  Rect _selection;
  final Rect _resetSelection;
  Rect _imageRect = Rect.zero;
  Size _imagePixelSize = Size.zero;
  CropHandle? _activeHandle;
  Offset _dragStartPosition = Offset.zero;
  Rect _dragStartSelection = Rect.zero;

  Rect get selection => _selection;
  Rect get imageRect => _imageRect;
  Size get imagePixelSize => _imagePixelSize;
  CropHandle? get activeHandle => _activeHandle;

  /// 选框在舞台上的显示矩形。
  Rect get selectionRectOnScreen {
    if (_imageRect.isEmpty) return Rect.zero;
    return Rect.fromLTRB(
      _imageRect.left + _selection.left * _imageRect.width,
      _imageRect.top + _selection.top * _imageRect.height,
      _imageRect.left + _selection.right * _imageRect.width,
      _imageRect.top + _selection.bottom * _imageRect.height,
    );
  }

  /// 当前选框换算回原图像素的裁剪矩形。
  CropPixelRect get pixelRect =>
      CropGeometry.toPixelRect(_selection, _imagePixelSize);

  /// 该布局下的归一化最小宽高（照片本身比最小框还小时不能超出照片）。
  double get minNormalizedWidth => _imageRect.isEmpty
      ? 0
      : math.min(1.0, minSelectionWidth / _imageRect.width);

  double get minNormalizedHeight => _imageRect.isEmpty
      ? 0
      : math.min(1.0, minSelectionHeight / _imageRect.height);

  /// 每次布局（含横竖屏切换）同步照片矩形，不触发重建。
  void setLayout({required Rect imageRect, required Size imagePixelSize}) {
    _imageRect = imageRect;
    _imagePixelSize = imagePixelSize;
    _activeHandle = null;
  }

  void resetToFull() {
    _activeHandle = null;
    _setSelection(_resetSelection);
  }

  /// 命中测试：四角优先，其次四边，最后框内整体移动；框外返回 null。
  CropHandle? handleAt(Offset position) {
    if (_imageRect.isEmpty) return null;
    final crop = selectionRectOnScreen;
    final half = handleTouchSize / 2;
    bool hitCorner(Offset center) =>
        (position.dx - center.dx).abs() <= half &&
        (position.dy - center.dy).abs() <= half;

    if (hitCorner(crop.topLeft)) return CropHandle.topLeft;
    if (hitCorner(crop.topRight)) return CropHandle.topRight;
    if (hitCorner(crop.bottomLeft)) return CropHandle.bottomLeft;
    if (hitCorner(crop.bottomRight)) return CropHandle.bottomRight;
    if (hitCorner(crop.topCenter)) return CropHandle.top;
    if (hitCorner(crop.bottomCenter)) return CropHandle.bottom;
    if (hitCorner(crop.centerLeft)) return CropHandle.left;
    if (hitCorner(crop.centerRight)) return CropHandle.right;
    if (crop.contains(position)) return CropHandle.move;
    return null;
  }

  void beginDrag(Offset position) {
    _activeHandle = handleAt(position);
    _dragStartPosition = position;
    _dragStartSelection = _selection;
  }

  void updateDrag(Offset position) {
    final handle = _activeHandle;
    if (handle == null || _imageRect.isEmpty) return;
    final delta = Offset(
      (position.dx - _dragStartPosition.dx) / _imageRect.width,
      (position.dy - _dragStartPosition.dy) / _imageRect.height,
    );
    final next = _applyDrag(
      start: _dragStartSelection,
      handle: handle,
      delta: delta,
    );
    _setSelection(next);
  }

  void endDrag() {
    _activeHandle = null;
  }

  Rect _applyDrag({
    required Rect start,
    required CropHandle handle,
    required Offset delta,
  }) {
    final minW = minNormalizedWidth;
    final minH = minNormalizedHeight;
    double left = start.left;
    double top = start.top;
    double right = start.right;
    double bottom = start.bottom;

    bool resizesLeft() =>
        handle == CropHandle.left ||
        handle == CropHandle.topLeft ||
        handle == CropHandle.bottomLeft;
    bool resizesRight() =>
        handle == CropHandle.right ||
        handle == CropHandle.topRight ||
        handle == CropHandle.bottomRight;
    bool resizesTop() =>
        handle == CropHandle.top ||
        handle == CropHandle.topLeft ||
        handle == CropHandle.topRight;
    bool resizesBottom() =>
        handle == CropHandle.bottom ||
        handle == CropHandle.bottomLeft ||
        handle == CropHandle.bottomRight;

    if (handle == CropHandle.move) {
      final dx = delta.dx.clamp(-start.left, 1 - start.right).toDouble();
      final dy = delta.dy.clamp(-start.top, 1 - start.bottom).toDouble();
      left += dx;
      right += dx;
      top += dy;
      bottom += dy;
    } else {
      if (resizesLeft()) {
        left =
            (start.left + delta.dx).clamp(0.0, start.right - minW).toDouble();
      }
      if (resizesRight()) {
        right =
            (start.right + delta.dx).clamp(start.left + minW, 1.0).toDouble();
      }
      if (resizesTop()) {
        top = (start.top + delta.dy).clamp(0.0, start.bottom - minH).toDouble();
      }
      if (resizesBottom()) {
        bottom =
            (start.bottom + delta.dy).clamp(start.top + minH, 1.0).toDouble();
      }
    }
    return Rect.fromLTRB(left, top, right, bottom);
  }

  void _setSelection(Rect next) {
    if (next == _selection) return;
    _selection = next;
    notifyListeners();
  }
}
