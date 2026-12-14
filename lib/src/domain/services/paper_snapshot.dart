import 'dart:convert';

/// 试卷题目快照的读取辅助（7.7 / 7.8–7.13）。
///
/// 卷面题目的题面、选项、答案、解析都保存在 `paper_items.question_snapshot_json` /
/// `answer_snapshot` 中，不与原题库实时关联；这里的静态方法负责容错解析。
class PaperSnapshot {
  const PaperSnapshot._();

  static Map<String, dynamic> decode(String? json) {
    if (json == null || json.trim().isEmpty) return const <String, dynamic>{};
    try {
      final decoded = jsonDecode(json);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {
      // 快照损坏时按空题处理，不让整个卷面崩溃。
    }
    return const <String, dynamic>{};
  }

  static String prompt(Map<String, dynamic> s) =>
      (s['prompt'] as String? ?? '').trim();

  static String answer(Map<String, dynamic> s) =>
      (s['answer'] as String? ?? '').trim();

  static String explanation(Map<String, dynamic> s) =>
      (s['explanation'] as String? ?? '').trim();

  static String questionType(Map<String, dynamic> s) {
    final type = (s['questionType'] as String? ?? '').trim();
    return type.isEmpty ? 'solution' : type;
  }

  static List<Map<String, String>> options(Map<String, dynamic> s) {
    final raw = s['options'];
    if (raw is! List) return const <Map<String, String>>[];
    final out = <Map<String, String>>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item is Map) {
        final key = (item['key'] ?? String.fromCharCode(65 + i)).toString();
        final text = (item['text'] ?? '').toString();
        if (text.trim().isEmpty && key.trim().isEmpty) continue;
        out.add(<String, String>{'key': key, 'text': text});
      } else if (item != null && item.toString().trim().isNotEmpty) {
        out.add(<String, String>{
          'key': String.fromCharCode(65 + i),
          'text': item.toString(),
        });
      }
    }
    return out;
  }

  static List<String> accept(Map<String, dynamic> s) {
    final raw = s['accept'];
    if (raw is! List) return const <String>[];
    return raw.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
  }

  static bool unordered(Map<String, dynamic> s) => s['unordered'] == true;

  /// 7.15：材料题快照中的材料对象。
  static Map<String, dynamic>? material(Map<String, dynamic> s) {
    final raw = s['material'];
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  static String materialId(Map<String, dynamic> s) {
    final direct = (s['materialId'] as String? ?? '').trim();
    if (direct.isNotEmpty) return direct;
    return (material(s)?['id'] as String? ?? '').trim();
  }

  static bool hasMaterial(Map<String, dynamic> s) =>
      materialId(s).isNotEmpty || material(s) != null;

  static String materialTitle(Map<String, dynamic> s) {
    final fromMaterial = (material(s)?['title'] as String? ?? '').trim();
    if (fromMaterial.isNotEmpty) return fromMaterial;
    return (s['materialTitle'] as String? ?? '').trim();
  }

  static String materialText(Map<String, dynamic> s) {
    final fromMaterial = (material(s)?['text'] as String? ?? '').trim();
    if (fromMaterial.isNotEmpty) return fromMaterial;
    return (s['materialText'] as String? ?? '').trim();
  }

  /// 材料页引用：[{pageOrder, imagePath, ocrText, recognitionStatus}]。
  static List<Map<String, dynamic>> materialPages(Map<String, dynamic> s) {
    final raw = material(s)?['pages'];
    if (raw is! List) return const <Map<String, dynamic>>[];
    final out = <Map<String, dynamic>>[];
    for (final item in raw) {
      if (item is Map) out.add(Map<String, dynamic>.from(item));
    }
    return out;
  }

  static String sourceLabel(String source) {
    switch (source) {
      case 'original':
        return '原题';
      case 'variant':
        return '变式题';
      case 'seed':
        return '种子题';
      case 'diagnostic':
        return '诊断题';
      default:
        return source;
    }
  }

  static String difficultyLabel(String difficulty) {
    switch (difficulty) {
      case 'basic':
        return '基础';
      case 'standard':
        return '标准';
      case 'challenge':
        return '挑战';
      default:
        return difficulty;
    }
  }

  static String typeLabel(String type) {
    switch (type) {
      case 'choice':
        return '选择';
      case 'fill':
        return '填空/计算';
      case 'solution':
        return '解答';
      default:
        return type;
    }
  }

  /// 将数据库中的难度值归一化到蓝图使用的三档。
  static String normalizeDifficulty(String? value) {
    switch ((value ?? '').trim().toLowerCase()) {
      case 'basic':
      case 'easy':
      case '简单':
        return 'basic';
      case 'standard':
      case 'medium':
      case '中等':
      case 'normal':
        return 'standard';
      case 'challenge':
      case 'hard':
      case 'advanced':
      case '困难':
        return 'challenge';
      default:
        return 'standard';
    }
  }
}
