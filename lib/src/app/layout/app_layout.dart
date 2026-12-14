import 'package:flutter/material.dart';

import 'package:smart_wrong_notebook/src/app/theme/design_tokens.dart';

enum AppBreakpoint { compact, medium, expanded }

/// 布局决策结果：所有响应式尺寸集中从这里读取。
class AppLayout {
  const AppLayout({
    required this.size,
    required this.breakpoint,
    required this.isLandscape,
    required this.useNavigationRail,
    required this.contentMaxWidth,
    required this.horizontalPadding,
    required this.verticalPadding,
  });

  final Size size;
  final AppBreakpoint breakpoint;
  final bool isLandscape;
  final bool useNavigationRail;

  /// 平板横屏单栏最大宽度 760–900。
  final double contentMaxWidth;
  final double horizontalPadding;
  final double verticalPadding;

  double get width => size.width;
  double get height => size.height;
  bool get isCompact => breakpoint == AppBreakpoint.compact;

  factory AppLayout.fromSize(Size size) {
    final isLandscape = size.width > size.height;
    final breakpoint = size.width >= AppLayoutTokens.breakpointRail
        ? AppBreakpoint.expanded
        : (size.width >= AppLayoutTokens.breakpointCompact
            ? AppBreakpoint.medium
            : AppBreakpoint.compact);
    final useRail = size.width >= AppLayoutTokens.breakpointRail;
    final horizontal = size.width >= AppLayoutTokens.breakpointRail
        ? AppLayoutTokens.contentMarginLandscape
        : AppLayoutTokens.contentMarginPortrait;
    final contentMax = isLandscape && size.width >= AppLayoutTokens.breakpointRail
        ? AppLayoutTokens.maxLandscapeWidth
        : AppLayoutTokens.maxReadingWidth;
    return AppLayout(
      size: size,
      breakpoint: breakpoint,
      isLandscape: isLandscape,
      useNavigationRail: useRail,
      contentMaxWidth: contentMax,
      horizontalPadding: horizontal,
      verticalPadding: isLandscape ? AppSpacing.lg : AppSpacing.xl,
    );
  }

  static AppLayout of(BuildContext context) =>
      AppLayout.fromSize(MediaQuery.sizeOf(context));
}

/// 单栏内容容器：水平居中并限制最大宽度（竖屏 760、横屏 900）。
class PageContent extends StatelessWidget {
  const PageContent({
    super.key,
    required this.child,
    this.maxWidth,
    this.padding,
    this.centered = true,
  });

  final Widget child;
  final double? maxWidth;
  final EdgeInsetsGeometry? padding;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final layout = AppLayout.of(context);
    final inner = Padding(
      padding: padding ??
          EdgeInsets.symmetric(
            horizontal: layout.horizontalPadding,
            vertical: layout.verticalPadding,
          ),
      child: child,
    );
    final constrained = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: maxWidth ?? layout.contentMaxWidth),
      child: inner,
    );
    if (!centered) {
      return Align(alignment: Alignment.topLeft, child: constrained);
    }
    return Align(alignment: Alignment.topCenter, child: constrained);
  }
}

/// 通用响应式页面脚手架：统一白色背景与居中内容。
class ResponsivePageScaffold extends StatelessWidget {
  const ResponsivePageScaffold({
    super.key,
    required this.body,
    this.appBar,
    this.bottomBar,
    this.maxWidth,
    this.padding,
  });

  final Widget body;
  final PreferredSizeWidget? appBar;
  final Widget? bottomBar;
  final double? maxWidth;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.paper,
      appBar: appBar,
      body: SafeArea(
        child: PageContent(
          maxWidth: maxWidth,
          padding: padding,
          child: body,
        ),
      ),
      bottomNavigationBar: bottomBar,
    );
  }
}
