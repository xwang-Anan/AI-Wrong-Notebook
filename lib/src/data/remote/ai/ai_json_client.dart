import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:smart_wrong_notebook/src/core/diagnostics/ai_timing.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_http_client.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_retry_policy.dart';
import 'package:smart_wrong_notebook/src/data/remote/ai/ai_token_budget.dart';
import 'package:smart_wrong_notebook/src/data/repositories/settings_repository.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_provider_config.dart';
import 'package:smart_wrong_notebook/src/domain/models/ai_usage_record.dart';
import 'package:smart_wrong_notebook/src/domain/services/ai_usage_recorder.dart';

/// 分类 / 追问 / 组卷等结构化 JSON 调用的错误类别。
enum AiJsonErrorKind {
  config,
  auth,
  rateLimited,
  timeout,
  network,
  server,
  invalidJson,
  unknown,
}

class AiJsonException implements Exception {
  const AiJsonException(this.kind, this.message, {this.statusCode});

  final AiJsonErrorKind kind;
  final String message;
  final int? statusCode;

  @override
  String toString() => 'AiJsonException(${kind.name}, $message)';
}

/// 面向 JSON 输出的最小 OpenAI 兼容客户端。
/// 统一负责：请求构造、DeepSeek 思考模式开关、重试、错误归类与 JSON 解析。
///
/// 6.6 可靠性约定：
/// - 统一使用 [AiRetryPolicy]：仅重试 429 与连接超时（请求未送达）。
///   5xx / 网络错误 / 发送或接收超时均不自动重试，避免重复计费。
/// - 429 优先遵守 Retry-After，其余指数退避并加入随机抖动。
/// - baseUrl 允许用户填写完整 `/chat/completions`，内部规范化为 API 根地址。
/// - 按服务商能力发送 response_format=json_object；分类请求可通过
///   [chatJson] 的 allowJsonModeFallback 开启一次 400 去参数重试。
class AiJsonClient {
  AiJsonClient({
    required this.settingsRepository,
    Dio? dio,
    AiHttpClient? httpClient,
    this.maxRetries = 2,
    this.retryDelay = const Duration(milliseconds: 800),
    Random? random,
    Future<void> Function(Duration duration)? sleep,
    DateTime Function()? now,
    AiUsageRecorder? usageRecorder,
  })  : _dioOverride = dio,
        _httpClient = httpClient ?? AiHttpClient.shared,
        _random = random ?? Random(),
        _sleep = sleep ?? Future<void>.delayed,
        _now = now ?? DateTime.now,
        usageRecorder = usageRecorder ?? const NoopAiUsageRecorder();

  final SettingsRepository settingsRepository;
  final Dio? _dioOverride;
  final AiHttpClient _httpClient;
  final int maxRetries;
  final Duration retryDelay;
  final Random _random;
  final Future<void> Function(Duration duration) _sleep;
  final DateTime Function() _now;
  final AiUsageRecorder usageRecorder;

  static const connectTimeout = Duration(seconds: 30);
  static const receiveTimeout = Duration(seconds: 180);

  /// 最近一次 JSON mode 400 降级结果；非空表示发生过降级，供界面/日志查看。
  static String? lastJsonModeFallbackNotice;

  static const String _restrictionPrefix = 'ai_model_param_restrictions::';

  /// 服务商 + 模型级参数限制：400 点名某参数后记住，后续直接不再发送。
  static final Map<String, Set<String>> _restrictedParamsByModel =
      <String, Set<String>>{};

  // T14/W1：thinking、max_tokens 永不进自动去参名单；temperature 等采样参数
  // 与 reasoning_effort、response_format/stream_options 仅在 400 明确点名时可去。
  static const Set<String> _removableParameters = <String>{
    'temperature',
    'reasoning_effort',
    'response_format',
    'stream_options',
  };

  /// 读取已保存的限制时只保留明确点名的非关键参数，避免历史记录里的
  /// thinking / max_tokens 继续删除关键字段。
  static Set<String> _sanitizeRestrictions(Iterable<String> parameters) =>
      parameters.where(_removableParameters.contains).toSet();

  /// 清理诊断状态，测试/重置诊断时调用。
  static void resetDiagnostics() {
    lastJsonModeFallbackNotice = null;
    _restrictedParamsByModel.clear();
  }

  Future<void> _recordUsage({
    required AiProviderConfig config,
    required AiBudgetTask budgetTask,
    AiUsageTask? usageTask,
    AiUsageTokens? tokens,
    bool isTruncationRetry = false,
  }) async {
    final task = usageTask ?? budgetTask.usageTask;
    try {
      await usageRecorder.record(
        AiUsageRecord(
          createdAt: _now(),
          providerId: config.id,
          providerName: config.displayName,
          model: config.model,
          task: task,
          inputTokens: tokens?.inputTokens,
          outputTokens: tokens?.outputTokens,
          totalTokens: tokens?.totalTokens,
          isTruncationRetry: isTruncationRetry,
        ),
      );
    } catch (error) {
      debugPrint('[AiUsage] 记录用量失败：${error.runtimeType}');
    }
  }

