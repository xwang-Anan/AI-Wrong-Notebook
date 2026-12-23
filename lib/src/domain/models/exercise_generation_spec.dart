import 'dart:convert';

import 'package:smart_wrong_notebook/src/domain/services/answer_equivalence.dart';

/// J11：题型判定、形态锚点、生成等级与硬约束的数据模型。
///
/// 判定输入只使用印刷题干、结构特征、科目/年级、aiTags 与关联知识点名；
/// 模型自报的题型不参与判定（仅作为参考写入 basis 备注）。
enum ExerciseQuestionType {
  calculation,
  numericFill,
  application,
  geometryProof,
  chineseDictation,
  englishSpelling,
  readingMaterial,
  openEnded,
  unknown,
}

extension ExerciseQuestionTypeLabel on ExerciseQuestionType {
  String get label {
    switch (this) {
      case ExerciseQuestionType.calculation:
        return '纯计算';
      case ExerciseQuestionType.numericFill:
        return '数字填空';
      case ExerciseQuestionType.application:
        return '应用题';
      case ExerciseQuestionType.geometryProof:
        return '几何作图/证明';
      case ExerciseQuestionType.chineseDictation:
        return '语文字词默写';
      case ExerciseQuestionType.englishSpelling:
        return '英语拼写/词形';
      case ExerciseQuestionType.readingMaterial:
        return '阅读/材料';
      case ExerciseQuestionType.openEnded:
        return '开放/作文/操作';
      case ExerciseQuestionType.unknown:
        return '待确认';
    }
  }

  /// 计算类（含数字填空）：数字归一化去重豁免、低温、禁止无语境变式。
  bool get isCalculationLike =>
      this == ExerciseQuestionType.calculation ||
      this == ExerciseQuestionType.numericFill;

  bool get requiresSemanticVerification =>
      this == ExerciseQuestionType.application ||
      this == ExerciseQuestionType.geometryProof ||
      this == ExerciseQuestionType.readingMaterial;
}

enum ExerciseAnchorConfidence { high, medium, low }

extension ExerciseAnchorConfidenceLabel on ExerciseAnchorConfidence {
  String get label {
    switch (this) {
      case ExerciseAnchorConfidence.high:
        return '高';
      case ExerciseAnchorConfidence.medium:
        return '中';
      case ExerciseAnchorConfidence.low:
        return '低';
    }
  }

  bool get strong =>
      this == ExerciseAnchorConfidence.high ||
      this == ExerciseAnchorConfidence.medium;
}

enum ExerciseAnchorSource { questionRegex, structure, parentCorrection }

extension ExerciseAnchorSourceLabel on ExerciseAnchorSource {
  String get label {
    switch (this) {
      case ExerciseAnchorSource.questionRegex:
        return '题干正则';
      case ExerciseAnchorSource.structure:
        return '结构特征';
      case ExerciseAnchorSource.parentCorrection:
        return '家长纠正';
    }
  }
}

class ExerciseFormAnchor {
  const ExerciseFormAnchor({
    required this.text,
    required this.source,
    required this.confidence,
  });

  factory ExerciseFormAnchor.fromJson(Map<String, dynamic> json) {
    return ExerciseFormAnchor(
      text: (json['text'] ?? '').toString(),
      source: _parseAnchorSource(json['source']),
      confidence: _parseConfidence(json['confidence']),
    );
  }

  final String text;
  final ExerciseAnchorSource source;
  final ExerciseAnchorConfidence confidence;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'text': text,
        'source': source.name,
        'confidence': confidence.name,
      };

  bool get isStrong => confidence.strong;
}

ExerciseAnchorSource _parseAnchorSource(Object? value) {
  final name = value?.toString() ?? '';
  for (final source in ExerciseAnchorSource.values) {
    if (source.name == name) return source;
  }
  return ExerciseAnchorSource.questionRegex;
}

ExerciseAnchorConfidence _parseConfidence(Object? value) {
  final name = value?.toString() ?? '';
  for (final confidence in ExerciseAnchorConfidence.values) {
    if (confidence.name == name) return confidence;
  }
  return ExerciseAnchorConfidence.low;
}

ExerciseQuestionType _parseQuestionType(Object? value) {
  final name = value?.toString() ?? '';
  for (final type in ExerciseQuestionType.values) {
    if (type.name == name) return type;
  }
  return ExerciseQuestionType.unknown;
}

class ExerciseQuestionTypeDecision {
  const ExerciseQuestionTypeDecision({
    required this.type,
    required this.basis,
    required this.confidence,
    required this.source,
    required this.formAnchor,
    required this.isConservative,
    this.hasSubQuestions = false,
    this.subQuestionAnchors = const <String>[],
  });

  factory ExerciseQuestionTypeDecision.fromJson(Map<String, dynamic> json) {
    final anchorJson = json['formAnchor'];
    return ExerciseQuestionTypeDecision(
      type: _parseQuestionType(json['type']),
      basis: (json['basis'] ?? '').toString(),
      confidence: _parseConfidence(json['confidence']),
      source: _parseAnchorSource(json['source']),
      formAnchor: anchorJson is Map
          ? ExerciseFormAnchor.fromJson(Map<String, dynamic>.from(anchorJson))
          : ExerciseFormAnchor(
              text: (json['formAnchor'] ?? '').toString(),
              source: _parseAnchorSource(json['source']),
              confidence: _parseConfidence(json['confidence']),
            ),
      isConservative: json['isConservative'] == true,
      hasSubQuestions: json['hasSubQuestions'] == true,
      subQuestionAnchors:
          (json['subQuestionAnchors'] as List? ?? const <Object>[])
              .map((item) => item.toString())
              .where((item) => item.trim().isNotEmpty)
              .toList(growable: false),
    );
  }

