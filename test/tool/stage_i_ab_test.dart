import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_analysis_service.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/analysis_result.dart';
import 'package:smart_wrong_notebook/src/domain/models/question_record.dart';
import 'package:smart_wrong_notebook/src/domain/models/subject.dart';

const _defaultKeyPath = r'D:\ videog coding\key\key.txt';
const _baseUrl = 'https://api.deepseek.com/v1';
const _model = 'deepseek-flash';
const _cropDir = r'R:\.toolchain\i3\crops';
const _cachePath = r'R:\.toolchain\i3\analysis_cache.json';
const _resultPath = r'R:\.toolchain\i3\ab_results.jsonl';

const _crops = <(String, String)>[
  ('q01_watermelon', 'q01_watermelon.jpg'),
  ('q02_promotion', 'q02_promotion.jpg'),
  ('q03_choice_order', 'q03_choice_order.jpg'),
  ('q04_choice_multiplication', 'q04_choice_multiplication.jpg'),
  ('q05_choice_segment', 'q05_choice_segment.jpg'),
  ('q06_choice_vertical', 'q06_choice_vertical.jpg'),
  ('q07_fill_269', 'q07_fill_269.jpg'),
  ('q08_fill_222', 'q08_fill_222.jpg'),
  ('q09_fill_rectangles', 'q09_fill_rectangles.jpg'),
  ('q10_fill_chocolate', 'q10_fill_chocolate.jpg'),
];

void main() {
  test('stage I A/B prompt validation', () async {
    final keyPath = Platform.environment['I3_KEY_FILE'] ?? _defaultKeyPath;
    final apiKey = _readKey(keyPath);
    final config = AiProviderConfig(
      id: 'deepseek',
      displayName: 'DeepSeek',
      baseUrl: _baseUrl,
      model: _model,
      apiKey: apiKey,
      thinkingEnabled: true,
      reasoningEffort: 'high',
    );
    final settings = _InMemorySettings(config);
    final service = AiAnalysisService(settingsRepository: settings);
    final cacheFile = File(_cachePath);
    final cache = cacheFile.existsSync()
        ? Map<String, dynamic>.from(
            jsonDecode(await cacheFile.readAsString()) as Map,
          )
        : <String, dynamic>{};
    final resultFile = File(_resultPath);
    if (resultFile.existsSync()) {
      await resultFile.delete();
    }
    final limit = int.tryParse(Platform.environment['I3_LIMIT'] ?? '') ?? 10;
    final results = <Map<String, dynamic>>[];
    for (final (index, (id, fileName)) in _crops.take(limit).indexed) {
      final path = '$_cropDir\\$fileName';
      final stopwatch = Stopwatch()..start();
      Map<String, dynamic>? cached =
          cache[id] == null ? null : Map<String, dynamic>.from(cache[id] as Map);
      String text;
      AnalysisResult analysis;
      if (cached == null) {
        final extraction = await service.extractQuestionStructure(
          subjectName: 'math',
          imagePath: path,
          textHint: '请识别图片中的这一道完整数学题，不要解答，不要输出其他题目。',
        );
        text = _pickQuestionText(extraction);
        analysis = await service.analyzeExtractedQuestion(
          correctedText: text,
          subjectName: 'math',
          imagePath: path,
        );
        cached = <String, dynamic>{
          'text': text,
          'analysis': analysis.toJson(),
          'extraction': extraction.toJson(),
        };
        cache[id] = cached;
        await cacheFile.writeAsString(
          const JsonEncoder.withIndent('  ').convert(cache),
        );
      } else {
        text = cached['text'] as String? ?? '';
        analysis = AnalysisResult.fromJson(
          Map<String, dynamic>.from(cached['analysis'] as Map),
        );
      }
      final question = QuestionRecord.draft(
        id: id,
        imagePath: path,
        subject: Subject.math,
        recognizedText: text,
      ).copyWith(
        analysisResult: analysis,
        grade: 3,
        semester: '上册',
      );
      final oldSystem =
          '$_oldExerciseGenerationSystemPrompt${await service.buildStudentProfilePromptSuffix()}';
      final newSystem =
          await service.buildExerciseGenerationSystemPromptForTest(question);
      final oldUser = _oldUserPrompt(question);
      final newUser = service.buildExerciseGenerationPromptForTest(question);
      final base = <String, dynamic>{
        'id': id,
        'sourceText': text,
        'analysisKnowledgePoints': analysis.knowledgePoints,
      };
      final a = await _runVariant(
        service: service,
        config: config,
        apiKey: apiKey,
        analysis: analysis,
        sourceText: text,
        systemPrompt: oldSystem,
        userPrompt: oldUser,
        numericDedup: false,
        limitSourceStructure: false,
      );
      final b = await _runVariant(
        service: service,
        config: config,
        apiKey: apiKey,
        analysis: analysis,
        sourceText: text,
        systemPrompt: newSystem,
        userPrompt: newUser,
        numericDedup: true,
        limitSourceStructure: true,
      );
      final row = <String, dynamic>{
        ...base,
        'elapsedMs': stopwatch.elapsedMilliseconds,
        'promptChars': {'aSystem': oldSystem.length, 'aUser': oldUser.length, 'bSystem': newSystem.length, 'bUser': newUser.length},
        'A': a,
        'B': b,
      };
      results.add(row);
      await resultFile.writeAsString(
        '${jsonEncode(row)}\n',
        mode: FileMode.append,
      );
      stdout.writeln(
        '[${index + 1}/$limit] $id: A=${a['passed'] ? 'PASS' : 'FAIL'}(${a['failureType']},raw=${a['rawCount']},accepted=${a['acceptedCount']}) '
        'B=${b['passed'] ? 'PASS' : 'FAIL'}(${b['failureType']},raw=${b['rawCount']},accepted=${b['acceptedCount']}) '
        '${stopwatch.elapsedMilliseconds}ms',
      );
    }
    final summary = _summarize(results);
    stdout.writeln('');
    stdout.writeln('=== SUMMARY ===');
    stdout.writeln(jsonEncode(summary));
    await File(r'R:\.toolchain\i3\ab_summary.json').writeAsString(
      const JsonEncoder.withIndent('  ').convert(summary),
    );
    expect(results, isNotEmpty);
  },
      skip: Platform.environment['I3_RUN_AB'] == '1'
          ? null
          : 'set I3_RUN_AB=1 to run the real-API stage I A/B validation',
      timeout: const Timeout(Duration(minutes: 60)));
}

