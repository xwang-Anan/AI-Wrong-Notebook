import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';

/// 内置的可选 AI 服务商。
///
/// 顺序即界面顺序：第一家同时作为全新安装时的默认预设，
/// 因此默认值必须是一个「只要填 Key 就能用」的服务商。
class AiProviderPreset {
  const AiProviderPreset({
    required this.id,
    required this.displayName,
    required this.baseUrl,
    required this.signUpUrl,
    required this.isRecommended,
    required this.defaultModel,
    required this.exampleModels,
    required this.keyHint,
    this.supportsThinking = false,
  });

  final String id;
  final String displayName;
  final String baseUrl;
  final String signUpUrl;
  final bool isRecommended;

  /// 预设默认模型：选择该服务商时可自动填入，省去手动查模型名。
  final String defaultModel;

  /// 手动填写模型时的示例，帮助用户确认模型名格式。
  final List<String> exampleModels;

  /// API Key 获取方式说明，展示在 Key 输入框下方。
  final String keyHint;

  /// 是否支持「思考模式」开关（目前为 DeepSeek 官方 API）。
  final bool supportsThinking;

  static const List<AiProviderPreset> supported = <AiProviderPreset>[
    AiProviderPreset(
      id: 'deepseek',
      displayName: 'DeepSeek 深度求索',
      baseUrl: 'https://api.deepseek.com/v1',
      signUpUrl: 'https://platform.deepseek.com/api_keys',
      isRecommended: true,
      defaultModel: 'deepseek-flash',
      exampleModels: <String>['deepseek-flash', 'deepseek-v4-pro'],
      keyHint: '在 platform.deepseek.com → API keys 创建，Key 以 sk- 开头。'
          '图片识题请使用 deepseek-flash（deepseek-v4-pro 为纯文本模型）。',
      supportsThinking: true,
    ),
    AiProviderPreset(
      id: 'vbcode',
      displayName: 'VBcode.io',
      baseUrl: 'https://www.vbcode.io/v1',
      signUpUrl: 'https://vbcode.io/sign-up?aff=lEmu',
      isRecommended: false,
      defaultModel: 'gpt-5.5',
      exampleModels: <String>['gpt-5.5', 'gpt-5.6-terra', 'gpt-5.4-mini'],
      keyHint: '创建 API Key 时请选择 codex 分组。',
    ),
    AiProviderPreset(
      id: 'dohoya',
      displayName: 'dohoya.com',
      baseUrl: 'https://www.dohoya.com/v1',
      signUpUrl: 'https://www.dohoya.com/sign-up?aff=hiUV',
      isRecommended: false,
      defaultModel: '',
      exampleModels: <String>['gpt-5.5', 'gpt-5.4-mini'],
      keyHint: '登录控制台创建 Key，接口与 OpenAI 兼容。',
    ),
    AiProviderPreset(
      id: 'kimi-coding',
      displayName: 'Kimi 订阅会员',
      baseUrl: 'https://api.kimi.com/coding/v1',
      signUpUrl: 'https://www.kimi.com/coding',
      isRecommended: false,
      defaultModel: '',
      exampleModels: <String>[],
      keyHint: '在 Kimi 会员 / Kimi Code 控制台创建 Key；'
          '该 Key 与开放平台 api.moonshot.cn 的 Key 不互通，'
          '且与会员额度共享，会员失效后 Key 不可用。'
          '模型不预置，请点击「获取可用模型」从订阅端点拉取；'
          'Kimi 订阅模型以代码/文本场景为主，预设不保证支持图片识题；'
          '请选择模型后点击「测试连接」，该测试会发送图片探针，'
          '仅测试通过的模型可用于拍题。',
    ),
  ];

  static AiProviderPreset? fromConfig(AiProviderConfig config) {
    final normalizedBaseUrl = _normalizeUrl(config.baseUrl);
    for (final preset in supported) {
      if (config.id == preset.id ||
          normalizedBaseUrl == _normalizeUrl(preset.baseUrl) ||
          (preset.id == 'vbcode' &&
              normalizedBaseUrl == 'https://vbcode.io/v1') ||
          (preset.id == 'deepseek' &&
              (normalizedBaseUrl == 'https://api.deepseek.com' ||
                  normalizedBaseUrl == 'https://api.deepseek.com/v1')) ||
          (preset.id == 'kimi-coding' &&
              (normalizedBaseUrl == 'https://api.kimi.com/coding/v1' ||
                  normalizedBaseUrl == 'https://api.kimi.com/coding' ||
                  normalizedBaseUrl == 'https://api.moonshot.com/coding/v1' ||
                  normalizedBaseUrl == 'https://api.moonshot.com/coding'))) {
        return preset;
      }
    }
    return null;
  }

  static String _normalizeUrl(String value) {
    return value.trim().replaceFirst(RegExp(r'/+$'), '').toLowerCase();
  }
}
