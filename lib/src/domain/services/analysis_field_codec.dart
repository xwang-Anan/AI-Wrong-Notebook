import 'dart:convert';

/// 形如 `["a,b","c"]` 的新格式或旧的逗号拼接字符串的统一读取。
///
/// 新格式保存为 JSON 数组，因此条目内部的逗号不会丢失；
/// 旧数据只有逗号拼接格式，按原逻辑拆分，保证升级后可继续读取。
List<String> decodeStoredStringList(String? raw) {
  final text = (raw ?? '').trim();
  if (text.isEmpty) return const <String>[];
  if (text.startsWith('[')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is List) {
        return decoded
            .map((item) => item?.toString().trim() ?? '')
            .where((item) => item.isNotEmpty)
            .toList(growable: false);
      }
    } on FormatException {
      // 损坏的 JSON 按旧格式兜底，避免旧库里以 [ 开头的普通文本整体丢失。
    }
  }
  return text
      .split(',')
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
}

String encodeStoredStringList(Iterable<String> values) {
  final normalized = values
      .map((item) => item.trim())
      .where((item) => item.isNotEmpty)
      .toList(growable: false);
  return jsonEncode(normalized);
}
