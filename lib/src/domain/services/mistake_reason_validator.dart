import 'package:smart_wrong_notebook/src/domain/models/mistake_reason.dart';

/// K4：错因代码门槛。返回可落库的规范化错因 + 所有违例原因。
class MistakeReasonValidationResult {
  const MistakeReasonValidationResult({
    required this.reason,
    required this.violations,
  });

  final MistakeReason reason;
  final List<String> violations;

  bool get isValid => violations.isEmpty;
  bool get wasDowngraded => violations.isNotEmpty;
}

class MistakeReasonValidator {
  static const Set<String> _emptyWords = <String>{
    '粗心',
    '不认真',
    '没看清',
    '基础不牢',
    '审题不清',
  };

  /// 校验并自动降级非法组合；绝不静默放行。
  static MistakeReasonValidationResult validate(
    MistakeReason input, {
    String questionText = '',
    String studentHandwriting = '',
  }) {
    final violations = <String>[];
    var category = input.category.trim();
    var detail = input.detail.trim();
    var evidence = input.evidence;
    var confidence = input.confidence;
    var divergencePoint = input.divergencePoint.trim();

    if (category.isEmpty || !MistakeReason.categories.contains(category)) {
      violations.add('错因类别不在 11 词词表内');
      evidence = MistakeReasonEvidence.inferred;
      confidence = MistakeReasonConfidence.low;
    }

    if (detail.isEmpty) {
      violations.add('错因 detail 为空');
    } else if (_emptyWords.contains(detail)) {
      violations.add('错因 detail 只是空话');
    } else {
      final length = detail.replaceAll(RegExp(r'\s+'), '').length;
      if (length < 10) violations.add('错因 detail 少于 10 字');
      if (length > 60) violations.add('错因 detail 超过 60 字');
    }

    final sourceText = '$questionText\n$studentHandwriting';
    if (detail.isNotEmpty && sourceText.trim().isNotEmpty) {
      if (!_sharesConcreteElement(detail, sourceText)) {
        violations.add('错因 detail 未包含本题具体元素');
      }
    }

    // evidence / confidence 绑定。
    if (sourceText.trim().isEmpty && evidence != MistakeReasonEvidence.inferred) {
      violations.add('无手写作答时只能使用 inferred/low');
      evidence = MistakeReasonEvidence.inferred;
      confidence = MistakeReasonConfidence.low;
    }
    if (evidence == MistakeReasonEvidence.inferred &&
        confidence != MistakeReasonConfidence.low) {
      violations.add('inferred 只能配 low');
      confidence = MistakeReasonConfidence.low;
    }
    if (evidence == MistakeReasonEvidence.answerOnly &&
        confidence == MistakeReasonConfidence.high) {
      violations.add('answer_only 最高只能配 medium');
      confidence = MistakeReasonConfidence.medium;
    }
    if (evidence == MistakeReasonEvidence.studentWork) {
      final hasQuote = detail.contains('“') ||
          detail.contains('"') ||
          detail.contains("'") ||
          detail.contains('原式') ||
          detail.contains('原句') ||
          detail.contains('学生') ||
          detail.contains('作答') ||
          _sharesConcreteElement(detail, studentHandwriting);
      if (divergencePoint.isEmpty || !hasQuote) {
        violations.add('student_work 缺少原文引用或分歧点，降级为 answer_only');
        evidence = MistakeReasonEvidence.answerOnly;
        if (confidence == MistakeReasonConfidence.high) {
          confidence = MistakeReasonConfidence.medium;
        }
      }
    }

    return MistakeReasonValidationResult(
      reason: input.copyWith(
        category: category,
        detail: detail,
        evidence: evidence,
        divergencePoint: divergencePoint,
        confidence: confidence,
      ),
      violations: violations,
    );
  }

  /// K5：模型推翻默认 mistakeRelated 时必须给出理由，否则以默认值为准。
  /// [modelValue] 来自原 AnalysisKnowledgePoint.mistakeRelated。
  static bool resolveMistakeRelated(
    bool modelValue, {
    required MistakeReason? reason,
    String questionText = '',
  }) {
    final cat = reason?.category.trim() ?? '';
    if (cat.isEmpty) return modelValue;
    final defaultValue = MistakeReason.defaultMistakeRelated(cat);
    if (modelValue == defaultValue) return defaultValue;
    final detail = reason?.detail.trim() ?? '';
    if (detail.length < 10) return defaultValue;
    final falseDefault = cat == '计算失误' || cat == '审题漏看' || cat == '单位';
    final overrideKeywords = falseDefault
        ? <String>['概念', '换算', '不会', '不理解', '规则', '方法']
        : <String>['粗心', '滑误', '不认真', '看错', '抄错'];
    if (overrideKeywords.any(detail.contains)) return modelValue;
    return defaultValue;
  }

  static bool _sharesConcreteElement(String detail, String source) {
    final sourceNormalized =
        source.toLowerCase().replaceAll(RegExp(r'[\s，。；：、,.!?！？"“”（）()\[\]【】]'), '');
    if (sourceNormalized.isEmpty) return true;
    final cleaned = detail.toLowerCase().replaceAll(
          RegExp(r'[\s，。；：、,.!?！？"“”（）()\[\]【】]'),
          '',
        );
    if (cleaned.length < 2) return false;
    // 中文 2 字滑窗，以及字母/数字连续串（>=2）粗检。
    for (var i = 0; i + 2 <= cleaned.length; i++) {
      final gram = cleaned.substring(i, i + 2);
      if (sourceNormalized.contains(gram)) return true;
    }
    for (final match in RegExp(r'[a-z0-9]{2,}').allMatches(cleaned)) {
      if (sourceNormalized.contains(match.group(0)!)) return true;
    }
    return false;
  }
}
