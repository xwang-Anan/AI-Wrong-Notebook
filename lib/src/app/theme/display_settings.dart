import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:smart_wrong_notebook/src/app/providers.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';

/// 显示偏好：墨水屏模式、全局字号、题目照片增强。
@immutable
class DisplaySettings {
  const DisplaySettings({
    this.einkMode = true,
    this.textScale = 1.15,
    this.enhanceImages = true,
  });

  static const DisplaySettings defaults = DisplaySettings();

  /// 阅读字号四档：0.92 / 1.00 / 1.15 / 1.30（任务清单 0.7）。
  static const List<double> textScalePresets = <double>[
    0.92,
    1.00,
    1.15,
    1.30,
  ];

  /// 墨水屏模式：高对比配色 + 强制浅色 + 去掉动画/阴影/半透明。
  final bool einkMode;

  /// 全局字号倍数（1.0 ~ 1.6）。
  final double textScale;

  /// 题目照片对比度增强。
  final bool enhanceImages;

  /// 墨屏模式默认关闭动画、固定浅色主题。
  bool get reduceMotion => einkMode;

  DisplaySettings copyWith({
    bool? einkMode,
    double? textScale,
    bool? enhanceImages,
  }) {
    return DisplaySettings(
      einkMode: einkMode ?? this.einkMode,
      textScale: textScale ?? this.textScale,
      enhanceImages: enhanceImages ?? this.enhanceImages,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is DisplaySettings &&
        other.einkMode == einkMode &&
        other.textScale == textScale &&
        other.enhanceImages == enhanceImages;
  }

  @override
  int get hashCode => Object.hash(einkMode, textScale, enhanceImages);
}

class DisplaySettingsNotifier extends StateNotifier<DisplaySettings> {
  DisplaySettingsNotifier(this._repository) : super(DisplaySettings.defaults) {
    _load();
  }

  static const String _einkModeKey = 'display_eink_mode';
  static const String _textScaleKey = 'display_text_scale';
  static const String _enhanceImagesKey = 'display_enhance_images';

  static const double minTextScale = 0.92;
  static const double maxTextScale = 1.30;

  final SettingsRepository? _repository;

  Future<void> _load() async {
    final repository = _repository;
    if (repository == null) return;
    try {
      final einkMode = await repository.getString(_einkModeKey);
      final textScale = await repository.getString(_textScaleKey);
      final enhanceImages = await repository.getString(_enhanceImagesKey);
      if (!mounted) return;
      final parsedScale = double.tryParse(textScale ?? '');
      state = state.copyWith(
        einkMode: einkMode == null ? null : einkMode == '1',
        textScale: parsedScale == null
            ? null
            : parsedScale.clamp(minTextScale, maxTextScale).toDouble(),
        enhanceImages:
            enhanceImages == null ? null : enhanceImages == '1',
      );
    } catch (error) {
      debugPrint('读取显示设置失败: $error');
    }
  }

  Future<void> setEinkMode(bool value) async {
    if (state.einkMode == value) return;
    state = state.copyWith(einkMode: value);
    await _persist(_einkModeKey, value ? '1' : '0');
  }

  Future<void> setTextScale(double value) async {
    final clamped = value.clamp(minTextScale, maxTextScale).toDouble();
    if (state.textScale == clamped) return;
    state = state.copyWith(textScale: clamped);
    await _persist(_textScaleKey, clamped.toStringAsFixed(2));
  }

  Future<void> setEnhanceImages(bool value) async {
    if (state.enhanceImages == value) return;
    state = state.copyWith(enhanceImages: value);
    await _persist(_enhanceImagesKey, value ? '1' : '0');
  }

  Future<void> _persist(String key, String value) async {
    final repository = _repository;
    if (repository == null) return;
    try {
      await repository.setString(key, value);
    } catch (error) {
      debugPrint('保存显示设置失败: $error');
    }
  }
}

final displaySettingsProvider =
    StateNotifierProvider<DisplaySettingsNotifier, DisplaySettings>((ref) {
  SettingsRepository? repository;
  try {
    repository = ref.read(settingsRepositoryProvider);
  } catch (error) {
    debugPrint('显示设置无法访问本地存储: $error');
    repository = null;
  }
  return DisplaySettingsNotifier(repository);
});
