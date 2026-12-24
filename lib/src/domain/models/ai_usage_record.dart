/// AI 请求的用量类型（V2）。
///
/// 与服务商无关，统一映射到设置页展示的任务类型。
enum AiUsageTask {
  vision('vision', '识图'),
  analysis('analysis', '分析'),
  classification('classification', '分类'),
  generation('generation', '出题'),
  judge('judge', '判题'),
  followUp('followUp', '追问'),
  other('other', '其他');

  const AiUsageTask(this.code, this.label);

  final String code;
  final String label;

  static AiUsageTask fromCode(String? value) {
    for (final task in AiUsageTask.values) {
      if (task.code == value) return task;
    }
    return AiUsageTask.other;
  }
}

/// 从一次响应中解析出的 token 用量；任一项未知时为 null，不伪造 0。
class AiUsageTokens {
  const AiUsageTokens({
    this.inputTokens,
    this.outputTokens,
    this.totalTokens,
  });

  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;

  bool get isUnknown =>
      inputTokens == null && outputTokens == null && totalTokens == null;
}

/// 一次实际 AI HTTP 响应的用量日志。
class AiUsageRecord {
  const AiUsageRecord({
    required this.createdAt,
    required this.providerId,
    required this.providerName,
    required this.model,
    required this.task,
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    required this.isTruncationRetry,
  });

  final DateTime createdAt;
  final String providerId;
  final String providerName;
  final String model;
  final AiUsageTask task;
  final int? inputTokens;
  final int? outputTokens;
  final int? totalTokens;
  final bool isTruncationRetry;
}
