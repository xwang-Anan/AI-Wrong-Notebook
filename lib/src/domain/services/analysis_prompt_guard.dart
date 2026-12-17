/// 解析系统提示词字段保护：用户自定义提示词缺失必需字段要求时自动补齐。
class AnalysisPromptGuard {
  static const List<String> requiredFields = <String>[
    'aiTags',
    'knowledgePoints',
    'steps',
    'mistakeReason',
  ];

  static const Map<String, String> _requirements = <String, String>{
    'aiTags':
        'aiTags：必须是 2–3 个题型/方法/材料短词，每词 2–6 字；禁止知识点类词、科目名与年级，不与知识点名称重复。',
    'knowledgePoints':
        'knowledgePoints：必须是 1–3 个对象数组 [{name,note,role,mistakeRelated}]；name 为可复用的主题/课文/单元级名称，role 为 primary|secondary 且核心点在第一位，mistakeRelated 标明本题错误是否与该知识点掌握相关。',
    'steps': 'steps：必须是按顺序排列的解题步骤数组，一步一个动作，关键步说明依据。',
    'mistakeReason': 'mistakeReason：必须给出具体错因，不得留空。',
  };

  static List<String> missingFields(String prompt) {
    return requiredFields
        .where((field) => !_hasField(prompt, field))
        .toList(growable: false);
  }

  static String ensureRequiredFieldRequirements(String prompt) {
    final missing = missingFields(prompt);
    if (missing.isEmpty) return prompt;
    final buffer = StringBuffer(prompt.trimRight());
    buffer.write('\n\n【必须输出的字段要求】\n');
    for (final field in missing) {
      buffer.writeln(_requirements[field]!);
    }
    return buffer.toString().trimRight();
  }

  static bool _hasField(String prompt, String field) {
    final pattern = RegExp(
      '(^|[^A-Za-z0-9_])${RegExp.escape(field)}([^A-Za-z0-9_]|\$)',
      caseSensitive: false,
    );
    return pattern.hasMatch(prompt);
  }
}
