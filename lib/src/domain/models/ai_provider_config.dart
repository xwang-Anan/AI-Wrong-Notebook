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

  /// DeepSeek 思考模式：null/false 表示关闭；开启后按调用场景决定是否允许。
  final bool? thinkingEnabled;

  /// DeepSeek 推理强度：low / high / max。
  final String? reasoningEffort;

  /// V8：已下线的内置服务商预设 id。存量配置读取时迁移为自定义服务，
  /// 保留已保存的地址、API Key 与模型。
  static const Set<String> removedPresetIds = <String>{'vbcode', 'dohoya'};

  static const String legacyPresetMigrationSettingKey =
      'ai_provider_legacy_preset_migrated';

  bool get isRemovedPreset => removedPresetIds.contains(id.toLowerCase());

  /// 将旧预设配置转为自定义服务，保留地址/Key/模型等全部数据。
  AiProviderConfig migrateRemovedPresetToCustom() {
    if (!isRemovedPreset) return this;
    return copyWith(id: 'custom', displayName: '自定义服务');
  }

  /// 是否为 DeepSeek 官方服务。
  bool get isDeepSeek {
    final host = Uri.tryParse(apiBaseUrl)?.host.toLowerCase() ?? '';
    // V6/U8：冲突判定按 host 而非 URL 任意子串，避免查询参数/路径中
    // 出现 deepseek 时误判，同时保留旧配置的 id 兜底。
    if (host == 'api.kimi.com' ||
        host.endsWith('.kimi.com') ||
        host == 'api.moonshot.com' ||
        host.endsWith('.moonshot.com')) {
      return false;
    }
    if (host == 'deepseek.com' || host.endsWith('.deepseek.com')) return true;
    return id.toLowerCase() == 'deepseek';
  }

  /// Kimi 订阅会员（Kimi Code）：固定采样参数、思考参数与开放平台不同。
  bool get isKimiCoding {
    final lowerId = id.toLowerCase();
    final lowerUrl = effectiveBaseUrl.toLowerCase();
    return lowerUrl.contains('api.kimi.com/coding') ||
        lowerUrl.contains('kimi.com/coding') ||
        lowerUrl.contains('api.moonshot.com/coding') ||
        lowerUrl.contains('moonshot.com/coding') ||
        (lowerId == 'kimi-coding' &&
            (lowerUrl.contains('kimi.com') || lowerUrl.isEmpty));
  }

  String get effectiveBaseUrl {
    final normalized = baseUrl.trim().replaceFirst(RegExp(r'/+$'), '');
    final lower = normalized.toLowerCase();
    if (lower == 'https://api.moonshot.com/coding/v1' ||
        lower == 'https://api.moonshot.com/coding' ||
        lower == 'https://api.kimi.com/coding' ||
        lower == 'https://api.kimi.com/coding/v1') {
      return 'https://api.kimi.com/coding/v1';
    }
    return normalized;
  }

  /// 6.6：规范化 API 根地址。用户填写完整 `/chat/completions` 时去掉该后缀，
  /// 避免再拼接一次路径；同时处理末尾多余的 `/`。
  String get apiBaseUrl {
    var normalized = effectiveBaseUrl;
    final lower = normalized.toLowerCase();
    if (lower.endsWith('/chat/completions')) {
      normalized = normalized.substring(
          0, normalized.length - '/chat/completions'.length);
    }
    normalized = normalized.replaceFirst(RegExp(r'/+$'), '');
    return normalized;
  }

  /// 6.6：本地/内网无密钥模型（Ollama、LM Studio、vLLM 等）允许空 Key。
  bool get isLocalEndpoint {
    final host = Uri.tryParse(apiBaseUrl)?.host.toLowerCase() ?? '';
    if (host.isEmpty) return false;
    if (host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '::1' ||
        host == '0.0.0.0' ||
        host == '[::1]' ||
        host.endsWith('.local')) {
      return true;
    }
    if (host.startsWith('192.168.') || host.startsWith('10.')) return true;
    if (host.startsWith('172.')) {
      final parts = host.split('.');
      if (parts.length == 4) {
        final second = int.tryParse(parts[1]);
        if (second != null && second >= 16 && second <= 31) return true;
      }
    }
    return false;
  }

  bool get allowsEmptyKey {
    final lowerId = id.toLowerCase();
    return isLocalEndpoint ||
        lowerId.contains('local') ||
        lowerId == 'ollama' ||
        lowerId == 'lmstudio' ||
        lowerId == 'vllm';
  }

  bool get hasValidKey => apiKey.trim().isNotEmpty || allowsEmptyKey;

  /// 6.6：按服务商能力判断是否发送 OpenAI 兼容 JSON mode。
  /// DeepSeek 开启思考模式时结构化输出不稳定，此时回退为纯提示词 JSON。
  bool get supportsJsonMode => !(isDeepSeek && (thinkingEnabled ?? false));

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
