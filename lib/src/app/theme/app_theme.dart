import 'package:flex_color_scheme/flex_color_scheme.dart';
import 'package:flutter/material.dart';
import 'package:smart_wrong_notebook/src/app/theme/display_settings.dart';
import 'package:smart_wrong_notebook/src/app/theme/eink_theme.dart';
import 'design_tokens.dart';

const Color _einkInk = Color(0xFF111111);
const Color _einkPaper = Color(0xFFFFFFFF);
const Color _einkPrimary = Color(0xFF1A4F8B);
const Color _einkOutlineVariant = Color(0xFF555555);

ThemeData buildLightTheme() => _buildFlexTheme(Brightness.light);

ThemeData buildDarkTheme() => _buildFlexTheme(Brightness.dark);

/// 根据显示偏好返回主题：墨水屏模式固定使用专用的高对比浅色主题。
ThemeData buildAppTheme(DisplaySettings display) {
  if (display.einkMode) return buildEinkTheme(display: display);
  return _buildFlexTheme(Brightness.light);
}

ThemeData _buildFlexTheme(Brightness brightness) {
  final isLight = brightness == Brightness.light;
  final base = isLight
      ? FlexThemeData.light(
          scheme: FlexScheme.indigo,
          useMaterial3: true,
          surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
          scaffoldBackground: const Color(0xFFF8FAFC),
          appBarBackground: Colors.white,
          appBarElevation: 0,
          subThemesData: const FlexSubThemesData(
            blendOnLevel: 10,
            blendOnColors: false,
            useM2StyleDividerInM3: true,
            inputDecoratorBorderType: FlexInputBorderType.outline,
            inputDecoratorRadius: 10,
            chipRadius: 8,
            navigationBarIndicatorRadius: 10,
            navigationBarSelectedLabelSchemeColor: SchemeColor.primary,
            navigationBarIndicatorSchemeColor: SchemeColor.primary,
          ),
        )
      : FlexThemeData.dark(
          scheme: FlexScheme.indigo,
          useMaterial3: true,
          surfaceMode: FlexSurfaceMode.levelSurfacesLowScaffold,
          scaffoldBackground: const Color(0xFF0F172A),
          appBarBackground: const Color(0xFF1E293B),
          appBarElevation: 0,
          subThemesData: const FlexSubThemesData(
            blendOnLevel: 20,
            useM2StyleDividerInM3: true,
            inputDecoratorBorderType: FlexInputBorderType.outline,
            inputDecoratorRadius: 10,
            chipRadius: 8,
            navigationBarIndicatorRadius: 10,
            navigationBarSelectedLabelSchemeColor: SchemeColor.primary,
            navigationBarIndicatorSchemeColor: SchemeColor.primary,
          ),
        );
  return base.copyWith(
    iconTheme: IconThemeData(
      color: isLight ? Colors.grey.shade700 : Colors.white70,
      size: 24,
    ),
    navigationBarTheme: NavigationBarThemeData(
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return IconThemeData(color: base.colorScheme.primary, size: 24);
        }
        return IconThemeData(
          color: isLight ? Colors.grey.shade600 : Colors.white54,
          size: 24,
        );
      }),
    ),
    textTheme: base.textTheme.copyWith(
      titleLarge:
          base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
    ),
    extensions: const <ThemeExtension<dynamic>>[
      EinkTheme(enabled: false, enhanceImages: false),
    ],
  );
}