  final ExerciseQuestionType type;
  final String basis;
  final ExerciseAnchorConfidence confidence;
  final ExerciseAnchorSource source;
  final ExerciseFormAnchor formAnchor;
  final bool isConservative;
  final bool hasSubQuestions;
  final List<String> subQuestionAnchors;

  bool get locked => source == ExerciseAnchorSource.parentCorrection;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'type': type.name,
        'basis': basis,
        'confidence': confidence.name,
        'source': source.name,
        'formAnchor': formAnchor.toJson(),
        'isConservative': isConservative,
        'hasSubQuestions': hasSubQuestions,
        'subQuestionAnchors': subQuestionAnchors,
      };

  String toJsonString() => jsonEncode(toJson());

  static ExerciseQuestionTypeDecision? tryParse(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return ExerciseQuestionTypeDecision.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {
      // 旧数据/损坏数据按未判定处理，不阻断读取。
    }
    return null;
  }

  ExerciseQuestionTypeDecision withParentCorrection(
    ExerciseQuestionType type, {
    String questionText = '',
  }) {
    final classification = ExerciseQuestionTypeClassifier.classify(
      questionText: questionText,
      subject: null,
      parentCorrectionType: type,
    );
    return ExerciseQuestionTypeDecision(
      type: classification.type,
      basis: '家长纠正题型（${type.label}），已锁定不被自动判定覆盖',
      confidence: ExerciseAnchorConfidence.high,
      source: ExerciseAnchorSource.parentCorrection,
      formAnchor: ExerciseFormAnchor(
        text: classification.formAnchor.text,
        source: ExerciseAnchorSource.parentCorrection,
        confidence: ExerciseAnchorConfidence.high,
      ),
      isConservative: false,
      hasSubQuestions: hasSubQuestions,
      subQuestionAnchors: subQuestionAnchors,
    );
  }
}

/// 生成等级（J11-6）：strict 1.0；degraded 0.5；originalRetry 0。
/// 字段保存为可空；旧练习无等级时按 strict 读取，统计必须单列“旧数据未分级”。
enum ExerciseGenerationLevel { strict, degraded, originalRetry }

extension ExerciseGenerationLevelSpec on ExerciseGenerationLevel {
  double get masteryWeight {
    switch (this) {
      case ExerciseGenerationLevel.strict:
        return 1.0;
      case ExerciseGenerationLevel.degraded:
        return 0.5;
      case ExerciseGenerationLevel.originalRetry:
        return 0.0;
    }
  }

  String get label {
    switch (this) {
      case ExerciseGenerationLevel.strict:
        return '严格通过';
      case ExerciseGenerationLevel.degraded:
        return '降级生成';
      case ExerciseGenerationLevel.originalRetry:
        return '原题重练';
    }
  }

  bool get countsAsNewMastery => this != ExerciseGenerationLevel.originalRetry;

  static ExerciseGenerationLevel parse(Object? value) {
    if (value is ExerciseGenerationLevel) return value;
    final name = value?.toString() ?? '';
    for (final level in ExerciseGenerationLevel.values) {
      if (level.name == name) return level;
    }
    return ExerciseGenerationLevel.strict;
  }
}

/// 题型的调用参数与解析策略（在调用层执行，不交给模型自选）。
class ExerciseGenerationPolicy {
  const ExerciseGenerationPolicy._();

  static double temperatureFor(ExerciseQuestionType type) {
    switch (type) {
      case ExerciseQuestionType.calculation:
      case ExerciseQuestionType.numericFill:
      case ExerciseQuestionType.chineseDictation:
      case ExerciseQuestionType.englishSpelling:
        return 0.15;
      case ExerciseQuestionType.application:
      case ExerciseQuestionType.geometryProof:
      case ExerciseQuestionType.readingMaterial:
        return 0.45;
      case ExerciseQuestionType.openEnded:
      case ExerciseQuestionType.unknown:
        return 0.35;
    }
  }

  /// 应用/几何/阅读直接 high thinking，低档只留给简单计算与字词。
  static bool directHighThinking(ExerciseQuestionType type) {
    switch (type) {
      case ExerciseQuestionType.application:
      case ExerciseQuestionType.geometryProof:
      case ExerciseQuestionType.readingMaterial:
      case ExerciseQuestionType.openEnded:
        return true;
      case ExerciseQuestionType.calculation:
      case ExerciseQuestionType.numericFill:
      case ExerciseQuestionType.chineseDictation:
      case ExerciseQuestionType.englishSpelling:
      case ExerciseQuestionType.unknown:
        return false;
    }
  }

  static bool needsSemanticVerification(ExerciseQuestionType type) =>
      type.requiresSemanticVerification;

  /// 纯计算/数字填空关闭数字归一化去重与原题同结构上限（精确重复仍拦截）。
  static bool numericFormDedupEnabled(ExerciseQuestionType type) =>
      !type.isCalculationLike;

  static bool sameSourceStructureLimitEnabled(ExerciseQuestionType type) =>
      !type.isCalculationLike;

  static bool canUseChoicePipeline(ExerciseQuestionType type) =>
      type != ExerciseQuestionType.openEnded;
}

class ExerciseQuestionTypeClassifier {
  const ExerciseQuestionTypeClassifier._();

