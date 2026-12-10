import 'package:flutter/material.dart';

/// 挂在 [ThemeData.extensions] 上的墨水屏显示开关。
///
/// 之所以放在主题扩展里而不是直接读 Riverpod：大量纯展示型 Widget
/// （数学公式、统计图、错题卡片等）不是 ConsumerWidget，通过
/// `Theme.of(context).extension<EinkTheme>()` 判断当前是否墨水屏模式，
/// 可以避免给每个小组件都加一层 Consumer。
@immutable
class EinkTheme extends ThemeExtension<EinkTheme> {
  const EinkTheme({
    this.enabled = false,
    this.enhanceImages = false,
  });

  /// 是否启用墨水屏（高对比、无动画、大字号）显示模式。
  final bool enabled;

  /// 是否给题目照片增加对比度，抵消彩色墨水屏 150ppi 的灰雾感。
  final bool enhanceImages;

  @override
  EinkTheme copyWith({bool? enabled, bool? enhanceImages}) {
    return EinkTheme(
      enabled: enabled ?? this.enabled,
      enhanceImages: enhanceImages ?? this.enhanceImages,
    );
  }

  @override
  EinkTheme lerp(covariant EinkTheme? other, double t) {
    if (other == null) return this;
    return EinkTheme(
      enabled: t < 0.5 ? enabled : other.enabled,
      enhanceImages: t < 0.5 ? enhanceImages : other.enhanceImages,
    );
  }
}

/// 当前 context 是否处于墨水屏显示模式。
bool isEinkMode(BuildContext context) {
  return Theme.of(context).extension<EinkTheme>()?.enabled ?? false;
}

/// 当前 context 是否需要增强题目照片对比度。
bool shouldEnhanceImages(BuildContext context) {
  final extension = Theme.of(context).extension<EinkTheme>();
  return extension != null && extension.enabled && extension.enhanceImages;
}

/// 页面切换动画替换为直接切换，避免墨水屏整屏刷新时的拖影。
class NoTransitionsBuilder extends PageTransitionsBuilder {
  const NoTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    return child;
  }
}

/// 关闭 Android 的拉伸回弹光晕（墨水屏上表现为一团灰雾）与滚动条淡入淡出。
class EinkScrollBehavior extends MaterialScrollBehavior {
  const EinkScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const ClampingScrollPhysics();
  }
}

/// 给题目照片增加对比度并轻微降饱和，减轻彩色墨水屏的灰雾与偏色。
///
/// 彩色电子纸（Kaleido 3）在 150ppi 下呈现彩色内容时会做抖动处理，
/// 照片层次容易糊成一片；提高对比度能让笔迹、印刷体更清晰。
const ColorFilter kEinkPhotoColorFilter = ColorFilter.matrix(<double>[
  1.28, 0, 0, 0, -35.84, //
  0, 1.28, 0, 0, -35.84, //
  0, 0, 1.28, 0, -35.84, //
  0.05, 0.05, 0.05, 1.0, 0, //
]);

const ColorFilter kEinkPhotoMonochromeFilter = ColorFilter.matrix(<double>[
  0.30, 0.59, 0.11, 0, -18.0, //
  0.30, 0.59, 0.11, 0, -18.0, //
  0.30, 0.59, 0.11, 0, -18.0, //
  0, 0, 0, 1, 0, //
]);

/// 按当前主题决定是否给图片套用增强滤镜。
class EinkFriendlyImageFilter extends StatelessWidget {
  const EinkFriendlyImageFilter({
    super.key,
    required this.child,
    this.monochrome = false,
  });

  final Widget child;

  /// 纯文字/公式截图可转灰度，减少彩色抖动噪点。
  final bool monochrome;

  @override
  Widget build(BuildContext context) {
    if (!shouldEnhanceImages(context)) return child;
    return ColorFiltered(
      colorFilter: monochrome
          ? kEinkPhotoMonochromeFilter
          : kEinkPhotoColorFilter,
      child: child,
    );
  }
}
