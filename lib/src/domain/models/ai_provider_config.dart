class AiProviderConfig {
  const AiProviderConfig({
    required this.id,
    required this.displayName,
    required this.baseUrl,
    required this.model,
    required this.apiKey,
    this.thinkingEnabled,
    this.reasoningEffort,
  });

  final String id;
  final String displayName;
  final String baseUrl;
  final String model;
  final String apiKey;

  /// DeepSeek 思考模式：null 表示跟随服务商默认（DeepSeek 默认开启）。
  final bool? thinkingEnabled;

  /// DeepSeek 推理强度：low / high / max。
  final String? reasoningEffort;

  /// 是否为 DeepSeek 官方服务。
  bool get isDeepSeek =>
      id.toLowerCase() == 'deepseek' || baseUrl.toLowerCase().contains('deepseek');

  /// Keeps previously saved VBcode configurations on the canonical API host.
  /// The non-www host worked for some calls, but has not been consistently
  /// routed to the same model gateway.
  String get effectiveBaseUrl {
    final normalized = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    if (normalized.toLowerCase() == 'https://vbcode.io/v1') {
      return 'https://www.vbcode.io/v1';
    }
    return normalized;
  }

  AiProviderConfig copyWith({
    String? id,
    String? displayName,
    String? baseUrl,
    String? model,
    String? apiKey,
    bool? thinkingEnabled,
    String? reasoningEffort,
    bool clearThinking = false,
  }) {
    return AiProviderConfig(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      baseUrl: baseUrl ?? this.baseUrl,
      model: model ?? this.model,
      apiKey: apiKey ?? this.apiKey,
      thinkingEnabled:
          clearThinking ? null : (thinkingEnabled ?? this.thinkingEnabled),
      reasoningEffort:
          clearThinking ? null : (reasoningEffort ?? this.reasoningEffort),
    );
  }
}