  static final RegExp _materialPattern = RegExp(
    r'【材料】|阅读下面的|阅读材料|根据(?:下面)?材料|阅读短文|材料一|材料二',
  );
  static final RegExp _openPattern = RegExp(
    r'作文|习作|写一篇|写一段|不少于\s*\d+\s*字|谈谈(?:你的)?(?:看法|认识|体会)|设计(?:一个)?实验|操作(?:步骤|要求)|请你调查',
  );
  static final RegExp _chinesePattern = RegExp(
    r'看拼音写词语|默写|听写|字词|词语|注音|给加点字|填上合适的词|写反义词|写近义词',
  );
  static final RegExp _englishPattern = RegExp(
    r'拼写|单词|选词填空|首字母填空|词形|正确形式|根据句意|write the word',
    caseSensitive: false,
  );
  // P6：只把明确的证明/作图指令判为几何证明题；普通“几何/三角形/面积”
  // 不能吞掉带数量关系的应用题。
  static final RegExp _geometryPattern = RegExp(
    r'证明|求证|尺规|作图|画出|全等|相似|^平行|^垂直|切线',
    multiLine: true,
  );
  static final RegExp _calcDirective = RegExp(
    r'计算|口算|简便计算|解方程|化简|求值|笔算|列竖式|脱式',
  );
  static final RegExp _mathExpression = RegExp(
    r'\d+\s*(?:[+\-×÷*/=<>]|分之|\.\d)|\d+\s*[a-zA-Z]\b|√|\\frac|\\sqrt',
  );
  static final RegExp _fractionPattern = RegExp(
    r'\d+\s*/\s*\d+|\d+\s*÷\s*\d+\s*/\s*\d+|\\frac|分之',
  );
  static final RegExp _applicationPattern = RegExp(
    r'多少|一共|共(?:有|计)?|平均|每(?:辆|箱|支|天|小时|人|个|本|千克|元)|剩下|还剩|原来|计划|买|卖|促销|优惠|速度|时间|路程|面积|周长|多少人|多少元|几(?:个|辆|支|本|箱|人|天|小时)|比.*多|比.*少',
  );
  static final RegExp _subQuestionPattern = RegExp(
    r'(?:^|\s|[。；;])[(（]?[1-9][)）]|(?:^|\s|[。；;])[①②③④⑤⑥⑦⑧⑨⑩]',
  );
  static final RegExp _blankPattern = RegExp(r'□|＿|_|（\s*）|\(\s*\)');
  static final RegExp _pictureWritingPattern = RegExp(r'看图写话|看图说话');
  static final RegExp _pictureEquationPattern = RegExp(r'看图列式');
  static final RegExp _geometryTagPattern =
      RegExp(r'几何证明|证明题|全等三角形|相似三角形|尺规作图|几何作图');

