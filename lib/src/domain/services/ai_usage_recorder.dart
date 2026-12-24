import 'dart:convert';

import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';

/// 用量落库接口；记录失败不得影响业务。
abstract class AiUsageRecorder {
  Future<void> record(AiUsageRecord record);
}

class NoopAiUsageRecorder implements AiUsageRecorder {
  const NoopAiUsageRecorder();

  @override
  Future<void> record(AiUsageRecord record) async {}
}

/// 兼容 OpenAI / DeepSeek / Kimi / Gemini 响应中的 usage 字段。
///
/// 只解析响应里真实出现的字段；缺失字段保持 null，不把未知当成 0。
class AiUsageParser {
  const AiUsageParser._();

  static AiUsageTokens? extract(dynamic data) {
    if (data == null) return null;
    if (data is Map) return _fromMap(data);
    if (data is String) {
      final trimmed = data.trim();
      if (trimmed.isEmpty) return null;
      if (trimmed.startsWith('data:') || trimmed.contains('\ndata:')) {
        return _fromSse(trimmed);
      }
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) return _fromMap(decoded);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  static AiUsageTokens? _fromMap(Map data) {
    final usage = data['usage'] ??
        data['usageMetadata'] ??
        data['usage_metadata'] ??
        data['token_usage'];
    if (usage is! Map) return null;
    final input = _intFrom(usage, const <String>[
      'prompt_tokens',
      'input_tokens',
      'promptTokens',
      'inputTokens',
      'promptTokenCount',
    ]);
    final output = _intFrom(usage, const <String>[
      'completion_tokens',
      'max_completion_tokens',
      'output_tokens',
      'completionTokens',
      'outputTokens',
      'candidatesTokenCount',
    ]);
    final total = _intFrom(usage, const <String>[
      'total_tokens',
      'totalTokens',
      'totalTokenCount',
    ]);
    if (input == null && output == null && total == null) return null;
    return AiUsageTokens(
      inputTokens: input,
      outputTokens: output,
      totalTokens: total,
    );
  }

  static AiUsageTokens? _fromSse(String body) {
    AiUsageTokens? latest;
    for (final line in const LineSplitter().convert(body)) {
      final trimmed = line.trim();
      if (!trimmed.startsWith('data:')) continue;
      final payload = trimmed.substring(5).trim();
      if (payload.isEmpty || payload == '[DONE]') continue;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          final tokens = _fromMap(decoded);
          if (tokens != null) latest = tokens;
        }
      } catch (_) {
        continue;
      }
    }
    return latest;
  }

  static int? _intFrom(Map source, List<String> keys) {
    for (final key in keys) {
      final value = source[key];
      if (value is int && value >= 0) return value;
      if (value is num && value >= 0) return value.toInt();
    }
    return null;
  }
}
