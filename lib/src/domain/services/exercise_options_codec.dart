import 'dart:convert';

/// 统一练习选项的存储格式：始终为 `List<String>` 的 JSON。
///
/// 历史上试卷变式曾把 `{key, text}` 对象数组直接写入
/// `generated_exercises.options_json`，消费方却按字符串数组强转，
/// 加载变式重做练习时会抛类型错误。这里统一兼容两种输入。
class ExerciseOptionsCodec {
  const ExerciseOptionsCodec._();

  static List<String> normalize(Iterable<Object?> options) {
    final out = <String>[];
    var index = 0;
    for (final raw in options) {
      final key = String.fromCharCode(65 + (index % 26));
      String text;
      String? explicitKey;
      if (raw is Map) {
        explicitKey = (raw['key'] ?? '').toString().trim();
        text = (raw['text'] ?? raw['value'] ?? '').toString().trim();
        if (text.isEmpty && explicitKey.isEmpty) {
          index++;
          continue;
        }
        if (explicitKey.isEmpty) explicitKey = key;
        final hasPrefix = RegExp(
          '^${RegExp.escape(explicitKey)}[\\.、．)）]\\s*',
        ).hasMatch(text);
        text = hasPrefix ? text : '$explicitKey. $text';
      } else {
        text = raw?.toString().trim() ?? '';
      }
      if (text.isNotEmpty) out.add(text);
      index++;
    }
    return out;
  }

  static String? encode(Iterable<Object?> options) {
    final normalized = normalize(options);
    return normalized.isEmpty ? null : jsonEncode(normalized);
  }

  static List<String> decode(String? json) {
    if (json == null || json.trim().isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is! List) return const <String>[];
      return normalize(decoded);
    } catch (_) {
      return const <String>[];
    }
  }

  /// 迁移旧数据；输入不是数组时原样返回，避免破坏无法识别的值。
  static String normalizeJson(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return raw;
      return jsonEncode(normalize(decoded));
    } catch (_) {
      return raw;
    }
  }
}
