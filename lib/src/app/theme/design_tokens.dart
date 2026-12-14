import 'package:flutter/material.dart';

/// 设计令牌：颜色、字号、间距、圆角、边框与布局常量的唯一来源。
/// 业务页面不得散落写死字号 / 颜色 / 圆角，统一引用这里的常量。
class AppColors {
  const AppColors._();

  // 中性色（墨水屏：纯白底，避免灰底与渐变）
  static const Color paper = Color(0xFFFFFFFF);
  static const Color background = Color(0xFFFAFAF7);
  static const Color ink = Color(0xFF111111);
  static const Color inkSecondary = Color(0xFF3F3F3F);
  static const Color inkMuted = Color(0xFF555555);
  static const Color border = Color(0xFF555555);
  static const Color divider = Color(0xFFBDBDBD);

  // 强调色（中蓝，避免高饱和与渐变）
  static const Color primary = Color(0xFF1A4F8B);
  static const Color onPrimary = Color(0xFFFFFFFF);

  // 语义色
  static const Color success = Color(0xFF0B6B2E);
  static const Color successBg = Color(0xFFEFF7EF);
  static const Color warning = Color(0xFF8A4B00);
  static const Color warningBg = Color(0xFFFBF3E6);
  static const Color error = Color(0xFFB42318);
  static const Color errorBg = Color(0xFFFEF3F2);
  static const Color info = Color(0xFF1A4F8B);
  static const Color infoBg = Color(0xFFEEF4FB);

  // 学科色（深色、高对比、可打印）
  static const Color subjectChinese = Color(0xFF1A6B3C);
  static const Color subjectMath = Color(0xFF1A4F8B);
  static const Color subjectEnglish = Color(0xFF8A4B00);
  static const Color subjectPhysics = Color(0xFFB45309);
  static const Color subjectChemistry = Color(0xFF5B3A8C);
  static const Color subjectBiology = Color(0xFF166534);
  static const Color subjectHistory = Color(0xFF7C4A1E);
  static const Color subjectGeography = Color(0xFF155E75);
  static const Color subjectPolitics = Color(0xFF6B21A8);
  static const Color subjectScience = Color(0xFF9A3412);
  static const Color subjectCustom = Color(0xFF555555);

  static const List<Color> subjectPalette = [
    subjectMath,
    subjectChinese,
    subjectEnglish,
    subjectPhysics,
    subjectChemistry,
    subjectBiology,
    subjectHistory,
    subjectGeography,
    subjectPolitics,
    subjectScience,
    subjectCustom,
  ];

  /// 深色主题下使用的背景（仅保留，供暗色模式兼容）。
  static const Color darkBackground = Color(0xFF0F172A);
  static const Color darkSurface = Color(0xFF1E293B);
}

/// 字阶：24 / 22 / 21 / 20 / 18 / 16 / 15 / 14，正文最小 16sp，注释 14sp。
class AppFontSizes {
  const AppFontSizes._();

  static const double pageTitle = 24;
  static const double sectionTitle = 22;
  static const double questionStem = 21;
  static const double option = 20;
  static const double body = 18;
  static const double secondary = 16; // 正文最小 16sp
  static const double label = 15; // 列表条目 / 工具字号
  static const double caption = 14; // 注释
  static const double display = 28;
}

class AppSpacing {
  const AppSpacing._();

  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
}

class AppRadii {
  const AppRadii._();

  static const double sm = 6;
  static const double md = 8;
  static const double lg = 12;
  static const double pill = 999;
}

class AppBorderWidths {
  const AppBorderWidths._();

  static const double thin = 1.5;
  static const double standard = 2.0;
  static const double focus = 2.5;
}

class AppLayoutTokens {
  const AppLayoutTokens._();

  /// 平板横屏单栏内容最大宽度。
  static const double maxReadingWidth = 760;
  static const double maxLandscapeWidth = 900;
  static const double maxFormWidth = 720;
  static const double contentMarginPortrait = 32;
  static const double contentMarginLandscape = 36;
  static const double minTapTarget = 56;
  static const double primaryButtonHeight = 64;
  static const double optionRowHeight = 72;
  static const double navigationRailWidth = 96;
  static const double bottomBarHeight = 64;
  static const double breakpointCompact = 600;
  static const double breakpointRail = 840;
  static const double breakpointBar = 1080;
}

/// 文本样式工厂：统一行高与字重，按语义角色取用。
class AppTextStyles {
  const AppTextStyles._();

  static const double lineHeight = 1.6;

  static TextStyle pageTitle({Color? color}) => TextStyle(
        fontSize: AppFontSizes.pageTitle,
        fontWeight: FontWeight.w700,
        height: 1.4,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle sectionTitle({Color? color}) => TextStyle(
        fontSize: AppFontSizes.sectionTitle,
        fontWeight: FontWeight.w700,
        height: 1.4,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle questionStem({Color? color}) => TextStyle(
        fontSize: AppFontSizes.questionStem,
        fontWeight: FontWeight.w600,
        height: 1.7,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle option({Color? color}) => TextStyle(
        fontSize: AppFontSizes.option,
        fontWeight: FontWeight.w500,
        height: 1.6,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle body({Color? color}) => TextStyle(
        fontSize: AppFontSizes.body,
        fontWeight: FontWeight.w500,
        height: lineHeight,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle bodyStrong({Color? color}) => TextStyle(
        fontSize: AppFontSizes.body,
        fontWeight: FontWeight.w700,
        height: lineHeight,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle secondary({Color? color}) => TextStyle(
        fontSize: AppFontSizes.secondary,
        fontWeight: FontWeight.w500,
        height: 1.55,
        color: color,
      );

  static TextStyle label({Color? color}) => TextStyle(
        fontSize: AppFontSizes.label,
        fontWeight: FontWeight.w500,
        height: 1.5,
        color: color,
      );

  static TextStyle caption({Color? color}) => TextStyle(
        fontSize: AppFontSizes.caption,
        fontWeight: FontWeight.w500,
        height: 1.5,
        letterSpacing: 0.2,
        color: color,
      );

  static TextStyle button({Color? color}) => TextStyle(
        fontSize: AppFontSizes.secondary,
        fontWeight: FontWeight.w700,
        height: 1.4,
        letterSpacing: 0.4,
        color: color,
      );
}

/// 将任意数字映射到最近的语义字阶（用于历史代码迁移与兜底）。
double appFontSizeFor(double value) {
  if (value <= AppFontSizes.caption) return AppFontSizes.caption;
  if (value <= AppFontSizes.label) return AppFontSizes.label;
  if (value <= AppFontSizes.secondary) return AppFontSizes.secondary;
  if (value <= AppFontSizes.body) return AppFontSizes.body;
  if (value <= AppFontSizes.option) return AppFontSizes.option;
  if (value <= AppFontSizes.questionStem) return AppFontSizes.questionStem;
  if (value <= AppFontSizes.sectionTitle) return AppFontSizes.sectionTitle;
  if (value <= AppFontSizes.pageTitle) return AppFontSizes.pageTitle;
  return AppFontSizes.display;
}
