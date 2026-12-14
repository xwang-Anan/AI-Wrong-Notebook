import 'dart:convert';

import 'package:smart_wrong_notebook/src/data/local/app_database.dart';

/// 7.5：种子题本地判题（不消耗 AI 调用）。
///
/// 支持：
/// - 选择题（key 或选项文本，全角/大小写/空白归一化）；
/// - 数值题（整数/小数/分数 `a/b` 或 `a分之b`、百分数 `12.5%`），等值容差比较；
/// - 填空/简答题（answer 与 accept 多解；unordered 时忽略顺序，按逗号/顿号/分号切分）；
/// - 若题目提供了 `verify` 表达式，仅作为提示展示，不在本地求值。
class SeedAnswerJudge {
  const SeedAnswerJudge._();

  static bool isCorrect(SeedQuestionRow seed, String userAnswer) {
    return judge(
      answer: seed.answer ?? '',
      userAnswer: userAnswer,
      type: seed.type,
      choices: decodeChoices(seed.choicesJson),
      accept: decodeAccept(seed.acceptJson),
      unordered: seed.unordered,
    );
  }

  static bool judge({
    required String answer,
    required String userAnswer,
    String type = 'choice',
    List<SeedChoice> choices = const <SeedChoice>[],
    List<String> accept = const <String>[],
    bool unordered = false,
  }) {
    final normalizedUser = normalizeText(userAnswer);
    if (normalizedUser.isEmpty) return false;
    final normalizedAnswer = normalizeText(answer);
    final normalizedAccept = accept.map(normalizeText).toList();

    // 选择题：比较选项 key，用户也可能直接输入选项文本。
    final isChoice = type == 'choice' || choices.isNotEmpty;
    if (isChoice && choices.isNotEmpty) {
      final answerKey = _choiceKey(answer, choices);
      final userKey = _choiceKey(userAnswer, choices);
      if (answerKey != null && userKey != null && answerKey == userKey) {
        return true;
      }
      if (answerKey != null) {
        final answerText =
            normalizeText(_choiceText(answerKey, choices) ?? '');
        if (answerText.isNotEmpty && answerText == normalizedUser) {
          return true;
        }
      }
    }

    // 数值等值比较。
    final userNumber = parseNumber(userAnswer);
    final expectedNumbers = <double?>[
      parseNumber(answer),
      ...accept.map(parseNumber),
    ];
    if (userNumber != null &&
        expectedNumbers.any((n) => n != null && _nearlyEqual(userNumber, n))) {
      return true;
    }

    // 文本比较（含多解）。
    if (normalizedUser == normalizedAnswer) return true;
    if (normalizedAccept.contains(normalizedUser)) return true;

    // 无序多空：按分隔符切分、排序后比较。
    if (unordered) {
      final userTokens = _splitTokens(userAnswer)..sort();
      final expectedTokens = <List<String>>[
        _splitTokens(answer)..sort(),
        ...accept.map((a) => _splitTokens(a)..sort()),
      ];
      for (final expected in expectedTokens) {
        if (expected.isEmpty || expected.length != userTokens.length) continue;
        var same = true;
        for (var i = 0; i < expected.length; i++) {
          if (expected[i] != userTokens[i]) {
            same = false;
            break;
          }
        }
        if (same) return true;
      }
    }

    return false;
  }

