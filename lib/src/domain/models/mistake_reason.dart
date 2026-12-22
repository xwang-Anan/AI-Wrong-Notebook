/// 阶段 K2：错因结构化四件套。
///
/// 旧版本只存一个字符串错因。新版本存：
/// `{category, detail, evidence, divergencePoint, confidence}`，
/// 旧字符串读取时整条作为 detail，evidence=inferred、confidence=low。

/// 错因证据等级（序列化为 snake_case，与规范一致）。
enum MistakeReasonEvidence {
  studentWork('student_work'),
  answerOnly('answer_only'),
  inferred('inferred');

  const MistakeReasonEvidence(this.wire);
  final String wire;

  static MistakeReasonEvidence fromWire(Object? value) {
    final text = value?.toString().trim() ?? '';
    for (final e in MistakeReasonEvidence.values) {
      if (e.wire == text || e.name == text) return e;
    }
    return MistakeReasonEvidence.inferred;
  }
}

enum MistakeReasonConfidence {
  high('high'),
  medium('medium'),
  low('low');

  const MistakeReasonConfidence(this.wire);
  final String wire;

  static MistakeReasonConfidence fromWire(Object? value) {
    final text = value?.toString().trim().toLowerCase() ?? '';
    for (final c in MistakeReasonConfidence.values) {
      if (c.wire == text || c.name == text) return c;
    }
    return MistakeReasonConfidence.low;
  }
}

class MistakeReason {
  const MistakeReason({
    required this.category,
    required this.detail,
    this.evidence = MistakeReasonEvidence.inferred,
    this.divergencePoint = '',
    this.confidence = MistakeReasonConfidence.low,
  });

  /// K2 扩展后的 11 词错因类别。
  static const List<String> categories = <String>[
    '概念不懂',
    '方法不会',
    '审题漏看',
    '计算失误',
    '记忆不牢',
    '表达不规范',
    '字形',
    '拼音',
    '拼写',
    '作图',
    '单位',
  ];

  /// K5：错因类别与知识点 mistakeRelated 的默认联动。
  /// false 类别默认不记概念薄弱；true 类别默认记薄弱。
  static bool defaultMistakeRelated(String category) {
    switch (category.trim()) {
      case '计算失误':
      case '审题漏看':
      case '单位':
        return false;
      case '概念不懂':
      case '方法不会':
      case '记忆不牢':
      case '表达不规范':
      case '字形':
      case '拼音':
      case '拼写':
      case '作图':
        return true;
      default:
        // Q4/K5：类别名称不在词表（或为空）时不能一律按“记薄弱”处理，
        // 未登记类别默认不记概念薄弱，等待家长/校验层确认。
        return false;
    }
  }

  /// Q4：复发提示只对概念类（原六类）触发；新增五词属于具体技能/习惯类，
  /// 复发后不直接提示“可能为概念不懂”。
  static const Set<String> conceptRecurrenceCategories = <String>{
    '概念不懂',
    '方法不会',
    '审题漏看',
    '计算失误',
    '记忆不牢',
    '表达不规范',
  };

  /// 未分类桶：旧版字符串错因（无 category）在统计中保留，不静默消失。
  static const String uncategorized = '未分类';

  /// Q4：把错因映射到统计分布桶。返回 null 表示不应进入任何分布
  /// （非法类别/被校验清空的类别），不能把它们伪装进 inferred 分布。
  static String? categoryForDistribution(
    MistakeReason? reason, {
    List<String> localCheckWarnings = const <String>[],
  }) {
    if (reason == null) return null;
    final category = reason.category.trim();
    if (category.isNotEmpty) {
      return categories.contains(category) ? category : null;
    }
    if (reason.evidence != MistakeReasonEvidence.inferred) return null;
    // validator 因类别非法将其清空时会写入该警告；这类记录不能计入
    // “未分类”，否则是以 inferred 分布冒充合法统计。
    if (localCheckWarnings.any((w) => w.contains('错因类别'))) {
      return null;
    }
    return cleanLegacyDetail(reason.detail).isEmpty ? null : uncategorized;
  }

  /// 旧版整串错因（无 category）的展示文本；避免空白串伪造成“未分类”。
  static String cleanLegacyDetail(String detail) => detail.trim();

  /// 解析新对象或旧字符串；无法解析时返回 null。
  static MistakeReason? tryParse(
    Object? value, {
    String fallbackDetail = '',
  }) {
    if (value == null) {
      final text = fallbackDetail.trim();
      if (text.isEmpty) return null;
      return MistakeReason(
        category: '',
        detail: text,
        evidence: MistakeReasonEvidence.inferred,
        confidence: MistakeReasonConfidence.low,
      );
    }
    if (value is String) {
      final text = value.trim();
      if (text.isEmpty) return null;
      return MistakeReason(
        category: '',
        detail: text,
        evidence: MistakeReasonEvidence.inferred,
        confidence: MistakeReasonConfidence.low,
      );
    }
    if (value is Map) {
      final map = Map<String, dynamic>.from(value);
      final detail = (map['detail'] ?? map['reason'] ?? '').toString().trim();
      final category = (map['category'] ?? '').toString().trim();
      if (detail.isEmpty && category.isEmpty) return null;
      return MistakeReason(
        category: category,
        detail: detail,
        evidence: MistakeReasonEvidence.fromWire(map['evidence']),
        divergencePoint:
            (map['divergencePoint'] ?? map['divergence_point'] ?? '')
                .toString()
                .trim(),
        confidence: MistakeReasonConfidence.fromWire(map['confidence']),
      );
    }
    final text = value.toString().trim();
    if (text.isEmpty) return null;
    return MistakeReason(
      category: '',
      detail: text,
      evidence: MistakeReasonEvidence.inferred,
      confidence: MistakeReasonConfidence.low,
    );
  }

  final String category;
  final String detail;
  final MistakeReasonEvidence evidence;
  final String divergencePoint;
  final MistakeReasonConfidence confidence;

  String get displayText => detail.trim().isNotEmpty ? detail.trim() : category;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'category': category,
        'detail': detail,
        'evidence': evidence.wire,
        'divergencePoint': divergencePoint,
        'confidence': confidence.wire,
      };

  MistakeReason copyWith({
    String? category,
    String? detail,
    MistakeReasonEvidence? evidence,
    String? divergencePoint,
    MistakeReasonConfidence? confidence,
  }) {
    return MistakeReason(
      category: category ?? this.category,
      detail: detail ?? this.detail,
      evidence: evidence ?? this.evidence,
      divergencePoint: divergencePoint ?? this.divergencePoint,
      confidence: confidence ?? this.confidence,
    );
  }
}