String _readKey(String path) {
  final file = File(path);
  if (!file.existsSync()) {
    fail('API key file not found: $path');
  }
  final key = file.readAsStringSync().trim();
  if (key.isEmpty) {
    fail('API key file is empty: $path');
  }
  return key;
}

String _pickQuestionText(AiQuestionExtractionResult extraction) {
  final candidates = extraction.splitResult?.candidates ?? const [];
  for (final candidate in candidates) {
    if (candidate.text.trim().isNotEmpty) return candidate.text.trim();
  }
  if (extraction.extractedQuestionText.trim().isNotEmpty) {
    return extraction.extractedQuestionText.trim();
  }
  return extraction.normalizedQuestionText.trim();
}

Future<Map<String, dynamic>> _runVariant({
  required AiAnalysisService service,
  required AiProviderConfig config,
  required String apiKey,
  required AnalysisResult analysis,
  required String sourceText,
  required String systemPrompt,
  required String userPrompt,
  required bool numericDedup,
  required bool limitSourceStructure,
}) async {
  final attempts = <Map<String, dynamic>>[];
  const tiers = <(String, int)>[('low', 8192), ('high', 12000)];
  Map<String, dynamic>? last;
  for (final (effort, maxTokens) in tiers) {
    final attempt = await _attempt(
      service: service,
      config: config,
      apiKey: apiKey,
      analysis: analysis,
      sourceText: sourceText,
      systemPrompt: systemPrompt,
      userPrompt: userPrompt,
      effort: effort,
      maxTokens: maxTokens,
      numericDedup: numericDedup,
      limitSourceStructure: limitSourceStructure,
    );
    attempts.add(attempt);
    last = attempt;
    if (attempt['passed'] == true) break;
    if (attempt['retryable'] != true) break;
  }
  final finalAttempt = last!;
  final raw = (finalAttempt['rawExercises'] as List?) ?? const [];
  final metrics = _pseudoVariantMetrics(
    sourceText: sourceText,
    rawExercises: raw,
  );
  return <String, dynamic>{
    'passed': finalAttempt['passed'],
    'failureType': finalAttempt['failureType'],
    'error': finalAttempt['error'],
    'rawCount': raw.length,
    'acceptedCount': finalAttempt['acceptedCount'],
    'sameAsSourceCount': metrics.sameAsSource,
    'duplicateGeneratedCount': metrics.duplicateGenerated,
    'pseudoVariantRatio': metrics.ratio,
    'finalEffort': finalAttempt['effort'],
    'finalMaxTokens': finalAttempt['maxTokens'],
    'attempts': attempts,
  };
}

