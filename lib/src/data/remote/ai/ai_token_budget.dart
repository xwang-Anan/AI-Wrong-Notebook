import 'dart:convert';

import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';

/// 业务调用场景，用于决定 max_tokens 的下限。
enum AiBudgetTask { vision, analysis, generation, classification, other }

/// W1：Kimi reasoning_effort 分环节档位表（2026-12-25 实测）。
/// 识图/分类=none，分析/判题/追问/验证/修复/复核=low，出题=high。
/// 新增 AiBudgetTask/AiUsageTask 必须在此登记，未登记编译期报错（switch 穷举）。
String kimiReasoningEffortFor(AiBudgetTask task, {AiUsageTask? usageTask}) {
  if (usageTask != null) {
    return switch (usageTask) {
      AiUsageTask.vision => 'none',
      AiUsageTask.classification => 'none',
      AiUsageTask.generation => 'high',
      AiUsageTask.analysis => 'low',
      AiUsageTask.judge => 'low',
      AiUsageTask.followUp => 'low',
      AiUsageTask.other => 'low',
    };
  }
  return switch (task) {
    AiBudgetTask.vision => 'none',
    AiBudgetTask.classification => 'none',
    AiBudgetTask.generation => 'high',
    AiBudgetTask.analysis => 'low',
    AiBudgetTask.other => 'low',
  };
}

extension AiBudgetTaskUsage on AiBudgetTask {
  AiUsageTask get usageTask => switch (this) {
        AiBudgetTask.vision => AiUsageTask.vision,
        AiBudgetTask.analysis => AiUsageTask.analysis,
        AiBudgetTask.generation => AiUsageTask.generation,
        AiBudgetTask.classification => AiUsageTask.classification,
        AiBudgetTask.other => AiUsageTask.other,
      };
}

enum AiTruncationKind { length, reasoningOnly }

/// V1 输出预算下限与截断判定。
///
/// 规则：
/// * Kimi Code (isKimiCoding) 所有业务请求至少 8192；保存/连接测试探测 8 除外。
/// * DeepSeek 关闭思考时：识图 4096、分析 8192、出题 8192、其余 4096。
/// * 任何服务商/任务，只要思考模式开启，至少 8192。
/// * 截断（finish_reason=length 或只返回思考过程）时自动双倍预算重试一次，
///   max_tokens 上限 32768。不得通过删除 temperature/thinking 来绕过截断。
class AiTokenBudget {
  AiTokenBudget._();

  static const int probeMaxTokens = 8;
  static const int kimiMinMaxTokens = 8192;
  static const int deepSeekVisionMinMaxTokens = 4096;
  static const int deepSeekAnalysisMinMaxTokens = 8192;
  static const int deepSeekGenerationMinMaxTokens = 8192;
  static const int deepSeekDefaultMinMaxTokens = 4096;
  static const int thinkingMinMaxTokens = 8192;
  static const int maxAutoRetryMaxTokens = 32768;

  static const String truncatedMessage = 'AI 输出达到最大长度被截断，未返回完整结果';
  static const String truncatedIncompleteMessage = 'AI 输出达到最大长度被截断，结果不完整';
  static const String reasoningOnlyMessage =
      '模型只返回了思考过程，未返回最终答案（max_tokens 可能不足）';

  static int floorFor(
    AiProviderConfig config,
    AiBudgetTask task, {
    bool thinking = false,
  }) {
    final int floor;
    if (config.isKimiCoding) {
      floor = kimiMinMaxTokens;
    } else if (config.isDeepSeek) {
      floor = switch (task) {
        AiBudgetTask.vision => deepSeekVisionMinMaxTokens,
        AiBudgetTask.analysis => deepSeekAnalysisMinMaxTokens,
        AiBudgetTask.generation => deepSeekGenerationMinMaxTokens,
        AiBudgetTask.classification => deepSeekDefaultMinMaxTokens,
        AiBudgetTask.other => deepSeekDefaultMinMaxTokens,
      };
    } else {
      // W6：Gemini 等其他服务商业务下限 4096，分析/出题 8192。
      floor = switch (task) {
        AiBudgetTask.analysis => 8192,
        AiBudgetTask.generation => 8192,
        _ => 4096,
      };
    }
    if (thinking && floor < thinkingMinMaxTokens) return thinkingMinMaxTokens;
    return floor;
  }

