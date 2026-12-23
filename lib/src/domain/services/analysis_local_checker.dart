import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';

/// K7：解析落库前的本地校验。
class AnalysisLocalCheckResult {
  const AnalysisLocalCheckResult({
    required this.analysis,
    required this.issues,
    required this.warnings,
  });

  final AnalysisResult analysis;
  final List<String> issues;
  final List<String> warnings;

  bool get needsReview => issues.isNotEmpty || warnings.isNotEmpty;
}

class AnalysisLocalChecker {
  static AnalysisLocalCheckResult check(
    AnalysisResult analysis, {
    String questionText = '',
  }) {
    final issues = <String>[];
    final warnings = <String>[];
    final seen = <String>{};
    final steps = <String>[];
    // T7：口算/默写/拼写/听写/填空允许空步骤或仅一步，不按普通题步数门槛卡。
    final stepExempt = RegExp(
      r'口算|默写|拼写|听写|填空|看拼音写词语',
    ).hasMatch(questionText);
    for (final raw in analysis.steps) {
      final step = raw.trim();
      if (step.isEmpty) continue;
      final key = step.replaceAll(RegExp(r'\s+'), '');
      if (!seen.add(key)) {
        warnings.add('重复步骤已自动去重');
        continue;
      }
      steps.add(step);
    }
    if (steps.isEmpty && !stepExempt) {
      issues.add('steps 为空');
    }
    final questionLength = questionText.replaceAll(RegExp(r'\s+'), '').length;
    if (!stepExempt && questionLength >= 40 && steps.length == 1) {
      issues.add('长题只有一步，解析可能不完整');
    }
    if (steps.length > 10 || steps.any((s) => s.length > 200)) {
      warnings.add('步骤数量超过10步或单步超过200字，请核对');
    }
    final answer = analysis.finalAnswer.trim();
    if (steps.isNotEmpty && answer.isNotEmpty) {
      final last = steps.last;
      if (!_answerMentioned(last, answer)) {
        issues.add('末步未能提取到与 finalAnswer 一致的结论');
      }
    }
    // 简单等式链逐段验算：仅识别纯数字与 + - * × ÷ / 的表达式。
    for (final step in steps) {
      final equation = _simpleEquation(step);
      if (equation != null && !equation.valid) {
        issues.add('步骤等式验算不一致：${step.trim()}');
      }
    }
    // 量纲题：题干出现单位，但 finalAnswer 缺少单位。
    if (RegExp(r'\d+(?:\.\d+)?\s*(kg|g|mg|km|m|cm|mm|s|min|h|N|J|W|V|A|Pa|℃|°C|元|米|厘米|千克|克|秒|分钟|小时)')
            .hasMatch(questionText) &&
        answer.isNotEmpty &&
        !RegExp(r'(kg|g|mg|km|m|cm|mm|s|min|h|N|J|W|V|A|Pa|℃|°C|元|米|厘米|千克|克|秒|分钟|小时|个|箱|本|支|条|块)')
            .hasMatch(answer)) {
      warnings.add('量纲题答案疑似缺少单位');
    }
    final updated = analysis.copyWith(
      steps: steps,
      localCheckIssues: issues,
      localCheckWarnings: [
        ...analysis.localCheckWarnings,
        ...warnings,
      ],
    );
    return AnalysisLocalCheckResult(
      analysis: updated,
      issues: issues,
      warnings: warnings,
    );
  }

  static bool _answerMentioned(String lastStep, String answer) {
    final normalizedLast = lastStep.replaceAll(RegExp(r'\s+'), '');
    final normalizedAnswer = answer.replaceAll(RegExp(r'\s+'), '');
    if (normalizedAnswer.isEmpty) return true;
    if (normalizedLast.contains(normalizedAnswer)) return true;
    // 末步用“因此/所以/答案”等结论词，且含有答案中的数字/字母 token。
    if (!RegExp(r'因此|所以|故|答案|得|共|为').hasMatch(lastStep)) return false;
    final tokens =
        RegExp(r'[A-Za-z0-9]+(?:\.[0-9]+)?').allMatches(normalizedAnswer);
    if (tokens.isEmpty) return true;
    return tokens.every((m) => normalizedLast.contains(m.group(0)!));
  }

  static _EquationCheck? _simpleEquation(String step) {
    final matches = RegExp(
      r'(-?\d+(?:\.\d+)?(?:\s*[+\-*×÷/]\s*-?\d+(?:\.\d+)?)+)\s*=\s*(-?\d+(?:\.\d+)?)',
    ).allMatches(step);
    for (final match in matches) {
      final expr = match.group(1)!.replaceAll('×', '*').replaceAll('÷', '/');
      final right = double.tryParse(match.group(2)!);
      if (right == null) continue;
      final value = _evalSimple(expr);
      if (value == null) continue;
      if ((value - right).abs() > 1e-6) {
        return _EquationCheck(valid: false);
      }
      return _EquationCheck(valid: true);
    }
    return null;
  }

  static double? _evalSimple(String expr) {
    final tokens =
        expr.replaceAll(' ', '').split(RegExp(r'(?=[+\-*/])|(?<=[+\-*/])'));
    if (tokens.isEmpty) return null;
    final values = <double>[];
    final ops = <String>[];
    for (final token in tokens) {
      if (token == '+' || token == '-' || token == '*' || token == '/') {
        ops.add(token);
      } else {
        final value = double.tryParse(token);
        if (value == null) return null;
        values.add(value);
      }
    }
    if (values.isEmpty || values.length != ops.length + 1) return null;
    // 先乘除。
    for (var i = 0; i < ops.length; i++) {
      if (ops[i] == '*' || ops[i] == '/') {
        if (ops[i] == '/' && values[i + 1] == 0) return null;
        final v = ops[i] == '*'
            ? values[i] * values[i + 1]
            : values[i] / values[i + 1];
        values[i] = v;
        values.removeAt(i + 1);
        ops.removeAt(i);
        i--;
      }
    }
    var result = values.first;
    for (var i = 0; i < ops.length; i++) {
      result = ops[i] == '+' ? result + values[i + 1] : result - values[i + 1];
    }
    return result;
  }
}

class _EquationCheck {
  const _EquationCheck({required this.valid});
  final bool valid;
}