Future<Map<String, dynamic>> _attempt({
  required AiAnalysisService service,
  required AiProviderConfig config,
  required String apiKey,
  required AnalysisResult analysis,
  required String sourceText,
  required String systemPrompt,
  required String userPrompt,
  required String effort,
  required int maxTokens,
  required bool numericDedup,
  required bool limitSourceStructure,
}) async {
  final stopwatch = Stopwatch()..start();
  Map<String, dynamic> base(String type, String error, {bool retryable = false}) =>
      <String, dynamic>{
        'effort': effort,
        'maxTokens': maxTokens,
        'durationMs': stopwatch.elapsedMilliseconds,
        'passed': false,
        'failureType': type,
        'error': error,
        'retryable': retryable,
        'acceptedCount': 0,
        'rawExercises': const <Map<String, dynamic>>[],
      };
  try {
    final payload = service.debugApplyProviderOptions(
      <String, dynamic>{
        'model': config.model,
        'messages': <Map<String, dynamic>>[
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userPrompt},
        ],
        'temperature': 0.45,
        'max_tokens': maxTokens,
        'stream': false,
      },
      config,
      allowThinking: true,
      forceThinking: true,
      reasoningEffortOverride: effort,
    );
    final dio = Dio(
      BaseOptions(
        connectTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 4),
      ),
    );
    final response = await dio.post<dynamic>(
      '${config.apiBaseUrl}/chat/completions',
      data: payload,
      options: Options(
        headers: <String, String>{
          'Authorization': 'Bearer $apiKey',
          'Content-Type': 'application/json',
        },
      ),
    );
    final data = response.data is Map
        ? Map<String, dynamic>.from(response.data as Map)
        : <String, dynamic>{};
    final choices = data['choices'] as List? ?? const [];
    if (choices.isEmpty) {
      return base('api', 'no choices in response', retryable: true);
    }
    final choice = Map<String, dynamic>.from(choices.first as Map);
    final message = Map<String, dynamic>.from(choice['message'] as Map? ?? {});
    final content = (message['content'] ?? '').toString();
    final finishReason = (choice['finish_reason'] ?? '').toString();
    final usage = data['usage'];
    final result = base('', '');
    result['usage'] = usage;
    result['contentLength'] = content.length;
    result['finishReason'] = finishReason;
    if (content.trim().isEmpty) {
      result['failureType'] = 'empty';
      result['error'] = 'empty content (finish_reason=$finishReason)';
      result['retryable'] = true;
      return result;
    }
    if (finishReason == 'length') {
      result['failureType'] = 'truncated';
      result['error'] = 'truncated (finish_reason=length)';
      result['retryable'] = true;
      result['rawContentSnippet'] = content.substring(
        0,
        content.length > 1000 ? 1000 : content.length,
      );
      return result;
    }
    Map<String, dynamic> json;
    try {
      json = _extractJsonObject(content);
    } catch (error) {
      result['failureType'] = 'json';
      result['error'] = 'json parse failed: $error';
      result['retryable'] = true;
      result['rawContentSnippet'] = content.substring(
        0,
        content.length > 1000 ? 1000 : content.length,
      );
      return result;
    }
    final rawList = json['generatedExercises'];
    if (rawList is! List) {
      result['failureType'] = 'json';
      result['error'] = 'generatedExercises missing or not a list';
      result['retryable'] = true;
      result['rawContentSnippet'] = content.substring(
        0,
        content.length > 1000 ? 1000 : content.length,
      );
      return result;
    }
    final raw = rawList
        .whereType<Map>()
        .map((item) => <String, dynamic>{
              'difficulty': item['difficulty'] ?? '',
              'question': item['question'] ?? '',
              'options': item['options'] ?? const <dynamic>[],
              'answer': item['answer'] ?? '',
              'explanation': item['explanation'] ?? '',
            })
        .toList();
    result['rawExercises'] = raw;
    if (raw.isEmpty) {
      result['failureType'] = 'empty';
      result['error'] = 'generatedExercises empty';
      result['retryable'] = true;
      return result;
    }
    try {
      final accepted = service.parseGeneratedExercisesForTest(
        content,
        questionId: 'i3',
        analysis: analysis,
        sourceQuestionText: sourceText,
        strict: true,
        numericSimilarity: numericDedup,
        limitSameSourceStructure: limitSourceStructure,
      );
      if (accepted.isEmpty) {
        result['failureType'] = 'quality';
        result['error'] = 'accepted list empty';
        result['retryable'] = true;
        return result;
      }
      result['passed'] = true;
      result['acceptedCount'] = accepted.length;
      return result;
    } catch (error) {
      final message = '$error';
      result['failureType'] = message.contains('为空')
          ? 'empty'
          : message.contains('全部未通过')
              ? 'quality'
              : 'parse';
      result['error'] = message;
      result['retryable'] = true;
      return result;
    }
  } on DioException catch (error) {
    final status = error.response?.statusCode;
    final retryable = status == 429;
    return base(
      'api',
      'HTTP $status ${error.type}: ${error.message}',
      retryable: retryable,
    );
  } catch (error) {
    return base('api', 'unexpected: $error', retryable: false);
  }
}