  static ExerciseQuestionTypeDecision classify({
    required String questionText,
    required Object? subject,
    List<String> aiTags = const <String>[],
    List<String> knowledgePointNames = const <String>[],
    String? metaText,
    ExerciseQuestionType? parentCorrectionType,
  }) {
    if (parentCorrectionType != null) {
      final anchor = _anchorFor(parentCorrectionType, questionText, subject);
      return ExerciseQuestionTypeDecision(
        type: parentCorrectionType,
        basis: '家长纠正题型（${parentCorrectionType.label}）',
        confidence: ExerciseAnchorConfidence.high,
        source: ExerciseAnchorSource.parentCorrection,
        formAnchor: anchor,
        isConservative: false,
        hasSubQuestions: _hasSubQuestions(questionText),
      );
    }

    final text = questionText.trim();
    final subjectName = _subjectName(subject);
    final combined = <String>[
      text,
      if ((metaText ?? '').trim().isNotEmpty) metaText!.trim(),
      ...aiTags,
      ...knowledgePointNames,
    ].join('\n');
    final combinedLower = combined.toLowerCase();
    final hasSubQuestions = _hasSubQuestions(text);
    final subAnchors =
        hasSubQuestions ? _subQuestionAnchors(text) : const <String>[];
    final gradeMatch = RegExp(r'(\d+)\s*年级').firstMatch(metaText ?? '');
    final grade = int.tryParse(gradeMatch?.group(1) ?? '');
    final lowerPrimary = grade != null && grade <= 3;

    ExerciseQuestionType? matched;
    String basis = '';
    var confidence = ExerciseAnchorConfidence.high;

    // 优先级：材料 > 多小题整体（进入具体小问类型时保留标记）> 开放 > 学科专项 > 计算/填空 > 应用。
    if (_materialPattern.hasMatch(text) ||
        (hasSubQuestions && RegExp(r'材料|短文|阅读').hasMatch(text))) {
      matched = ExerciseQuestionType.readingMaterial;
      basis = '命中材料/阅读标记（题干或结构含材料、短文、小问组）';
      final concrete = _singleQuestionType(text, subjectName, combined);
      if (concrete != null &&
          concrete != ExerciseQuestionType.readingMaterial &&
          hasSubQuestions) {
        // 材料/多小题优先：仍按阅读材料整体处理，但记录具体小问特征。
        basis = '$basis；小问特征：${concrete.label}';
      }
      confidence = _materialPattern.hasMatch(text)
          ? ExerciseAnchorConfidence.high
          : ExerciseAnchorConfidence.medium;
    } else if (_openPattern.hasMatch(text)) {
      matched = ExerciseQuestionType.openEnded;
      basis = '命中作文/开放表达/操作类指令';
    } else if (lowerPrimary && _pictureWritingPattern.hasMatch(text)) {
      matched = ExerciseQuestionType.openEnded;
      basis = '按年级与低年级看图写话指令判定为开放表达（$grade 年级）';
    } else if (lowerPrimary && _pictureEquationPattern.hasMatch(text)) {
      matched = ExerciseQuestionType.application;
      basis = '按低年级看图列式指令判定为应用题（$grade 年级）';
    } else if (subjectName.contains('chinese') || subjectName.contains('语文')) {
      if (_chinesePattern.hasMatch(text)) {
        matched = ExerciseQuestionType.chineseDictation;
        basis = '语文题干命中字词默写/注音/词语指令';
      }
    } else if (subjectName.contains('english') || subjectName.contains('英语')) {
      if (_englishPattern.hasMatch(text)) {
        matched = ExerciseQuestionType.englishSpelling;
        basis = '英语题干命中拼写/词形/选词填空指令';
      }
    }

    final appMatchesOnly = _applicationPattern.allMatches(text).length;
    // T5：应用题的强数量关系信号优先于“画出/证明”等几何词。
    final applicationDemand = RegExp(
      r'求[^。？?]{0,12}(?:面积|周长|长度|重量|体积|个数|数量|多少)|多少|一共|平均|'
      r'每(?:辆|箱|支|天|小时|人|个|本|千克|元)|剩下|还剩|原来|计划|买|卖|促销|优惠|'
      r'速度|时间|路程|比.*多|比.*少',
    );
    final strongApplication = appMatchesOnly >= 2 ||
        (appMatchesOnly >= 1 &&
            applicationDemand.hasMatch(text) &&
            RegExp(r'[。？?]|求').hasMatch(text));
    final taggedGeometry =
        !strongApplication && _geometryTagPattern.hasMatch(combined);

    if (matched == null &&
        (_geometryPattern.hasMatch(text) || taggedGeometry) &&
        !strongApplication) {
      matched = ExerciseQuestionType.geometryProof;
      basis = taggedGeometry && !_geometryPattern.hasMatch(text)
          ? '关联标签/知识点命中几何证明信号（题干无直接证明词）'
          : '命中几何/证明/作图结构词';
    }

    if (matched == null) {
      final isMath = subjectName.contains('math') ||
          subjectName.contains('数学') ||
          subjectName.isEmpty ||
          combinedLower.contains('数学') ||
          (RegExp(r'分数|方程|计算|化简|口算').hasMatch(combined) &&
              !subjectName.contains('chinese') &&
              !subjectName.contains('english'));
      final hasExpression = _mathExpression.hasMatch(text);
      final hasCalcDirective = _calcDirective.hasMatch(text);
      final taggedFraction = RegExp(r'分数').hasMatch(combined);
      final appMatches = _applicationPattern.allMatches(text).length;
      final hasStory = appMatches > 0 && hasSubQuestions == false;
      final looksLikeStory = appMatches >= 2 ||
          (appMatches >= 1 &&
              RegExp(r'多少|一共|平均|每|剩下|还剩|原来|计划|买|卖|促销|速度|时间|路程|面积|周长')
                  .hasMatch(text) &&
              RegExp(r'[。？?]').hasMatch(text));
      final isBlankNumeric =
          _blankPattern.hasMatch(text) && hasExpression && !looksLikeStory;
      if (isMath) {
        if (isBlankNumeric) {
          matched = ExerciseQuestionType.numericFill;
          basis = '数学题含填空位与数字关系，无情境叙事';
          confidence = hasStory
              ? ExerciseAnchorConfidence.low
              : ExerciseAnchorConfidence.high;
        } else if ((hasExpression || hasCalcDirective || taggedFraction) &&
            !looksLikeStory &&
            !(hasStory && appMatches >= 2)) {
          matched = ExerciseQuestionType.calculation;
          basis =
              hasCalcDirective ? '数学题干命中计算/解方程指令，无应用情境' : '数学题干为纯算式/数字关系，无应用情境';
          if (hasStory) {
            confidence = ExerciseAnchorConfidence.medium;
            basis = '$basis；检测到情境词，按保守分支保留原形态';
          }
        } else if (looksLikeStory || (hasStory && appMatches >= 1)) {
          matched = ExerciseQuestionType.application;
          basis = '命中应用题数量关系/情境词${hasSubQuestions ? '（多小题整体）' : ''}';
          if (hasExpression && hasCalcDirective) {
            confidence = ExerciseAnchorConfidence.medium;
            basis = '$basis；同时含计算指令，按应用题优先';
          }
        }
      }
    }

    if (matched == null) {
      matched = ExerciseQuestionType.unknown;
      basis = '题型特征不足或冲突，走保守分支：保持原题形态，不套应用题变式标准';
      confidence = ExerciseAnchorConfidence.low;
    }

    final conservative = matched == ExerciseQuestionType.unknown ||
        matched == ExerciseQuestionType.openEnded ||
        confidence == ExerciseAnchorConfidence.low;
    if (conservative && matched != ExerciseQuestionType.openEnded) {
      confidence = confidence == ExerciseAnchorConfidence.high
          ? ExerciseAnchorConfidence.low
          : confidence;
    }

    final finalConfidence = conservative &&
            matched != ExerciseQuestionType.openEnded &&
            confidence == ExerciseAnchorConfidence.high
        ? ExerciseAnchorConfidence.low
        : confidence;
    return ExerciseQuestionTypeDecision(
      type: matched,
      basis: basis,
      confidence: finalConfidence,
      source: ExerciseAnchorSource.questionRegex,
      formAnchor:
          _anchorFor(matched, text, subject, confidence: finalConfidence),
      isConservative: conservative,
      hasSubQuestions: hasSubQuestions,
      subQuestionAnchors: subAnchors,
    );
  }