  static String _restrictionKey(AiProviderConfig config) =>
      '${config.id}|${config.apiBaseUrl}|${config.model}';

  static String _restrictionStorageKey(AiProviderConfig config) =>
      '$_restrictionPrefix${_restrictionKey(config)}';

  Future<Set<String>> _restrictionsFor(AiProviderConfig config) async {
    final key = _restrictionKey(config);
    final cached = _restrictedParamsByModel[key];
    if (cached != null) return cached;
    final loaded = <String>{};
    try {
      final raw =
          await settingsRepository.getString(_restrictionStorageKey(config));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          loaded.addAll(
            _sanitizeRestrictions(decoded.whereType<String>()),
          );
        }
      }
    } catch (error) {
      debugPrint('[AiJsonClient] 读取模型参数限制失败：${error.runtimeType}');
    }
    _restrictedParamsByModel[key] = loaded;
    return loaded;
  }

  /// 供其他直连 Dio 的 AI 调用复用同一份「服务商 + 模型」参数限制。
  static Future<Set<String>> parameterRestrictionsFor(
    SettingsRepository repository,
    AiProviderConfig config,
  ) async {
    final key = _restrictionKey(config);
    final cached = _restrictedParamsByModel[key];
    if (cached != null) return cached;
    final loaded = <String>{};
    try {
      final raw = await repository.getString(_restrictionStorageKey(config));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          loaded.addAll(
            _sanitizeRestrictions(decoded.whereType<String>()),
          );
        }
      }
    } catch (error) {
      debugPrint('[AiJsonClient] 读取模型参数限制失败：${error.runtimeType}');
    }
    _restrictedParamsByModel[key] = loaded;
    return loaded;
  }

  static Future<void> rememberParameterRestrictions(
    SettingsRepository repository,
    AiProviderConfig config,
    Set<String> parameters,
  ) async {
    final key = _restrictionKey(config);
    final safeParameters = _sanitizeRestrictions(parameters);
    final merged = <String>{
      ...?_restrictedParamsByModel[key],
      ...safeParameters,
    };
    _restrictedParamsByModel[key] = merged;
    try {
      await repository.setString(
        _restrictionStorageKey(config),
        jsonEncode(merged.toList()..sort()),
      );
    } catch (error) {
      debugPrint('[AiJsonClient] 保存模型参数限制失败：${error.runtimeType}');
    }
  }

  /// 清除指定服务商 + 模型记住的参数限制记录，使后续请求重新发送完整参数。
  static Future<void> clearParameterRestrictions(
    SettingsRepository repository,
    AiProviderConfig config,
  ) async {
    _restrictedParamsByModel.remove(_restrictionKey(config));
    await repository.setString(_restrictionStorageKey(config), '[]');
  }

  static Set<String> parametersToDropForError(
    DioException error,
    Map<String, dynamic> payload,
  ) =>
      _parametersToDrop(error, payload);

  static void _applyRestrictions(
    AiProviderConfig config,
    Map<String, dynamic> payload,
    Set<String> restrictions,
  ) {
    if (restrictions.isEmpty) return;
    payload.removeWhere((key, _) => restrictions.contains(key));
  }

  Future<void> _rememberRestrictions(
    AiProviderConfig config,
    Set<String> parameters,
  ) =>
      rememberParameterRestrictions(settingsRepository, config, parameters);

  static String _errorMessage(DioException error) {
    final data = error.response?.data;
    if (data is Map) {
      final errorBody = data['error'];
      if (errorBody is Map && errorBody['message'] is String) {
        return errorBody['message'] as String;
      }
      return data.toString();
    }
    return data?.toString() ?? '';
  }

  /// 400 响应点名的、且本请求实际包含的可移除参数。
  static Set<String> _parametersToDrop(
    DioException error,
    Map<String, dynamic> payload,
  ) {
    if (error.response?.statusCode != 400) return <String>{};
    return _parametersToDropFromMessage(_errorMessage(error), payload);
  }

  static Set<String> _parametersToDropFromMessage(
    String message,
    Map<String, dynamic> payload,
  ) {
    final lower = message.toLowerCase();
    if (lower.trim().isEmpty) return <String>{};
    // 只有 400 明确把参数名与「不支持/无效/未知」语义绑定在同一分句时
    // 才降级；消息里仅仅提到参数名（如 "invalid request: temperature must
    // be 1"）不能触发去参，否则会把有效的采样参数静默删掉并持久化。
    final clauses = lower.split(RegExp(r'[.;\n。；]'));
    final unsupported = r'''(?:not\s+support(?:ed)?|unsupported|'''
        r'''does\s+not\s+support|doesn['’]t\s+support|'''
        r'''isn['’]t\s+supported|not\s+allowed|not\s+permitted)''';
    final badValue = r'(?:invalid|unknown|unrecognized|unexpected|'
        r'not\s+allowed|not\s+permitted)';
    final chineseRejection = r'(?:不支持|无效|未知|无法识别|不允许)';
    final dropped = <String>{};
    for (final key in _removableParameters) {
      if (!payload.containsKey(key)) continue;
      final aliases = <String>{
        key,
        key.replaceAll('_', ' '),
        key.replaceAll('_', '-'),
        if (key == 'response_format') ...<String>[
          'response format',
          'json_object',
          'json mode',
          'json_mode',
        ],
      };
      for (final alias in aliases) {
        final token = RegExp.escape(alias);
        final parameter = "[\"'`]?$token[\"'`]?";
        final patterns = <RegExp>[
          // response_format is not supported / temperature not allowed
          RegExp(
            '(?<![a-z0-9])$parameter\\s*(?:is|are|was|were)?\\s*$unsupported',
          ),
          // unsupported parameter: response_format / unknown field temperature
          RegExp(
            '(?<![a-z0-9])$unsupported\\s*'
            '(?:parameter|parameter name|field|argument|property|value)?\\s*'
            '(?:[:=]|for|of)?\\s*$parameter(?![a-z0-9])',
          ),
          // invalid temperature / invalid value for temperature
          RegExp(
            '(?<![a-z0-9])$badValue\\s*'
            '(?:parameter|parameter name|field|argument|property|value)?\\s*'
            '(?:[:=]|for|of)?\\s*$parameter(?![a-z0-9])',
          ),
          // temperature is invalid / parameter temperature unknown
          RegExp(
            '(?<![a-z0-9])$parameter\\s*(?:is|are|was|were)?\\s*$badValue',
          ),
          RegExp('(?<![a-z0-9])$chineseRejection\\s*(?:参数)?\\s*'
              '[:：]?\\s*$token(?![a-z0-9])'),
          RegExp('(?<![a-z0-9])$token\\s*(?:参数)?\\s*$chineseRejection'),
        ];
        if (clauses.any(
          (clause) => patterns.any((pattern) => pattern.hasMatch(clause)),
        )) {
          dropped.add(key);
          break;
        }
      }
    }
    return dropped;
  }

  /// 流式响应在 Dio 400 时 response.data 是未读取的 ResponseBody，
  /// 直接取 _errorMessage 拿不到服务端点名的参数；这里先读响应体。
  static Future<Set<String>> _streamingParametersToDrop(
    DioException error,
    Map<String, dynamic> payload,
  ) async {
    if (error.response?.statusCode != 400) return const <String>{};
    final data = error.response?.data;
    if (data is ResponseBody) {
      try {
        final bytes = await data.stream.fold<List<int>>(
          <int>[],
          (acc, chunk) => acc..addAll(chunk),
        );
        final body = utf8.decode(bytes, allowMalformed: true);
        return _parametersToDropFromMessage(body, payload);
      } catch (_) {
        // 读响应体失败时退回 Dio 自带的错误文案，不吞掉原始 400。
      }
    }
    return _parametersToDrop(error, payload);
  }

  Dio _client(AiProviderConfig config) {
    final override = _dioOverride;
    if (override != null) {
      override.options = override.options.copyWith(
        baseUrl: config.apiBaseUrl,
        headers: <String, String>{
          'Content-Type': 'application/json',
          if (config.apiKey.trim().isNotEmpty)
            'Authorization': 'Bearer ${config.apiKey.trim()}',
        },
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
      );
      return override;
    }
    return _httpClient.dioFor(
      config,
      connectTimeout: connectTimeout,
      receiveTimeout: receiveTimeout,
    );
  }

  static bool _isDeepSeek(AiProviderConfig config) => config.isDeepSeek;

  /// 构造 chat/completions 请求体。
  @visibleForTesting
  Map<String, dynamic> buildPayload(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    bool allowJsonMode = true,
    AiBudgetTask task = AiBudgetTask.other,
    AiUsageTask? usageTask,
  }) {
    final effectiveMaxTokens = AiTokenBudget.resolve(
      config,
      requested: maxTokens ?? 2048,
      task: task,
      thinking: thinking,
    );
    final payload = <String, dynamic>{
      'model': config.model,
      'messages': messages,
      'max_tokens': effectiveMaxTokens,
    };
    if (_isDeepSeek(config)) {
      // DeepSeek 默认开启思考；结构化抽取场景关闭以降低延迟并避免 content 为空。
      payload['thinking'] = {'type': thinking ? 'enabled' : 'disabled'};
      if (!thinking) payload['temperature'] = temperature;
    } else if (!config.isKimiCoding) {
      payload['temperature'] = temperature;
    }
    if (config.isKimiCoding) {
      // W1：统一入口按任务类型注入档位；DeepSeek/其他服务商不注入。
      payload['reasoning_effort'] =
          kimiReasoningEffortFor(task, usageTask: usageTask);
    }
    if (json &&
        allowJsonMode &&
        config.supportsJsonMode &&
        !(_isDeepSeek(config) && thinking)) {
      payload['response_format'] = {'type': 'json_object'};
    }
    _applyRestrictions(
      config,
      payload,
      _restrictedParamsByModel[_restrictionKey(config)] ?? const <String>{},
    );
    return payload;
  }

  void _validateConfig(AiProviderConfig config) {
    if (config.baseUrl.trim().isEmpty || config.model.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.config, '请先配置 AI 服务商与模型');
    }
    if (!config.hasValidKey) {
      throw const AiJsonException(
        AiJsonErrorKind.config,
        '请先在设置中填写 API Key（本地无密钥模型可留空）',
      );
    }
  }

  Future<String> chatText(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    bool allowJsonModeFallback = false,
    AiBudgetTask task = AiBudgetTask.other,
    AiUsageTask? usageTask,
  }) async {
    _validateConfig(config);
    final dio = _client(config);
    late String content;
    final payload = buildPayload(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: json,
      thinking: thinking,
      task: task,
      usageTask: usageTask,
    );
    _applyRestrictions(config, payload, await _restrictionsFor(config));
    try {
      final response = await AiRetryPolicy.post(
        dio,
        '/chat/completions',
        data: payload,
        maxRetries: maxRetries,
        baseDelay: retryDelay,
        random: _random,
        sleep: _sleep,
        now: _now,
      );
      content = await _extractWithTruncationRetry(
        dio: dio,
        config: config,
        payload: payload,
        response: response,
        budgetTask: task,
        usageTask: usageTask,
      );
    } on DioException catch (e) {
      // 失败的请求同样是一次实际调用：没有响应 usage，只记未知，不伪造 0。
      await _recordUsage(
        config: config,
        budgetTask: task,
        usageTask: usageTask,
        tokens: null,
      );
      final removable = _parametersToDrop(e, payload);
      if (removable.isNotEmpty) {
        final fallbackPayload = Map<String, dynamic>.from(payload);
        for (final key in removable) {
          fallbackPayload.remove(key);
        }
        try {
          // 降级请求只发一次，避免与 429/连接超时重试叠乘。
          final fallbackResponse = await AiRetryPolicy.post(
            dio,
            '/chat/completions',
            data: fallbackPayload,
            maxRetries: 0,
            baseDelay: retryDelay,
            random: _random,
            sleep: _sleep,
            now: _now,
          );
          content = await _extractWithTruncationRetry(
            dio: dio,
            config: config,
            payload: fallbackPayload,
            response: fallbackResponse,
            budgetTask: task,
            usageTask: usageTask,
          );
          final dropped = removable.toList()..sort();
          final notice = 'AI 服务不接受参数 ${dropped.join(', ')}，'
              '已去掉该参数重试成功（${config.displayName}/${config.model}）';
          lastJsonModeFallbackNotice = notice;
          debugPrint('[AiJsonClient] $notice');
          await _rememberRestrictions(config, removable);
        } on DioException catch (fallbackError) {
          await _recordUsage(
            config: config,
            budgetTask: task,
            usageTask: usageTask,
            tokens: null,
          );
          final kind = _classify(fallbackError);
          final dropped = removable.toList()..sort();
          final message = '400 参数降级重试失败（已去掉 ${dropped.join(', ')}）：'
              '${_describeDio(fallbackError, kind)}';
          lastJsonModeFallbackNotice = message;
          debugPrint('[AiJsonClient] $message');
          throw AiJsonException(
            kind,
            message,
            statusCode: fallbackError.response?.statusCode,
          );
        } catch (fallbackError) {
          if (fallbackError is AiJsonException) rethrow;
          final dropped = removable.toList()..sort();
          final message =
              '400 参数降级重试失败（已去掉 ${dropped.join(', ')}）：$fallbackError';
          lastJsonModeFallbackNotice = message;
          debugPrint('[AiJsonClient] $message');
          throw AiJsonException(AiJsonErrorKind.unknown, message);
        }
      } else {
        final kind = _classify(e);
        throw AiJsonException(kind, _describeDio(e, kind),
            statusCode: e.response?.statusCode);
      }
    } catch (e) {
      if (e is AiJsonException) rethrow;
      throw AiJsonException(AiJsonErrorKind.unknown, 'AI 调用失败：$e');
    }
    if (content.trim().isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 返回内容为空');
    }
    return content;
  }

  /// 6.7：流式输出（SSE）。首字节前失败可重试；已收到部分内容后中断不重试，
  /// 由调用方决定是否丢弃残缺结果（避免重复计费与重复输出）。
  Future<String> chatTextStreaming(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    CancelToken? cancelToken,
    void Function(String delta, String full)? onDelta,
    AiBudgetTask task = AiBudgetTask.other,
    AiUsageTask? usageTask,
  }) async {
    var budget = AiTokenBudget.resolve(
      config,
      requested: maxTokens ?? 2048,
      task: task,
      thinking: thinking,
    );
    var retried = false;
    while (true) {
      try {
        return await _chatTextStreamingAttempt(
          config,
          messages: messages,
          maxTokens: budget,
          temperature: temperature,
          json: json,
          thinking: thinking,
          cancelToken: cancelToken,
          onDelta: onDelta,
          task: task,
          usageTask: usageTask,
          isTruncationRetry: retried,
        );
      } on AiJsonException catch (e) {
        if (retried || !AiTokenBudget.isTruncationFailure(e.message)) rethrow;
        final next = AiTokenBudget.doubleForRetry(budget);
        if (budget <= AiTokenBudget.probeMaxTokens || next <= budget) rethrow;
        _logTruncationRetry(
          config: config,
          message: e.message,
          from: budget,
          to: next,
          streaming: true,
        );
        budget = next;
        retried = true;
      }
    }
  }

  Future<String> _chatTextStreamingAttempt(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool json = true,
    bool thinking = false,
    CancelToken? cancelToken,
    void Function(String delta, String full)? onDelta,
    AiBudgetTask task = AiBudgetTask.other,
    AiUsageTask? usageTask,
    bool isTruncationRetry = false,
  }) async {
    _validateConfig(config);
    final dio = _client(config);
    final firstTokenStopwatch = Stopwatch()..start();
    var firstTokenRecorded = false;
    final payload = buildPayload(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: json,
      thinking: thinking,
      task: task,
      usageTask: usageTask,
    )
      ..['stream'] = true
      ..['stream_options'] = <String, dynamic>{'include_usage': true};
    _applyRestrictions(config, payload, await _restrictionsFor(config));
    try {
      Response<ResponseBody> response;
      try {
        response = await AiTiming.measure(
          'upload',
          () => dio.post<ResponseBody>(
            '/chat/completions',
            data: payload,
            options: Options(responseType: ResponseType.stream),
            cancelToken: cancelToken,
          ),
        );
      } on DioException catch (e) {
        final removable = await _streamingParametersToDrop(e, payload);
        if (removable.isEmpty) rethrow;
        await _recordUsage(
          config: config,
          budgetTask: task,
          usageTask: usageTask,
          tokens: null,
          isTruncationRetry: isTruncationRetry,
        );
        final fallbackPayload = Map<String, dynamic>.from(payload);
        for (final key in removable) {
          fallbackPayload.remove(key);
        }
        try {
          response = await AiTiming.measure(
            'upload',
            () => dio.post<ResponseBody>(
              '/chat/completions',
              data: fallbackPayload,
              options: Options(responseType: ResponseType.stream),
              cancelToken: cancelToken,
            ),
          );
          final dropped = removable.toList()..sort();
          final notice = 'AI 服务不接受参数 ${dropped.join(', ')}，'
              '流式请求已去掉该参数重试成功（${config.displayName}/${config.model}）';
          lastJsonModeFallbackNotice = notice;
          debugPrint('[AiJsonClient] $notice');
          await _rememberRestrictions(config, removable);
        } on DioException catch (fallbackError) {
          await _recordUsage(
            config: config,
            budgetTask: task,
            usageTask: usageTask,
            tokens: null,
            isTruncationRetry: isTruncationRetry,
          );
          final kind = _classify(fallbackError);
          final dropped = removable.toList()..sort();
          final message = '400 流式参数降级重试失败（已去掉 ${dropped.join(', ')}）：'
              '${_describeDio(fallbackError, kind)}';
          lastJsonModeFallbackNotice = message;
          debugPrint('[AiJsonClient] $message');
          throw AiJsonException(
            kind,
            message,
            statusCode: fallbackError.response?.statusCode,
          );
        }
      }
      final stream = response.data?.stream;
      if (stream == null) {
        await _recordUsage(
          config: config,
          budgetTask: task,
          usageTask: usageTask,
          tokens: null,
          isTruncationRetry: isTruncationRetry,
        );
        throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应缺少内容流');
      }
      final content = StringBuffer();
      // SSE 行按字节切分：多字节 UTF-8 字符可能被拆到相邻 chunk，逐行解码避免中文乱码。
      final pending = <int>[];
      var truncated = false;
      var reasoningSeen = false;
      AiUsageTokens? streamUsage;
      void handleLine(String rawLine) {
        final line = rawLine.trim();
        if (!line.startsWith('data:')) return;
        final body = line.substring(5).trim();
        if (body.isEmpty || body == '[DONE]') return;
        try {
          final map = jsonDecode(body) as Map<String, dynamic>;
          if (map['usage'] is Map || map['usageMetadata'] is Map) {
            final usage = AiUsageParser.extract(map);
            if (usage != null) streamUsage = usage;
          }
          final choices = map['choices'];
          if (choices is List && choices.isNotEmpty && choices.first is Map) {
            final choice = choices.first as Map;
            if (choice['finish_reason'] == 'length') truncated = true;
            final delta = choice['delta'];
            if (delta is Map) {
              final reasoning =
                  delta['reasoning_content'] ?? delta['reasoning'];
              if (reasoning is String && reasoning.trim().isNotEmpty) {
                reasoningSeen = true;
              }
            }
            if (delta is Map && delta['content'] is String) {
              final piece = delta['content'] as String;
              if (piece.isNotEmpty) {
                if (!firstTokenRecorded) {
                  firstTokenRecorded = true;
                  firstTokenStopwatch.stop();
                  AiTiming.record('firstToken', firstTokenStopwatch.elapsed);
                }
                content.write(piece);
                onDelta?.call(piece, content.toString());
              }
            }
          }
        } catch (_) {
          // 忽略无法解析的心跳/注释行。
        }
      }

      await for (final chunk in stream) {
        pending.addAll(chunk);
        var start = 0;
        for (var i = 0; i < pending.length; i++) {
          if (pending[i] == 0x0A) {
            handleLine(
                utf8.decode(pending.sublist(start, i), allowMalformed: true));
            start = i + 1;
          }
        }
        if (start > 0) pending.removeRange(0, start);
      }
      if (pending.isNotEmpty) {
        handleLine(utf8.decode(pending, allowMalformed: true));
      }
      await _recordUsage(
        config: config,
        budgetTask: task,
        usageTask: usageTask,
        tokens: streamUsage,
        isTruncationRetry: isTruncationRetry,
      );
      if (truncated) {
        throw const AiJsonException(
          AiJsonErrorKind.invalidJson,
          AiTokenBudget.truncatedMessage,
        );
      }
      final full = content.toString();
      if (full.trim().isEmpty) {
        if (reasoningSeen) {
          throw const AiJsonException(
            AiJsonErrorKind.invalidJson,
            AiTokenBudget.reasoningOnlyMessage,
          );
        }
        throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 返回内容为空');
      }
      return full;
    } on DioException catch (e) {
      await _recordUsage(
        config: config,
        budgetTask: task,
        usageTask: usageTask,
        tokens: null,
        isTruncationRetry: isTruncationRetry,
      );
      final kind = _classify(e);
      throw AiJsonException(kind, _describeDio(e, kind),
          statusCode: e.response?.statusCode);
    }
  }

  Future<Map<String, dynamic>> chatJson(
    AiProviderConfig config, {
    required List<Map<String, dynamic>> messages,
    int? maxTokens,
    double temperature = 0.2,
    bool allowJsonModeFallback = false,
    AiBudgetTask task = AiBudgetTask.other,
    AiUsageTask? usageTask,
  }) async {
    final text = await chatText(
      config,
      messages: messages,
      maxTokens: maxTokens,
      temperature: temperature,
      json: true,
      allowJsonModeFallback: allowJsonModeFallback,
      task: task,
      usageTask: usageTask,
    );
    return parseJsonObject(text);
  }

  Future<String> _extractWithTruncationRetry({
    required Dio dio,
    required AiProviderConfig config,
    required Map<String, dynamic> payload,
    required Response<dynamic> response,
    required AiBudgetTask budgetTask,
    AiUsageTask? usageTask,
  }) async {
    await _recordUsage(
      config: config,
      budgetTask: budgetTask,
      usageTask: usageTask,
      tokens: AiUsageParser.extract(response.data),
      isTruncationRetry: false,
    );
    String extractOnce(dynamic data) {
      final kind = AiTokenBudget.detect(data);
      if (kind == AiTruncationKind.length) {
        throw const AiJsonException(
          AiJsonErrorKind.invalidJson,
          AiTokenBudget.truncatedMessage,
        );
      }
      if (kind == AiTruncationKind.reasoningOnly) {
        throw const AiJsonException(
          AiJsonErrorKind.invalidJson,
          AiTokenBudget.reasoningOnlyMessage,
        );
      }
      return _extractContent(data);
    }

    try {
      return extractOnce(response.data);
    } on AiJsonException catch (e) {
      if (!AiTokenBudget.isTruncationFailure(e.message)) rethrow;
      final current = payload['max_tokens'];
      if (current is! int || current <= AiTokenBudget.probeMaxTokens) rethrow;
      final next = AiTokenBudget.doubleForRetry(current);
      if (next <= current) rethrow;
      _logTruncationRetry(
        config: config,
        message: e.message,
        from: current,
        to: next,
        streaming: false,
      );
      final retryPayload = Map<String, dynamic>.from(payload)
        ..['max_tokens'] = next;
      try {
        final retryResponse = await AiRetryPolicy.post<dynamic>(
          dio,
          '/chat/completions',
          data: retryPayload,
          maxRetries: 0,
          baseDelay: retryDelay,
          random: _random,
          sleep: _sleep,
          now: _now,
        );
        await _recordUsage(
          config: config,
          budgetTask: budgetTask,
          usageTask: usageTask,
          tokens: AiUsageParser.extract(retryResponse.data),
          isTruncationRetry: true,
        );
        return extractOnce(retryResponse.data);
      } on DioException catch (retryError) {
        await _recordUsage(
          config: config,
          budgetTask: budgetTask,
          usageTask: usageTask,
          tokens: null,
          isTruncationRetry: true,
        );
        final kind = _classify(retryError);
        throw AiJsonException(
          kind,
          _describeDio(retryError, kind),
          statusCode: retryError.response?.statusCode,
        );
      }
    }
  }

  void _logTruncationRetry({
    required AiProviderConfig config,
    required String message,
    required int from,
    required int to,
    required bool streaming,
  }) {
    final finish = message.contains('思考过程') ? 'reasoning_only' : 'length';
    final mode = streaming ? 'stream' : 'json';
    debugPrint(
      '[AiTokenBudget] 截断重试 provider=${config.displayName} '
      'model=${config.model} mode=$mode finish=$finish max_tokens=$from->$to',
    );
  }

  /// 6.6：获取可用模型列表（GET {baseUrl}/models）。
  Future<List<String>> fetchModels(AiProviderConfig config) async {
    _validateConfig(config);
    final dio = _client(config);
    try {
      final response = await AiRetryPolicy.get(
        dio,
        '/models',
        maxRetries: maxRetries,
        baseDelay: retryDelay,
        random: _random,
        sleep: _sleep,
        now: _now,
      );
      return parseModelIds(response.data);
    } on DioException catch (e) {
      final kind = _classify(e);
      throw AiJsonException(kind, _describeDio(e, kind),
          statusCode: e.response?.statusCode);
    } catch (e) {
      if (e is AiJsonException) rethrow;
      throw AiJsonException(AiJsonErrorKind.unknown, '获取模型列表失败：$e');
    }
  }

  /// 解析 `/models` 响应：兼容 OpenAI `{data:[{id}]}` 与 Gemini `{models:[{name}]}`。
  static List<String> parseModelIds(dynamic data) {
    dynamic payload = data;
    if (payload is String) {
      try {
        payload = jsonDecode(payload.trim());
      } catch (_) {
        throw const AiJsonException(
            AiJsonErrorKind.invalidJson, '模型列表响应不是有效 JSON');
      }
    }
    if (payload is! Map) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, '模型列表响应格式异常');
    }
    final ids = <String>[];
    final dataList = payload['data'];
    if (dataList is List) {
      for (final item in dataList) {
        if (item is Map && item['id'] is String) {
          ids.add(item['id'] as String);
        } else if (item is String) {
          ids.add(item);
        }
      }
    }
    final models = payload['models'];
    if (models is List) {
      for (final item in models) {
        if (item is Map) {
          final name = item['name'] ?? item['id'];
          if (name is String && name.isNotEmpty) {
            ids.add(name.startsWith('models/') ? name.substring(7) : name);
          }
        }
      }
    }
    final deduped = <String>[];
    for (final id in ids) {
      if (id.trim().isNotEmpty && !deduped.contains(id)) deduped.add(id);
    }
    if (deduped.isEmpty) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, '服务商没有返回可用模型');
    }
    return deduped;
  }

  /// 从模型输出中解析 JSON 对象：兼容 ```json 围栏与前后说明文字。
  static Map<String, dynamic> parseJsonObject(String text) {
    final trimmed = text.trim();
    final fenced = RegExp(r'```(?:json)?\s*([\s\S]*?)```', multiLine: true)
        .firstMatch(trimmed);
    final candidates = <String>[
      if (fenced != null) fenced.group(1)!.trim(),
      trimmed,
    ];
    final firstBrace = trimmed.indexOf('{');
    final lastBrace = trimmed.lastIndexOf('}');
    if (firstBrace >= 0 && lastBrace > firstBrace) {
      candidates.add(trimmed.substring(firstBrace, lastBrace + 1));
    }
    for (final candidate in candidates) {
      try {
        final decoded = jsonDecode(candidate);
        if (decoded is Map<String, dynamic>) return decoded;
        if (decoded is Map) {
          return decoded.map((key, value) => MapEntry(key.toString(), value));
        }
      } catch (_) {
        continue;
      }
    }
    throw const AiJsonException(
      AiJsonErrorKind.invalidJson,
      'AI 返回的不是有效 JSON 对象',
    );
  }

  static String _extractContent(dynamic data) {
    dynamic payload = data;
    if (payload is String) {
      final trimmed = payload.trim();
      if (trimmed.startsWith('data:')) {
        final buffer = StringBuffer();
        for (final line in const LineSplitter().convert(trimmed)) {
          final l = line.trim();
          if (!l.startsWith('data:')) continue;
          final part = l.substring(5).trim();
          if (part.isEmpty || part == '[DONE]') continue;
          try {
            final map = jsonDecode(part);
            final choices = map['choices'] as List?;
            if (choices == null || choices.isEmpty) continue;
            final delta = choices.first['delta'];
            final message = choices.first['message'];
            final content =
                delta is Map ? delta['content'] : message?['content'];
            if (content is String) buffer.write(content);
          } catch (_) {
            continue;
          }
        }
        return buffer.toString();
      }
      payload = jsonDecode(trimmed);
    }
    if (payload is! Map) {
      throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应格式异常');
    }
    final choices = payload['choices'];
    if (choices is List && choices.isNotEmpty) {
      final choice = choices.first;
      if (choice is Map) {
        if (choice['finish_reason'] == 'length') {
          throw const AiJsonException(
            AiJsonErrorKind.invalidJson,
            'AI 输出达到最大长度被截断，未返回完整结果',
          );
        }
        final message = choice['message'];
        if (message is Map) {
          final content = message['content'];
          if (content is String) return content;
          if (content is List) {
            return content
                .whereType<Map>()
                .map((part) => part['text'])
                .whereType<String>()
                .join();
          }
        }
        final text = choice['text'];
        if (text is String) return text;
      }
    }
    final error = payload['error'];
    if (error is Map && error['message'] is String) {
      throw AiJsonException(
          AiJsonErrorKind.server, 'AI 返回错误：${error['message']}');
    }
    throw const AiJsonException(AiJsonErrorKind.invalidJson, 'AI 响应缺少 choices');
  }

  static AiJsonErrorKind _classify(DioException e) {
    final status = e.response?.statusCode;
    if (e.type == DioExceptionType.connectionTimeout ||
        e.type == DioExceptionType.receiveTimeout ||
        e.type == DioExceptionType.sendTimeout) {
      return AiJsonErrorKind.timeout;
    }
    if (status != null) {
      if (status == 401 || status == 403) return AiJsonErrorKind.auth;
      if (status == 429) return AiJsonErrorKind.rateLimited;
      if (status >= 500) return AiJsonErrorKind.server;
      return AiJsonErrorKind.unknown;
    }
    if (e.type == DioExceptionType.connectionError ||
        e.error is SocketException ||
        e.type == DioExceptionType.unknown && e.response == null) {
      return AiJsonErrorKind.network;
    }
    return AiJsonErrorKind.unknown;
  }

  static String _describeDio(DioException e, AiJsonErrorKind kind) {
    final status = e.response?.statusCode;
    switch (kind) {
      case AiJsonErrorKind.auth:
        return 'AI 鉴权失败（$status）：API Key 无效或已过期';
      case AiJsonErrorKind.rateLimited:
        return 'AI 请求被限流（429），请稍后再试';
      case AiJsonErrorKind.timeout:
        return e.type == DioExceptionType.receiveTimeout ||
                e.type == DioExceptionType.sendTimeout
            ? 'AI 请求已发送但等待响应超时，为避免重复计费未自动重试'
            : 'AI 连接超时，请检查网络后重试';
      case AiJsonErrorKind.network:
        return '无法连接 AI 服务，请检查网络';
      case AiJsonErrorKind.server:
        return 'AI 服务暂时不可用（${status ?? '5xx'}），请稍后重试';
      default:
        return 'AI 请求失败（${status ?? e.type.name}）${e.message ?? ''}';
    }
  }
}