Map<String, dynamic> _extractJsonObject(String content) {
  var text = content.trim();
  if (text.startsWith('```')) {
    text = text.replaceFirst(RegExp(r'^```[a-zA-Z]*\s*'), '');
    text = text.replaceFirst(RegExp(r'\s*```$'), '');
  }
  final start = text.indexOf('{');
  final end = text.lastIndexOf('}');
  if (start < 0 || end <= start) {
    throw FormatException('no JSON object found');
  }
  return Map<String, dynamic>.from(
    jsonDecode(text.substring(start, end + 1)) as Map,
  );
}

({int sameAsSource, int duplicateGenerated, double ratio})
    _pseudoVariantMetrics({
  required String sourceText,
  required List rawExercises,
}) {
  final sourceKey = _numberKey(sourceText);
  final seen = <String>{};
  var sameAsSource = 0;
  var duplicateGenerated = 0;
  var total = 0;
  for (final raw in rawExercises) {
    if (raw is! Map) continue;
    final question = (raw['question'] ?? '').toString();
    if (question.trim().isEmpty) continue;
    total++;
    final key = _numberKey(question);
    if (sourceKey.isNotEmpty && key == sourceKey) sameAsSource++;
    if (!seen.add(key)) duplicateGenerated++;
  }
  return (
    sameAsSource: sameAsSource,
    duplicateGenerated: duplicateGenerated,
    ratio: total == 0 ? 0 : (sameAsSource + duplicateGenerated) / total,
  );
}

String _numberKey(String question) {
  final cleaned = question
      .toLowerCase()
      .replaceAll(r'\(', '')
      .replaceAll(r'\)', '')
      .replaceAll(r'\[', '')
      .replaceAll(r'\]', '')
      .replaceAll(r'\mathrm', '')
      .replaceAll(RegExp(r'[\s`$\\{}（）【】\[\]，。,.；;：:！!？?、]+'), '')
      .trim();
  return cleaned.replaceAll(RegExp(r'\d+(?:\.\d+)?'), '#');
}

Map<String, dynamic> _summarize(List<Map<String, dynamic>> rows) {
  Map<String, dynamic> summarizeVariant(String variant) {
    var passed = 0;
    var sameAsSource = 0;
    var duplicateGenerated = 0;
    var rawTotal = 0;
    final failureTypes = <String, int>{};
    for (final row in rows) {
      final v = row[variant] as Map<String, dynamic>;
      if (v['passed'] == true) passed++;
      final failures = (v['failureType'] ?? '').toString();
      if (failures.isNotEmpty) {
        failureTypes[failures] = (failureTypes[failures] ?? 0) + 1;
      }
      sameAsSource += (v['sameAsSourceCount'] as int?) ?? 0;
      duplicateGenerated += (v['duplicateGeneratedCount'] as int?) ?? 0;
      rawTotal += (v['rawCount'] as int?) ?? 0;
      final attempts = (v['attempts'] as List?) ?? const [];
      for (final attempt in attempts) {
        final t = (attempt as Map)['failureType']?.toString() ?? '';
        if (t.isNotEmpty) {
          failureTypes['attempt:$t'] = (failureTypes['attempt:$t'] ?? 0) + 1;
        }
      }
    }
    return <String, dynamic>{
      'passed': passed,
      'total': rows.length,
      'passRate': rows.isEmpty ? 0 : passed / rows.length,
      'failureTypes': failureTypes,
      'sameAsSourceCount': sameAsSource,
      'duplicateGeneratedCount': duplicateGenerated,
      'pseudoVariantRatio': rawTotal == 0
          ? 0
          : (sameAsSource + duplicateGenerated) / rawTotal,
    };
  }

  return <String, dynamic>{
    'total': rows.length,
    'A': summarizeVariant('A'),
    'B': summarizeVariant('B'),
  };
}

class _InMemorySettings implements SettingsRepository {
  _InMemorySettings(this.config);

  final AiProviderConfig config;
  final Map<String, String> _values = <String, String>{};

  @override
  Future<AiProviderConfig?> getAiProviderConfig() async => config;

  @override
  Future<void> saveAiProviderConfig(AiProviderConfig config) async {}