  static ExerciseQuestionType? _singleQuestionType(
    String text,
    String subjectName,
    String combined,
  ) {
    if (_openPattern.hasMatch(text)) return ExerciseQuestionType.openEnded;
    if (_geometryPattern.hasMatch(text))
      return ExerciseQuestionType.geometryProof;
    if (subjectName.contains('chinese') && _chinesePattern.hasMatch(text)) {
      return ExerciseQuestionType.chineseDictation;
    }
    if (subjectName.contains('english') && _englishPattern.hasMatch(text)) {
      return ExerciseQuestionType.englishSpelling;
    }
    if (_calcDirective.hasMatch(text)) return ExerciseQuestionType.calculation;
    if (_mathExpression.hasMatch(text) && _applicationPattern.hasMatch(text)) {
      return ExerciseQuestionType.application;
    }
    return null;
  }

  static bool _hasSubQuestions(String text) {
    final matches = _subQuestionPattern.allMatches(text).length;
    return matches >= 2 ||
        RegExp(r'完成(?:下面|下列)?(?:各题|题目)|回答(?:下面|下列)(?:问题|小题)').hasMatch(text);
  }

  static List<String> _subQuestionAnchors(String text) {
    final anchors = <String>[];
    final pattern = RegExp(
      r'(?:^|\s|[。；;])(?:[(（]?([1-9])[)）]|([①②③④⑤⑥⑦⑧⑨⑩]))',
    );
    for (final match in pattern.allMatches(text)) {
      final label = match.group(1) ?? match.group(2) ?? '';
      final start = match.end;
      final tail = text.substring(start).trim();
      final firstLine = tail.split(RegExp(r'[\n。；;]')).first.trim();
      if (label.isNotEmpty) {
        anchors.add(
            '($label) ${firstLine.length > 28 ? '${firstLine.substring(0, 28)}…' : firstLine}');
      }
    }
    return anchors.take(6).toList(growable: false);
  }

  static ExerciseFormAnchor _anchorFor(
    ExerciseQuestionType type,
    String text,
    Object? subject, {
    ExerciseAnchorConfidence confidence = ExerciseAnchorConfidence.high,
  }) {
    final source = ExerciseAnchorSource.questionRegex;
    String anchorText;
    switch (type) {
      case ExerciseQuestionType.calculation:
        anchorText = _calculationAnchor(text);
        break;
      case ExerciseQuestionType.numericFill:
        anchorText = _fractionPattern.hasMatch(text)
            ? '分数数字填空（保留填空位置、数位、分数/根号形态与运算符关系）'
            : '数字填空（保留填空位置、数位与算式关系）';
        break;
      case ExerciseQuestionType.application:
        anchorText = '应用题（保留情境与数量关系结构，禁止只换数字）';
        break;
      case ExerciseQuestionType.geometryProof:
        anchorText = '几何证明/作图（保留图形、已知求证与推理步骤）';
        break;
      case ExerciseQuestionType.chineseDictation:
        anchorText = '字词默写（保留字词、拼音提示与书写形态）';
        break;
      case ExerciseQuestionType.englishSpelling:
        anchorText = '英语拼写/词形（保留目标词与词形变化要求）';
        break;
      case ExerciseQuestionType.readingMaterial:
        anchorText = '阅读材料（保留材料原文+小问整体结构和逐小问锚点）';
        break;
      case ExerciseQuestionType.openEnded:
        anchorText = '开放/作文/操作（保留原题表达形态，不得改选择题）';
        break;
      case ExerciseQuestionType.unknown:
        anchorText = '保守分支：保持原题形态，不套用应用题目变式标准';
        break;
    }
    return ExerciseFormAnchor(
      text: anchorText,
      source: source,
      confidence: confidence,
    );
  }

  static String _calculationAnchor(String text) {
    if (_fractionPattern.hasMatch(text)) {
      final kinds = ExerciseHardValidator.fractionOperationKinds(text);
      final fractionDividedByFraction =
          ExerciseHardValidator.isFractionDividedByFraction(text);
      final integerDividedByFraction =
          ExerciseHardValidator.isIntegerDividedByFraction(text);
      final fractionDividedByInteger = RegExp(
              r'(?:\d+\s*/\s*\d+|\\frac\{[^{}]*\}\{[^{}]*\}|\d+分之\d+)\s*(?:÷|\\div)\s*\d+')
          .hasMatch(text);
      if (fractionDividedByFraction) {
        return '分数除以分数（保留÷与两个分数的形态）';
      }
      if (integerDividedByFraction) {
        return '整数除以分数（保留整数÷分数的运算形态，禁止改成普通整数除法、有余数除法、应用题或整数乘除）';
      }
      if (fractionDividedByInteger) {
        return '分数除以整数（保留分数÷整数的运算形态）';
      }
      if (kinds.contains('mul') && kinds.contains('div')) {
        return '分数乘除混合运算（逐项保留×、÷与分数形态）';
      }
      if (kinds.contains('mul')) {
        return '分数乘法（必须保留×与分数形式，禁止改成普通整数乘除）';
      }
      if (kinds.contains('div')) {
        return '分数除法（保留÷运算与分数形式）';
      }
      if (kinds.contains('addSub')) {
        return '分数加减法（保留+/-与分数形式）';
      }
      return '分数形式运算（保留原分数、运算符与数值形态）';
    }
    if (RegExp(r'√|\\sqrt|平方根|根号').hasMatch(text)) {
      return '根式运算（保留根号及其运算关系，禁止去根号）';
    }
    if (RegExp(r'解方程|方程|未知数').hasMatch(text) ||
        (RegExp(r'[a-zA-Z]').hasMatch(text) && text.contains('='))) {
      return '解方程（保留等式结构与未知数）';
    }
    if (RegExp(r'÷|\\div|除以').hasMatch(text)) {
      return '整数除法（保留除法算式与商/余数形态）';
    }
    return '四则计算（保留原运算符、运算顺序与数值形态）';
  }