  static List<SeedChoice> decodeChoices(String? json) {
    if (json == null || json.trim().isEmpty) return const <SeedChoice>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is! List) return const <SeedChoice>[];
      return <SeedChoice>[
        for (final item in decoded)
          if (item is Map)
            SeedChoice(
              key: (item['key'] ?? '').toString(),
              text: (item['text'] ?? '').toString(),
            ),
      ];
    } catch (_) {
      return const <SeedChoice>[];
    }
  }

  static List<String> decodeAccept(String? json) {
    if (json == null || json.trim().isEmpty) return const <String>[];
    try {
      final decoded = jsonDecode(json);
      if (decoded is List) {
        return <String>[for (final item in decoded) item.toString()];
      }
      if (decoded is String) return <String>[decoded];
    } catch (_) {
      // 非法 JSON 忽略。
    }
    return const <String>[];
  }

  static String normalizeText(String input) {
    final buffer = StringBuffer();
    for (final rune in input.trim().runes) {
      var ch = String.fromCharCode(rune);
      // 全角 ASCII → 半角。
      final code = ch.codeUnitAt(0);
      if (code >= 0xFF01 && code <= 0xFF5E) {
        ch = String.fromCharCode(code - 0xFEE0);
      } else if (code == 0x3000) {
        ch = ' ';
      }
      const replacements = <String, String>{
        '（': '(',
        '）': ')',
        '【': '[',
        '】': ']',
        '，': ',',
        '。': '.',
        '；': ';',
        '：': ':',
        '－': '-',
        '−': '-',
        '×': '*',
        '÷': '/',
        '／': '/',
      };
      ch = replacements[ch] ?? ch;
      if (ch.trim().isEmpty) continue;
      buffer.write(ch);
    }
    return buffer.toString().toLowerCase();
  }

  /// 解析数值：整数、小数、`a/b`、`a分之b`、百分数；失败返回 null。
  static double? parseNumber(String input) {
    var text = normalizeText(input);
    if (text.isEmpty) return null;
    // 去掉常见单位后缀（如 "个"、"元"）。
    text = text.replaceAll(RegExp(r'[个元米厘米千克克小时分钟秒人本页道题]+$'), '');
    var scale = 1.0;
    if (text.endsWith('%')) {
      scale = 0.01;
      text = text.substring(0, text.length - 1);
    }
    final fractionMatch = RegExp(r'^(-?\d+(?:\.\d+)?)分之(-?\d+(?:\.\d+)?)$')
        .firstMatch(text);
    if (fractionMatch != null) {
      final denominator = double.tryParse(fractionMatch.group(1)!);
      final numerator = double.tryParse(fractionMatch.group(2)!);
      if (denominator == null || numerator == null || denominator == 0) {
        return null;
      }
      return numerator / denominator * scale;
    }
    final slashMatch = RegExp(r'^(-?\d+(?:\.\d+)?)/(-?\d+(?:\.\d+)?)$')
        .firstMatch(text);
    if (slashMatch != null) {
      final numerator = double.tryParse(slashMatch.group(1)!);
      final denominator = double.tryParse(slashMatch.group(2)!);
      if (numerator == null || denominator == null || denominator == 0) {
        return null;
      }
      return numerator / denominator * scale;
    }
    return double.tryParse(text) == null ? null : double.parse(text) * scale;
  }

  static bool _nearlyEqual(double a, double b) {
    final tolerance = 1e-6 * (a.abs() > b.abs() ? a.abs() : b.abs());
    return (a - b).abs() <= (tolerance < 1e-9 ? 1e-9 : tolerance);
  }

  static String? _choiceKey(String input, List<SeedChoice> choices) {
    final normalized = normalizeText(input);
    if (normalized.isEmpty) return null;
    for (final choice in choices) {
      final key = normalizeText(choice.key);
      if (key.isNotEmpty && normalized == key) return key;
    }
    // 形如 "a. 选项文本" / "a) ..." / "a、..."。
    final leading = RegExp(r'^([a-z])[\.\)、:：]').firstMatch(normalized);
    if (leading != null) {
      final letter = leading.group(1)!;
      if (choices.any((c) => normalizeText(c.key) == letter)) return letter;
    }
    for (final choice in choices) {
      final text = normalizeText(choice.text);
      if (text.isNotEmpty && normalized == text) {
        return normalizeText(choice.key);
      }
    }
    return null;
  }

  static String? _choiceText(String key, List<SeedChoice> choices) {
    for (final choice in choices) {
      if (normalizeText(choice.key) == key) return choice.text;
    }
    return null;
  }

  static List<String> _splitTokens(String input) {
    final normalized = normalizeText(input);
    if (normalized.isEmpty) return <String>[];
    return normalized
        .split(RegExp(r'[,;、]+'))
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
  }
}

class SeedChoice {
  const SeedChoice({required this.key, required this.text});

  final String key;
  final String text;
}
