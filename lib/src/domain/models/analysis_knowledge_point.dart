import 'subject.dart';

enum AnalysisKnowledgePointRole { primary, secondary }

/// 解析层输出的知识点候选：名称用于聚合/召回，说明用于展示与后续上下文。
class AnalysisKnowledgePoint {
  const AnalysisKnowledgePoint({
    required this.name,
    this.note = '',
    this.role = AnalysisKnowledgePointRole.secondary,
    this.mistakeRelated = true,
  });

  factory AnalysisKnowledgePoint.fromJson(Object? raw) {
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final name = normalizeName((map['name'] ?? '').toString());
      if (name.isEmpty) {
        // 结构化条目的名称为空时丢弃，避免产生无法归类的伪知识点。
        return const AnalysisKnowledgePoint(name: '');
      }
      final note = (map['note'] ?? map['description'] ?? '')
          .toString()
          .trim();
      return AnalysisKnowledgePoint(
        name: name,
        note: note,
        role: _parseRole(map['role']),
        mistakeRelated: _parseMistakeRelated(map['mistakeRelated']),
      );
    }
    return AnalysisKnowledgePoint.parseLegacyString(raw?.toString() ?? '');
  }

  /// 旧格式：字符串条目按第一个中文冒号拆名称/说明；没有冒号则整条作说明。
  factory AnalysisKnowledgePoint.parseLegacyString(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return const AnalysisKnowledgePoint(name: '');
    final colon = text.indexOf('：');
    if (colon <= 0) {
      return AnalysisKnowledgePoint(name: '', note: text);
    }
    final name = normalizeName(text.substring(0, colon));
    final note = text.substring(colon + 1).trim();
    if (name.isEmpty) {
      return AnalysisKnowledgePoint(name: '', note: text);
    }
    return AnalysisKnowledgePoint(name: name, note: note);
  }

  final String name;
  final String note;
  final AnalysisKnowledgePointRole role;
  final bool mistakeRelated;

  /// 展示文本：名称 + 说明；旧的自由描述保持原文。
  String get displayText {
    if (name.isEmpty) return note;
    if (note.isEmpty) return name;
    return '$name：$note';
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'note': note,
      'role': role.name,
      'mistakeRelated': mistakeRelated,
    };
  }

  static String normalizeName(String raw) {
    var name = raw.trim().replaceAll(RegExp(r'\s+'), ' ');
    if (name.isEmpty) return '';

    // 去掉名称末尾括号中的年级/学期/题型标注，例如「勾股定理（八年级）」。
    name = name.replaceAll(
      RegExp(
        r'[（(【\[]\s*(?:[0-9一二三四五六七八九十]+年级(?:[上下]册?)?|[上下]学期|[上下]册|全册|题型|选择题?|填空题?|解答题?|应用题?|计算题?|判断题?|阅读理解|完形填空|听力理解?|单项选择|多项选择|[0-9]+题)\s*[）)】\]]\s*$',
      ),
      '',
    );

    // 去掉以分隔符或空格连接的年级/学期/题型后缀，例如「分数乘法 - 应用题」。
    name = name.replaceAll(
      RegExp(
        r'\s*(?:[-—–·/:：]\s*|\s+)(?:[0-9一二三四五六七八九十]+年级(?:[上下]册?)?|[上下]学期|[上下]册|全册|选择题?|填空题?|解答题?|应用题?|计算题?|判断题?|阅读理解|完形填空|听力理解?|单项选择|多项选择|[0-9]+题)$',
      ),
      '',
    );

    // 紧贴名称的年级/学期后缀没有分隔符时也去掉。
    name = name.replaceAll(
      RegExp(r'(?:[0-9一二三四五六七八九十]+年级|[上下]学期|[上下]册|全册)$'),
      '',
    );
    name = name.replaceAll(RegExp(r'[-—–·/:：\s]+$'), '').trim();
    return name;
  }

  /// 解析并规范化知识点列表：兼容对象数组、字符串数组与旧自由描述。
  static List<AnalysisKnowledgePoint> parseList(Object? raw) {
    if (raw is! List) return const <AnalysisKnowledgePoint>[];
    final parsed = <AnalysisKnowledgePoint>[];
    final seen = <String>{};
    for (final item in raw) {
      AnalysisKnowledgePoint? point;
      if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final name = normalizeName((map['name'] ?? '').toString());
        if (name.isEmpty) continue;
        point = AnalysisKnowledgePoint(
          name: name,
          note: (map['note'] ?? map['description'] ?? '').toString().trim(),
          role: _positionalRole(parsed.length, map['role']),
          mistakeRelated: _parseMistakeRelated(map['mistakeRelated']),
        );
      } else {
        final text = item?.toString().trim() ?? '';
        if (text.isEmpty) continue;
        final colon = text.indexOf('：');
        if (colon <= 0) {
          point = AnalysisKnowledgePoint(name: '', note: text);
        } else {
          final name = normalizeName(text.substring(0, colon));
          final note = text.substring(colon + 1).trim();
          point = name.isEmpty
              ? AnalysisKnowledgePoint(name: '', note: text)
              : AnalysisKnowledgePoint(
                  name: name,
                  note: note,
                  role: _positionalRole(parsed.length, null),
                );
        }
      }
      final key = point.name.isEmpty
          ? 'note:${point.note}'
          : 'name:${_comparisonKey(point.name)}';
      if (seen.add(key)) parsed.add(point);
    }
    if (parsed.isEmpty) return const <AnalysisKnowledgePoint>[];

    // 最多一个 primary；若没有显式 primary，第一个有名称的知识点作为主点。
    var primaryIndex = parsed.indexWhere(
      (point) => point.role == AnalysisKnowledgePointRole.primary,
    );
    if (primaryIndex < 0) {
      primaryIndex = parsed.indexWhere((point) => point.name.isNotEmpty);
      if (primaryIndex < 0) primaryIndex = 0;
    }
    final normalized = <AnalysisKnowledgePoint>[];
    final ordered = <AnalysisKnowledgePoint>[
      parsed[primaryIndex],
      ...parsed.where((point) => !identical(point, parsed[primaryIndex])),
    ];
    normalized.add(ordered.first.copyWithRole(AnalysisKnowledgePointRole.primary));
    for (final point in ordered.skip(1)) {
      normalized.add(point.copyWithRole(AnalysisKnowledgePointRole.secondary));
    }
    return normalized.take(3).toList(growable: false);
  }

  static AnalysisKnowledgePointRole _positionalRole(
    int index,
    Object? rawRole,
  ) {
    if (rawRole != null) return _parseRole(rawRole);
    return index == 0
        ? AnalysisKnowledgePointRole.primary
        : AnalysisKnowledgePointRole.secondary;
  }

  AnalysisKnowledgePoint copyWithRole(AnalysisKnowledgePointRole value) {
    return AnalysisKnowledgePoint(
      name: name,
      note: note,
      role: value,
      mistakeRelated: mistakeRelated,
    );
  }

  /// aiTags 轻门槛：去空白、去重、截断 3 个、同义词归一，
  /// 剔除与知识点名/科目名重复的标签以及年级/学期词。
  static List<String> normalizeAiTags(
    Object? raw, {
    required Iterable<String> knowledgePointNames,
    Subject? subject,
  }) {
    if (raw is! List) return const <String>[];
    final knowledgeNames = knowledgePointNames
        .map((value) => _comparisonKey(normalizeName(value)))
        .where((value) => value.isNotEmpty)
        .toSet();
    final subjectWords = <String>{
      for (final item in Subject.values) ...[
        _comparisonKey(item.label),
        _comparisonKey(item.name),
      ],
      _comparisonKey('政治'),
      _comparisonKey('思想政治'),
    };
    if (subject != null) {
      subjectWords.add(_comparisonKey(subject.label));
      subjectWords.add(_comparisonKey(subject.name));
    }
    final result = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      var tag = item?.toString().trim().replaceAll(RegExp(r'\s+'), ' ') ?? '';
      if (tag.isEmpty) continue;
      tag = _tagSynonyms[tag] ?? tag;
      if (tag.isEmpty) continue;
      final length = tag.runes.length;
      if (length < 2 || length > 6) continue;
      if (_gradeOrTermTag.hasMatch(tag)) continue;
      final key = _comparisonKey(tag);
      if (subjectWords.contains(key)) continue;
      if (knowledgeNames.contains(key)) continue;
      if (!seen.add(key)) continue;
      result.add(tag);
      if (result.length >= 3) break;
    }
    return result;
  }

  static const Map<String, String> _tagSynonyms = {
    '应用问题': '应用题',
    '应用': '应用题',
    '计算': '计算题',
    '几何': '几何题',
    '实验': '实验题',
    '阅读': '阅读理解',
    '填空': '填空题',
    '选择': '选择题',
    '解答': '解答题',
    '作文': '写作',
    '书面表达': '写作',
    '文言文阅读': '文言文阅读',
  };

  static final RegExp _gradeOrTermTag =
      RegExp(r'年级|学期|上学期|下学期|[上下]册|全册|小学|初中|高中');

  static String _comparisonKey(String value) {
    return value.toLowerCase().replaceAll(RegExp(r'\s+'), '');
  }

  static AnalysisKnowledgePointRole _parseRole(Object? value) {
    final raw = (value ?? '').toString().trim().toLowerCase();
    if (raw == 'primary' ||
        raw == 'main' ||
        raw == '核心' ||
        raw == '主' ||
        raw == '主考点' ||
        raw == '核心知识点') {
      return AnalysisKnowledgePointRole.primary;
    }
    return AnalysisKnowledgePointRole.secondary;
  }

  static bool _parseMistakeRelated(Object? value) {
    if (value == null) return true;
    if (value is bool) return value;
    if (value is num) return value != 0;
    final raw = value.toString().trim().toLowerCase();
    if (raw == 'false' || raw == '0' || raw == '否' || raw == 'no') {
      return false;
    }
    return true;
  }
}
