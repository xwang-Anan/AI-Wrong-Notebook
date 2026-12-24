import 'dart:ui';

import 'package:flutter/services.dart';

/// U2：拍题流程共享方向锁。
///
/// 框选页确定方向后，后续保存确认、拆分确认、分析等待页继续沿用，
/// 直到路由离开拍题/分析流程才恢复系统全部方向。
class CaptureOrientationSession {
  CaptureOrientationSession._();

  static const List<DeviceOrientation> allOrientations = <DeviceOrientation>[
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ];

  static const Set<String> flowPrefixes = <String>{
    '/capture/crop',
    '/capture/correction',
    '/capture/split-confirmation',
    '/analysis/loading',
    '/analysis/result',
    '/analysis/text-correction',
  };

  static bool _active = false;
  static bool _landscape = false;

  static bool get isActive => _active;
  static bool get isLandscape => _landscape;

  static bool isFlowLocation(String location) {
    final path = Uri.tryParse(location)?.path ?? location;
    return flowPrefixes.any(
      (prefix) => path == prefix || path.startsWith('$prefix/'),
    );
  }

  /// 根据图片尺寸锁定横/竖屏；宽图双横屏，竖图仅正竖屏。
  static Future<void> lockForImageSize(Size imageSize) async {
    _active = true;
    _landscape = imageSize.width > imageSize.height;
    await _apply();
  }

  static Future<void> reapply() async {
    if (_active) await _apply();
  }

  /// 路由离开拍题流程时恢复系统方向策略。
  static Future<void> onRouteChanged(String location) async {
    if (!_active || isFlowLocation(location)) return;
    await release();
  }

  static Future<void> release() async {
    _active = false;
    await SystemChrome.setPreferredOrientations(allOrientations);
  }

  static Future<void> _apply() {
    return SystemChrome.setPreferredOrientations(
      _landscape
          ? const <DeviceOrientation>[
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const <DeviceOrientation>[DeviceOrientation.portraitUp],
    );
  }
}