/// 墨水屏专用高对比主题（浅色）。
///
/// 设计原则（BOOX Tab10C Pro / Kaleido 3）：
/// * 只用白底 + 近黑字 + 单一深蓝强调色，避免浅色底纹在 150ppi 彩屏上被抖成灰点；
/// * 边框/分割线 ≥1.5px 且为实色，保证 300ppi 下依然锐利；
/// * 去掉所有阴影、渐变、半透明、水波纹动画（整屏刷新会留下拖影）；
/// * 字号整体放大、字重加粗，正文行高 1.5，便于长时间阅读。
ThemeData buildEinkTheme({required DisplaySettings display}) {
  final colorScheme = const ColorScheme.light(
    primary: _einkPrimary,
    onPrimary: _einkPaper,
    primaryContainer: Color(0xFFE4E9F0),
    onPrimaryContainer: _einkInk,
    secondary: Color(0xFF3A3A3A),
    onSecondary: _einkPaper,
    secondaryContainer: Color(0xFFE2E2E2),
    onSecondaryContainer: _einkInk,
    tertiary: _einkPrimary,
    onTertiary: _einkPaper,
    error: Color(0xFFB3261E),
    onError: _einkPaper,
    errorContainer: Color(0xFFF1DFDF),
    onErrorContainer: _einkInk,
    surface: _einkPaper,
    onSurface: _einkInk,
    onSurfaceVariant: Color(0xFF3D3D3D),
    surfaceContainerLowest: _einkPaper,
    surfaceContainerLow: Color(0xFFFAFAFA),
    surfaceContainer: Color(0xFFF3F3F3),
    surfaceContainerHigh: Color(0xFFEDEDED),
    surfaceContainerHighest: Color(0xFFE4E4E4),
    outline: _einkInk,
    outlineVariant: _einkOutlineVariant,
    shadow: Colors.transparent,
    scrim: Color(0x66000000),
    inverseSurface: _einkInk,
    onInverseSurface: _einkPaper,
    inversePrimary: Color(0xFFB9CDE6),
    surfaceTint: Colors.transparent,
  );

  final baseTextTheme = Typography.material2021().black;
  final textTheme = baseTextTheme.copyWith(
    displayLarge: _einkText(baseTextTheme.displayLarge, 46, FontWeight.w700),
    displayMedium: _einkText(baseTextTheme.displayMedium, 38, FontWeight.w700),
    displaySmall: _einkText(baseTextTheme.displaySmall, 32, FontWeight.w700),
    headlineLarge: _einkText(baseTextTheme.headlineLarge, 29, FontWeight.w700),
    headlineMedium: _einkText(baseTextTheme.headlineMedium, 26, FontWeight.w700),
    headlineSmall: _einkText(baseTextTheme.headlineSmall, 23, FontWeight.w700),
    titleLarge: _einkText(baseTextTheme.titleLarge, 21, FontWeight.w700),
    titleMedium: _einkText(baseTextTheme.titleMedium, 18, FontWeight.w700),
    titleSmall: _einkText(baseTextTheme.titleSmall, 16, FontWeight.w600),
    bodyLarge: _einkText(baseTextTheme.bodyLarge, 17, FontWeight.w500),
    bodyMedium: _einkText(baseTextTheme.bodyMedium, 15.5, FontWeight.w500),
    bodySmall: _einkText(baseTextTheme.bodySmall, 13.5, FontWeight.w500),
    labelLarge: _einkText(baseTextTheme.labelLarge, 15, FontWeight.w600),
    labelMedium: _einkText(baseTextTheme.labelMedium, 13, FontWeight.w600),
    labelSmall: _einkText(baseTextTheme.labelSmall, 12, FontWeight.w600),
  );

  const buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(8)),
    side: BorderSide(color: _einkInk, width: 1.5),
  );
  const surfaceShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(10)),
    side: BorderSide(color: _einkInk, width: 1.5),
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.light,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: _einkPaper,
    // 关键：关闭水波纹与高亮，避免点按后整块区域闪烁重绘。
    splashFactory: NoSplash.splashFactory,
    splashColor: Colors.transparent,
    highlightColor: Colors.transparent,
    hoverColor: Colors.transparent,
    focusColor: const Color(0x11000000),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    textTheme: textTheme,
    primaryTextTheme: textTheme,
    canvasColor: _einkPaper,
    dividerColor: _einkOutlineVariant,
    iconTheme: const IconThemeData(color: _einkInk, size: 26),
    primaryIconTheme: const IconThemeData(color: _einkInk, size: 26),
    appBarTheme: const AppBarTheme(
      backgroundColor: _einkPaper,
      foregroundColor: _einkInk,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: _einkInk, size: 26),
      actionsIconTheme: IconThemeData(color: _einkInk, size: 24),
      titleTextStyle: TextStyle(
        color: _einkInk,
        fontSize: AppFontSizes.option,
        fontWeight: FontWeight.w700,
      ),
      shape: Border(bottom: BorderSide(color: _einkInk, width: 1.5)),
    ),
    cardTheme: const CardThemeData(
      color: _einkPaper,
      surfaceTintColor: Colors.transparent,
      shadowColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: surfaceShape,
      clipBehavior: Clip.antiAlias,
    ),
    dialogTheme: const DialogThemeData(
      backgroundColor: _einkPaper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: surfaceShape,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: _einkPaper,
      surfaceTintColor: Colors.transparent,
      modalBackgroundColor: _einkPaper,
      elevation: 0,
      modalElevation: 0,
      dragHandleColor: _einkInk,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        side: BorderSide(color: _einkInk, width: 1.5),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: _einkOutlineVariant,
      thickness: 1.5,
      space: 1.5,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: false,
      isDense: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _einkOutlineVariant, width: 1.5),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _einkOutlineVariant, width: 1.5),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: _einkPrimary, width: 2.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFB3261E), width: 2),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFB3261E), width: 2.5),
      ),
      labelStyle: const TextStyle(color: Color(0xFF3D3D3D), fontSize: AppFontSizes.label),
      floatingLabelStyle: const TextStyle(
        color: _einkPrimary,
        fontSize: AppFontSizes.caption,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: const TextStyle(color: Color(0xFF6B6B6B), fontSize: AppFontSizes.label),
      helperStyle: const TextStyle(color: Color(0xFF3D3D3D), fontSize: AppFontSizes.caption),
      errorStyle: const TextStyle(color: Color(0xFFB3261E), fontSize: AppFontSizes.caption),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(0, 50),
        textStyle: const TextStyle(fontSize: AppFontSizes.secondary, fontWeight: FontWeight.w700),
        shape: buttonShape,
        elevation: 0,
        backgroundColor: _einkPrimary,
        foregroundColor: _einkPaper,
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(0, 50),
        textStyle: const TextStyle(fontSize: AppFontSizes.secondary, fontWeight: FontWeight.w600),
        shape: buttonShape,
        side: const BorderSide(color: _einkInk, width: 1.5),
        foregroundColor: _einkInk,
        backgroundColor: _einkPaper,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: const Size(0, 44),
        textStyle: const TextStyle(fontSize: AppFontSizes.label, fontWeight: FontWeight.w600),
        foregroundColor: _einkPrimary,
        shape: buttonShape,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size(0, 50),
        elevation: 0,
        shape: buttonShape,
        backgroundColor: _einkPrimary,
        foregroundColor: _einkPaper,
        textStyle: const TextStyle(fontSize: AppFontSizes.secondary, fontWeight: FontWeight.w700),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: _einkInk,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(8)),
        ),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: _einkPaper,
      selectedColor: _einkPrimary,
      secondarySelectedColor: _einkPrimary,
      disabledColor: const Color(0xFFE4E4E4),
      side: const BorderSide(color: _einkOutlineVariant, width: 1.5),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(6)),
      ),
      labelStyle: const TextStyle(
        color: _einkInk,
        fontSize: AppFontSizes.caption,
        fontWeight: FontWeight.w500,
      ),
      secondaryLabelStyle: const TextStyle(
        color: _einkPaper,
        fontSize: AppFontSizes.caption,
        fontWeight: FontWeight.w600,
      ),
      showCheckmark: true,
      checkmarkColor: _einkPaper,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: _einkInk,
      textColor: _einkInk,
      titleTextStyle: TextStyle(
        color: _einkInk,
        fontSize: AppFontSizes.secondary,
        fontWeight: FontWeight.w600,
      ),
      subtitleTextStyle: TextStyle(
        color: Color(0xFF3D3D3D),
        fontSize: AppFontSizes.caption,
        fontWeight: FontWeight.w400,
      ),
      minVerticalPadding: 10,
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: _einkPaper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      height: 72,
      indicatorColor: const Color(0xFFE0E0E0),
      indicatorShape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(8)),
        side: BorderSide(color: _einkInk, width: 1.5),
      ),
      labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontSize: AppFontSizes.caption,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? _einkPrimary : const Color(0xFF3D3D3D),
        );
      }),
      iconTheme: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return IconThemeData(
          size: 26,
          color: selected ? _einkPrimary : const Color(0xFF3D3D3D),
        );
      }),
    ),
    snackBarTheme: const SnackBarThemeData(
      backgroundColor: _einkInk,
      contentTextStyle: TextStyle(color: _einkPaper, fontSize: AppFontSizes.label),
      elevation: 0,
      behavior: SnackBarBehavior.fixed,
      actionTextColor: Color(0xFFB9CDE6),
    ),
    tooltipTheme: const TooltipThemeData(
      decoration: BoxDecoration(
        color: _einkInk,
        borderRadius: BorderRadius.all(Radius.circular(4)),
      ),
      textStyle: TextStyle(color: _einkPaper, fontSize: AppFontSizes.caption),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(
      color: _einkPrimary,
      linearTrackColor: Color(0xFFDCDCDC),
      circularTrackColor: Color(0xFFDCDCDC),
    ),
    sliderTheme: const SliderThemeData(
      activeTrackColor: _einkPrimary,
      inactiveTrackColor: Color(0xFFDCDCDC),
      thumbColor: _einkInk,
      trackHeight: 4,
      overlayShape: RoundSliderOverlayShape(overlayRadius: 0),
      valueIndicatorColor: _einkInk,
      valueIndicatorTextStyle: TextStyle(color: _einkPaper, fontSize: AppFontSizes.caption),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected) ? _einkPaper : _einkInk;
      }),
      trackColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? _einkPrimary
            : _einkPaper;
      }),
      trackOutlineColor: const WidgetStatePropertyAll(_einkInk),
      trackOutlineWidth: const WidgetStatePropertyAll(1.5),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? _einkPrimary
            : Colors.transparent;
      }),
      checkColor: const WidgetStatePropertyAll(_einkPaper),
      side: const BorderSide(color: _einkInk, width: 1.5),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.all(Radius.circular(3)),
      ),
    ),
    radioTheme: RadioThemeData(
      fillColor: WidgetStateProperty.resolveWith((states) {
        return states.contains(WidgetState.selected)
            ? _einkPrimary
            : _einkInk;
      }),
    ),
    popupMenuTheme: const PopupMenuThemeData(
      color: _einkPaper,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      shape: surfaceShape,
      textStyle: TextStyle(color: _einkInk, fontSize: AppFontSizes.secondary),
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: _einkInk,
      unselectedLabelColor: Color(0xFF3D3D3D),
      labelStyle: TextStyle(fontSize: AppFontSizes.secondary, fontWeight: FontWeight.w700),
      unselectedLabelStyle: TextStyle(fontSize: AppFontSizes.secondary, fontWeight: FontWeight.w500),
      indicatorColor: _einkInk,
      indicatorSize: TabBarIndicatorSize.label,
      dividerColor: _einkOutlineVariant,
      dividerHeight: 1.5,
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        backgroundColor: _einkPaper,
        foregroundColor: _einkInk,
        selectedBackgroundColor: _einkPrimary,
        selectedForegroundColor: _einkPaper,
        side: const BorderSide(color: _einkInk, width: 1.5),
        textStyle: const TextStyle(fontSize: AppFontSizes.label, fontWeight: FontWeight.w600),
      ),
    ),
    scrollbarTheme: const ScrollbarThemeData(
      thumbColor: WidgetStatePropertyAll(Color(0xFF8A8A8A)),
      thickness: WidgetStatePropertyAll(6),
      radius: Radius.circular(3),
      interactive: false,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: <TargetPlatform, PageTransitionsBuilder>{
        TargetPlatform.android: NoTransitionsBuilder(),
        TargetPlatform.iOS: NoTransitionsBuilder(),
        TargetPlatform.fuchsia: NoTransitionsBuilder(),
        TargetPlatform.linux: NoTransitionsBuilder(),
        TargetPlatform.macOS: NoTransitionsBuilder(),
        TargetPlatform.windows: NoTransitionsBuilder(),
      },
    ),
    extensions: <ThemeExtension<dynamic>>[
      EinkTheme(enabled: true, enhanceImages: display.enhanceImages),
    ],
  );
}

TextStyle? _einkText(TextStyle? base, double fontSize, FontWeight weight) {
  if (base == null) return null;
  return base.copyWith(
    fontSize: fontSize,
    fontWeight: weight,
    height: 1.5,
    letterSpacing: 0.2,
    color: _einkInk,
  );
}