  static String _subjectName(Object? subject) {
    if (subject == null) return '';
    final dynamic value = subject;
    try {
      final label = value.label;
      if (label is String && label.isNotEmpty) return label;
    } catch (_) {}
    return value.toString();
  }
}

/// 硬约束：答案唯一、选项同构、运算形态一致。只校验可程序验证的硬伤；
/// 语义正确性由 J11-5b 的独立验证调用负责。
class ExerciseHardValidator {
  const ExerciseHardValidator._();

  static final RegExp _fractionPattern = RegExp(
    r'\d+\s*/\s*\d+|\d+\s*÷\s*\d+\s*/\s*\d+|\\frac|分之',
  );

  /// P1：明确输出型/操作型题型不强套四选项，其余（含判断、证明）一律选择题。
  static bool isChoiceExempt(
    ExerciseQuestionType type,
    String sourceQuestion,
  ) {
    if (type == ExerciseQuestionType.openEnded ||
        type == ExerciseQuestionType.chineseDictation ||
        type == ExerciseQuestionType.englishSpelling) {
      return true;
    }
    // T5：只有“真正要求动手作图/绘制”的题豁免；含“画出”的证明/求面积题仍须四选项。
    final hasDrawingVerb = RegExp(
      r'作图|画图|画出|绘制|画一画|在[^。]*?(?:网格|方格|图中|图上)[^。]*?(?:画|作)|尺规',
    ).hasMatch(sourceQuestion);
    final hasProofOrAnswerTask = RegExp(
      r'证明|求证|判断|说明理由|推理|求[^。？?]{0,12}(?:面积|周长|长度|多少|值)|计算出|解方程|选择|填空',
    ).hasMatch(sourceQuestion);
    final hasOperation = RegExp(r'操作题|动手|听力|听写|口述').hasMatch(sourceQuestion);
    return (hasDrawingVerb && !hasProofOrAnswerTask) || hasOperation;
  }

  static final RegExp _fractionToken =
      RegExp(r'\d+\s*/\s*\d+|\\frac\{[^{}]*\}\{[^{}]*\}|\d+\s*分之\s*\d+');

  /// T4：分数÷分数必须先于整数÷分数判断；避免把 `3/4÷2/3` 误锚成 `4÷2/3`。
  static bool isFractionDividedByFraction(String text) {
    return RegExp(
      r'(?:\d+\s*/\s*\d+|\\frac\{[^{}]*\}\{[^{}]*\}|\d+分之\d+)\s*(?:÷|\\div)\s*'
      r'(?:\d+\s*/\s*\d+|\\frac\{[^{}]*\}\{[^{}]*\}|\d+分之\d+)',
    ).hasMatch(text);
  }

  static bool isIntegerDividedByFraction(String text) {
    return RegExp(
      r'(?<![\d/])\d+\s*(?:÷|\\div)\s*'
      r'(?:\d+\s*/\s*\d+|\\frac\{[^{}]*\}\{[^{}]*\}|\d+分之\d+)',
    ).hasMatch(text);
  }

  /// T4：非分数计算只保留算术运算符集合，用于拦截运算符漂移。
  static Set<String> calculationOperatorKinds(String text) {
    final masked = text
        .replaceAll(_fractionToken, 'F')
        .replaceAll(RegExp(r'\\times|×|\*|·'), '×')
        .replaceAll(RegExp(r'\\div|÷'), '÷');
    final kinds = <String>{};
    if (masked.contains('×')) kinds.add('mul');
    if (masked.contains('÷')) kinds.add('div');
    if (RegExp(r'\+|加上').hasMatch(masked)) kinds.add('add');
    if (RegExp(r'-|－|减去').hasMatch(masked)) kinds.add('sub');
    return kinds;
  }

  /// 计算表达式中分数参与的运算符类别（mul/div/addSub）。
  static Set<String> fractionOperationKinds(String text) {
    if (!_fractionPattern.hasMatch(text)) return const <String>{};
    final masked = text
        .replaceAll(RegExp(r'\\frac\{[^{}]*\}\{[^{}]*\}'), 'F')
        .replaceAll(RegExp(r'\d+\s*/\s*\d+'), 'F')
        .replaceAll(RegExp(r'\d+\s*分之\s*\d+'), 'F');
    final kinds = <String>{};
    if (RegExp(r'[×*·]|\\times|乘').hasMatch(masked)) kinds.add('mul');
    if (RegExp(r'÷|\\div|除以').hasMatch(masked)) kinds.add('div');
    if (RegExp(r'[+\-＋－]|加上|减去').hasMatch(masked)) kinds.add('addSub');
    return kinds;
  }