  static int resolve(
    AiProviderConfig config, {
    required int requested,
    required AiBudgetTask task,
    bool thinking = false,
    bool preserveProbeBudget = false,
  }) {
    if (preserveProbeBudget || requested <= probeMaxTokens) return requested;
    final floor = floorFor(config, task, thinking: thinking);
    if (requested < floor) return floor;
    return requested;
  }

  static int doubleForRetry(int current) {
    if (current <= probeMaxTokens) return current;
    if (current >= maxAutoRetryMaxTokens) return current;
    final doubled = current * 2;
    return doubled > maxAutoRetryMaxTokens ? maxAutoRetryMaxTokens : doubled;
  }

  static bool isTruncationFailure(String message) =>
      message.contains('截断') || message.contains('只返回了思考过程');

  /// 从 OpenAI chat/completions 的响应（Map / JSON 字符串 / SSE 字符串）判断
  /// 是否存在截断信号。只返回思考过程而无正文也视为输出不完整。
  static AiTruncationKind? detect(dynamic data) {
    if (data == null) return null;
    if (data is Map) return _detectMap(data);
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('{')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is Map) return _detectMap(decoded);
        } catch (_) {
          return null;
        }
        return null;
      }
      if (trimmed.startsWith('data:')) return _detectSse(trimmed);
      return null;
    }
    return null;
  }

  static AiTruncationKind? _detectMap(Map data) {
    final choices = data['choices'];
    if (choices is! List || choices.isEmpty || choices.first is! Map) {
      return null;
    }
    final choice = choices.first as Map;
    if (choice['finish_reason'] == 'length') return AiTruncationKind.length;
    final text = _contentText(choice);
    final reasoning = _reasoningText(choice);
    if (text.trim().isEmpty && reasoning.trim().isNotEmpty) {
      return AiTruncationKind.reasoningOnly;
    }
    return null;
  }

  static AiTruncationKind? _detectSse(String body) {
    var hasContent = false;
    var hasReasoning = false;
    var length = false;
    for (final line in const LineSplitter().convert(body)) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final part = trimmed.substring(5).trim();
      if (part.isEmpty || part == '[DONE]') continue;
      try {
        final decoded = jsonDecode(part);
        if (decoded is! Map) continue;
        final choices = decoded['choices'];
        if (choices is! List || choices.isEmpty || choices.first is! Map) {
          continue;
        }
        final choice = choices.first as Map;
        if (choice['finish_reason'] == 'length') length = true;
        if (_contentText(choice).isNotEmpty) hasContent = true;
        if (_reasoningText(choice).isNotEmpty) hasReasoning = true;
      } catch (_) {
        continue;
      }
    }
    if (length) return AiTruncationKind.length;
    if (!hasContent && hasReasoning) return AiTruncationKind.reasoningOnly;
    return null;
  }

  static String _contentText(Map choice) {
    final buffer = StringBuffer();
    final delta = choice['delta'];
    final message = choice['message'];
    for (final source in [delta, message]) {
      if (source is! Map) continue;
      final content = source['content'];
      if (content is String) {
        buffer.write(content);
      } else if (content is List) {
        for (final part in content) {
          if (part is Map && part['text'] is String) {
            buffer.write(part['text'] as String);
          }
        }
      }
    }
    final text = choice['text'];
    if (text is String) buffer.write(text);
    return buffer.toString();
  }

  static String _reasoningText(Map choice) {
    final buffer = StringBuffer();
    for (final source in [choice['delta'], choice['message']]) {
      if (source is! Map) continue;
      for (final key in const ['reasoning_content', 'reasoning']) {
        final value = source[key];
        if (value is String) buffer.write(value);
      }
    }
    return buffer.toString();
  }
}