  @override
  Future<String?> getString(String key) async => _values[key];

  @override
  Future<void> setString(String key, String value) async {
    _values[key] = value;
  }
}

String _oldUserPrompt(QuestionRecord question) {
  final analysis = question.analysisResult;
  final questionText = question.normalizedQuestionText.trim().isNotEmpty
      ? question.normalizedQuestionText.trim()
      : question.extractedQuestionText.trim();
  final buffer = StringBuffer();
  buffer.writeln('请为下面这道已保存错题生成举一反三练习。');
  buffer.writeln('本任务只生成练习题，不重新识别图片，不重新解析原题。');
  buffer.writeln();
  buffer.writeln('科目：${question.subject.name}');
  buffer.writeln();
  buffer.writeln('原题题干：');
  buffer.writeln(questionText);
  if (analysis != null) {
    buffer.writeln();
    buffer.writeln('本题答案：');
    buffer.writeln(analysis.finalAnswer);
    if (analysis.finalAnswerDerivation.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('答案来源：');
      buffer.writeln(analysis.finalAnswerDerivation);
    }
    if (analysis.steps.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('解题步骤：');
      for (final step in analysis.steps) {
        buffer.writeln('- $step');
      }
    }
    if (analysis.aiTags.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('标签：${analysis.aiTags.join('、')}');
    }
    if (analysis.knowledgePoints.isNotEmpty) {
      buffer.writeln();
      buffer.writeln('知识点：');
      for (final point in analysis.knowledgePoints) {
        buffer.writeln('- $point');
      }
    }
    if (analysis.mistakeReason.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('错因：${analysis.mistakeReason}');
    }
    if (analysis.studyAdvice.trim().isNotEmpty) {
      buffer.writeln();
      buffer.writeln('学习建议：${analysis.studyAdvice}');
    }
  }
  if (question.savedExercises.isNotEmpty) {
    buffer.writeln();
    buffer.writeln('已有练习题：');
    for (final exercise in question.savedExercises) {
      buffer.writeln('- ${exercise.question}');
    }
    buffer.writeln('请避开以上已有练习题，不要生成与已有练习题重复或高度相似的题。');
  }
  buffer.writeln();
  buffer.writeln('生成要求：');
  buffer.writeln(
      '1. generatedExercises 最多 3 道，优先覆盖简单、同级、提高；如果无法保证质量，可以少于 3 道。');
  buffer.writeln('2. 三道题都要围绕原题同一核心知识点，只改变数字、条件或表达方式，不要漂移到无关题型。');
  buffer.writeln(
      '3. 每题必须包含 question、options、answer、explanation；options 使用 A-D 四项。');
  buffer.writeln('4. 不要为了凑数量生成占位题、通用代数题或与原题无关的题；无法生成可靠练习时返回空数组。');
  buffer.writeln('5. 只返回 JSON，不要返回本题解析、OCR、标签、知识点或其他顶层字段。');
  return buffer.toString();
}

const _oldExerciseGenerationSystemPrompt = r'''你是一个专业的错题练习生成助手。

你的任务是：
1. 只基于用户提供的已保存错题、答案、步骤、知识点和错因，生成举一反三练习
2. 不重新 OCR，不重新解析原图，不改写原题答案
3. 练习必须贴近原题核心知识点，不能漂移到无关题型
4. 最多生成 3 道题，优先覆盖简单、同级、提高；如果无法保证质量，可以少于 3 道
5. 每道题尽量提供 A-D 四个选项、正确答案和简短解析

重要规则：
- 返回纯 JSON，不要包含 markdown 代码块
- 顶层只返回 generatedExercises 字段
- generatedExercises 可以是 0 到 3 道；宁可少生成，也不要生成无关、错误或占位练习
- 每道题字段包含 difficulty、question、options、answer、explanation
- answer 使用选项字母，例如 "A"；没有选择题条件时也要尽量改写成选择题
- 如果内容包含 LaTeX，必须先生成合法 JSON：所有 LaTeX 反斜杠都写成 JSON 转义形式，例如 \\frac、\\times、\\(x\\)、\\[x\\]
- 方程组或多行公式必须使用 KaTeX 兼容的 aligned 或 cases 环境，例如 \\begin{cases} x+y=5 \\\\ x-y=1 \\end{cases}，不要使用 \\newline

返回格式：
{
  "generatedExercises": [
    {
      "difficulty": "简单",
      "question": "题目",
      "options": ["A. ...", "B. ...", "C. ...", "D. ..."],
      "answer": "A",
      "explanation": "解析"
    }
  ]
}''';