  /// P5：纯计算形态一致性：源题含分数/根号/具体运算时，生成题不得丢失形态。
  static String? calculationFormViolation({
    required String sourceQuestion,
    required String generatedQuestion,
    required ExerciseQuestionType type,
  }) {
    final isCoarseType = type == ExerciseQuestionType.unknown;
    if (!type.isCalculationLike && !isCoarseType) return null;
    final sourceHasFraction = _fractionPattern.hasMatch(sourceQuestion);
    final generatedHasFraction = _fractionPattern.hasMatch(generatedQuestion);
    if (sourceHasFraction) {
      if (!generatedHasFraction) {
        if (isIntegerDividedByFraction(sourceQuestion)) {
          return '运算形态漂移：原题为整数除以分数，生成题丢失分数形态';
        }
        return '运算形态漂移：原题含分数运算，生成题丢失分数形态';
      }
      final sourceKinds = fractionOperationKinds(sourceQuestion);
      final generatedKinds = fractionOperationKinds(generatedQuestion);
      for (final kind in sourceKinds) {
        if (!generatedKinds.contains(kind)) {
          final label = switch (kind) {
            'mul' => '乘法',
            'div' => '除法',
            'addSub' => '加减法',
            _ => kind,
          };
          return '运算形态漂移：原题含分数$label运算，生成题丢失该运算形态';
        }
      }
      if (isIntegerDividedByFraction(sourceQuestion) &&
          !isIntegerDividedByFraction(generatedQuestion)) {
        return '运算形态漂移：原题为整数除以分数，生成题必须保留整数÷分数形态';
      }
      if (isFractionDividedByFraction(sourceQuestion) &&
          !isFractionDividedByFraction(generatedQuestion)) {
        return '运算形态漂移：原题为分数除以分数，生成题必须保留分数÷分数形态';
      }
    }
    if (RegExp(r'√|sqrt').hasMatch(sourceQuestion) &&
        !RegExp(r'√|sqrt').hasMatch(generatedQuestion)) {
      return '运算形态漂移：原题含根号运算，生成题丢失根号形态';
    }
    if (RegExp(r'√|sqrt').hasMatch(sourceQuestion) &&
        RegExp(r'[×÷][^。]*√').hasMatch(sourceQuestion) &&
        !RegExp(r'[×÷][^。]*√').hasMatch(generatedQuestion)) {
      return '运算形态漂移：原题含根号乘除运算，生成题丢失根号运算关系';
    }
    // T4：方程只要求保留等式与未知数形态；移项合并后运算符集合可以变化，
    // 不能把合法的等价变形（如 x²+1=5 → x²=9）误判成运算漂移。
    final sourceIsEquation = RegExp(r'[a-zA-Z]').hasMatch(sourceQuestion) &&
        sourceQuestion.contains('=');
    if (sourceIsEquation) {
      final generatedKeepsEquation = generatedQuestion.contains('=') &&
          RegExp(r'[a-zA-Z]').hasMatch(generatedQuestion);
      if (!generatedKeepsEquation) {
        return '运算形态漂移：原题为方程，生成题丢失等式或未知数形态';
      }
      return null;
    }
    // T4：非分数计算的运算符漂移拦截至 local gate；generic/unknown 也做粗形态检查。
    final sourceOperators = calculationOperatorKinds(sourceQuestion);
    final generatedOperators = calculationOperatorKinds(generatedQuestion);
    if (sourceOperators.isNotEmpty) {
      if (generatedOperators.isEmpty) {
        return '运算形态漂移：原题含计算表达式，生成题丢失计算形态';
      }
      final missing = sourceOperators.difference(generatedOperators);
      if (missing.isNotEmpty) {
        return '运算形态漂移：原题含${_operatorLabels(missing)}运算，生成题丢失该运算形态';
      }
      final added = generatedOperators.difference(sourceOperators);
      if (added.isNotEmpty) {
        return '运算形态漂移：生成题新增了原题没有的${_operatorLabels(added)}运算';
      }
    }
    return null;
  }

  static String _operatorLabels(Set<String> kinds) {
    const labels = <String, String>{
      'add': '加法',
      'sub': '减法',
      'mul': '乘法',
      'div': '除法',
    };
    return kinds.map((kind) => labels[kind] ?? kind).join('、');
  }

  static String? choiceAnswerViolation({
    required List<String>? options,
    required String answer,
  }) {
    final normalizedAnswer = answer.trim();
    if (!RegExp(r'^[A-D]$').hasMatch(normalizedAnswer)) {
      return '答案不是唯一选项字母 A-D';
    }
    if (options == null || options.length != 4) {
      return '选项不是四项';
    }
    final labels = <String>[];
    final contents = <String>[];
    for (final option in options) {
      final match = RegExp(r'^\s*([A-D])[\.．、:：]?\s*(.*)$').firstMatch(option);
      if (match == null) return '选项缺少 A-D 标号';
      labels.add(match.group(1)!);
      final content = match.group(2)!.trim();
      if (content.isEmpty) return '选项内容为空';
      for (final existing in contents) {
        if (existing == content ||
            AnswerEquivalence.matches(
              expected: existing,
              user: content,
            )) {
          return '选项等价/内容重复，答案不唯一：$existing 与 $content';
        }
      }
      contents.add(content);
    }
    if (labels.toSet().length != 4 ||
        !labels.toSet().containsAll(const <String>['A', 'B', 'C', 'D'])) {
      return '选项标号不是 A-D 各一次';
    }
    if (!labels.contains(normalizedAnswer)) {
      return '答案字母不在选项中';
    }
    return null;
  }

