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
    List<String> wrongWordTexts = const <String>[],
    bool forceInferredWhenEmptyHandwriting = false,
  }) {
    final violations = <String>[];
    var category = input.category.trim();
    var detail = input.detail.trim();
    var evidence = input.evidence;
    var confidence = input.confidence;
    var divergencePoint = input.divergencePoint.trim();
    final handwriting = studentHandwriting.trim();
    final hasHandwriting = handwriting.isNotEmpty;
    var detailInvalid = false;

    if (category.isEmpty || !MistakeReason.categories.contains(category)) {
      violations.add('错因类别不在 11 词词表内');
      // 非法类别不能以原名称落入统计分布；清空后由统计归入“未分类”。
      category = '';
      evidence = MistakeReasonEvidence.inferred;
      confidence = MistakeReasonConfidence.low;
      detailInvalid = true;
    }

    if (detail.isEmpty) {
      violations.add('错因 detail 为空');
      detailInvalid = true;
    } else if (_emptyWords.contains(detail)) {
      violations.add('错因 detail 只是空话');
      detailInvalid = true;
    } else {
      final length = detail.replaceAll(RegExp(r'\s+'), '').length;
      if (length < 10) {
        violations.add('错因 detail 少于 10 字');
        detailInvalid = true;
      }
      if (length > 60) {
        violations.add('错因 detail 超过 60 字');
        detailInvalid = true;
      }
    }

    // Q4/K5：字形/拼音/拼写类错因与阶段 F 的错字记录共用同一说法。
    // 存在错字记录时，detail 必须落到对应的错词上，不能另写一套空泛描述。
    if (!detailInvalid &&
        const <String>{'字形', '拼音', '拼写'}.contains(category) &&
        wrongWordTexts.isNotEmpty) {
      final normalizedDetail = _normalizeForEvidence(detail);
      final missingWords = <String>[
        for (final word in wrongWordTexts)
          if (word.trim().isNotEmpty &&
              !normalizedDetail.contains(_normalizeForEvidence(word)))
            word.trim(),
      ];
      if (missingWords.isNotEmpty) {
        violations.add(
          '错因 detail 未与错字记录共用同一说法（缺少：${missingWords.join('、')}）',
        );
        detailInvalid = true;
      }
    }

    // Q1：题干不能充当“学生作答”的证据。只有真实手写文本才能用于
    // 具体元素/原文引用校验；没有手写时不做题干反推。
    if (detail.isNotEmpty && !detailInvalid && hasHandwriting) {
      if (!_sharesConcreteElement(_stripMetaWords(detail), handwriting)) {
        violations.add('错因 detail 未包含手写的具体元素');
        detailInvalid = true;
      }
    }
    if (detailInvalid) {
      evidence = MistakeReasonEvidence.inferred;
      confidence = MistakeReasonConfidence.low;
    }

    // V6/U5：整页切不出子题手写时，不能凭答案栏/参考答案保持
    // answer_only；强制按 inferred 处理，避免伪直接证据。
    if (forceInferredWhenEmptyHandwriting &&
        !hasHandwriting &&
        evidence != MistakeReasonEvidence.inferred) {
      violations.add('无手写切片时错因证据强制降级为 inferred');
      evidence = MistakeReasonEvidence.inferred;
      confidence = MistakeReasonConfidence.low;
    }

    // evidence / confidence 绑定。
    // Q1：student_work 必须以真实手写为硬前提；无手写时自报学生作答
    // 一律降级为 inferred/low，不能进入统计分布伪装成直接证据。
    if (!hasHandwriting && evidence == MistakeReasonEvidence.studentWork) {
      violations.add('无手写作答时 student_work 降级为 inferred');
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
      final hasQuote =
          hasHandwriting && _hasHandwritingReference(detail, handwriting);
      if (divergencePoint.isEmpty || !hasQuote) {
        violations.add('student_work 缺少手写原文引用或分歧点，降级为 answer_only');
        evidence = MistakeReasonEvidence.answerOnly;
        if (confidence == MistakeReasonConfidence.high) {
          confidence = MistakeReasonConfidence.medium;
        }
      }
    }
    // T9/K5：阅读理解只圈选（没有可核对的手写过程）时，证据上限为
    // answer_only/medium，不能靠圈选痕迹伪装成完整学生作答过程。
    if (_isReadingCircle(questionText, detail, hasHandwriting) &&
        evidence == MistakeReasonEvidence.studentWork) {
      violations.add('阅读圈选证据上限为 answer_only，已降级');
      evidence = MistakeReasonEvidence.answerOnly;
      confidence = MistakeReasonConfidence.medium;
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
    // Q4/K5：非法类别不能把模型自报值当结论，按默认表（未知=false）。
    if (!MistakeReason.categories.contains(cat)) {
      // 旧版字符串错因没有 category，但同名知识点仍允许保留原联动值，
      // 避免历史题目升级后错因链路全部消失；没有错因则不算联动。
      if (cat.isEmpty && reason != null) return modelValue;
      return MistakeReason.defaultMistakeRelated(cat);
    }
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
    final sourceNormalized = _normalizeForEvidence(source);
    if (sourceNormalized.isEmpty) return true;
    final cleaned = _normalizeForEvidence(detail);
    if (cleaned.length < 2) return false;
    // 中文 2 字滑窗，以及字母/数字连续串（>=2）粗检。
    for (var i = 0; i + 2 <= cleaned.length; i++) {
      final gram = cleaned.substring(i, i + 2);
      if (sourceNormalized.contains(gram)) return true;
    }
    for (final match in RegExp(r'[a-z0-9]{2,}').allMatches(cleaned)) {
      if (sourceNormalized.contains(match.group(0)!)) return true;
    }
    // Q1：单字符数字/字母也是手写里的具体元素（如把 3 看成 8）。
    for (final match in RegExp(r'[a-z0-9]').allMatches(cleaned)) {
      if (sourceNormalized.contains(match.group(0)!)) return true;
    }
    return false;
  }

  static String _normalizeForEvidence(String value) =>
      value.toLowerCase().replaceAll(
            RegExp(r'''[\s，。；：、,.!?！？"“”'‘’（）()\[\]【】]'''),
            '',
          );

  /// 仅保留错因中指向作答细节的内容，避免“学生/作答/原式/原句”等
  /// 元词被误当作手写引用。
  static String _stripMetaWords(String detail) {
    var text = detail;
    for (final word in const <String>[
      '学生',
      '作答',
      '原式',
      '原句',
      '答案',
      '错因',
      '写成',
      '写错',
      '手写',
      '字迹',
    ]) {
      text = text.replaceAll(word, '');
    }
    return text;
  }

  /// 原文引用必须是手写文本的真实子串/具体表达式；元词不算证据。
  static bool _hasHandwritingReference(String detail, String handwriting) {
    final normalizedHandwriting = _normalizeForEvidence(handwriting);
    if (normalizedHandwriting.isEmpty) return false;
    final quotePattern = RegExp(r'''[“"‘'「『]([^”"’'」』]+)[”"’'」』]''');
    for (final match in quotePattern.allMatches(detail)) {
      final quoted = _normalizeForEvidence(match.group(1) ?? '');
      if (quoted.length >= 2 && normalizedHandwriting.contains(quoted)) {
        return true;
      }
    }
    final expressionPattern = RegExp(
      r'[A-Za-z0-9+\-×÷*/=^().^{}\\]+',
    );
    for (final match in expressionPattern.allMatches(detail)) {
      final token = _normalizeForEvidence(match.group(0) ?? '');
      // T9：单字符数字/字母不算“具体表达式/原文引用”的门槛。
      if (token.length >= 2 &&
          RegExp(r'[A-Za-z0-9]').hasMatch(token) &&
          normalizedHandwriting.contains(token)) {
        return true;
      }
    }
    return false;
  }

  static bool _isReadingCircle(
    String questionText,
    String detail,
    bool hasHandwriting,
  ) {
    final isReading = RegExp(r'阅读|短文|文段|课文|阅读题').hasMatch(questionText);
    if (!isReading) return false;
    final circleHint = RegExp(r'圈选|圈出|圈画|只圈|涂卡|选项').hasMatch(detail);
    return circleHint || !hasHandwriting;
  }
}