  /// P8：纯数值算式必须由本地程序验算，答案错误或结果不唯一时拒绝交付。
  static String? numericAnswerViolation({
    required String question,
    required List<String>? options,
    required String answer,
  }) {
    if (options == null || options.length != 4) return null;
    final computed = AnswerEquivalence.evaluateArithmetic(question);
    if (computed == null) return null;
    String? correctContent;
    final matchingLabels = <String>[];
    for (final option in options) {
      final match = RegExp(r'^\s*([A-D])[\.．、:：]?\s*(.*)$').firstMatch(option);
      if (match == null) continue;
      final label = match.group(1)!;
      final content = match.group(2)!.trim();
      if (label == answer.trim().toUpperCase()) correctContent = content;
      if (AnswerEquivalence.numericEquals(content, computed)) {
        matchingLabels.add(label);
      }
    }
    if (correctContent == null) return '答案字母不在选项中';
    if (!AnswerEquivalence.numericEquals(correctContent, computed)) {
      return '程序验算答案错误：算式结果为 $computed，当前正确选项 $answer 为 $correctContent';
    }
    if (matchingLabels.length != 1) {
      return '程序验算答案不唯一：结果 $computed 对应选项 ${matchingLabels.join('/')}';
    }
    return null;
  }

  /// P1：多空题必须拆成单空题或提供成对选项，禁止多空手输。
  static String? multiBlankChoiceViolation({
    required String question,
    required List<String>? options,
  }) {
    final blanks =
        RegExp(r'_{2,}|＿+|□|（\s*）|\(\s*\)').allMatches(question).length;
    if (blanks < 2) return null;
    if (options == null || options.length != 4) {
      return '多空题必须拆成单空小问或提供配对选项，禁止多空手输';
    }
    for (final option in options) {
      final match = RegExp(r'^\s*([A-D])[\.．、:：]?\s*(.*)$').firstMatch(option);
      final content = match?.group(2)?.trim() ?? option.trim();
      if (AnswerEquivalence.splitTokens(content).length < blanks) {
        return '多空题选项需为成对答案组合，禁止多空手输';
      }
    }
    return null;
  }

  /// P2：plan 缺失或缺少误解来源/变式/难度/答案形态依据时判不合格。
  static String? planViolation({
    required Map<String, dynamic>? plan,
    required int requiredItems,
    int minDistractorSources = 1,
  }) {
    if (plan == null) return '缺少生成计划 plan';
    final rawItems = plan['items'] ?? plan['plans'] ?? plan['questions'];
    if (rawItems is! List || rawItems.isEmpty) {
      return '生成计划缺少 items 列表';
    }
    if (rawItems.length < requiredItems) {
      return '生成计划条目不足：需要 $requiredItems 条，实际 ${rawItems.length} 条';
    }
    for (var index = 0; index < rawItems.length; index++) {
      final item = rawItems[index];
      if (item is! Map) return '生成计划第 ${index + 1} 条不是对象';
      final map = Map<String, dynamic>.from(item);
      final misconceptions = map['distractorMisconceptions'] ??
          map['misconceptions'] ??
          map['distractors'];
      var sourceCount = 0;
      if (misconceptions is List) {
        for (final entry in misconceptions) {
          if (entry is String && entry.trim().isNotEmpty) {
            sourceCount++;
          } else if (entry is Map) {
            final source = (entry['source'] ??
                    entry['misconception'] ??
                    entry['wrongReason'] ??
                    entry['reason'] ??
                    '')
                .toString()
                .trim();
            if (source.isNotEmpty) sourceCount++;
          }
        }
      } else if (misconceptions is String && misconceptions.trim().isNotEmpty) {
        sourceCount = 1;
      }
      if (sourceCount == 0) {
        return '生成计划第 ${index + 1} 条缺少干扰项误解来源';
      }
      if (sourceCount < minDistractorSources) {
        return '生成计划第 ${index + 1} 条干扰项误解来源不足：需要 $minDistractorSources 条，实际 $sourceCount 条';
      }
      final variation =
          (map['variation'] ?? map['variationBasis'] ?? map['变式方式'] ?? '')
              .toString()
              .trim();
      if (variation.isEmpty) {
        return '生成计划第 ${index + 1} 条缺少变式依据';
      }
      final difficulty =
          (map['difficultyBasis'] ?? map['difficulty'] ?? map['难度依据'] ?? '')
              .toString()
              .trim();
      if (difficulty.isEmpty) {
        return '生成计划第 ${index + 1} 条缺少难度依据';
      }
      final answerForm =
          (map['answerForm'] ?? map['answerShape'] ?? map['答案形态'] ?? '')
              .toString()
              .trim();
      if (answerForm.isEmpty) {
        return '生成计划第 ${index + 1} 条缺少答案形态依据';
      }
    }
    return null;
  }
}

/// 旧练习未保存等级时的统计口径。
class ExerciseGenerationLevelStats {
  const ExerciseGenerationLevelStats({
    required this.strict,
    required this.degraded,
    required this.originalRetry,
    required this.legacyUnclassified,
  });

  factory ExerciseGenerationLevelStats.fromLevels(
    Iterable<ExerciseGenerationLevel?> levels,
  ) {
    var strict = 0;
    var degraded = 0;
    var originalRetry = 0;
    var legacy = 0;
    for (final level in levels) {
      if (level == null) {
        legacy++;
      } else if (level == ExerciseGenerationLevel.strict) {
        strict++;
      } else if (level == ExerciseGenerationLevel.degraded) {
        degraded++;
      } else {
        originalRetry++;
      }
    }
    return ExerciseGenerationLevelStats(
      strict: strict,
      degraded: degraded,
      originalRetry: originalRetry,
      legacyUnclassified: legacy,
    );
  }

  final int strict;
  final int degraded;
  final int originalRetry;
  final int legacyUnclassified;

  int get total => strict + degraded + originalRetry + legacyUnclassified;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'strict': strict,
        'degraded': degraded,
        'originalRetry': originalRetry,
        'legacyUnclassified': legacyUnclassified,
      };
}
